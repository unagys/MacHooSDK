import json
import os
import socket
import tempfile
import threading
import unittest

from machoo_sdk import MacHooClient, MacHooWireError, keyed, live_timer, text, vstack


class PythonThinSDKTests(unittest.TestCase):
    def test_ui_builders_match_swift_codable_shape(self) -> None:
        node = vstack([keyed("status", text("Running")), live_timer(1700000000.0, counting_down=True)])
        self.assertIn("vstack", node)
        children = node["vstack"]["children"]
        self.assertEqual(children[0]["keyed"]["id"], "status")
        self.assertTrue(children[1]["liveTimer"]["countingDown"])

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
                    while len(received) < 3:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            frame = json.loads(line.decode("utf-8"))
                            received.append(frame)
                            ack = {
                                "protocolVersion": "1.5.0",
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

            t.join(timeout=2.0)
            server.close()

            self.assertEqual([f["type"] for f in received], ["handshake", "surface.upsert", "surface.patch"])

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


if __name__ == "__main__":
    unittest.main()
