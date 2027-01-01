import assert from "node:assert/strict";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { MacHooClient, MacHooUI } from "../src/index.mjs";

test("Media hints keep the anchor and validate the detail pair", () => {

  const lyrics = MacHooUI.timedLyrics([], 50, 4, { playbackRate: 1.5 });
  const node   = MacHooUI.presentation(lyrics, { lyricLines: 2, lyricSeekActionID: "line" });
  assert.equal(node.presentation.child.timedLyrics.playbackRate, 1.5);
  assert.equal("detail" in node.presentation, false);
  assert.throws(() => MacHooUI.presentation(lyrics, { dialog: "popover" }));

});

test("MacHooUI builders match Swift Codable AST shape", () => {
  const tree = MacHooUI.vstack([
    MacHooUI.keyed("count", MacHooUI.text("4 pods")),
    MacHooUI.copyableCode("OTP-9911", { label: "Token", masked: true }),
    MacHooUI.styled(
      MacHooUI.hoverOverlay(
        MacHooUI.mediaArtwork({ motionReference: "ref-1", size: 216 }),
        MacHooUI.link("Docs", "https://example.com")
      ),
      { cornerRadius: 12, clipped: true }
    ),
    MacHooUI.mediaProgress(1700000000, 10, 200, { seekActionID: "seek" }),
  ]);
  assert.equal(tree.vstack.children[0].keyed.id, "count");
  assert.equal(tree.vstack.children[1].copyableCode.masked, true);
  assert.equal(tree.vstack.children[2].styled.cornerRadius, 12);
  assert.equal(tree.vstack.children[3].mediaProgress.seekActionID, "seek");
});

test("MacHooClient completes handshake, surface.upsert, and surface.patch over AF_UNIX", async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-"));
  const socketPath = path.join(tmpDir, "host.sock");
  const received = [];

  const server = net.createServer((conn) => {
    let buf = "";
    conn.setEncoding("utf8");
    conn.on("data", (chunk) => {
      buf += chunk;
      let idx;
      while ((idx = buf.indexOf("\n")) !== -1) {
        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 1);
        if (!line.trim()) continue;
        const frame = JSON.parse(line);
        received.push(frame);
        const ack = {
          protocolVersion: "1.6.0",
          requestID: "ack-ts",
          sentAt: "2026-01-01T00:00:00Z",
          type: "ack",
          payload: { inReplyTo: frame.requestID, accepted: true },
        };
        conn.write(JSON.stringify(ack) + "\n");
      }
    });
  });

  await new Promise((resolve) => server.listen(socketPath, resolve));
  fs.chmodSync(socketPath, 0o600);

  const client = new MacHooClient({
    pluginID: "dev.machoo.test.node",
    clientName: "NodeMonitor",
    socketPath,
  });

  try {
    const hs = await client.connect();
    assert.equal(hs.type, "ack");
    const up = await client.upsertSurface({
      surfaceID: "panel",
      kind: "expandedPanel",
      title: "Cluster",
      node: MacHooUI.keyed("s", MacHooUI.text("Ready")),
    });
    assert.equal(up.type, "ack");
    const pa = await client.patchSurface({
      surfaceID: "panel",
      kind: "expandedPanel",
      patches: [["s", MacHooUI.text("Updated")]],
    });
    assert.equal(pa.type, "ack");
    const cap = await client.capabilityRequest("window.active");
    assert.equal(cap.type, "ack");
  } finally {
    client.close();
    await new Promise((resolve) => server.close(resolve));
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

  assert.deepEqual(
    received.map((f) => f.type),
    ["handshake", "surface.upsert", "surface.patch", "capability.request"]
  );
});

function encode_b64_json(value) {

  return Buffer.from(JSON.stringify(value), "utf8").toString("base64");

}

function make_permissions_event(plugin_id, granted, request_id = "evt-perms") {

  return {

    protocolVersion: "1.8.0",
    requestID:       request_id,
    sentAt:          "2026-01-01T00:00:00Z",
    type:            "host.event",
    payload:         {

      kind:           "permissionsChanged",
      targetPluginID: plugin_id,
      data:           encode_b64_json({

        pluginID: plugin_id,
        granted,

      }),

    },

  };

}

function make_ack(in_reply_to, request_id = "ack-ts") {

  return {

    protocolVersion: "1.8.0",
    requestID:       request_id,
    sentAt:          "2026-01-01T00:00:00Z",
    type:            "ack",
    payload:         { inReplyTo: in_reply_to, accepted: true },

  };

}

function wait_for_close(socket) {

  if (!socket) return Promise.resolve();
  return new Promise((resolve, reject) => {

    const timer = setTimeout(() => reject(new Error("Socket close timed out.")), 2000);
    socket.once("close", () => {

      clearTimeout(timer);
      resolve();

    });

  });

}

async function close_server(server, connections) {

  for (const conn of connections) conn.destroy();
  connections.clear();
  await new Promise((resolve) => server.close(resolve));

}

test("MacHooClient clears undrained events across explicit close and reconnect while retaining same-session drain", async () => {

  const tmp_dir     = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-reconn-"));
  const socket_path = path.join(tmp_dir, "host.sock");
  const plugin_id   = "dev.machoo.test.reconnect";
  const connections = new Set();
  let session_count = 0;

  const server = net.createServer((conn) => {

    connections.add(conn);
    conn.once("close", () => connections.delete(conn));
    const session_id = ++session_count;
    let buf          = "";
    conn.setEncoding("utf8");
    conn.on("data", (chunk) => {

      buf += chunk;
      let idx;
      while ((idx = buf.indexOf("\n")) !== -1) {

        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 1);
        if (!line.trim()) continue;
        const frame = JSON.parse(line);
        if (frame.type === "handshake") {

          if (session_id === 1) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc", "weather"], "evt-s1")) + "\n");

          } else if (session_id === 3) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc", "weather"], "evt-s3")) + "\n");

          } else if (session_id === 4) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc"], "evt-s4")) + "\n");

          }

          conn.write(JSON.stringify(make_ack(frame.requestID, `ack-s${session_id}`)) + "\n");

        } else {

          if (session_id === 3) {

            conn.write(
              JSON.stringify({

                protocolVersion: "1.8.0",
                requestID:       "evt-mid-s3",
                sentAt:          "2026-01-01T00:00:00Z",
                type:            "host.event",
                payload:         {

                  kind: "weatherChanged",
                  data: encode_b64_json({ locationName: "Test", temperatureCelsius: 21 }),

                },

              }) + "\n"
            );

          }

          conn.write(JSON.stringify(make_ack(frame.requestID, `ack-op-s${session_id}`)) + "\n");

        }

      }

    });

  });

  await new Promise((resolve) => server.listen(socket_path, resolve));
  fs.chmodSync(socket_path, 0o600);

  const client = new MacHooClient({

    pluginID:          plugin_id,
    clientName:        "ReconnectProbe",
    permissions:       ["ipc", "weather"],
    socketPath:        socket_path,
    reportPermissions: true,

  });

  try {

    // Session 1: host sends permissionsChanged + ack; client closes without draining.
    const hs1 = await client.connect();
    assert.equal(hs1.type, "ack");
    assert.equal(client.permissionStatus("weather"), "granted");
    client.close();

    // Session 2: host sends only ack; old session event must not bleed into drainEvents().
    const hs2 = await client.connect();
    assert.equal(hs2.type, "ack");
    assert.deepEqual(client.drainEvents(), []);
    assert.equal(client.grantedPermissions, null);
    assert.equal(client.permissionStatus("weather"), "unknown");

    // Session 3: same-session drainEvents() still delivers handshake and mid-session events.
    client.close();
    const hs3 = await client.connect();
    assert.equal(hs3.type, "ack");
    const drained = client.drainEvents();
    assert.equal(drained.length, 1);
    assert.equal(drained[0].requestID, "evt-s3");
    assert.equal(drained[0].payload.kind, "permissionsChanged");
    assert.deepEqual(client.drainEvents(), []);

    const cap3 = await client.capabilityRequest("window.active");
    assert.equal(cap3.type, "ack");
    const mid_events = client.drainEvents();
    assert.equal(mid_events.length, 1);
    assert.equal(mid_events[0].requestID, "evt-mid-s3");
    assert.equal(mid_events[0].payload.kind, "weather");
    assert.deepEqual(client.drainEvents(), []);

    // Session 4: explicit close() immediately clears undrained events even before reconnect.
    client.close();
    const hs4 = await client.connect();
    assert.equal(hs4.type, "ack");
    client.close();
    assert.deepEqual(client.drainEvents(), []);

  } finally {

    client.close();
    await close_server(server, connections);
    fs.rmSync(tmp_dir, { recursive: true, force: true });

  }

});

test("MacHooClient clears undrained events and leftover partial buffer on remote EOF before reconnect", async () => {

  const tmp_dir     = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-eof-"));
  const socket_path = path.join(tmp_dir, "host.sock");
  const plugin_id   = "dev.machoo.test.eof";
  const connections = new Set();
  let session_count = 0;

  const server = net.createServer((conn) => {

    connections.add(conn);
    conn.once("close", () => connections.delete(conn));
    const session_id = ++session_count;
    let buf          = "";
    conn.setEncoding("utf8");
    conn.on("data", (chunk) => {

      buf += chunk;
      let idx;
      while ((idx = buf.indexOf("\n")) !== -1) {

        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 1);
        if (!line.trim()) continue;
        const frame = JSON.parse(line);
        if (frame.type === "handshake") {

          if (session_id === 1) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc", "weather"], "evt-eof-s1")) + "\n");
            conn.write(JSON.stringify(make_ack(frame.requestID, "ack-eof-s1")) + "\n");
            // Leave an unterminated JSON fragment in the stream and close remotely (EOF).
            conn.write('{"protocolVersion":"1.8.0","partial":');
            conn.end();

          } else {

            conn.write(JSON.stringify(make_ack(frame.requestID, "ack-eof-s2")) + "\n");

          }

        } else {

          conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc", "weather"], "evt-eof-s2-late")) + "\n");
          conn.write(JSON.stringify(make_ack(frame.requestID, `ack-op-s${session_id}`)) + "\n");
          conn.end();

        }

      }

    });

  });

  await new Promise((resolve) => server.listen(socket_path, resolve));
  fs.chmodSync(socket_path, 0o600);

  const client = new MacHooClient({

    pluginID:          plugin_id,
    clientName:        "EOFProbe",
    permissions:       ["ipc", "weather"],
    socketPath:        socket_path,
    reportPermissions: true,

  });

  try {

    const hs1 = await client.connect();
    assert.equal(hs1.type, "ack");

    // Wait for remote EOF teardown without calling client.close() or drainEvents().
    await wait_for_close(client._socket);
    assert.equal(client.permissionStatus("weather"), "inactive");
    assert.equal(client.grantedPermissions, null);

    // Reconnect on the same instance: leftover partial fragment and prior event must not leak into session 2.
    const hs2 = await client.connect();
    assert.equal(hs2.type, "ack");
    assert.deepEqual(client.drainEvents(), []);

    const cap = await client.capabilityRequest("window.active");
    assert.equal(cap.type, "ack");

    // Remote EOF on session 2 also clears its undrained event directly without requiring reconnect.
    await wait_for_close(client._socket);
    assert.equal(client.permissionStatus("weather"), "inactive");
    assert.deepEqual(client.drainEvents(), []);

  } finally {

    client.close();
    await close_server(server, connections);
    fs.rmSync(tmp_dir, { recursive: true, force: true });

  }

});

test("MacHooClient fences stale prior socket callbacks racing with immediate reconnect", async () => {

  const tmp_dir     = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-race-"));
  const socket_path = path.join(tmp_dir, "host.sock");
  const plugin_id   = "dev.machoo.test.race";
  const connections = new Set();
  let session_count = 0;

  const server = net.createServer((conn) => {

    connections.add(conn);
    conn.once("close", () => connections.delete(conn));
    const session_id = ++session_count;
    let buf          = "";
    conn.setEncoding("utf8");
    conn.on("data", (chunk) => {

      buf += chunk;
      let idx;
      while ((idx = buf.indexOf("\n")) !== -1) {

        const line = buf.slice(0, idx);
        buf = buf.slice(idx + 1);
        if (!line.trim()) continue;
        const frame = JSON.parse(line);
        if (frame.type === "handshake") {

          if (session_id === 1) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc"], "evt-race-s1")) + "\n");

          } else if (session_id === 2) {

            conn.write(JSON.stringify(make_permissions_event(plugin_id, ["ipc", "weather"], "evt-race-s2")) + "\n");

          }

          conn.write(JSON.stringify(make_ack(frame.requestID, `ack-race-s${session_id}`)) + "\n");

        } else {

          conn.write(JSON.stringify(make_ack(frame.requestID, `ack-op-s${session_id}`)) + "\n");

        }

      }

    });

  });

  await new Promise((resolve) => server.listen(socket_path, resolve));
  fs.chmodSync(socket_path, 0o600);

  const client = new MacHooClient({

    pluginID:          plugin_id,
    clientName:        "RaceProbe",
    permissions:       ["ipc", "weather"],
    socketPath:        socket_path,
    reportPermissions: true,

  });

  try {

    // 1) Synchronous close() followed immediately by connect(): prior socket's async "close" must not clobber session 2.
    const hs1 = await client.connect();
    assert.equal(hs1.type, "ack");
    const first_socket = client._socket;
    const first_closed = wait_for_close(first_socket);

    client.close();
    const [hs2] = await Promise.all([client.connect(), first_closed]);
    assert.equal(hs2.type, "ack");

    // Late callbacks from a prior socket must also be ignored without mutating session 2.
    first_socket.emit("data", JSON.stringify(make_permissions_event(plugin_id, ["ipc"], "evt-stale")) + "\n");
    first_socket.emit("error", new Error("stale prior socket error"));
    first_socket.emit("close", true);

    assert.equal(client.permissionStatus("weather"), "granted");
    const s2_events = client.drainEvents();
    assert.equal(s2_events.length, 1);
    assert.equal(s2_events[0].requestID, "evt-race-s2");

    const cap2 = await client.capabilityRequest("window.active");
    assert.equal(cap2.type, "ack");

    // 2) Direct reconnect without calling close() first must cleanly replace the live socket and drop prior state.
    const hs3 = await client.connect();
    assert.equal(hs3.type, "ack");
    assert.deepEqual(client.drainEvents(), []);
    assert.equal(client.grantedPermissions, null);

    const cap3 = await client.capabilityRequest("window.active");
    assert.equal(cap3.type, "ack");

  } finally {

    client.close();
    await close_server(server, connections);
    fs.rmSync(tmp_dir, { recursive: true, force: true });

  }

});
