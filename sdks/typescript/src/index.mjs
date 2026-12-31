import crypto from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";

export const PROTOCOL_VERSION = "1.7.0";
export const MAX_FRAME_BYTES = 1_048_576;

export const MacHooUI = {
  text(value, { style = "body", weight = "regular", colorHex, lineLimit } = {}) {
    const body = { value, style, weight };
    if (colorHex !== undefined) body.colorHex = colorHex;
    if (lineLimit !== undefined) body.lineLimit = lineLimit;
    return { text: body };
  },
  symbol(name, { size = 16, weight = "medium", colorHex } = {}) {
    const body = { name, size, weight };
    if (colorHex !== undefined) body.colorHex = colorHex;
    return { symbol: body };
  },
  vstack(children, { spacing = 8, alignment = "leading" } = {}) {
    return { vstack: { spacing, alignment, children } };
  },
  hstack(children, { spacing = 8, alignment = "center" } = {}) {
    return { hstack: { spacing, alignment, children } };
  },
  glassCard(child, { cornerRadius = 16, padding = 12, accentHex } = {}) {
    const body = { cornerRadius, padding, child };
    if (accentHex !== undefined) body.accentHex = accentHex;
    return { glassCard: body };
  },
  keyed(id, child) {
    return { keyed: { id, child } };
  },
  liveTimer(referenceEpochSeconds, { style = "timer", countingDown = false, fontStyle = "monospacedDigit" } = {}) {
    return { liveTimer: { referenceEpochSeconds, style, countingDown, fontStyle } };
  },
  button(id, title, { symbolName, role = "standard", parameters = {} } = {}) {
    const body = { id, title, role, parameters };
    if (symbolName !== undefined) body.symbolName = symbolName;
    return { button: body };
  },
  copyableCode(text, { label, masked = false } = {}) {
    const body = { text, masked };
    if (label !== undefined) body.label = label;
    return { copyableCode: body };
  },
  styled(child, { minWidth, maxWidth, minHeight, maxHeight, opacity = 1, cornerRadius, clipped = false } = {}) {
    const body = { opacity, borderWidth: 0, clipped, child };
    if (minWidth !== undefined) body.minWidth = minWidth;
    if (maxWidth !== undefined) body.maxWidth = maxWidth;
    if (minHeight !== undefined) body.minHeight = minHeight;
    if (maxHeight !== undefined) body.maxHeight = maxHeight;
    if (cornerRadius !== undefined) body.cornerRadius = cornerRadius;
    return { styled: body };
  },
  hoverOverlay(content, overlay, { scrimOpacity = 0.4, transition = "smooth" } = {}) {
    return { hoverOverlay: { scrimOpacity, transition, content, overlay } };
  },
  presentation(child, style, detail) {

    if ((style.dialog != null) !== (detail != null)) throw new TypeError("Pair dialog and detail");
    return { presentation: { child, style, ...(detail == null ? {} : { detail }) } };

  },
  timedLyrics(lines, clockAnchorEpoch, elapsedAtAnchor, options = {}) {

    const { playbackRate = 1, isPlaying = true, showRomanization = true } = options;
    return { timedLyrics: { lines, clockAnchorEpoch, elapsedAtAnchor, playbackRate, isPlaying, showRomanization } };

  },
  mediaArtwork({ base64Data, motionReference, size = 216, cornerRadius = 12 } = {}) {
    const body = { size, cornerRadius };
    if (base64Data !== undefined) body.base64Data = base64Data;
    if (motionReference !== undefined) body.motionReference = motionReference;
    return { mediaArtwork: body };
  },
  mediaProgress(clockAnchorEpoch, elapsedAtAnchor, duration, { playbackRate = 1, isPlaying = true, seekActionID } = {}) {
    const body = { clockAnchorEpoch, elapsedAtAnchor, duration, playbackRate, isPlaying };
    if (seekActionID !== undefined) body.seekActionID = seekActionID;
    return { mediaProgress: body };
  },
  link(title, url, { symbolName } = {}) {
    const body = { title, url };
    if (symbolName !== undefined) body.symbolName = symbolName;
    return { link: body };
  },
};

export class MacHooClient {
  constructor({ pluginID, clientName, clientVersion = "1.0.0", permissions = ["ipc"], socketPath } = {}) {
    this.pluginID = pluginID;
    this.clientName = clientName;
    this.clientVersion = clientVersion;
    this.permissions = permissions;
    this.socketPath =
      socketPath ??
      process.env.MACHOO_IPC_SOCKET ??
      path.join(os.homedir(), "Library/Caches/dev.machoo/host.sock");
    this._socket = null;
    this._buffer = "";
    this._pending = [];
  }

  async connect() {
    const stat = fs.lstatSync(this.socketPath);
    if (!stat.isSocket() || stat.uid !== process.getuid()) {
      throw new Error(`Refusing missing, symlinked, or non-user-owned socket at ${this.socketPath}`);
    }
    await new Promise((resolve, reject) => {
      const sock = net.createConnection({ path: this.socketPath });
      sock.setEncoding("utf8");
      sock.once("connect", () => {
        this._socket = sock;
        sock.on("data", (chunk) => this._onData(chunk));
        sock.on("close", () => this._rejectPending(new Error("Host closed the IPC connection.")));
        sock.on("error", (err) => this._rejectPending(err));
        resolve();
      });
      sock.once("error", reject);
    });
    return this.send("handshake", {
      pluginID: this.pluginID,
      clientName: this.clientName,
      clientVersion: this.clientVersion,
      requestedPermissions: this.permissions,
    });
  }

  close() {
    this._rejectPending(new Error("MacHooClient closed."));
    if (this._socket) {
      this._socket.destroy();
      this._socket = null;
    }
  }

  _rejectPending(error) {
    while (this._pending.length > 0) {
      const waiter = this._pending.shift();
      waiter.reject(error);
    }
  }

  _onData(chunk) {
    this._buffer += chunk;
    if (Buffer.byteLength(this._buffer, "utf8") > MAX_FRAME_BYTES) {
      this._rejectPending(new Error("Incoming wire frame exceeded 1 MiB ceiling."));
      this.close();
      return;
    }
    let idx;
    while ((idx = this._buffer.indexOf("\n")) !== -1) {
      const line = this._buffer.slice(0, idx);
      this._buffer = this._buffer.slice(idx + 1);
      if (!line.trim()) continue;
      const frame = JSON.parse(line);
      const waiter = this._pending.shift();
      if (waiter) waiter.resolve(frame);
    }
  }

  async send(type, payload) {
    if (!this._socket) throw new Error("MacHooClient is not connected.");
    const envelope = {
      protocolVersion: PROTOCOL_VERSION,
      requestID: crypto.randomUUID(),
      sentAt: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
      type,
      payload,
    };
    const wire = JSON.stringify(envelope) + "\n";
    if (Buffer.byteLength(wire, "utf8") > MAX_FRAME_BYTES) {
      throw new Error("Wire frame exceeds 1 MiB ceiling.");
    }
    const reply = new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("Timed out waiting for host frame.")), 5000);
      this._pending.push({
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v);
        },
        reject: (err) => {
          clearTimeout(timer);
          reject(err);
        },
      });
    });
    this._socket.write(wire);
    return reply;
  }

  async upsertSurface({ surfaceID, kind, title, node, cameraCutoutLayout = "belowCamera" }) {
    return this.send("surface.upsert", {
      pluginID: this.pluginID,
      surfaceID,
      kind,
      title,
      cameraCutoutLayout,
      acceptsFileDrops: false,
      acceptedFileTypes: [],
      node,
      metadata: {},
    });
  }

  async patchSurface({ surfaceID, kind, patches }) {
    return this.send("surface.patch", {
      pluginID: this.pluginID,
      surfaceID,
      kind,
      patches: patches.map(([targetNodeID, replacement]) => ({ targetNodeID, replacement })),
    });
  }

  async capabilityRequest(capabilityAction, args = {}) {
    return this.send("capability.request", {
      pluginID: this.pluginID,
      capabilityAction,
      arguments: args,
    });
  }
}
