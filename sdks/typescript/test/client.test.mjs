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
