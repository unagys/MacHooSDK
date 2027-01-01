"""Same-user AF_UNIX NDJSON client for MacHooSDK hosts."""

from __future__ import annotations

from collections import deque
from collections.abc import Callable
import datetime as _dt
import json
import math
import os
import socket
import stat
import uuid
from typing import Any

from .protocol import (
    CAMERA_CUTOUT_LAYOUTS,
    MAX_FRAME_BYTES,
    PROTOCOL_VERSION,
    SURFACE_KINDS,
    PermissionReport,
    ProtocolVersion,
    decode_host_event_data,
    default_additional_events,
    is_host_event_allowed,
    normalize_host_event_kind,
    normalize_wire_error_code,
    parse_protocol_version,
    validate_handshake_payload,
)
from .ui import MAX_IDENTIFIER_LENGTH, MAX_PATCHES_PER_BATCH, validate_node


def _is_valid_identifier(value: Any) -> bool:
    return (
        isinstance(value, str)
        and bool(value.strip())
        and len(value.strip()) <= MAX_IDENTIFIER_LENGTH
        and "\x00" not in value
        and "\n" not in value
        and "\r" not in value
    )


class MacHooWireError(RuntimeError):
    """Raised when the host socket fails ownership checks, framing, or returns a wire error."""


class MacHooClient:
    """Thin zero-dependency Python client speaking MacHooSDK NDJSON over AF_UNIX."""

    def __init__(
        self,
        plugin_id: str,
        client_name: str,
        client_version: str = "1.0.0",
        *,
        permissions: list[str] | None = None,
        socket_path: str | None = None,
        protocol_version: str | ProtocolVersion = PROTOCOL_VERSION,
        additional_events: list[str] | None = None,
        report_permissions: bool = False,
        reload_generation: int | None = None,
        predecessor_generation: int | None = None,
        development_session: str | None = None,
        on_event: Callable[[dict[str, Any]], None] | None = None,
    ) -> None:
        self.plugin_id = plugin_id
        self.client_name = client_name
        self.client_version = client_version
        self.permissions = list(permissions) if permissions is not None else ["ipc"]
        self.protocol_version = parse_protocol_version(protocol_version)
        self.additional_events = list(additional_events) if additional_events is not None else None
        self.report_permissions = report_permissions
        self.reload_generation = reload_generation
        self.predecessor_generation = predecessor_generation
        self.development_session = development_session
        self.on_event = on_event
        self.socket_path = socket_path or os.environ.get(
            "MACHOO_IPC_SOCKET",
            os.path.expanduser("~/Library/Caches/dev.machoo/host.sock"),
        )
        self._sock: socket.socket | None = None
        self._buf = bytearray()
        self._permission_report = PermissionReport(self.permissions, active=False)
        self._inbox: deque[dict[str, Any]] = deque(maxlen=256)

    @property
    def granted_permissions(self) -> frozenset[str] | None:
        """Host-reported effective grants, or None when unknown (older host or unreported)."""
        return self._permission_report.granted

    @property
    def permits_player_handoff(self) -> bool:
        """True when floating media player handoff is authorized for this session."""
        return self._permission_report.permits_player_handoff

    def permission_status(self, permission: str) -> str:
        """Returns 'inactive', 'undeclared', 'unknown', 'granted', or 'denied'."""
        return self._permission_report.status(permission)

    def drain_events(self) -> list[dict[str, Any]]:
        """Returns and clears buffered unsolicited frames received while waiting for replies."""
        items = list(self._inbox)
        self._inbox.clear()
        return items

    def _build_handshake_payload(self) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "pluginID": self.plugin_id,
            "clientName": self.client_name,
            "clientVersion": self.client_version,
            "requestedPermissions": self.permissions,
        }
        if self.additional_events is not None:
            events = list(self.additional_events)
            if self.report_permissions and "permissionsChanged" not in events:
                events.insert(0, "permissionsChanged")
            payload["additionalEvents"] = events
        elif self.report_permissions:
            payload["additionalEvents"] = default_additional_events(
                self.permissions, report_permissions=True
            )
        if self.reload_generation is not None:
            payload["reloadGeneration"] = self.reload_generation
        if self.predecessor_generation is not None:
            payload["predecessorGeneration"] = self.predecessor_generation
        if self.development_session is not None:
            payload["developmentSession"] = self.development_session
        validate_handshake_payload(payload)
        return payload

    def connect(self) -> dict[str, Any]:
        """Verifies user ownership on the Unix socket via lstat, connects, and completes handshake."""
        handshake_payload = self._build_handshake_payload()
        self.close()
        try:
            st = os.lstat(self.socket_path)
        except OSError as exc:
            raise MacHooWireError(
                f"Refusing missing, symlinked, or non-user-owned socket at {self.socket_path}"
            ) from exc
        if not stat.S_ISSOCK(st.st_mode) or st.st_uid != os.geteuid():
            raise MacHooWireError(
                f"Refusing missing, symlinked, or non-user-owned socket at {self.socket_path}"
            )
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(5.0)
        try:
            sock.connect(self.socket_path)
        except Exception:
            sock.close()
            raise
        self._sock = sock
        self._permission_report.reset()
        self._permission_report.active = True
        try:
            return self.send("handshake", handshake_payload)
        except Exception:
            self.close()
            raise

    def close(self) -> None:
        """Closes the underlying Unix domain socket and resets live session state."""
        self._permission_report.active = False
        self._permission_report.reset()
        self._buf.clear()
        self._inbox.clear()
        if self._sock is not None:
            try:
                self._sock.close()
            finally:
                self._sock = None

    def __enter__(self) -> MacHooClient:
        self.connect()
        return self

    def __exit__(self, *_: object) -> None:
        self.close()

    def send(
        self,
        msg_type: str,
        payload: dict[str, Any],
        *,
        expect_reply: bool = True,
    ) -> dict[str, Any]:
        """Serializes an NDJSON envelope, writes it to the socket, and optionally reads the correlated reply."""
        if self._sock is None:
            raise MacHooWireError("Client is not connected.")
        request_id = str(uuid.uuid4())
        envelope = {
            "protocolVersion": str(self.protocol_version),
            "requestID": request_id,
            "sentAt": _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "type": msg_type,
            "payload": payload,
        }
        line = (json.dumps(envelope, separators=(",", ":"), sort_keys=True) + "\n").encode("utf-8")
        if len(line) > MAX_FRAME_BYTES:
            raise MacHooWireError("Wire frame exceeds 1 MiB ceiling.")
        try:
            self._sock.sendall(line)
        except ConnectionError:
            self.close()
            raise
        if not expect_reply:
            return envelope
        while True:
            frame = self.read_frame()
            if self._matches_reply(frame, request_id):
                return frame
            self._handle_unsolicited_frame(frame)

    def read_frame(self, *, validate_version: bool = True) -> dict[str, Any]:
        """Reads the next newline-delimited JSON frame from the host socket."""
        if self._sock is None:
            raise MacHooWireError("Client is not connected.")
        while True:
            nl = self._buf.find(b"\n")
            if nl != -1:
                raw = bytes(self._buf[:nl])
                del self._buf[: nl + 1]
                if not raw.strip():
                    continue
                try:
                    frame = json.loads(raw.decode("utf-8"))
                except Exception as exc:
                    self.close()
                    raise MacHooWireError(f"Malformed incoming JSON frame: {exc}") from exc
                if not isinstance(frame, dict):
                    raise MacHooWireError("Incoming wire frame must be a JSON object.")
                if validate_version:
                    raw_ver = frame.get("protocolVersion")
                    try:
                        received = parse_protocol_version(raw_ver)
                    except ValueError as exc:
                        raise MacHooWireError(str(exc)) from exc
                    if not received.is_compatible_with(self.protocol_version):
                        raise MacHooWireError(
                            f"Unsupported host protocolVersion '{received}' (client supports '{self.protocol_version}')."
                        )
                return self._normalize_incoming_frame(frame)
            try:
                chunk = self._sock.recv(8192)
            except ConnectionError:
                self.close()
                raise
            if not chunk:
                self.close()
                raise MacHooWireError("Host closed the IPC connection.")
            self._buf.extend(chunk)
            if len(self._buf) > MAX_FRAME_BYTES:
                self.close()
                raise MacHooWireError("Incoming wire frame exceeded 1 MiB ceiling.")

    def _normalize_incoming_frame(self, frame: dict[str, Any]) -> dict[str, Any]:
        msg_type = frame.get("type")
        payload = frame.get("payload")
        if msg_type == "error" and isinstance(payload, dict) and "code" in payload:
            payload = dict(payload)
            payload["code"] = normalize_wire_error_code(payload["code"])
            frame = dict(frame)
            frame["payload"] = payload
        elif msg_type == "host.event" and isinstance(payload, dict) and isinstance(payload.get("kind"), str):
            try:
                canonical_kind = normalize_host_event_kind(payload["kind"])
            except ValueError:
                return frame
            if canonical_kind != payload["kind"]:
                payload = dict(payload)
                payload["kind"] = canonical_kind
                frame = dict(frame)
                frame["payload"] = payload
        return frame

    @staticmethod
    def _matches_reply(frame: dict[str, Any], request_id: str) -> bool:
        msg_type = frame.get("type")
        payload = frame.get("payload")
        if not isinstance(payload, dict):
            return False
        if msg_type in ("ack", "capability.response"):
            in_reply_to = payload.get("inReplyTo")
            return in_reply_to == request_id or in_reply_to is None
        if msg_type == "error":
            in_reply_to = payload.get("inReplyTo")
            return in_reply_to == request_id or in_reply_to is None
        return False

    def _handle_unsolicited_frame(self, frame: dict[str, Any]) -> None:
        if frame.get("type") == "host.event":
            payload = frame.get("payload")
            if not isinstance(payload, dict):
                return
            target = payload.get("targetPluginID")
            if target is not None and target != self.plugin_id:
                return
            raw_kind = payload.get("kind")
            if not isinstance(raw_kind, str):
                return
            try:
                kind = normalize_host_event_kind(raw_kind)
            except ValueError:
                return
            if kind == "permissionsChanged":
                if target != self.plugin_id:
                    return
                try:
                    decoded = decode_host_event_data(payload)
                except ValueError:
                    decoded = None
                self._permission_report.apply_wire_update(decoded)
            elif not is_host_event_allowed(kind, self._permission_report.granted):
                return
        self._inbox.append(frame)
        if self.on_event is not None:
            self.on_event(frame)

    def upsert_surface(
        self,
        surface_id: str,
        kind: str,
        title: str,
        node: dict[str, Any],
        *,
        camera_cutout_layout: str = "belowCamera",
        subtitle: str | None = None,
        symbol_name: str | None = None,
        badge_text: str | None = None,
        preferred_width: float | None = None,
        preferred_height: float | None = None,
        accepts_file_drops: bool = False,
        accepted_file_types: list[str] | None = None,
        metadata: dict[str, str] | None = None,
        floating_policy: dict[str, Any] | None = None,
        handoff_policy: dict[str, Any] | None = None,
        validate: bool = True,
    ) -> dict[str, Any]:
        """Publishes or replaces a declarative MacHooUI surface."""
        if validate:
            if not _is_valid_identifier(surface_id):
                raise ValueError(f"Surface surfaceID must be 1...{MAX_IDENTIFIER_LENGTH} single-line characters.")
            if kind not in SURFACE_KINDS:
                raise ValueError(f"Unknown surface kind '{kind}'.")
            if not isinstance(title, str) or not title.strip() or len(title) > 128:
                raise ValueError("Surface title must be 1...128 characters.")
            if camera_cutout_layout not in CAMERA_CUTOUT_LAYOUTS:
                raise ValueError(f"Unknown cameraCutoutLayout '{camera_cutout_layout}'.")
            if preferred_width is not None:
                if (
                    isinstance(preferred_width, bool)
                    or not isinstance(preferred_width, (int, float))
                    or not math.isfinite(preferred_width)
                    or preferred_width < 40
                    or preferred_width > 1_200
                ):
                    raise ValueError("Surface preferredWidth must be finite and within 40...1200.")
            if preferred_height is not None:
                if (
                    isinstance(preferred_height, bool)
                    or not isinstance(preferred_height, (int, float))
                    or not math.isfinite(preferred_height)
                    or preferred_height < 24
                    or preferred_height > 900
                ):
                    raise ValueError("Surface preferredHeight must be finite and within 24...900.")
            if handoff_policy is not None:
                if (
                    not isinstance(handoff_policy, dict)
                    or set(handoff_policy.keys()) != {"domain", "preserveAuxiliaryHostSurfaces"}
                    or not _is_valid_identifier(handoff_policy.get("domain"))
                    or not isinstance(handoff_policy.get("preserveAuxiliaryHostSurfaces"), bool)
                ):
                    raise ValueError("handoffPolicy requires valid 'domain' and boolean 'preserveAuxiliaryHostSurfaces'.")
            validate_node(node, protocol_version=self.protocol_version)

        payload: dict[str, Any] = {
            "pluginID": self.plugin_id,
            "surfaceID": surface_id,
            "kind": kind,
            "title": title,
            "cameraCutoutLayout": camera_cutout_layout,
            "acceptsFileDrops": accepts_file_drops,
            "acceptedFileTypes": list(accepted_file_types) if accepted_file_types is not None else [],
            "node": node,
            "metadata": dict(metadata) if metadata is not None else {},
        }
        if subtitle is not None:
            payload["subtitle"] = subtitle
        if symbol_name is not None:
            payload["symbolName"] = symbol_name
        if badge_text is not None:
            payload["badgeText"] = badge_text
        if preferred_width is not None:
            payload["preferredWidth"] = preferred_width
        if preferred_height is not None:
            payload["preferredHeight"] = preferred_height
        if floating_policy is not None:
            payload["floatingPolicy"] = floating_policy
        if handoff_policy is not None:
            payload["handoffPolicy"] = handoff_policy
        return self.send("surface.upsert", payload)

    def patch_surface(
        self,
        surface_id: str,
        kind: str,
        patches: list[tuple[str, dict[str, Any]]],
        *,
        validate: bool = True,
    ) -> dict[str, Any]:
        """Applies an atomic keyed batch of node replacements to an active surface."""
        if validate:
            if not _is_valid_identifier(surface_id):
                raise ValueError(f"Surface surfaceID must be 1...{MAX_IDENTIFIER_LENGTH} single-line characters.")
            if kind not in SURFACE_KINDS:
                raise ValueError(f"Unknown surface kind '{kind}'.")
            if not patches or len(patches) > MAX_PATCHES_PER_BATCH:
                raise ValueError(f"Surface patch batch must contain 1...{MAX_PATCHES_PER_BATCH} entries.")
            seen: set[str] = set()
            for target_id, replacement in patches:
                if not _is_valid_identifier(target_id):
                    raise ValueError("patch targetNodeID must be a non-empty single-line identifier.")
                if target_id in seen:
                    raise ValueError(f"Duplicate targetNodeID '{target_id}' in surface patch.")
                seen.add(target_id)
                validate_node(replacement, protocol_version=self.protocol_version)
        return self.send(
            "surface.patch",
            {
                "pluginID": self.plugin_id,
                "surfaceID": surface_id,
                "kind": kind,
                "patches": [
                    {"targetNodeID": target_id, "replacement": replacement}
                    for target_id, replacement in patches
                ],
            },
        )

    def dismiss_surface(
        self,
        surface_id: str | None = None,
        kind: str | None = None,
    ) -> dict[str, Any]:
        """Dismisses one or more declarative surfaces owned by this plugin."""
        payload: dict[str, Any] = {"pluginID": self.plugin_id}
        if surface_id is not None:
            payload["surfaceID"] = surface_id
        if kind is not None:
            if kind not in SURFACE_KINDS:
                raise ValueError(f"Unknown surface kind '{kind}'.")
            payload["kind"] = kind
        return self.send("surface.dismiss", payload)

    def capability_request(
        self,
        capability_action: str,
        arguments: dict[str, str] | None = None,
        *,
        expect_reply: bool = True,
    ) -> dict[str, Any]:
        """Invokes a host-mediated capability RPC and returns the correlated ack, error, or capability.response."""
        return self.send(
            "capability.request",
            {
                "pluginID": self.plugin_id,
                "capabilityAction": capability_action,
                "arguments": arguments or {},
            },
            expect_reply=expect_reply,
        )
