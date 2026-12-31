"""Declarative MacHooUI AST builders, wire 1.8.0 bindings, tree validator, and atomic patcher."""

from __future__ import annotations

import base64
from dataclasses import dataclass
import math
from typing import Any
from urllib.parse import urlparse

from .protocol import ProtocolVersion, parse_protocol_version

# MARK: - Validation Limits (mirrors MacHooUIValidationLimits)

MAX_DEPTH = 12
MAX_NODES = 128
MAX_TEXT_LENGTH = 1_024
MAX_MARKDOWN_LENGTH = 2_048
MAX_IDENTIFIER_LENGTH = 128
MAX_IMAGE_BYTES = 262_144
MAX_BACKDROP_BYTES = 65_536
MAX_SPARKLINE_SAMPLES = 64
MAX_WAVEFORM_BARS = 48
MAX_ACTIVITY_RINGS = 4
MAX_GRID_COLUMNS = 6
MAX_PICKER_OPTIONS = 32
MAX_PATCHES_PER_BATCH = 32
MAX_LYRIC_LINES = 400
MAX_WORDS_PER_LYRIC_LINE = 64
MAX_CONTEXT_MENU_ITEMS = 16
MIN_NUMERIC_VALUE = -1_000_000_000.0
MAX_NUMERIC_VALUE = 1_000_000_000.0
MIN_NUMERIC_SPAN = 1e-6

# MARK: - Closed Vocabularies (mirrors MacHooUI Swift enums)

COLOR_TOKENS: frozenset[str] = frozenset(
    {"primary", "secondary", "tertiary", "accent", "positive", "warning", "destructive", "info"}
)
FONT_STYLES: frozenset[str] = frozenset(
    {"title", "headline", "subheadline", "body", "caption", "monospaced", "monospacedDigit"}
)
FONT_WEIGHTS: frozenset[str] = frozenset({"regular", "medium", "semibold"})
STACK_ALIGNMENTS: frozenset[str] = frozenset({"leading", "center", "trailing", "top", "bottom"})
AXES: frozenset[str] = frozenset({"horizontal", "vertical"})
ACTION_ROLES: frozenset[str] = frozenset({"standard", "primary", "destructive"})
TIMER_STYLES: frozenset[str] = frozenset({"timer", "relative", "offset"})
TRANSITION_HINTS: frozenset[str] = frozenset({"none", "smooth", "numericText", "crossfade", "cardSlide"})
DATE_PICKER_COMPONENTS: frozenset[str] = frozenset({"date", "time", "dateAndTime"})
PRESENTATION_DIALOGS: frozenset[str] = frozenset({"popover", "alert"})

BINDING_DOMAINS: frozenset[str] = frozenset(
    {"mediaRead", "systemEvents", "activeApp", "weather", "devices", "calendar", "systemStats"}
)
BINDING_STATUSES: frozenset[str] = frozenset({"loading", "available", "empty", "failed"})
TEXT_SOURCES: frozenset[str] = frozenset(
    {
        "musicTitle",
        "musicArtist",
        "musicAlbum",
        "batteryPercentage",
        "activeAppName",
        "weatherLocation",
        "weatherCondition",
        "temperatureCelsius",
        "temperatureFahrenheit",
        "cpuPercentage",
        "memoryPercentage",
    }
)
IMAGE_SOURCES: frozenset[str] = frozenset({"musicArtwork", "activeAppIcon"})
SYMBOL_SOURCES: frozenset[str] = frozenset({"playPause", "battery", "weather"})
PROGRESS_SOURCES: frozenset[str] = frozenset({"playback", "battery", "cpu", "memory"})
LIST_SOURCES: frozenset[str] = frozenset({"queue", "devices", "calendar"})
NATIVE_ACTIONS: frozenset[str] = frozenset({"playPause", "nextTrack", "previousTrack"})
NATIVE_TOGGLES: frozenset[str] = frozenset({"favorite", "shuffle"})
SIMPLE_CONDITIONS: frozenset[str] = frozenset(
    {"playing", "favorite", "shuffled", "charging", "lowPowerMode", "capsLock", "fullScreen"}
)

_TEXT_SOURCE_DOMAINS: dict[str, str] = {
    "musicTitle": "mediaRead",
    "musicArtist": "mediaRead",
    "musicAlbum": "mediaRead",
    "batteryPercentage": "systemEvents",
    "activeAppName": "activeApp",
    "weatherLocation": "weather",
    "weatherCondition": "weather",
    "temperatureCelsius": "weather",
    "temperatureFahrenheit": "weather",
    "cpuPercentage": "systemStats",
    "memoryPercentage": "systemStats",
}
_IMAGE_SOURCE_DOMAINS: dict[str, str] = {
    "musicArtwork": "mediaRead",
    "activeAppIcon": "activeApp",
}
_SYMBOL_SOURCE_DOMAINS: dict[str, str] = {
    "playPause": "mediaRead",
    "battery": "systemEvents",
    "weather": "weather",
}
_PROGRESS_SOURCE_DOMAINS: dict[str, str] = {
    "playback": "mediaRead",
    "battery": "systemEvents",
    "cpu": "systemStats",
    "memory": "systemStats",
}
_LIST_SOURCE_DOMAINS: dict[str, str] = {
    "queue": "mediaRead",
    "devices": "devices",
    "calendar": "calendar",
}
_SIMPLE_CONDITION_DOMAINS: dict[str, str] = {
    "playing": "mediaRead",
    "favorite": "mediaRead",
    "shuffled": "mediaRead",
    "charging": "systemEvents",
    "lowPowerMode": "systemEvents",
    "capsLock": "systemEvents",
    "fullScreen": "activeApp",
}

_LEAF_BINDING_SPECS: frozenset[str] = frozenset(
    {"text", "image", "symbol", "progress", "list", "action", "toggle"}
)
_MODIFIER_BINDING_SPECS: frozenset[str] = frozenset({"enabled", "tint"})

_SAFE_URL_SCHEMES: frozenset[str] = frozenset({"https", "http", "mailto", "machoo"})

_WIRE_1_7 = ProtocolVersion(1, 7, 0)
_WIRE_1_8 = ProtocolVersion(1, 8, 0)


@dataclass(frozen=True)
class BindingRequirements:
    """Service grant requirements collected across every branch of a validated tree."""

    domains: frozenset[str]
    requires_media_control: bool


# MARK: - Primitive Validators


def _is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _validate_finite(value: Any, name: str, minimum: float, maximum: float) -> None:
    if not _is_number(value) or not math.isfinite(value) or value < minimum or value > maximum:
        raise ValueError(f"{name} must be finite and within {minimum}...{maximum}.")


def _validate_int_range(value: Any, name: str, minimum: int, maximum: int) -> None:
    if not _is_int(value) or value < minimum or value > maximum:
        raise ValueError(f"{name} must be an integer within {minimum}...{maximum}.")


def _validate_hex_color(value: Any) -> None:
    if not isinstance(value, str):
        raise ValueError("Hex color must be a string.")
    stripped = value[1:] if value.startswith("#") else value
    if len(stripped) not in (6, 8):
        raise ValueError(f"Invalid hex color '{value}'.")
    for ch in stripped:
        code = ord(ch)
        if not ((48 <= code <= 57) or (65 <= code <= 70) or (97 <= code <= 102)):
            raise ValueError(f"Invalid hex color '{value}'.")


def _validate_optional_hex(value: Any) -> None:
    if value is not None:
        _validate_hex_color(value)


def _validate_identifier(value: Any, field: str) -> None:
    if not isinstance(value, str):
        raise ValueError(f"{field} must be a non-empty single-line identifier.")
    trimmed = value.strip()
    if (
        not trimmed
        or len(trimmed) > MAX_IDENTIFIER_LENGTH
        or "\x00" in value
        or "\n" in value
        or "\r" in value
    ):
        raise ValueError(f"{field} must be a non-empty single-line identifier.")


def _validate_bundle_id(bundle_id: Any) -> None:
    if (
        not isinstance(bundle_id, str)
        or not bundle_id
        or len(bundle_id) > 128
        or "." not in bundle_id
        or bundle_id.startswith(".")
        or bundle_id.endswith(".")
        or ".." in bundle_id
    ):
        raise ValueError(f"Invalid appIcon bundleID '{bundle_id}'.")
    for ch in bundle_id:
        code = ord(ch)
        if not (
            (97 <= code <= 122)
            or (65 <= code <= 90)
            or (48 <= code <= 57)
            or code in (46, 45, 95)
        ):
            raise ValueError(f"Invalid appIcon bundleID '{bundle_id}'.")


def _validate_safe_external_url(raw: Any) -> None:
    if not isinstance(raw, str):
        raise ValueError("URL must be a string.")
    trimmed = raw.strip()
    if (
        not trimmed
        or len(trimmed) > 1_024
        or "\x00" in trimmed
        or "\n" in trimmed
        or "\r" in trimmed
    ):
        raise ValueError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.")
    parsed = urlparse(trimmed)
    scheme = parsed.scheme.lower()
    if scheme not in _SAFE_URL_SCHEMES:
        raise ValueError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.")
    if scheme in ("https", "http") and not parsed.hostname:
        raise ValueError("HTTP/HTTPS URL must include a non-empty host.")


def _validate_base64_bytes(encoded: Any, *, field: str, max_bytes: int) -> None:
    if not isinstance(encoded, str) or not encoded:
        raise ValueError(f"{field} must decode to 1...{max_bytes} bytes.")
    # Guard encoded size before allocating decoded buffer.
    if len(encoded) > ((max_bytes + 2) // 3) * 4 + 16:
        raise ValueError(f"{field} must decode to 1...{max_bytes} bytes.")
    try:
        decoded = base64.b64decode(encoded, validate=True)
    except Exception as exc:
        raise ValueError(f"{field} must decode to 1...{max_bytes} bytes.") from exc
    if not decoded or len(decoded) > max_bytes:
        raise ValueError(f"{field} must decode to 1...{max_bytes} bytes.")


def _validate_numeric_bounds(value: Any, min_val: Any, max_val: Any, label: str) -> None:
    if (
        not _is_number(value)
        or not _is_number(min_val)
        or not _is_number(max_val)
        or not math.isfinite(value)
        or not math.isfinite(min_val)
        or not math.isfinite(max_val)
        or min_val < MIN_NUMERIC_VALUE
        or max_val > MAX_NUMERIC_VALUE
        or max_val <= min_val
        or not math.isfinite(max_val - min_val)
        or (max_val - min_val) < MIN_NUMERIC_SPAN
    ):
        raise ValueError(f"{label} requires finite bounds with max > min.")


def _validate_picker_options(options: Any, selected_id: Any, control_name: str) -> None:
    if not isinstance(options, list) or not options or len(options) > MAX_PICKER_OPTIONS:
        raise ValueError(f"{control_name} options must contain 1...{MAX_PICKER_OPTIONS} entries.")
    seen: set[str] = set()
    for option in options:
        if not isinstance(option, dict) or set(option.keys()) != {"id", "label"}:
            raise ValueError(f"{control_name} option must have exact keys 'id' and 'label'.")
        _validate_identifier(option["id"], f"{control_name} option id")
        label = option["label"]
        if not isinstance(label, str) or not label or len(label) > 128:
            raise ValueError(f"{control_name} option label must be 1...128 characters.")
        if option["id"] in seen:
            raise ValueError(f"Duplicate {control_name} option id '{option['id']}'.")
        seen.add(option["id"])
    if not isinstance(selected_id, str) or selected_id not in seen:
        raise ValueError(f"{control_name} selectedID '{selected_id}' does not match any option.")


def _validate_color_token(token: Any) -> None:
    if not isinstance(token, dict) or len(token) != 1:
        raise ValueError("Color token must be a single-key Swift Codable object.")
    (kind, body), = token.items()
    if kind in COLOR_TOKENS:
        if not isinstance(body, dict) or len(body) != 0:
            raise ValueError(f"Semantic color token '{kind}' must map to an empty object.")
        return
    if kind == "custom":
        if not isinstance(body, dict) or set(body.keys()) != {"hex"}:
            raise ValueError("Custom color token must have exact key 'hex'.")
        _validate_hex_color(body["hex"])
        return
    raise ValueError(f"Unknown color token '{kind}'.")


def _validate_condition(cond: Any) -> str:
    """Validates a Swift Codable MacHooCondition and returns its binding domain."""
    if not isinstance(cond, dict) or len(cond) != 1:
        raise ValueError("Binding condition must be a single-key Swift Codable object.")
    (kind, body), = cond.items()
    if kind in SIMPLE_CONDITIONS:
        if not isinstance(body, dict) or len(body) != 0:
            raise ValueError(f"Condition '{kind}' must map to an empty object.")
        return _SIMPLE_CONDITION_DOMAINS[kind]
    if kind == "status":
        if not isinstance(body, dict) or set(body.keys()) != {"domain", "state"}:
            raise ValueError("Status condition must have exact keys 'domain' and 'state'.")
        domain = body["domain"]
        state = body["state"]
        if not isinstance(domain, str) or domain not in BINDING_DOMAINS:
            raise ValueError(f"Unknown binding domain '{domain}'.")
        if not isinstance(state, str) or state not in BINDING_STATUSES:
            raise ValueError(f"Unknown binding status '{state}'.")
        return domain
    raise ValueError(f"Unknown binding condition '{kind}'.")


def _validate_binding_spec(
    spec: Any,
    content: Any,
    alternate: Any,
) -> tuple[str, bool, int]:
    """Validates MacHooBinding spec and child slots, returning (domain, requires_media_control, virtual_rows)."""
    if not isinstance(spec, dict) or len(spec) != 1:
        raise ValueError("Binding spec must be a single-key Swift Codable object.")
    (kind, body), = spec.items()
    if not isinstance(body, dict):
        raise ValueError(f"Binding spec '{kind}' body must be an object.")

    if kind == "when":
        if content is None:
            raise ValueError("A conditional needs content.")
    elif kind in _MODIFIER_BINDING_SPECS:
        if content is None or alternate is not None:
            raise ValueError("A binding modifier requires exactly one child.")
    elif kind in _LEAF_BINDING_SPECS:
        if content is not None or alternate is not None:
            raise ValueError("A binding leaf cannot contain children.")
    else:
        raise ValueError(f"Unknown binding spec '{kind}'.")

    if kind == "text":
        if set(body.keys()) != {"source", "style", "weight", "color", "lineLimit"}:
            raise ValueError("Binding text spec requires exact keys: source, style, weight, color, lineLimit.")
        source = body["source"]
        if not isinstance(source, str) or source not in TEXT_SOURCES:
            raise ValueError(f"Unknown text binding source '{source}'.")
        if not isinstance(body["style"], str) or body["style"] not in FONT_STYLES:
            raise ValueError(f"Unknown font style '{body['style']}'.")
        if not isinstance(body["weight"], str) or body["weight"] not in FONT_WEIGHTS:
            raise ValueError(f"Unknown font weight '{body['weight']}'.")
        _validate_color_token(body["color"])
        _validate_int_range(body["lineLimit"], "binding text lineLimit", 1, 20)
        return _TEXT_SOURCE_DOMAINS[source], False, 0

    if kind == "image":
        if set(body.keys()) != {"source", "size", "cornerRadius"}:
            raise ValueError("Binding image spec requires exact keys: source, size, cornerRadius.")
        source = body["source"]
        if not isinstance(source, str) or source not in IMAGE_SOURCES:
            raise ValueError(f"Unknown image binding source '{source}'.")
        _validate_finite(body["size"], "binding image size", 1.0, 256.0)
        _validate_finite(body["cornerRadius"], "binding image radius", 0.0, 128.0)
        return _IMAGE_SOURCE_DOMAINS[source], False, 0

    if kind == "symbol":
        if set(body.keys()) != {"source", "size", "color"}:
            raise ValueError("Binding symbol spec requires exact keys: source, size, color.")
        source = body["source"]
        if not isinstance(source, str) or source not in SYMBOL_SOURCES:
            raise ValueError(f"Unknown symbol binding source '{source}'.")
        _validate_finite(body["size"], "binding symbol size", 1.0, 128.0)
        _validate_color_token(body["color"])
        return _SYMBOL_SOURCE_DOMAINS[source], False, 0

    if kind == "progress":
        if set(body.keys()) != {"source", "color"}:
            raise ValueError("Binding progress spec requires exact keys: source, color.")
        source = body["source"]
        if not isinstance(source, str) or source not in PROGRESS_SOURCES:
            raise ValueError(f"Unknown progress binding source '{source}'.")
        _validate_color_token(body["color"])
        return _PROGRESS_SOURCE_DOMAINS[source], False, 0

    if kind == "list":
        if set(body.keys()) != {"source", "limit"}:
            raise ValueError("Binding list spec requires exact keys: source, limit.")
        source = body["source"]
        if not isinstance(source, str) or source not in LIST_SOURCES:
            raise ValueError(f"Unknown list binding source '{source}'.")
        _validate_int_range(body["limit"], "binding list limit", 1, 16)
        return _LIST_SOURCE_DOMAINS[source], False, body["limit"]

    if kind == "action":
        if set(body.keys()) != {"command", "title"}:
            raise ValueError("Binding action spec requires exact keys: command, title.")
        command = body["command"]
        if not isinstance(command, str) or command not in NATIVE_ACTIONS:
            raise ValueError(f"Unknown native action '{command}'.")
        title = body["title"]
        if not isinstance(title, str) or not title.strip() or len(title.encode("utf-8")) > 128:
            raise ValueError("A native control needs a short accessible label.")
        return "mediaRead", True, 0

    if kind == "toggle":
        if set(body.keys()) != {"control", "title"}:
            raise ValueError("Binding toggle spec requires exact keys: control, title.")
        control = body["control"]
        if not isinstance(control, str) or control not in NATIVE_TOGGLES:
            raise ValueError(f"Unknown native toggle '{control}'.")
        title = body["title"]
        if not isinstance(title, str) or not title.strip() or len(title.encode("utf-8")) > 128:
            raise ValueError("A native control needs a short accessible label.")
        return "mediaRead", True, 0

    if kind in ("when", "enabled"):
        if set(body.keys()) != {"condition"}:
            raise ValueError(f"Binding '{kind}' spec requires exact key: condition.")
        domain = _validate_condition(body["condition"])
        return domain, False, 0

    if kind == "tint":
        if set(body.keys()) != {"condition", "active", "inactive"}:
            raise ValueError("Binding tint spec requires exact keys: condition, active, inactive.")
        domain = _validate_condition(body["condition"])
        _validate_color_token(body["active"])
        _validate_color_token(body["inactive"])
        return domain, False, 0

    raise ValueError(f"Unknown binding spec '{kind}'.")


def _validate_presentation_style(style: Any, detail: Any) -> None:
    if not isinstance(style, dict):
        raise ValueError("Presentation style must be an object.")
    allowed_keys = {
        "fillWidth",
        "fillHeight",
        "liquidGlass",
        "replaceSymbols",
        "compactProgress",
        "liveSpectrum",
        "lyricLines",
        "lyricSeekActionID",
        "swipeLeftActionID",
        "swipeRightActionID",
        "backdropData",
        "dialog",
    }
    unknown = set(style.keys()) - allowed_keys
    if unknown:
        raise ValueError(f"Unknown presentation style keys: {sorted(unknown)}.")
    for bool_key in ("fillWidth", "fillHeight", "liquidGlass", "replaceSymbols", "compactProgress", "liveSpectrum"):
        if bool_key in style and style[bool_key] is not None and not isinstance(style[bool_key], bool):
            raise ValueError(f"Presentation {bool_key} must be a boolean.")
    dialog = style.get("dialog")
    if dialog is not None and (not isinstance(dialog, str) or dialog not in PRESENTATION_DIALOGS):
        raise ValueError(f"Presentation dialog must be one of {sorted(PRESENTATION_DIALOGS)}.")
    if (dialog is not None) != (detail is not None):
        raise ValueError("Pair dialog and detail. Compact lyrics show one or two lines.")
    lyric_lines = style.get("lyricLines")
    if lyric_lines is not None:
        _validate_int_range(lyric_lines, "presentation lyricLines", 1, 2)
    for action_key in ("lyricSeekActionID", "swipeLeftActionID", "swipeRightActionID"):
        action_val = style.get(action_key)
        if action_val is not None:
            _validate_identifier(action_val, "presentation actionID")
    backdrop = style.get("backdropData")
    if backdrop is not None:
        _validate_base64_bytes(backdrop, field="presentation backdropData", max_bytes=MAX_BACKDROP_BYTES)


def _check_keys(body: dict[str, Any], required: set[str], optional: set[str], node_name: str) -> None:
    keys = set(body.keys())
    missing = required - keys
    if missing:
        raise ValueError(f"{node_name} is missing required keys: {sorted(missing)}.")
    unknown = keys - (required | optional)
    if unknown:
        raise ValueError(f"{node_name} has unknown keys: {sorted(unknown)}.")


# MARK: - Token & Condition Builders


def color_token(token: str | dict[str, Any]) -> dict[str, Any]:
    """Builds or validates a Swift Codable MacHooColorToken ({'primary': {}} or {'custom': {'hex': ...}})."""
    if isinstance(token, str):
        if token not in COLOR_TOKENS:
            raise ValueError(f"Unknown semantic color token '{token}'.")
        return {token: {}}
    _validate_color_token(token)
    return token


def custom_color(hex_value: str) -> dict[str, Any]:
    """Builds a validated custom hex MacHooColorToken ({'custom': {'hex': ...}})."""
    _validate_hex_color(hex_value)
    return {"custom": {"hex": hex_value}}


def condition(cond: str | dict[str, Any]) -> dict[str, Any]:
    """Builds or validates a Swift Codable MacHooCondition ({'playing': {}} or {'status': {...}})."""
    if isinstance(cond, str):
        if cond not in SIMPLE_CONDITIONS:
            raise ValueError(f"Unknown simple binding condition '{cond}'.")
        return {cond: {}}
    _validate_condition(cond)
    return cond


def status_condition(domain: str, state: str) -> dict[str, Any]:
    """Builds a validated provider status condition ({'status': {'domain': ..., 'state': ...}})."""
    built = {"status": {"domain": domain, "state": state}}
    _validate_condition(built)
    return built


# MARK: - Declarative UI Builders (v1.0 - v1.7 preserved)


def text(
    value: str,
    *,
    style: str = "body",
    weight: str = "regular",
    color_hex: str | None = None,
    line_limit: int | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {"value": value, "style": style, "weight": weight}
    if color_hex is not None:
        body["colorHex"] = color_hex
    if line_limit is not None:
        body["lineLimit"] = line_limit
    return {"text": body}


def symbol(
    name: str,
    *,
    size: float = 16.0,
    weight: str = "medium",
    color_hex: str | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {"name": name, "size": size, "weight": weight}
    if color_hex is not None:
        body["colorHex"] = color_hex
    return {"symbol": body}


def progress(
    value: float | None = None,
    *,
    label: str | None = None,
    color_hex: str | None = None,
    circular: bool = False,
) -> dict[str, Any]:
    body: dict[str, Any] = {"circular": circular}
    if value is not None:
        body["value"] = value
    if label is not None:
        body["label"] = label
    if color_hex is not None:
        body["colorHex"] = color_hex
    return {"progress": body}


def button(
    action_id: str,
    title: str,
    *,
    symbol_name: str | None = None,
    role: str = "standard",
    parameters: dict[str, str] | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {
        "id": action_id,
        "title": title,
        "role": role,
        "parameters": parameters or {},
    }
    if symbol_name is not None:
        body["symbolName"] = symbol_name
    return {"button": body}


def vstack(
    children: list[dict[str, Any]],
    *,
    spacing: float = 8.0,
    alignment: str = "leading",
) -> dict[str, Any]:
    return {"vstack": {"spacing": spacing, "alignment": alignment, "children": children}}


def hstack(
    children: list[dict[str, Any]],
    *,
    spacing: float = 8.0,
    alignment: str = "center",
) -> dict[str, Any]:
    return {"hstack": {"spacing": spacing, "alignment": alignment, "children": children}}


def glass_card(
    child: dict[str, Any],
    *,
    corner_radius: float = 16.0,
    padding: float = 12.0,
    accent_hex: str | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {"cornerRadius": corner_radius, "padding": padding, "child": child}
    if accent_hex is not None:
        body["accentHex"] = accent_hex
    return {"glassCard": body}


def divider() -> dict[str, Any]:
    return {"divider": {}}


def spacer(min_length: float | None = None) -> dict[str, Any]:
    body: dict[str, Any] = {}
    if min_length is not None:
        body["minLength"] = min_length
    return {"spacer": body}


def keyed(node_id: str, child: dict[str, Any]) -> dict[str, Any]:
    return {"keyed": {"id": node_id, "child": child}}


def live_timer(
    reference_epoch_seconds: float,
    *,
    style: str = "timer",
    counting_down: bool = False,
    font_style: str = "monospacedDigit",
) -> dict[str, Any]:
    return {
        "liveTimer": {
            "referenceEpochSeconds": reference_epoch_seconds,
            "style": style,
            "countingDown": counting_down,
            "fontStyle": font_style,
        }
    }


def markdown(content: str, *, max_lines: int | None = None) -> dict[str, Any]:
    body: dict[str, Any] = {"text": content}
    if max_lines is not None:
        body["maxLines"] = max_lines
    return {"markdown": body}


def copyable_code(value: str, *, label: str | None = None, masked: bool = False) -> dict[str, Any]:
    body: dict[str, Any] = {"text": value, "masked": masked}
    if label is not None:
        body["label"] = label
    return {"copyableCode": body}


def styled(
    child: dict[str, Any],
    *,
    min_width: float | None = None,
    max_width: float | None = None,
    min_height: float | None = None,
    max_height: float | None = None,
    opacity: float = 1.0,
    corner_radius: float | None = None,
    clipped: bool = False,
) -> dict[str, Any]:
    body: dict[str, Any] = {"opacity": opacity, "borderWidth": 0, "clipped": clipped, "child": child}
    if min_width is not None:
        body["minWidth"] = min_width
    if max_width is not None:
        body["maxWidth"] = max_width
    if min_height is not None:
        body["minHeight"] = min_height
    if max_height is not None:
        body["maxHeight"] = max_height
    if corner_radius is not None:
        body["cornerRadius"] = corner_radius
    return {"styled": body}


def hover_overlay(
    content: dict[str, Any],
    overlay: dict[str, Any],
    *,
    scrim_opacity: float = 0.4,
    transition: str = "smooth",
) -> dict[str, Any]:
    return {
        "hoverOverlay": {
            "scrimOpacity": scrim_opacity,
            "transition": transition,
            "content": content,
            "overlay": overlay,
        }
    }


def presentation(
    child: dict[str, Any],
    style: dict[str, Any],
    detail: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Wrap a node with wire-format presentation hints and an optional anchored detail."""
    _validate_presentation_style(style, detail)
    body: dict[str, Any] = {"style": style, "child": child}
    if detail is not None:
        body["detail"] = detail
    return {"presentation": body}


def timed_lyrics(
    lines: list[dict[str, Any]],
    clock_anchor_epoch: float,
    elapsed_at_anchor: float,
    *,
    playback_rate: float = 1,
    is_playing: bool = True,
    show_romanization: bool = True,
) -> dict[str, Any]:
    return {
        "timedLyrics": {
            "lines": lines,
            "clockAnchorEpoch": clock_anchor_epoch,
            "elapsedAtAnchor": elapsed_at_anchor,
            "playbackRate": playback_rate,
            "isPlaying": is_playing,
            "showRomanization": show_romanization,
        }
    }


def media_artwork(
    *,
    base64_data: str | None = None,
    motion_reference: str | None = None,
    size: float = 216.0,
    corner_radius: float = 12.0,
) -> dict[str, Any]:
    body: dict[str, Any] = {"size": size, "cornerRadius": corner_radius}
    if base64_data is not None:
        body["base64Data"] = base64_data
    if motion_reference is not None:
        body["motionReference"] = motion_reference
    return {"mediaArtwork": body}


def media_progress(
    clock_anchor_epoch: float,
    elapsed_at_anchor: float,
    duration: float,
    *,
    playback_rate: float = 1.0,
    is_playing: bool = True,
    seek_action_id: str | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {
        "clockAnchorEpoch": clock_anchor_epoch,
        "elapsedAtAnchor": elapsed_at_anchor,
        "duration": duration,
        "playbackRate": playback_rate,
        "isPlaying": is_playing,
    }
    if seek_action_id is not None:
        body["seekActionID"] = seek_action_id
    return {"mediaProgress": body}


def link(title: str, url: str, *, symbol_name: str | None = None) -> dict[str, Any]:
    body: dict[str, Any] = {"title": title, "url": url}
    if symbol_name is not None:
        body["symbolName"] = symbol_name
    return {"link": body}


# MARK: - Wire 1.8.0 Closed Typed Binding Builders


def binding(
    spec: dict[str, Any],
    *,
    content: dict[str, Any] | None = None,
    alternate: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Constructs and validates a closed wire 1.8.0 .binding node."""
    _validate_binding_spec(spec, content, alternate)
    body: dict[str, Any] = {"spec": spec}
    if content is not None:
        body["content"] = content
    if alternate is not None:
        body["alternate"] = alternate
    node = {"binding": body}
    validate_node(node)
    return node


def bound_text(
    source: str,
    *,
    style: str = "body",
    weight: str = "regular",
    color: str | dict[str, Any] = "primary",
    line_limit: int = 1,
) -> dict[str, Any]:
    """Displays a host-formatted service text field without a stream subscription."""
    return binding(
        {
            "text": {
                "source": source,
                "style": style,
                "weight": weight,
                "color": color_token(color),
                "lineLimit": line_limit,
            }
        }
    )


def bound_image(
    source: str,
    *,
    size: float = 48,
    corner_radius: float = 8,
) -> dict[str, Any]:
    """Draws host artwork or an application icon at its final display size."""
    return binding({"image": {"source": source, "size": size, "cornerRadius": corner_radius}})


def bound_symbol(
    source: str,
    *,
    size: float = 16,
    color: str | dict[str, Any] = "primary",
) -> dict[str, Any]:
    """Renders a host-resolved SF Symbol for the current provider state."""
    return binding({"symbol": {"source": source, "size": size, "color": color_token(color)}})


def bound_progress(
    source: str,
    *,
    color: str | dict[str, Any] = "accent",
) -> dict[str, Any]:
    """Renders host-normalized progress (anchored playback clock or provider fraction)."""
    return binding({"progress": {"source": source, "color": color_token(color)}})


def bound_list(source: str, *, limit: int = 5) -> dict[str, Any]:
    """Renders a bounded host-resolved list (queue, devices, or calendar; 1...16 rows)."""
    return binding({"list": {"source": source, "limit": limit}})


def bound_action(command: str, title: str) -> dict[str, Any]:
    """Renders a closed native media transport button requiring mediaControl grant."""
    return binding({"action": {"command": command, "title": title}})


def bound_toggle(control: str, title: str) -> dict[str, Any]:
    """Renders a closed native media toggle requiring mediaControl grant."""
    return binding({"toggle": {"control": control, "title": title}})


def bound_when(
    cond: str | dict[str, Any],
    content: dict[str, Any] | list[dict[str, Any]],
    *,
    alternate: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Conditionally displays content (or alternate) while validating both branches."""
    if isinstance(content, list):
        if not content:
            raise ValueError("A conditional needs content.")
        resolved_content = content[0] if len(content) == 1 else vstack(content)
    else:
        resolved_content = content
    return binding({"when": {"condition": condition(cond)}}, content=resolved_content, alternate=alternate)


def bound_enabled(cond: str | dict[str, Any], content: dict[str, Any]) -> dict[str, Any]:
    """Disables interaction on content until the host resolves cond to true."""
    return binding({"enabled": {"condition": condition(cond)}}, content=content)


def bound_tint(
    cond: str | dict[str, Any],
    content: dict[str, Any],
    *,
    active: str | dict[str, Any],
    inactive: str | dict[str, Any] = "secondary",
) -> dict[str, Any]:
    """Tints content in place based on a closed host condition."""
    return binding(
        {
            "tint": {
                "condition": condition(cond),
                "active": color_token(active),
                "inactive": color_token(inactive),
            }
        },
        content=content,
    )


# MARK: - Full Tree Validation & Requirements


class _ValidationState:
    def __init__(self, target_version: ProtocolVersion | None) -> None:
        self.total_nodes: int = 0
        self.keyed_ids: set[str] = set()
        self.domains: set[str] = set()
        self.requires_media_control: bool = False
        self.target_version: ProtocolVersion | None = target_version


def validate_node(
    node: Any,
    *,
    protocol_version: str | ProtocolVersion | None = None,
) -> BindingRequirements:
    """Validates a MacHooViewNode tree and returns its cross-branch BindingRequirements."""
    target_version = parse_protocol_version(protocol_version) if protocol_version is not None else None
    state = _ValidationState(target_version)
    _validate_recursive(node, 1, state)
    return BindingRequirements(
        domains=frozenset(state.domains),
        requires_media_control=state.requires_media_control,
    )


def validated_binding_requirements(
    node: Any,
    *,
    protocol_version: str | ProtocolVersion | None = None,
) -> BindingRequirements:
    """Alias for validate_node mirroring MacHooViewNode.validatedBindingRequirements()."""
    return validate_node(node, protocol_version=protocol_version)


def _validate_recursive(node: Any, depth: int, state: _ValidationState) -> None:
    if depth > MAX_DEPTH:
        raise ValueError(f"MacHooViewNode depth exceeded maximum of {MAX_DEPTH}.")
    state.total_nodes += 1
    if state.total_nodes > MAX_NODES:
        raise ValueError(f"MacHooViewNode count exceeded maximum of {MAX_NODES}.")

    if not isinstance(node, dict) or len(node) != 1:
        raise ValueError("MacHooViewNode must be a single-key Swift Codable object.")
    (kind, body), = node.items()
    if not isinstance(body, dict):
        raise ValueError(f"MacHooViewNode '{kind}' body must be an object.")

    if kind == "binding":
        if state.target_version is not None and state.target_version < _WIRE_1_8:
            raise ValueError(
                f"Binding node requires wire protocol 1.8.0 or newer (target is {state.target_version})."
            )
        _check_keys(body, {"spec"}, {"content", "alternate"}, "binding")
        content = body.get("content")
        alternate = body.get("alternate")
        domain, requires_control, virtual_rows = _validate_binding_spec(body["spec"], content, alternate)
        state.total_nodes += virtual_rows
        if state.total_nodes > MAX_NODES:
            raise ValueError("Bound rows exceed the shared node limit.")
        state.domains.add(domain)
        if requires_control:
            state.requires_media_control = True
        if content is not None:
            _validate_recursive(content, depth + 1, state)
        if alternate is not None:
            _validate_recursive(alternate, depth + 1, state)
        return

    if kind in ("vstack", "hstack"):
        _check_keys(body, {"spacing", "alignment", "children"}, set(), kind)
        _validate_finite(body["spacing"], "spacing", 0.0, 120.0)
        if not isinstance(body["alignment"], str) or body["alignment"] not in STACK_ALIGNMENTS:
            raise ValueError(f"Invalid {kind} alignment '{body['alignment']}'.")
        if not isinstance(body["children"], list):
            raise ValueError(f"{kind} children must be a list.")
        for child in body["children"]:
            _validate_recursive(child, depth + 1, state)
        return

    if kind == "zstack":
        _check_keys(body, {"alignment", "children"}, set(), kind)
        if not isinstance(body["alignment"], str) or body["alignment"] not in STACK_ALIGNMENTS:
            raise ValueError(f"Invalid zstack alignment '{body['alignment']}'.")
        if not isinstance(body["children"], list):
            raise ValueError("zstack children must be a list.")
        for child in body["children"]:
            _validate_recursive(child, depth + 1, state)
        return

    if kind == "glassCard":
        _check_keys(body, {"cornerRadius", "padding", "child"}, {"accentHex"}, kind)
        _validate_finite(body["cornerRadius"], "cornerRadius", 0.0, 64.0)
        _validate_finite(body["padding"], "padding", 0.0, 64.0)
        _validate_optional_hex(body.get("accentHex"))
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "cameraKeepoutRow":
        _check_keys(body, set(), {"leading", "centerBelowCamera", "trailing"}, kind)
        for slot in ("leading", "centerBelowCamera", "trailing"):
            if body.get(slot) is not None:
                _validate_recursive(body[slot], depth + 1, state)
        return

    if kind == "scroll":
        _check_keys(body, {"axis", "child"}, {"maxHeight"}, kind)
        if not isinstance(body["axis"], str) or body["axis"] not in AXES:
            raise ValueError(f"Invalid scroll axis '{body['axis']}'.")
        if body.get("maxHeight") is not None:
            _validate_finite(body["maxHeight"], "maxHeight", 24.0, 1_200.0)
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "text":
        _check_keys(body, {"value", "style", "weight"}, {"colorHex", "lineLimit"}, kind)
        if not isinstance(body["value"], str) or len(body["value"]) > MAX_TEXT_LENGTH:
            raise ValueError(f"Text node exceeded {MAX_TEXT_LENGTH} characters.")
        if not isinstance(body["style"], str) or body["style"] not in FONT_STYLES:
            raise ValueError(f"Invalid text style '{body['style']}'.")
        if not isinstance(body["weight"], str) or body["weight"] not in FONT_WEIGHTS:
            raise ValueError(f"Invalid text weight '{body['weight']}'.")
        _validate_optional_hex(body.get("colorHex"))
        if body.get("lineLimit") is not None:
            _validate_int_range(body["lineLimit"], "text lineLimit", 1, 50)
        return

    if kind == "symbol":
        _check_keys(body, {"name", "size", "weight"}, {"colorHex"}, kind)
        _validate_identifier(body["name"], "symbol name")
        _validate_finite(body["size"], "symbol size", 6.0, 128.0)
        if not isinstance(body["weight"], str) or body["weight"] not in FONT_WEIGHTS:
            raise ValueError(f"Invalid symbol weight '{body['weight']}'.")
        _validate_optional_hex(body.get("colorHex"))
        return

    if kind == "badge":
        _check_keys(body, {"text"}, {"colorHex", "symbolName"}, kind)
        if not isinstance(body["text"], str) or not body["text"] or len(body["text"]) > 64:
            raise ValueError("Badge text must be 1...64 characters.")
        _validate_optional_hex(body.get("colorHex"))
        if body.get("symbolName") is not None:
            _validate_identifier(body["symbolName"], "badge symbolName")
        return

    if kind == "progress":
        _check_keys(body, {"circular"}, {"value", "label", "colorHex"}, kind)
        if not isinstance(body["circular"], bool):
            raise ValueError("Progress circular must be a boolean.")
        if body.get("value") is not None:
            _validate_finite(body["value"], "progress", 0.0, 1.0)
        if body.get("label") is not None:
            if not isinstance(body["label"], str) or len(body["label"]) > 128:
                raise ValueError("Progress label exceeded 128 characters.")
        _validate_optional_hex(body.get("colorHex"))
        return

    if kind == "gauge":
        _check_keys(body, {"value", "min", "max", "label"}, {"unit", "colorHex"}, kind)
        _validate_numeric_bounds(body["value"], body["min"], body["max"], "Gauge")
        if not isinstance(body["label"], str) or not body["label"] or len(body["label"]) > 128:
            raise ValueError("Gauge label must be 1...128 characters.")
        if body.get("unit") is not None:
            if not isinstance(body["unit"], str) or len(body["unit"]) > 32:
                raise ValueError("Gauge unit exceeded 32 characters.")
        _validate_optional_hex(body.get("colorHex"))
        return

    if kind == "sparkline":
        _check_keys(body, {"samples", "height"}, {"colorHex"}, kind)
        samples = body["samples"]
        if not isinstance(samples, list) or len(samples) > MAX_SPARKLINE_SAMPLES:
            raise ValueError(f"Sparkline exceeded {MAX_SPARKLINE_SAMPLES} samples.")
        for sample in samples:
            if not _is_number(sample) or not math.isfinite(sample):
                raise ValueError("Sparkline sample must be finite.")
        _validate_finite(body["height"], "sparkline height", 8.0, 200.0)
        _validate_optional_hex(body.get("colorHex"))
        return

    if kind == "image":
        _check_keys(body, {"base64Data", "width", "height", "cornerRadius"}, set(), kind)
        _validate_finite(body["width"], "image width", 8.0, 512.0)
        _validate_finite(body["height"], "image height", 8.0, 512.0)
        _validate_finite(body["cornerRadius"], "image cornerRadius", 0.0, 256.0)
        _validate_base64_bytes(body["base64Data"], field="image base64Data", max_bytes=MAX_IMAGE_BYTES)
        return

    if kind == "button":
        _check_keys(body, {"id", "title", "role", "parameters"}, {"symbolName"}, kind)
        _validate_identifier(body["id"], "button id")
        if not isinstance(body["title"], str) or not body["title"] or len(body["title"]) > 128:
            raise ValueError("Button title must be 1...128 characters.")
        if body.get("symbolName") is not None:
            _validate_identifier(body["symbolName"], "button symbolName")
        if not isinstance(body["role"], str) or body["role"] not in ACTION_ROLES:
            raise ValueError(f"Invalid button role '{body['role']}'.")
        params = body["parameters"]
        if not isinstance(params, dict) or not all(
            isinstance(k, str) and isinstance(v, str) for k, v in params.items()
        ):
            raise ValueError("Button parameters must be a string-to-string map.")
        return

    if kind == "toggle":
        _check_keys(body, {"key", "title", "isOn", "actionID"}, set(), kind)
        _validate_identifier(body["key"], "toggle key")
        _validate_identifier(body["actionID"], "toggle actionID")
        if not isinstance(body["title"], str) or not body["title"] or len(body["title"]) > 128:
            raise ValueError("Toggle title must be 1...128 characters.")
        if not isinstance(body["isOn"], bool):
            raise ValueError("Toggle isOn must be a boolean.")
        return

    if kind == "slider":
        _check_keys(body, {"key", "value", "min", "max", "actionID"}, {"title", "step"}, kind)
        _validate_identifier(body["key"], "slider key")
        _validate_identifier(body["actionID"], "slider actionID")
        _validate_numeric_bounds(body["value"], body["min"], body["max"], "Slider")
        if body.get("step") is not None:
            step = body["step"]
            span = body["max"] - body["min"]
            if not _is_number(step) or not math.isfinite(step) or step < MIN_NUMERIC_SPAN or step > span:
                raise ValueError("Slider step must be finite, positive, and <= range span.")
        if body.get("title") is not None:
            if not isinstance(body["title"], str) or len(body["title"]) > 128:
                raise ValueError("Slider title exceeded 128 characters.")
        return

    if kind == "picker":
        _check_keys(body, {"key", "title", "options", "selectedID", "actionID"}, set(), kind)
        _validate_identifier(body["key"], "picker key")
        _validate_identifier(body["actionID"], "picker actionID")
        if not isinstance(body["title"], str) or not body["title"] or len(body["title"]) > 128:
            raise ValueError("Picker title must be 1...128 characters.")
        _validate_picker_options(body["options"], body["selectedID"], "Picker")
        return

    if kind == "textField":
        _check_keys(body, {"key", "placeholder", "value", "submitActionID"}, set(), kind)
        _validate_identifier(body["key"], "textField key")
        _validate_identifier(body["submitActionID"], "textField submitActionID")
        if (
            not isinstance(body["placeholder"], str)
            or len(body["placeholder"]) > 128
            or not isinstance(body["value"], str)
            or len(body["value"]) > MAX_TEXT_LENGTH
        ):
            raise ValueError("TextField placeholder or value exceeded limits.")
        return

    if kind == "dropZone":
        _check_keys(body, {"id", "title", "acceptedTypes", "actionID"}, {"subtitle"}, kind)
        _validate_identifier(body["id"], "dropZone id")
        _validate_identifier(body["actionID"], "dropZone actionID")
        if not isinstance(body["title"], str) or not body["title"] or len(body["title"]) > 128:
            raise ValueError("DropZone title must be 1...128 characters.")
        if body.get("subtitle") is not None:
            if not isinstance(body["subtitle"], str) or len(body["subtitle"]) > 256:
                raise ValueError("DropZone subtitle exceeded 256 characters.")
        accepted = body["acceptedTypes"]
        if not isinstance(accepted, list) or len(accepted) > 32 or not all(isinstance(x, str) for x in accepted):
            raise ValueError("DropZone acceptedTypes exceeded 32 entries.")
        return

    if kind == "divider":
        _check_keys(body, set(), set(), kind)
        return

    if kind == "spacer":
        _check_keys(body, set(), {"minLength"}, kind)
        if body.get("minLength") is not None:
            _validate_finite(body["minLength"], "spacer minLength", 0.0, 400.0)
        return

    if kind == "padded":
        _check_keys(body, {"top", "leading", "bottom", "trailing", "child"}, set(), kind)
        for edge in ("top", "leading", "bottom", "trailing"):
            _validate_finite(body[edge], f"padding {edge}", 0.0, 128.0)
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "keyed":
        _check_keys(body, {"id", "child"}, set(), kind)
        _validate_identifier(body["id"], "keyed node id")
        if body["id"] in state.keyed_ids:
            raise ValueError(f"Duplicate keyed node id '{body['id']}' in tree.")
        state.keyed_ids.add(body["id"])
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "liveTimer":
        _check_keys(body, {"referenceEpochSeconds", "style", "countingDown", "fontStyle"}, {"color"}, kind)
        _validate_finite(body["referenceEpochSeconds"], "liveTimer referenceEpochSeconds", 946_684_800.0, 7_258_118_400.0)
        if not isinstance(body["style"], str) or body["style"] not in TIMER_STYLES:
            raise ValueError(f"Invalid liveTimer style '{body['style']}'.")
        if not isinstance(body["countingDown"], bool):
            raise ValueError("liveTimer countingDown must be a boolean.")
        if not isinstance(body["fontStyle"], str) or body["fontStyle"] not in FONT_STYLES:
            raise ValueError(f"Invalid liveTimer fontStyle '{body['fontStyle']}'.")
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        return

    if kind == "waveform":
        _check_keys(body, {"levels", "height"}, {"color"}, kind)
        levels = body["levels"]
        if not isinstance(levels, list) or not levels or len(levels) > MAX_WAVEFORM_BARS:
            raise ValueError(f"Waveform levels must contain 1...{MAX_WAVEFORM_BARS} bars.")
        for level in levels:
            _validate_finite(level, "waveform level", 0.0, 1.0)
        _validate_finite(body["height"], "waveform height", 8.0, 120.0)
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        return

    if kind == "activityRings":
        _check_keys(body, {"rings", "size", "lineWidth"}, set(), kind)
        rings = body["rings"]
        if not isinstance(rings, list) or not rings or len(rings) > MAX_ACTIVITY_RINGS:
            raise ValueError(f"ActivityRings must contain 1...{MAX_ACTIVITY_RINGS} rings.")
        _validate_finite(body["size"], "activityRings size", 16.0, 160.0)
        _validate_finite(body["lineWidth"], "activityRings lineWidth", 2.0, 16.0)
        for ring in rings:
            if not isinstance(ring, dict):
                raise ValueError("Activity ring must be an object.")
            _check_keys(ring, {"value", "color"}, {"label"}, "activityRing")
            _validate_finite(ring["value"], "ring value", 0.0, 1.0)
            _validate_color_token(ring["color"])
            if ring.get("label") is not None:
                if not isinstance(ring["label"], str) or len(ring["label"]) > 64:
                    raise ValueError("Ring label exceeded 64 characters.")
        return

    if kind == "appIcon":
        _check_keys(body, {"bundleID", "size", "cornerRadius"}, set(), kind)
        _validate_bundle_id(body["bundleID"])
        _validate_finite(body["size"], "appIcon size", 12.0, 96.0)
        _validate_finite(body["cornerRadius"], "appIcon cornerRadius", 0.0, 48.0)
        return

    if kind == "filePreview":
        _check_keys(body, {"path", "size", "cornerRadius"}, set(), kind)
        path_val = body["path"]
        if not isinstance(path_val, str):
            raise ValueError("filePreview path must be an absolute path without traversal segments.")
        trimmed = path_val.strip()
        if (
            not trimmed
            or not trimmed.startswith("/")
            or len(trimmed) > 1_024
            or "\x00" in trimmed
            or ".." in trimmed.split("/")
        ):
            raise ValueError("filePreview path must be an absolute path without traversal segments.")
        _validate_finite(body["size"], "filePreview size", 16.0, 128.0)
        _validate_finite(body["cornerRadius"], "filePreview cornerRadius", 0.0, 48.0)
        return

    if kind == "grid":
        _check_keys(body, {"columns", "spacing", "children"}, set(), kind)
        _validate_int_range(body["columns"], "grid columns", 1, MAX_GRID_COLUMNS)
        _validate_finite(body["spacing"], "grid spacing", 0.0, 64.0)
        if not isinstance(body["children"], list):
            raise ValueError("grid children must be a list.")
        for child in body["children"]:
            _validate_recursive(child, depth + 1, state)
        return

    if kind == "segmented":
        _check_keys(body, {"key", "options", "selectedID", "actionID"}, set(), kind)
        _validate_identifier(body["key"], "segmented key")
        _validate_identifier(body["actionID"], "segmented actionID")
        _validate_picker_options(body["options"], body["selectedID"], "Segmented")
        return

    if kind == "disclosure":
        _check_keys(body, {"id", "title", "isExpanded", "child"}, {"symbolName", "actionID"}, kind)
        _validate_identifier(body["id"], "disclosure id")
        if not isinstance(body["title"], str) or not body["title"].strip() or len(body["title"]) > 128:
            raise ValueError("Disclosure title must be 1...128 characters.")
        if not isinstance(body["isExpanded"], bool):
            raise ValueError("Disclosure isExpanded must be a boolean.")
        if body.get("symbolName") is not None:
            _validate_identifier(body["symbolName"], "disclosure symbolName")
        if body.get("actionID") is not None:
            _validate_identifier(body["actionID"], "disclosure actionID")
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "secureField":
        _check_keys(body, {"key", "placeholder", "submitActionID"}, set(), kind)
        _validate_identifier(body["key"], "secureField key")
        _validate_identifier(body["submitActionID"], "secureField submitActionID")
        if not isinstance(body["placeholder"], str) or len(body["placeholder"]) > 128:
            raise ValueError("SecureField placeholder exceeded 128 characters.")
        return

    if kind == "textArea":
        _check_keys(body, {"key", "placeholder", "value", "maxHeight", "submitActionID"}, set(), kind)
        _validate_identifier(body["key"], "textArea key")
        _validate_identifier(body["submitActionID"], "textArea submitActionID")
        if (
            not isinstance(body["placeholder"], str)
            or len(body["placeholder"]) > 128
            or not isinstance(body["value"], str)
            or len(body["value"]) > MAX_MARKDOWN_LENGTH
        ):
            raise ValueError("TextArea placeholder or value exceeded limits.")
        _validate_finite(body["maxHeight"], "textArea maxHeight", 40.0, 360.0)
        return

    if kind == "stepper":
        _check_keys(body, {"key", "title", "value", "min", "max", "step", "actionID"}, {"unit"}, kind)
        _validate_identifier(body["key"], "stepper key")
        _validate_identifier(body["actionID"], "stepper actionID")
        if not isinstance(body["title"], str) or not body["title"] or len(body["title"]) > 128:
            raise ValueError("Stepper title must be 1...128 characters.")
        _validate_numeric_bounds(body["value"], body["min"], body["max"], "Stepper")
        step = body["step"]
        span = body["max"] - body["min"]
        if not _is_number(step) or not math.isfinite(step) or step < MIN_NUMERIC_SPAN or step > span:
            raise ValueError("Stepper step must be finite, positive, and <= range span.")
        if body.get("unit") is not None:
            if not isinstance(body["unit"], str) or len(body["unit"]) > 24:
                raise ValueError("Stepper unit exceeded 24 characters.")
        return

    if kind == "markdown":
        _check_keys(body, {"text"}, {"maxLines", "color"}, kind)
        if not isinstance(body["text"], str) or len(body["text"]) > MAX_MARKDOWN_LENGTH:
            raise ValueError(f"Markdown text exceeded {MAX_MARKDOWN_LENGTH} characters.")
        if body.get("maxLines") is not None:
            _validate_int_range(body["maxLines"], "markdown maxLines", 1, 100)
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        return

    if kind == "copyableCode":
        _check_keys(body, {"text", "masked"}, {"label"}, kind)
        if not isinstance(body["text"], str) or not body["text"] or len(body["text"]) > 512:
            raise ValueError("CopyableCode text must be 1...512 characters.")
        if not isinstance(body["masked"], bool):
            raise ValueError("CopyableCode masked must be a boolean.")
        if body.get("label") is not None:
            if not isinstance(body["label"], str) or len(body["label"]) > 64:
                raise ValueError("CopyableCode label exceeded 64 characters.")
        return

    if kind == "timedLyrics":
        _check_keys(
            body,
            {"lines", "clockAnchorEpoch", "elapsedAtAnchor", "playbackRate", "isPlaying", "showRomanization"},
            {"accent"},
            kind,
        )
        lines = body["lines"]
        if not isinstance(lines, list) or len(lines) > MAX_LYRIC_LINES:
            raise ValueError(f"TimedLyrics exceeded maximum of {MAX_LYRIC_LINES} lines.")
        anchor = body["clockAnchorEpoch"]
        elapsed = body["elapsedAtAnchor"]
        rate = body["playbackRate"]
        if (
            not _is_number(anchor)
            or not math.isfinite(anchor)
            or not _is_number(elapsed)
            or not math.isfinite(elapsed)
            or elapsed < 0
            or not _is_number(rate)
            or not math.isfinite(rate)
            or rate < 0
            or rate > 4.0
        ):
            raise ValueError("TimedLyrics clock anchor, elapsed, or playbackRate is out of bounds.")
        if not isinstance(body["isPlaying"], bool) or not isinstance(body["showRomanization"], bool):
            raise ValueError("TimedLyrics boolean flags must be booleans.")
        if body.get("accent") is not None:
            _validate_color_token(body["accent"])
        seen_line_ids: set[str] = set()
        for line in lines:
            if not isinstance(line, dict):
                raise ValueError("TimedLyrics line must be an object.")
            _check_keys(line, {"id", "startSeconds", "endSeconds", "text", "words"}, {"romanization"}, "timedLyricLine")
            _validate_identifier(line["id"], "timedLyrics line id")
            if line["id"] in seen_line_ids:
                raise ValueError(f"Duplicate timedLyrics line id '{line['id']}'.")
            seen_line_ids.add(line["id"])
            start_s, end_s = line["startSeconds"], line["endSeconds"]
            roman = line.get("romanization")
            words = line["words"]
            if (
                not _is_number(start_s)
                or not _is_number(end_s)
                or not math.isfinite(start_s)
                or not math.isfinite(end_s)
                or start_s < 0
                or end_s < start_s
                or not isinstance(line["text"], str)
                or len(line["text"]) > 512
                or (roman is not None and (not isinstance(roman, str) or len(roman) > 512))
                or not isinstance(words, list)
                or len(words) > MAX_WORDS_PER_LYRIC_LINE
            ):
                raise ValueError(f"Invalid timedLyrics line '{line['id']}' bounds or timing.")
            for word in words:
                if not isinstance(word, dict):
                    raise ValueError(f"Invalid timedLyrics word span inside line '{line['id']}'.")
                _check_keys(word, {"text", "startSeconds", "endSeconds"}, set(), "timedLyricWord")
                ws, we = word["startSeconds"], word["endSeconds"]
                if (
                    not _is_number(ws)
                    or not _is_number(we)
                    or not math.isfinite(ws)
                    or not math.isfinite(we)
                    or ws < 0
                    or we < ws
                    or not isinstance(word["text"], str)
                    or len(word["text"]) > 128
                ):
                    raise ValueError(f"Invalid timedLyrics word span inside line '{line['id']}'.")
        return

    if kind == "animated":
        _check_keys(body, {"hint", "child"}, set(), kind)
        if not isinstance(body["hint"], str) or body["hint"] not in TRANSITION_HINTS:
            raise ValueError(f"Invalid animated transition hint '{body['hint']}'.")
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "localizedText":
        _check_keys(body, {"content", "style", "weight"}, {"color", "lineLimit"}, kind)
        content = body["content"]
        if not isinstance(content, dict):
            raise ValueError("LocalizedText content must be an object.")
        _check_keys(content, {"defaultValue", "translations"}, set(), "localizedText.content")
        default_val = content["defaultValue"]
        translations = content["translations"]
        if not isinstance(default_val, str) or len(default_val) > MAX_TEXT_LENGTH:
            raise ValueError(f"Localized defaultValue exceeds {MAX_TEXT_LENGTH} characters.")
        if not isinstance(translations, dict) or len(translations) > 32:
            raise ValueError("Localized text may declare at most 32 locale translations.")
        for loc, val in translations.items():
            if not isinstance(loc, str) or not loc or len(loc) > 24:
                raise ValueError(f"Invalid localization tag '{loc}'.")
            if not isinstance(val, str) or len(val) > MAX_TEXT_LENGTH:
                raise ValueError(f"Localized translation for '{loc}' exceeds {MAX_TEXT_LENGTH} characters.")
        if not isinstance(body["style"], str) or body["style"] not in FONT_STYLES:
            raise ValueError(f"Invalid localizedText style '{body['style']}'.")
        if not isinstance(body["weight"], str) or body["weight"] not in FONT_WEIGHTS:
            raise ValueError(f"Invalid localizedText weight '{body['weight']}'.")
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        if body.get("lineLimit") is not None:
            _validate_int_range(body["lineLimit"], "localizedText lineLimit", 1, 20)
        return

    if kind == "styled":
        _check_keys(
            body,
            {"opacity", "borderWidth", "clipped", "child"},
            {"minWidth", "maxWidth", "minHeight", "maxHeight", "cornerRadius", "background", "border"},
            kind,
        )
        min_w, max_w = body.get("minWidth"), body.get("maxWidth")
        min_h, max_h = body.get("minHeight"), body.get("maxHeight")
        if min_w is not None:
            _validate_finite(min_w, "styled minWidth", 0.0, 1_200.0)
        if max_w is not None:
            _validate_finite(max_w, "styled maxWidth", 0.0, 1_200.0)
        if min_w is not None and max_w is not None and min_w > max_w:
            raise ValueError("styled minWidth must not exceed maxWidth.")
        if min_h is not None:
            _validate_finite(min_h, "styled minHeight", 0.0, 1_200.0)
        if max_h is not None:
            _validate_finite(max_h, "styled maxHeight", 0.0, 1_200.0)
        if min_h is not None and max_h is not None and min_h > max_h:
            raise ValueError("styled minHeight must not exceed maxHeight.")
        _validate_finite(body["opacity"], "styled opacity", 0.0, 1.0)
        if body.get("cornerRadius") is not None:
            _validate_finite(body["cornerRadius"], "styled cornerRadius", 0.0, 256.0)
        if body.get("background") is not None:
            _validate_color_token(body["background"])
        if body.get("border") is not None:
            _validate_color_token(body["border"])
        _validate_finite(body["borderWidth"], "styled borderWidth", 0.0, 12.0)
        if not isinstance(body["clipped"], bool):
            raise ValueError("styled clipped must be a boolean.")
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "hoverOverlay":
        _check_keys(body, {"scrimOpacity", "transition", "content", "overlay"}, set(), kind)
        _validate_finite(body["scrimOpacity"], "hoverOverlay scrimOpacity", 0.0, 0.85)
        if not isinstance(body["transition"], str) or body["transition"] not in TRANSITION_HINTS:
            raise ValueError(f"Invalid hoverOverlay transition '{body['transition']}'.")
        _validate_recursive(body["content"], depth + 1, state)
        _validate_recursive(body["overlay"], depth + 1, state)
        return

    if kind == "mediaArtwork":
        _check_keys(body, {"size", "cornerRadius"}, {"base64Data", "motionReference"}, kind)
        _validate_finite(body["size"], "mediaArtwork size", 16.0, 600.0)
        _validate_finite(body["cornerRadius"], "mediaArtwork cornerRadius", 0.0, 256.0)
        b64 = body.get("base64Data")
        if b64 is not None and b64 != "":
            _validate_base64_bytes(b64, field="mediaArtwork base64Data", max_bytes=MAX_IMAGE_BYTES)
        motion_ref = body.get("motionReference")
        if motion_ref is not None:
            if (
                not isinstance(motion_ref, str)
                or len(motion_ref) > 1_024
                or "\x00" in motion_ref
                or "\n" in motion_ref
                or "\r" in motion_ref
            ):
                raise ValueError("mediaArtwork motionReference must be <= 1024 single-line characters.")
        return

    if kind == "mediaProgress":
        _check_keys(
            body,
            {"clockAnchorEpoch", "elapsedAtAnchor", "duration", "playbackRate", "isPlaying"},
            {"seekActionID", "color"},
            kind,
        )
        anchor = body["clockAnchorEpoch"]
        elapsed = body["elapsedAtAnchor"]
        duration = body["duration"]
        rate = body["playbackRate"]
        if (
            not _is_number(anchor)
            or not math.isfinite(anchor)
            or not _is_number(elapsed)
            or not math.isfinite(elapsed)
            or elapsed < 0
            or not _is_number(duration)
            or not math.isfinite(duration)
            or duration < 0
            or duration > 86_400
            or not _is_number(rate)
            or not math.isfinite(rate)
            or rate < 0
            or rate > 4.0
        ):
            raise ValueError("mediaProgress timing parameters are out of bounds.")
        if not isinstance(body["isPlaying"], bool):
            raise ValueError("mediaProgress isPlaying must be a boolean.")
        if body.get("seekActionID") is not None:
            _validate_identifier(body["seekActionID"], "mediaProgress seekActionID")
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        return

    if kind == "presentation":
        if state.target_version is not None and state.target_version < _WIRE_1_7:
            raise ValueError(
                f"Presentation node requires wire protocol 1.7.0 or newer (target is {state.target_version})."
            )
        _check_keys(body, {"style", "child"}, {"detail"}, kind)
        detail = body.get("detail")
        _validate_presentation_style(body["style"], detail)
        _validate_recursive(body["child"], depth + 1, state)
        if detail is not None:
            _validate_recursive(detail, depth + 1, state)
        return

    if kind == "contextMenu":
        _check_keys(body, {"items", "child"}, set(), kind)
        items = body["items"]
        if not isinstance(items, list) or not items or len(items) > MAX_CONTEXT_MENU_ITEMS:
            raise ValueError(f"contextMenu requires 1...{MAX_CONTEXT_MENU_ITEMS} items.")
        seen_menu_ids: set[str] = set()
        for item in items:
            if not isinstance(item, dict):
                raise ValueError("contextMenu item must be an object.")
            _check_keys(item, {"id", "title", "role", "actionID", "parameters"}, {"symbolName"}, "contextMenuItem")
            _validate_identifier(item["id"], "contextMenu item id")
            _validate_identifier(item["actionID"], "contextMenu item actionID")
            if not isinstance(item["title"], str) or not item["title"].strip() or len(item["title"]) > 128:
                raise ValueError("contextMenu item title must be 1...128 characters.")
            if item.get("symbolName") is not None:
                _validate_identifier(item["symbolName"], "contextMenu symbolName")
            if not isinstance(item["role"], str) or item["role"] not in ACTION_ROLES:
                raise ValueError(f"Invalid contextMenu item role '{item['role']}'.")
            params = item["parameters"]
            if not isinstance(params, dict) or not all(
                isinstance(k, str) and isinstance(v, str) for k, v in params.items()
            ):
                raise ValueError("contextMenu item parameters must be a string-to-string map.")
            if item["id"] in seen_menu_ids:
                raise ValueError(f"Duplicate contextMenu item id '{item['id']}'.")
            seen_menu_ids.add(item["id"])
        _validate_recursive(body["child"], depth + 1, state)
        return

    if kind == "link":
        _check_keys(body, {"title", "url"}, {"symbolName", "color"}, kind)
        if not isinstance(body["title"], str) or not body["title"].strip() or len(body["title"]) > 128:
            raise ValueError("Link title must be 1...128 characters.")
        _validate_safe_external_url(body["url"])
        if body.get("symbolName") is not None:
            _validate_identifier(body["symbolName"], "link symbolName")
        if body.get("color") is not None:
            _validate_color_token(body["color"])
        return

    if kind == "colorPicker":
        _check_keys(body, {"key", "title", "hexValue", "actionID"}, set(), kind)
        _validate_identifier(body["key"], "colorPicker key")
        _validate_identifier(body["actionID"], "colorPicker actionID")
        if not isinstance(body["title"], str) or not body["title"].strip() or len(body["title"]) > 128:
            raise ValueError("ColorPicker title must be 1...128 characters.")
        _validate_hex_color(body["hexValue"])
        return

    if kind == "datePicker":
        _check_keys(body, {"key", "title", "epochSeconds", "components", "actionID"}, set(), kind)
        _validate_identifier(body["key"], "datePicker key")
        _validate_identifier(body["actionID"], "datePicker actionID")
        if not isinstance(body["title"], str) or not body["title"].strip() or len(body["title"]) > 128:
            raise ValueError("DatePicker title must be 1...128 characters.")
        _validate_finite(body["epochSeconds"], "datePicker epochSeconds", 0.0, 7_258_118_400.0)
        if not isinstance(body["components"], str) or body["components"] not in DATE_PICKER_COMPONENTS:
            raise ValueError(f"Invalid datePicker components '{body['components']}'.")
        return

    raise ValueError(f"Unknown MacHooViewNode case '{kind}'.")


# MARK: - Atomic Keyed Patching (mirrors MacHooViewNode.applying(patches:))


def apply_patches(
    node: dict[str, Any],
    patches: list[tuple[str, dict[str, Any]] | dict[str, Any]],
    *,
    protocol_version: str | ProtocolVersion | None = None,
) -> dict[str, Any]:
    """Applies an atomic batch of keyed node replacements across all branches and re-validates the tree."""
    if not isinstance(patches, list) or not patches or len(patches) > MAX_PATCHES_PER_BATCH:
        raise ValueError(f"Patch batch must contain 1...{MAX_PATCHES_PER_BATCH} entries.")

    patch_map: dict[str, dict[str, Any]] = {}
    for entry in patches:
        if isinstance(entry, tuple) and len(entry) == 2:
            target_id, replacement = entry
        elif isinstance(entry, dict) and set(entry.keys()) == {"targetNodeID", "replacement"}:
            target_id, replacement = entry["targetNodeID"], entry["replacement"]
        else:
            raise ValueError("Patch entry must be a (target_id, replacement) tuple or {'targetNodeID', 'replacement'}.")
        _validate_identifier(target_id, "patch targetNodeID")
        validate_node(replacement, protocol_version=protocol_version)
        if target_id in patch_map:
            raise ValueError(f"Duplicate targetNodeID '{target_id}' in patch batch.")
        patch_map[target_id] = replacement

    matched: set[str] = set()
    updated = _apply_recursive(node, patch_map, matched)

    if len(matched) != len(patch_map):
        missing = ", ".join(sorted(k for k in patch_map if k not in matched))
        raise ValueError(f"Patch targetNodeID not found in surface: {missing}.")

    validate_node(updated, protocol_version=protocol_version)
    return updated


def _apply_recursive(
    node: dict[str, Any],
    patch_map: dict[str, dict[str, Any]],
    matched: set[str],
) -> dict[str, Any]:
    (kind, body), = node.items()

    if kind == "binding":
        updated_body = dict(body)
        if "content" in updated_body and updated_body["content"] is not None:
            updated_body["content"] = _apply_recursive(updated_body["content"], patch_map, matched)
        if "alternate" in updated_body and updated_body["alternate"] is not None:
            updated_body["alternate"] = _apply_recursive(updated_body["alternate"], patch_map, matched)
        return {"binding": updated_body}

    if kind == "keyed":
        node_id = body["id"]
        if node_id in patch_map:
            matched.add(node_id)
            replacement = patch_map[node_id]
            if (
                isinstance(replacement, dict)
                and "keyed" in replacement
                and len(replacement) == 1
                and replacement["keyed"].get("id") == node_id
            ):
                return {"keyed": {"id": node_id, "child": replacement["keyed"]["child"]}}
            return {"keyed": {"id": node_id, "child": replacement}}
        return {"keyed": {"id": node_id, "child": _apply_recursive(body["child"], patch_map, matched)}}

    if kind in ("vstack", "hstack", "zstack", "grid"):
        updated_body = dict(body)
        updated_body["children"] = [_apply_recursive(c, patch_map, matched) for c in body["children"]]
        return {kind: updated_body}

    if kind in ("glassCard", "scroll", "padded", "disclosure", "animated", "styled", "contextMenu"):
        updated_body = dict(body)
        updated_body["child"] = _apply_recursive(body["child"], patch_map, matched)
        return {kind: updated_body}

    if kind == "cameraKeepoutRow":
        updated_body = dict(body)
        for slot in ("leading", "centerBelowCamera", "trailing"):
            if slot in updated_body and updated_body[slot] is not None:
                updated_body[slot] = _apply_recursive(updated_body[slot], patch_map, matched)
        return {"cameraKeepoutRow": updated_body}

    if kind == "hoverOverlay":
        updated_body = dict(body)
        updated_body["content"] = _apply_recursive(body["content"], patch_map, matched)
        updated_body["overlay"] = _apply_recursive(body["overlay"], patch_map, matched)
        return {"hoverOverlay": updated_body}

    if kind == "presentation":
        updated_body = dict(body)
        updated_body["child"] = _apply_recursive(body["child"], patch_map, matched)
        if "detail" in updated_body and updated_body["detail"] is not None:
            updated_body["detail"] = _apply_recursive(updated_body["detail"], patch_map, matched)
        return {"presentation": updated_body}

    return node
