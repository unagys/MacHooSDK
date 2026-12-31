"""Same-user AF_UNIX NDJSON client for MacHooSDK hosts."""

from __future__ import annotations

import datetime as _dt
import json
import os
import socket
import stat
import uuid
from typing import Any

PROTOCOL_VERSION = "1.6.0"
MAX_FRAME_BYTES = 1_048_576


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
    ) -> None:
        self.plugin_id = plugin_id
        self.client_name = client_name
        self.client_version = client_version
        self.permissions = permissions if permissions is not None else ["ipc"]
        self.socket_path = socket_path or os.environ.get(
            "MACHOO_IPC_SOCKET",
            os.path.expanduser("~/Library/Caches/dev.machoo/host.sock"),
        )
        self._sock: socket.socket | None = None
        self._buf = bytearray()

    def connect(self) -> dict[str, Any]:
        """Verifies user ownership on the Unix socket via lstat, connects, and completes handshake."""
        st = os.lstat(self.socket_path)
        if not stat.S_ISSOCK(st.st_mode) or st.st_uid != os.geteuid():
            raise MacHooWireError(
                f"Refusing missing, symlinked, or non-user-owned socket at {self.socket_path}"
            )
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(5.0)
        sock.connect(self.socket_path)
        self._sock = sock
        return self.send(
            "handshake",
            {
                "pluginID": self.plugin_id,
                "clientName": self.client_name,
                "clientVersion": self.client_version,
                "requestedPermissions": self.permissions,
            },
        )

    def close(self) -> None:
        """Closes the underlying Unix domain socket."""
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

    def send(self, msg_type: str, payload: dict[str, Any], *, expect_reply: bool = True) -> dict[str, Any]:
        """Serializes an NDJSON envelope, writes it to the socket, and optionally reads the host reply."""
        if self._sock is None:
            raise MacHooWireError("Client is not connected.")
        envelope = {
            "protocolVersion": PROTOCOL_VERSION,
            "requestID": str(uuid.uuid4()),
            "sentAt": _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "type": msg_type,
            "payload": payload,
        }
        line = (json.dumps(envelope, separators=(",", ":"), sort_keys=True) + "\n").encode("utf-8")
        if len(line) > MAX_FRAME_BYTES:
            raise MacHooWireError("Wire frame exceeds 1 MiB ceiling.")
        self._sock.sendall(line)
        return self.read_frame() if expect_reply else envelope

    def read_frame(self) -> dict[str, Any]:
        """Reads the next newline-delimited JSON frame from the host socket."""
        if self._sock is None:
            raise MacHooWireError("Client is not connected.")
        while True:
            nl = self._buf.find(b"\n")
            if nl != -1:
                raw = bytes(self._buf[:nl])
                del self._buf[: nl + 1]
                return json.loads(raw.decode("utf-8"))
            chunk = self._sock.recv(8192)
            if not chunk:
                raise MacHooWireError("Host closed the IPC connection.")
            self._buf.extend(chunk)
            if len(self._buf) > MAX_FRAME_BYTES:
                raise MacHooWireError("Incoming wire frame exceeded 1 MiB ceiling.")

    def upsert_surface(
        self,
        surface_id: str,
        kind: str,
        title: str,
        node: dict[str, Any],
        *,
        camera_cutout_layout: str = "belowCamera",
    ) -> dict[str, Any]:
        """Publishes or replaces a declarative MacHooUI surface."""
        return self.send(
            "surface.upsert",
            {
                "pluginID": self.plugin_id,
                "surfaceID": surface_id,
                "kind": kind,
                "title": title,
                "cameraCutoutLayout": camera_cutout_layout,
                "acceptsFileDrops": False,
                "acceptedFileTypes": [],
                "node": node,
                "metadata": {},
            },
        )

    def patch_surface(
        self,
        surface_id: str,
        kind: str,
        patches: list[tuple[str, dict[str, Any]]],
    ) -> dict[str, Any]:
        """Applies an atomic keyed batch of node replacements to an active surface."""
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
