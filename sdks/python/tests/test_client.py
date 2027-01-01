from __future__ import annotations

import base64
import json
import os
import socket
import tempfile
import threading
from typing import Any
import unittest

from machoo_sdk import (
    MacHooClient,
    MacHooWireError,
    hover_overlay,
    keyed,
    link,
    live_timer,
    media_artwork,
    media_progress,
    presentation,
    timed_lyrics,
    styled,
    text,
    vstack,
)


class PythonThinSDKTests(unittest.TestCase):
    def test_presentation(self) -> None:
        lyrics = timed_lyrics([], 50, 4, playback_rate=1.5)
        node = presentation(lyrics, {"lyricLines": 2, "lyricSeekActionID": "line"})
        self.assertEqual(node["presentation"]["child"]["timedLyrics"]["playbackRate"], 1.5)
        self.assertNotIn("detail", node["presentation"])
        with self.assertRaises(ValueError):
            presentation(lyrics, {"dialog": "popover"})

    def test_ui_builders_match_swift_codable_shape(self) -> None:
        node = vstack([
            keyed("status", text("Running")),
            live_timer(1700000000.0, counting_down=True),
            styled(
                hover_overlay(
                    media_artwork(motion_reference="ref-1", size=216),
                    link("Open", "https://example.com"),
                ),
                corner_radius=12,
                clipped=True,
            ),
            media_progress(1700000000.0, 12.0, 200.0, seek_action_id="seek"),
        ])
        self.assertIn("vstack", node)
        children = node["vstack"]["children"]
        self.assertEqual(children[0]["keyed"]["id"], "status")
        self.assertTrue(children[1]["liveTimer"]["countingDown"])
        self.assertEqual(children[2]["styled"]["cornerRadius"], 12)
        self.assertEqual(children[3]["mediaProgress"]["seekActionID"], "seek")

    def test_live_unix_socket_handshake_upsert_and_patch(self) -> None:
        with tempfile.TemporaryDirectory(prefix="mh-py-") as tmpdir:
            sock_path = os.path.join(tmpdir, "host.sock")
            received: list[dict] = []

            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(1)

            def serve() -> None:
                conn, _ = server.accept()
                with conn:
                    buf = b""
                    while len(received) < 4:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            frame = json.loads(line.decode("utf-8"))
                            received.append(frame)
                            ack = {
                                "protocolVersion": "1.6.0",
                                "requestID": "ack-1",
                                "sentAt": "2026-01-01T00:00:00Z",
                                "type": "ack",
                                "payload": {"inReplyTo": frame["requestID"], "accepted": True},
                            }
                            conn.sendall((json.dumps(ack) + "\n").encode("utf-8"))

            t = threading.Thread(target=serve, daemon=True)
            t.start()

            with MacHooClient(
                "dev.machoo.test.python",
                "PythonMonitor",
                socket_path=sock_path,
            ) as client:
                r1 = client.upsert_surface("panel", "expandedPanel", "Docker", keyed("k1", text("2 containers")))
                self.assertEqual(r1["type"], "ack")
                r2 = client.patch_surface("panel", "expandedPanel", [("k1", text("3 containers"))])
                self.assertEqual(r2["type"], "ack")
                r3 = client.capability_request("secrets.get", {"key": "token"})
                self.assertEqual(r3["type"], "ack")

            t.join(timeout=2.0)
            server.close()

            self.assertEqual(
                [f["type"] for f in received],
                ["handshake", "surface.upsert", "surface.patch", "capability.request"],
            )

    def test_rejects_symlinked_socket(self) -> None:
        with tempfile.TemporaryDirectory(prefix="mh-py-sym-") as tmpdir:
            real_path = os.path.join(tmpdir, "real.sock")
            link_path = os.path.join(tmpdir, "link.sock")
            with open(real_path, "wb") as f:
                f.write(b"x")
            os.symlink(real_path, link_path)
            client = MacHooClient("dev.machoo.test.sym", "Sym", socket_path=link_path)
            with self.assertRaises(MacHooWireError):
                client.connect()

    @staticmethod
    def _b64_json(value: dict[str, Any]) -> str:
        return base64.b64encode(json.dumps(value).encode("utf-8")).decode("ascii")

    @classmethod
    def _permissions_event(
        cls, plugin_id: str, granted: list[str], request_id: str
    ) -> dict[str, Any]:
        return {
            "protocolVersion": "1.8.0",
            "requestID": request_id,
            "sentAt": "2026-01-01T00:00:00Z",
            "type": "host.event",
            "payload": {
                "kind": "permissionsChanged",
                "targetPluginID": plugin_id,
                "data": cls._b64_json({"pluginID": plugin_id, "granted": granted}),
            },
        }

    @staticmethod
    def _ack(in_reply_to: str, request_id: str) -> dict[str, Any]:
        return {
            "protocolVersion": "1.8.0",
            "requestID": request_id,
            "sentAt": "2026-01-01T00:00:00Z",
            "type": "ack",
            "payload": {"inReplyTo": in_reply_to, "accepted": True},
        }

    def test_reconnect_after_close_clears_undrained_events_while_retaining_same_session_drain(self) -> None:
        plugin_id = "dev.machoo.test.reconnect"
        with tempfile.TemporaryDirectory(prefix="mh-py-reconn-") as tmpdir:
            sock_path = os.path.join(tmpdir, "host.sock")
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(4)

            def serve() -> None:
                for session_id in (1, 2, 3, 4):
                    try:
                        conn, _ = server.accept()
                    except OSError:
                        return
                    with conn:
                        buf = b""
                        while True:
                            chunk = conn.recv(4096)
                            if not chunk:
                                break
                            buf += chunk
                            while b"\n" in buf:
                                line, buf = buf.split(b"\n", 1)
                                if not line.strip():
                                    continue
                                frame = json.loads(line.decode("utf-8"))
                                if frame["type"] == "handshake":
                                    if session_id == 1:
                                        conn.sendall(
                                            (
                                                json.dumps(
                                                    self._permissions_event(plugin_id, ["ipc", "weather"], "evt-s1")
                                                )
                                                + "\n"
                                            ).encode("utf-8")
                                        )
                                    elif session_id == 3:
                                        conn.sendall(
                                            (
                                                json.dumps(
                                                    self._permissions_event(plugin_id, ["ipc", "weather"], "evt-s3")
                                                )
                                                + "\n"
                                            ).encode("utf-8")
                                        )
                                    elif session_id == 4:
                                        conn.sendall(
                                            (
                                                json.dumps(self._permissions_event(plugin_id, ["ipc"], "evt-s4")) + "\n"
                                            ).encode("utf-8")
                                        )
                                    conn.sendall(
                                        (json.dumps(self._ack(frame["requestID"], f"ack-s{session_id}")) + "\n").encode(
                                            "utf-8"
                                        )
                                    )
                                else:
                                    if session_id == 3:
                                        weather_evt = {
                                            "protocolVersion": "1.8.0",
                                            "requestID": "evt-mid-s3",
                                            "sentAt": "2026-01-01T00:00:00Z",
                                            "type": "host.event",
                                            "payload": {
                                                "kind": "weatherChanged",
                                                "data": self._b64_json(
                                                    {"locationName": "Test", "temperatureCelsius": 21}
                                                ),
                                            },
                                        }
                                        conn.sendall((json.dumps(weather_evt) + "\n").encode("utf-8"))
                                    conn.sendall(
                                        (
                                            json.dumps(self._ack(frame["requestID"], f"ack-op-s{session_id}")) + "\n"
                                        ).encode("utf-8")
                                    )

            t = threading.Thread(target=serve, daemon=True)
            t.start()

            client = MacHooClient(
                plugin_id,
                "ReconnectProbe",
                permissions=["ipc", "weather"],
                socket_path=sock_path,
                report_permissions=True,
            )
            try:
                # Session 1: host sends permissionsChanged + ack; client closes without draining.
                hs1 = client.connect()
                self.assertEqual(hs1["type"], "ack")
                self.assertEqual(client.permission_status("weather"), "granted")
                client.close()

                # Session 2: host sends only ack; old session event must not bleed into drain_events().
                hs2 = client.connect()
                self.assertEqual(hs2["type"], "ack")
                self.assertEqual(client.drain_events(), [])
                self.assertIsNone(client.granted_permissions)
                self.assertEqual(client.permission_status("weather"), "unknown")

                # Session 3: same-session drain_events() still delivers handshake and mid-session events.
                client.close()
                hs3 = client.connect()
                self.assertEqual(hs3["type"], "ack")
                drained = client.drain_events()
                self.assertEqual([e["requestID"] for e in drained], ["evt-s3"])
                self.assertEqual(client.drain_events(), [])

                cap3 = client.capability_request("window.active")
                self.assertEqual(cap3["type"], "ack")
                mid = client.drain_events()
                self.assertEqual([e["requestID"] for e in mid], ["evt-mid-s3"])
                self.assertEqual(mid[0]["payload"]["kind"], "weather")
                self.assertEqual(client.drain_events(), [])

                # Session 4: explicit close() immediately clears undrained events even before reconnect.
                client.close()
                hs4 = client.connect()
                self.assertEqual(hs4["type"], "ack")
                client.close()
                self.assertEqual(client.drain_events(), [])
            finally:
                client.close()
                t.join(timeout=2.0)
                server.close()

    def test_remote_eof_clears_inbox_buffer_and_session_state_before_reconnect(self) -> None:
        plugin_id = "dev.machoo.test.eof"
        with tempfile.TemporaryDirectory(prefix="mh-py-eof-") as tmpdir:
            sock_path = os.path.join(tmpdir, "host.sock")
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(2)

            def serve() -> None:
                for session_id in (1, 2):
                    try:
                        conn, _ = server.accept()
                    except OSError:
                        return
                    with conn:
                        buf = b""
                        while True:
                            chunk = conn.recv(4096)
                            if not chunk:
                                break
                            buf += chunk
                            while b"\n" in buf:
                                line, buf = buf.split(b"\n", 1)
                                if not line.strip():
                                    continue
                                frame = json.loads(line.decode("utf-8"))
                                if frame["type"] == "handshake" and session_id == 1:
                                    conn.sendall(
                                        (
                                            json.dumps(
                                                self._permissions_event(plugin_id, ["ipc", "weather"], "evt-eof-s1")
                                            )
                                            + "\n"
                                            + json.dumps(self._ack(frame["requestID"], "ack-eof-s1"))
                                            + "\n"
                                            + '{"protocolVersion":"1.8.0","partial":'
                                        ).encode("utf-8")
                                    )
                                    return_now = True
                                    break
                                conn.sendall(
                                    (json.dumps(self._ack(frame["requestID"], f"ack-s{session_id}")) + "\n").encode(
                                        "utf-8"
                                    )
                                )
                            else:
                                return_now = False
                            if return_now:
                                break

            t = threading.Thread(target=serve, daemon=True)
            t.start()

            client = MacHooClient(
                plugin_id,
                "EOFProbe",
                permissions=["ipc", "weather"],
                socket_path=sock_path,
                report_permissions=True,
            )
            try:
                hs1 = client.connect()
                self.assertEqual(hs1["type"], "ack")

                # Reading the trailing partial fragment hits remote EOF; session state must reset cleanly.
                with self.assertRaisesRegex(MacHooWireError, "Host closed the IPC connection"):
                    client.read_frame()

                self.assertIsNone(client.granted_permissions)
                self.assertEqual(client.permission_status("weather"), "inactive")
                self.assertEqual(client._buf, bytearray())

                # Reconnect without calling close(): neither partial fragment nor old event may leak.
                hs2 = client.connect()
                self.assertEqual(hs2["type"], "ack")
                self.assertEqual(client.drain_events(), [])
                cap = client.capability_request("window.active")
                self.assertEqual(cap["type"], "ack")
            finally:
                client.close()
                t.join(timeout=2.0)
                server.close()

    def test_direct_reconnect_without_close_clears_prior_session_and_closes_old_socket(self) -> None:
        plugin_id = "dev.machoo.test.direct"
        with tempfile.TemporaryDirectory(prefix="mh-py-direct-") as tmpdir:
            sock_path = os.path.join(tmpdir, "host.sock")
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(2)

            def serve() -> None:
                for session_id in (1, 2):
                    try:
                        conn, _ = server.accept()
                    except OSError:
                        return
                    with conn:
                        buf = b""
                        while True:
                            chunk = conn.recv(4096)
                            if not chunk:
                                break
                            buf += chunk
                            while b"\n" in buf:
                                line, buf = buf.split(b"\n", 1)
                                if not line.strip():
                                    continue
                                frame = json.loads(line.decode("utf-8"))
                                if frame["type"] == "handshake" and session_id == 1:
                                    conn.sendall(
                                        (
                                            json.dumps(
                                                self._permissions_event(plugin_id, ["ipc", "weather"], "evt-direct-s1")
                                            )
                                            + "\n"
                                            + json.dumps(self._ack(frame["requestID"], "ack-direct-s1"))
                                            + "\n"
                                            + '{"protocolVersion":"1.8.0","trailing":'
                                        ).encode("utf-8")
                                    )
                                else:
                                    conn.sendall(
                                        (json.dumps(self._ack(frame["requestID"], f"ack-s{session_id}")) + "\n").encode(
                                            "utf-8"
                                        )
                                    )

            t = threading.Thread(target=serve, daemon=True)
            t.start()

            client = MacHooClient(
                plugin_id,
                "DirectProbe",
                permissions=["ipc", "weather"],
                socket_path=sock_path,
                report_permissions=True,
            )
            try:
                hs1 = client.connect()
                self.assertEqual(hs1["type"], "ack")
                old_sock = client._sock
                self.assertIsNotNone(old_sock)

                # Direct connect() without close() must close prior socket and discard partial buffer & inbox.
                hs2 = client.connect()
                self.assertEqual(old_sock.fileno(), -1)
                self.assertEqual(hs2["type"], "ack")
                self.assertEqual(client.drain_events(), [])
                self.assertIsNone(client.granted_permissions)

                cap = client.capability_request("window.active")
                self.assertEqual(cap["type"], "ack")
            finally:
                client.close()
                t.join(timeout=2.0)
                server.close()


if __name__ == "__main__":
    unittest.main()
