"""Declarative MacHooUI AST builders emitting Swift Codable-compatible JSON objects."""

from __future__ import annotations
from typing import Any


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
    if (style.get("dialog") is not None) != (detail is not None):
        raise ValueError("Pair dialog and detail")
    body = {"style": style, "child": child}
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
    return {"timedLyrics": {
        "lines": lines,
        "clockAnchorEpoch": clock_anchor_epoch,
        "elapsedAtAnchor": elapsed_at_anchor,
        "playbackRate": playback_rate,
        "isPlaying": is_playing,
        "showRomanization": show_romanization,
    }}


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
