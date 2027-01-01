"""Wire protocol version negotiation, closed vocabularies, and permission reporting for MacHooSDK."""

from __future__ import annotations

import base64
from dataclasses import dataclass
import json
import re
from typing import Any

PROTOCOL_VERSION = "1.8.0"
MAX_FRAME_BYTES = 1_048_576
MAX_PERMISSION_GRANT_ITEMS = 128

_UUID_RE = re.compile(r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")
_SEMVER_EXT_RE = re.compile(r"^[0-9A-Za-z.-]+$")
_ASCII_DIGITS_RE = re.compile(r"^(?:0|[1-9][0-9]*)$")

WIRE_MESSAGE_TYPES: frozenset[str] = frozenset(
    {
        "handshake",
        "activity.upsert",
        "activity.dismiss",
        "plugin.action",
        "host.event",
        "capability.request",
        "capability.response",
        "reload.notice",
        "reload.saveState",
        "reload.restoreState",
        "lifecycle.hibernateNotice",
        "surface.upsert",
        "surface.patch",
        "surface.dismiss",
        "contribution.sync",
        "mcp.result",
        "launcher.result",
        "extensionIntent.result",
        "ack",
        "error",
    }
)

WIRE_ERROR_CODES: frozenset[str] = frozenset(
    {
        "unsupportedVersion",
        "invalidPayload",
        "unauthorizedPlugin",
        "unauthorizedCapability",
        "rateLimited",
        "timeout",
        "notFound",
        "internalError",
        "unknown",
    }
)

PLUGIN_PERMISSIONS: frozenset[str] = frozenset(
    {
        "notifications",
        "network",
        "weather",
        "files",
        "clipboard",
        "calendar",
        "mediaRead",
        "drives",
        "vpn",
        "sleepAssertion",
        "haptics",
        "surfaceOverride",
        "mediaControl",
        "shortcuts",
        "ipc",
        "systemEvents",
        "transfer",
        "overlay",
        "expandedPanel",
        "shelfWidget",
        "menuBarExtra",
        "lockScreenWidget",
        "settingsForm",
        "floatingPopover",
        "launcher",
        "actionRing",
        "mcpTools",
        "activeApp",
        "systemStats",
        "focus",
        "audioDevice",
        "urlRoutes",
        "runShortcuts",
        "hudToast",
        "compactWing",
        "commandCenterTile",
        "pinnedMiniWidget",
        "notchDropActions",
        "secrets",
        "oauth",
        "windowControl",
        "fileDialog",
        "devices",
        "aiAssist",
        "extensionIntents",
        "mediaLyrics",
        "audioCue",
        "openURL",
    }
)

HOST_EVENT_KINDS: frozenset[str] = frozenset(
    {
        "permissionsChanged",
        "capsLockChanged",
        "screenLockChanged",
        "displaySleepChanged",
        "batteryChanged",
        "notificationRequest",
        "notificationCode",
        "outgoingTransfer",
        "mediaPlayback",
        "weather",
        "vpnChanged",
        "networkChanged",
        "driveEvent",
        "overlayChanged",
        "environmentChanged",
        "clipboardChanged",
        "activeAppChanged",
        "systemStatsChanged",
        "calendarChanged",
        "focusChanged",
        "audioDeviceChanged",
        "shelfFileDropped",
        "urlRoute",
        "mcpToolInvoked",
        "mediaLyrics",
        "mediaCommandResult",
        "launcherQuery",
        "hotkeyTriggered",
        "devicesChanged",
        "extensionIntentInvoked",
        "extensionIntentResult",
        "capabilityResponse",
    }
)

SURFACE_KINDS: frozenset[str] = frozenset(
    {
        "expandedPanel",
        "shelfWidget",
        "menuBarExtra",
        "lockScreenWidget",
        "settingsForm",
        "floatingPopover",
        "hudToast",
        "compactWing",
        "commandCenterTile",
        "pinnedMiniWidget",
    }
)

CAMERA_CUTOUT_LAYOUTS: frozenset[str] = frozenset(
    {
        "automatic",
        "flankCamera",
        "belowCamera",
    }
)

_HOST_EVENT_REQUIRED_PERMISSION: dict[str, str | None] = {
    "batteryChanged": "systemEvents",
    "capsLockChanged": "systemEvents",
    "screenLockChanged": "systemEvents",
    "displaySleepChanged": "systemEvents",
    "notificationRequest": "notifications",
    "notificationCode": "notifications",
    "outgoingTransfer": "transfer",
    "mediaPlayback": "mediaRead",
    "mediaLyrics": "mediaLyrics",
    "weather": "weather",
    "vpnChanged": "vpn",
    "networkChanged": "network",
    "driveEvent": "drives",
    "overlayChanged": "overlay",
    "clipboardChanged": "clipboard",
    "activeAppChanged": "activeApp",
    "systemStatsChanged": "systemStats",
    "calendarChanged": "calendar",
    "focusChanged": "focus",
    "audioDeviceChanged": "audioDevice",
    "urlRoute": "urlRoutes",
    "mcpToolInvoked": "mcpTools",
    "launcherQuery": "launcher",
    "devicesChanged": "devices",
    "extensionIntentInvoked": "extensionIntents",
    "hotkeyTriggered": "runShortcuts",
    "permissionsChanged": None,
    "environmentChanged": None,
    "mediaCommandResult": None,
    "capabilityResponse": None,
    "extensionIntentResult": None,
    "shelfFileDropped": None,
}

_MODERN_OPT_IN_EVENTS: tuple[tuple[str, str], ...] = (
    ("systemEvents", "capsLockChanged"),
    ("vpn", "vpnChanged"),
    ("drives", "driveEvent"),
    ("network", "networkChanged"),
)


@dataclass(frozen=True, order=True)
class ProtocolVersion:
    """Strict MAJOR.MINOR.PATCH wire protocol version matching Swift MacHooProtocolVersion."""

    major: int
    minor: int
    patch: int

    def __post_init__(self) -> None:
        if (
            isinstance(self.major, bool)
            or isinstance(self.minor, bool)
            or isinstance(self.patch, bool)
            or not isinstance(self.major, int)
            or not isinstance(self.minor, int)
            or not isinstance(self.patch, int)
        ):
            raise ValueError("ProtocolVersion components must be integers.")
        if self.major < 0 or self.minor < 0 or self.patch < 0:
            raise ValueError("ProtocolVersion components must be non-negative.")

    @classmethod
    def parse(cls, raw: str) -> ProtocolVersion:
        """Parses a strict ASCII MAJOR.MINOR.PATCH string with no leading zeros."""
        if not isinstance(raw, str):
            raise ValueError("Protocol version must be a string.")
        parts = raw.split(".")
        if len(parts) != 3:
            raise ValueError(f"Invalid MacHooProtocolVersion string '{raw}'.")
        numbers: list[int] = []
        for part in parts:
            if not _ASCII_DIGITS_RE.match(part):
                raise ValueError(f"Invalid MacHooProtocolVersion string '{raw}'.")
            numbers.append(int(part))
        return cls(numbers[0], numbers[1], numbers[2])

    def is_compatible_with(self, host_version: ProtocolVersion | str = PROTOCOL_VERSION) -> bool:
        """Returns True when major matches and client minor <= host minor."""
        host = (
            host_version
            if isinstance(host_version, ProtocolVersion)
            else ProtocolVersion.parse(host_version)
        )
        return self.major == host.major and self.minor <= host.minor

    def __str__(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"


def parse_protocol_version(raw: str | ProtocolVersion) -> ProtocolVersion:
    """Parses a protocol version string or returns an existing ProtocolVersion."""
    if isinstance(raw, ProtocolVersion):
        return raw
    return ProtocolVersion.parse(raw)


def is_compatible_protocol_version(
    client_version: str | ProtocolVersion,
    host_version: str | ProtocolVersion = PROTOCOL_VERSION,
) -> bool:
    """Evaluates wire compatibility between client_version and host_version."""
    client = parse_protocol_version(client_version)
    host = parse_protocol_version(host_version)
    return client.is_compatible_with(host)


def normalize_wire_error_code(code: str) -> str:
    """Maps unknown future wire error codes to 'unknown' for forward compatibility."""
    if not isinstance(code, str) or not code:
        return "unknown"
    return code if code in WIRE_ERROR_CODES else "unknown"


def normalize_host_event_kind(raw: str) -> str:
    """Normalizes the historical 'weatherChanged' wire spelling to 'weather'."""
    if not isinstance(raw, str):
        raise ValueError("HostEventKind must be a string.")
    canonical = "weather" if raw == "weatherChanged" else raw
    if canonical not in HOST_EVENT_KINDS:
        raise ValueError(f"Unknown HostEventKind '{raw}'.")
    return canonical


def is_host_event_allowed(
    kind: str,
    granted: frozenset[str] | set[str] | None,
) -> bool:
    """Checks unsolicited host event eligibility. None grants mean unknown and allow delivery."""
    canonical = normalize_host_event_kind(kind)
    if granted is None:
        return True
    if canonical == "hotkeyTriggered":
        return "runShortcuts" in granted or "shortcuts" in granted
    required = _HOST_EVENT_REQUIRED_PERMISSION[canonical]
    if required is None:
        return True
    return required in granted


def default_additional_events(
    permissions: list[str] | set[str] | frozenset[str],
    *,
    report_permissions: bool = True,
) -> list[str]:
    """Builds the modern handshake additionalEvents opt-in list matching MacHooOutOfProcessRunner."""
    perm_set = set(permissions)
    events: list[str] = []
    if report_permissions:
        events.append("permissionsChanged")
    for permission, event_kind in _MODERN_OPT_IN_EVENTS:
        if permission in perm_set:
            events.append(event_kind)
    return events


def validate_plugin_id(plugin_id: str) -> None:
    """Validates a reverse-DNS plugin identifier matching PluginManifest.validatePluginID."""
    if not isinstance(plugin_id, str) or not plugin_id or len(plugin_id) > 128:
        raise ValueError("Plugin ID must be between 1 and 128 characters.")
    segments = plugin_id.split(".")
    if len(segments) < 2:
        raise ValueError(f"Plugin ID '{plugin_id}' must use reverse-DNS format (e.g. 'com.example.plugin').")
    for segment in segments:
        if not segment:
            raise ValueError(f"Plugin ID '{plugin_id}' must not contain empty segments.")
        first = ord(segment[0])
        if not ((97 <= first <= 122) or (48 <= first <= 57)):
            raise ValueError(f"Each segment of plugin ID '{plugin_id}' must start with a lowercase ASCII letter or digit.")
        if segment.endswith("-"):
            raise ValueError(f"Segments in plugin ID '{plugin_id}' must not end with a hyphen.")
        for ch in segment:
            code = ord(ch)
            if not ((97 <= code <= 122) or (48 <= code <= 57) or code == 45):
                raise ValueError(f"Plugin ID '{plugin_id}' contains invalid character '{ch}'.")


def is_valid_semver(version: str) -> bool:
    """Validates SemVer 2.0 core, prerelease, and build metadata matching PluginManifest.isValidSemanticVersion."""
    if not isinstance(version, str) or not version:
        return False
    core_and_build = version.split("+", 1)
    if len(core_and_build) == 2:
        build = core_and_build[1]
        if not build or not _SEMVER_EXT_RE.match(build):
            return False
    core_and_pre = core_and_build[0].split("-", 1)
    if len(core_and_pre) == 2:
        pre = core_and_pre[1]
        if not pre or not _SEMVER_EXT_RE.match(pre):
            return False
    parts = core_and_pre[0].split(".")
    if len(parts) != 3:
        return False
    return all(_ASCII_DIGITS_RE.match(part) is not None for part in parts)


def is_valid_uuid(value: str) -> bool:
    """Validates canonical hyphenated UUID strings."""
    return isinstance(value, str) and _UUID_RE.match(value) is not None


def validate_handshake_payload(payload: dict[str, Any]) -> None:
    """Validates a HandshakePayload dict against Swift MacHooWireMessage.validate() rules."""
    if not isinstance(payload, dict):
        raise ValueError("Handshake payload must be a JSON object.")
    allowed_keys = {
        "pluginID",
        "clientName",
        "clientVersion",
        "requestedPermissions",
        "additionalEvents",
        "reloadGeneration",
        "predecessorGeneration",
        "developmentSession",
    }
    unknown = set(payload.keys()) - allowed_keys
    if unknown:
        raise ValueError(f"Unknown handshake fields: {sorted(unknown)}.")

    plugin_id = payload.get("pluginID")
    validate_plugin_id(plugin_id)

    client_name = payload.get("clientName")
    if not isinstance(client_name, str) or not client_name.strip():
        raise ValueError("Handshake clientName must not be empty.")

    client_version = payload.get("clientVersion")
    if not isinstance(client_version, str) or not is_valid_semver(client_version):
        raise ValueError(f"Handshake clientVersion '{client_version}' must follow semantic versioning.")

    requested = payload.get("requestedPermissions")
    if not isinstance(requested, list) or not all(
        isinstance(item, str) and item in PLUGIN_PERMISSIONS for item in requested
    ):
        raise ValueError("Handshake requestedPermissions must be a list of known PluginPermission values.")

    if "additionalEvents" in payload and payload["additionalEvents"] is not None:
        events = payload["additionalEvents"]
        if not isinstance(events, list) or not all(
            isinstance(item, str) and item in HOST_EVENT_KINDS for item in events
        ):
            raise ValueError("Handshake additionalEvents must be a list of canonical HostEventKind values.")

    generation = payload.get("reloadGeneration")
    predecessor = payload.get("predecessorGeneration")
    dev_session = payload.get("developmentSession")
    if generation is not None:
        if isinstance(generation, bool) or not isinstance(generation, int) or generation <= 0:
            raise ValueError("Invalid reloadGeneration: must be a positive integer.")
        if predecessor is not None:
            if (
                isinstance(predecessor, bool)
                or not isinstance(predecessor, int)
                or predecessor <= 0
                or predecessor >= generation
            ):
                raise ValueError("Invalid predecessorGeneration: must be positive and < reloadGeneration.")
        if dev_session is not None and not is_valid_uuid(dev_session):
            raise ValueError("Handshake developmentSession must be a valid UUID string.")
    elif predecessor is not None or dev_session is not None:
        raise ValueError("Reload metadata requires reloadGeneration.")


def decode_host_event_data(event_payload: dict[str, Any]) -> Any:
    """Decodes HostEventPayload.data (base64 UTF-8 JSON bytes) without dynamic evaluation."""
    if not isinstance(event_payload, dict):
        raise ValueError("HostEventPayload must be an object.")
    raw_data = event_payload.get("data")
    if not isinstance(raw_data, str):
        raise ValueError("HostEventPayload.data must be a base64 string.")
    try:
        decoded = base64.b64decode(raw_data, validate=True)
    except Exception as exc:
        raise ValueError("HostEventPayload.data is not valid base64.") from exc
    if len(decoded) > MAX_FRAME_BYTES:
        raise ValueError("Decoded HostEventPayload.data exceeds frame limit.")
    try:
        return json.loads(decoded.decode("utf-8"))
    except Exception as exc:
        raise ValueError("HostEventPayload.data is not valid UTF-8 JSON.") from exc


class PermissionReport:
    """Tracks optional host-reported permission grants; None grants mean unknown (legacy compatible)."""

    def __init__(self, declared_permissions: list[str] | set[str] | frozenset[str], *, active: bool = True) -> None:
        self._declared: frozenset[str] = frozenset(declared_permissions)
        effective = set(self._declared)
        if "mediaControl" in effective:
            effective.add("mediaRead")
        self._effective_declared: frozenset[str] = frozenset(effective)
        self._granted: frozenset[str] | None = None
        self._permits_player_handoff: bool = False
        self.active: bool = active

    @property
    def declared(self) -> frozenset[str]:
        return self._declared

    @property
    def granted(self) -> frozenset[str] | None:
        """Effective host grants, or None when the host has not reported grants (unknown)."""
        return self._granted

    @property
    def permits_player_handoff(self) -> bool:
        """True when floating media player handoff is authorized for this session."""
        if not self.active or "surfaceOverride" not in self._declared:
            return False
        if self.status("surfaceOverride") == "granted":
            return True
        return self._permits_player_handoff and self.status("mediaRead") == "granted"

    def status(self, permission: str) -> str:
        """Returns 'inactive', 'undeclared', 'unknown', 'granted', or 'denied'."""
        if not self.active:
            return "inactive"
        if permission not in self._effective_declared:
            return "undeclared"
        if self._granted is None:
            return "unknown"
        return "granted" if permission in self._granted else "denied"

    def apply_wire_update(self, update: Any) -> frozenset[str]:
        """Applies a decoded PermissionUpdate ({'granted': [...]}); malformed updates fail closed to empty."""
        if not isinstance(update, dict):
            self._granted = frozenset()
            self._permits_player_handoff = False
            return self._granted
        raw_granted = update.get("granted")
        if (
            not isinstance(raw_granted, list)
            or len(raw_granted) > MAX_PERMISSION_GRANT_ITEMS
            or not all(isinstance(item, str) for item in raw_granted)
        ):
            self._granted = frozenset()
            self._permits_player_handoff = False
            return self._granted
        known = {item for item in raw_granted if item in PLUGIN_PERMISSIONS}
        self._granted = frozenset(known & self._effective_declared)
        self._permits_player_handoff = (
            "surfaceOverride" in self._declared and "floatingMediaPlayer" in raw_granted
        )
        return self._granted

    def reset(self) -> None:
        """Resets permission reporting back to unknown (None grants)."""
        self._granted = None
        self._permits_player_handoff = False
