import crypto from "node:crypto";
import fs     from "node:fs";
import net    from "node:net";
import os     from "node:os";
import path   from "node:path";

import {
  MAX_FRAME_BYTES,
  PROTOCOL_VERSION,
  compare_protocol_versions,
  create_permission_report,
  decode_host_event_data,
  default_additional_events,
  is_compatible_protocol_version,
  is_host_event_allowed,
  is_valid_camera_cutout_layout,
  is_valid_semver,
  is_valid_surface_kind,
  normalize_host_event_kind,
  normalize_wire_error_code,
  parse_protocol_version,
  validate_handshake_payload,
  validate_plugin_id,
  wire_vocabularies,
} from "./protocol.mjs";

import {
  apply_patches,
  binding_vocabularies,
  build_binding,
  build_color_token,
  build_condition,
  build_custom_color,
  build_status_condition,
  ui_validation_limits,
  validate_hex_color,
  validate_identifier,
  validate_node,
  validate_presentation_style,
  validated_binding_requirements,
} from "./ui_bindings.mjs";

const __max_inbox_events = 256;

export { decode_weather_event, fresh_weather_forecast } from "./weather.mjs";

export {
  MAX_FRAME_BYTES,
  PROTOCOL_VERSION,
  apply_patches,
  binding_vocabularies,
  compare_protocol_versions,
  create_permission_report,
  decode_host_event_data,
  default_additional_events,
  is_compatible_protocol_version,
  is_host_event_allowed,
  is_valid_semver,
  normalize_host_event_kind,
  normalize_wire_error_code,
  parse_protocol_version,
  ui_validation_limits,
  validate_handshake_payload,
  validate_hex_color,
  validate_identifier,
  validate_node,
  validate_plugin_id,
  validated_binding_requirements,
  wire_vocabularies,
};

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
  divider() {

    return { divider: {} };

  },
  spacer(minLength) {

    return { spacer: minLength === undefined ? {} : { minLength } };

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

    validate_presentation_style(style, detail);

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
  colorToken(token) {

    return build_color_token(token);

  },
  customColor(hex) {

    return build_custom_color(hex);

  },
  condition(cond) {

    return build_condition(cond);

  },
  statusCondition(domain, state) {

    return build_status_condition(domain, state);

  },
  binding(spec, options = {}) {

    return build_binding(spec, options);

  },
  boundText(source, { style = "body", weight = "regular", color = "primary", lineLimit = 1 } = {}) {

    return build_binding({

      text: {

        source,
        style,
        weight,
        color: build_color_token(color),
        lineLimit,

      },

    });

  },
  boundImage(source, { size = 48, cornerRadius = 8 } = {}) {

    return build_binding({ image: { source, size, cornerRadius } });

  },
  boundSymbol(source, { size = 16, color = "primary" } = {}) {

    return build_binding({ symbol: { source, size, color: build_color_token(color) } });

  },
  boundProgress(source, { color = "accent" } = {}) {

    return build_binding({ progress: { source, color: build_color_token(color) } });

  },
  boundList(source, { limit = 5 } = {}) {

    return build_binding({ list: { source, limit } });

  },
  boundAction(command, title) {

    return build_binding({ action: { command, title } });

  },
  boundToggle(control, title) {

    return build_binding({ toggle: { control, title } });

  },
  boundWhen(cond, content, { alternate } = {}) {

    let resolved = content;
    if (Array.isArray(content)) {

      if (content.length === 0) throw new TypeError("A conditional needs content.");
      resolved = content.length === 1 ? content[0] : MacHooUI.vstack(content);

    }

    return build_binding({ when: { condition: build_condition(cond) } }, { content: resolved, alternate });

  },
  boundEnabled(cond, content) {

    return build_binding({ enabled: { condition: build_condition(cond) } }, { content });

  },
  boundTint(cond, content, { active, inactive = "secondary" } = {}) {

    return build_binding(
      {

        tint: {

          condition: build_condition(cond),
          active:    build_color_token(active),
          inactive:  build_color_token(inactive),

        },

      },
      { content }
    );

  },
  validateNode(node, options = {}) {

    return validate_node(node, options);

  },
  validatedBindingRequirements(node, options = {}) {

    return validated_binding_requirements(node, options);

  },
  applyPatches(node, patches, options = {}) {

    return apply_patches(node, patches, options);

  },

};

function normalize_incoming_frame(frame) {

  if (frame.type === "error" && typeof frame.payload === "object" && frame.payload !== null && "code" in frame.payload) {

    return {

      ...frame,
      payload: {

        ...frame.payload,
        code: normalize_wire_error_code(frame.payload.code),

      },

    };

  }

  if (frame.type === "host.event" && typeof frame.payload === "object" && frame.payload !== null) {

    if (typeof frame.payload.kind === "string") {

      try {

        const canonical = normalize_host_event_kind(frame.payload.kind);
        if (canonical !== frame.payload.kind) {

          return {

            ...frame,
            payload: {

              ...frame.payload,
              kind: canonical,

            },

          };

        }

      } catch {

        return frame;

      }

    }

  }

  return frame;

}

export class MacHooClient {

  constructor({
    pluginID,
    clientName,
    clientVersion = "1.0.0",
    permissions = ["ipc"],
    socketPath,
    protocolVersion = PROTOCOL_VERSION,
    additionalEvents,
    reportPermissions = false,
    reloadGeneration,
    predecessorGeneration,
    developmentSession,
    onEvent,
  } = {}) {

    const parsed_version = parse_protocol_version(protocolVersion);

    this.pluginID              = pluginID;
    this.clientName            = clientName;
    this.clientVersion         = clientVersion;
    this.permissions           = [...permissions];
    this.protocolVersion       = parsed_version.raw;
    this.additionalEvents      = additionalEvents === undefined ? undefined : [...additionalEvents];
    this.reportPermissions     = Boolean(reportPermissions);
    this.reloadGeneration      = reloadGeneration;
    this.predecessorGeneration = predecessorGeneration;
    this.developmentSession    = developmentSession;
    this.onEvent               = typeof onEvent === "function" ? onEvent : null;
    this.socketPath            = socketPath
      ?? process.env.MACHOO_IPC_SOCKET
      ?? path.join(os.homedir(), "Library/Caches/dev.machoo/host.sock");

    this._parsed_version     = parsed_version;
    this._socket             = null;
    this._connecting_socket  = null;
    this._session_generation = 0;
    this._detach_socket      = null;
    this._buffer             = "";
    this._pending            = new Map();
    this._permission_report  = create_permission_report(this.permissions, { active: false });
    this._inbox              = [];

  }

  get grantedPermissions() {

    return this._permission_report.granted;

  }

  get permitsPlayerHandoff() {

    return this._permission_report.permits_player_handoff;

  }

  permissionStatus(permission) {

    return this._permission_report.status(permission);

  }

  drainEvents() {

    const items = this._inbox.slice();
    this._inbox.length = 0;

    return items;

  }

  _buildHandshakePayload() {

    const payload = {

      pluginID:             this.pluginID,
      clientName:           this.clientName,
      clientVersion:        this.clientVersion,
      requestedPermissions: this.permissions,

    };

    if (this.additionalEvents !== undefined) {

      const events = [...this.additionalEvents];
      if (this.reportPermissions && !events.includes("permissionsChanged")) {

        events.unshift("permissionsChanged");

      }

      payload.additionalEvents = events;

    } else if (this.reportPermissions) {

      payload.additionalEvents = default_additional_events(this.permissions, { report_permissions: true });

    }

    if (this.reloadGeneration !== undefined) payload.reloadGeneration = this.reloadGeneration;
    if (this.predecessorGeneration !== undefined) payload.predecessorGeneration = this.predecessorGeneration;
    if (this.developmentSession !== undefined) payload.developmentSession = this.developmentSession;

    validate_handshake_payload(payload);

    return payload;

  }

  async connect() {

    const handshake = this._buildHandshakePayload();

    this._resetSession(new Error("MacHooClient reconnecting."));

    let stat;
    try {

      stat = fs.lstatSync(this.socketPath);

    } catch {

      throw new Error(`Refusing missing, symlinked, or non-user-owned socket at ${this.socketPath}`);

    }

    if (!stat.isSocket() || stat.uid !== process.getuid()) {

      throw new Error(`Refusing missing, symlinked, or non-user-owned socket at ${this.socketPath}`);

    }

    const generation = ++this._session_generation;

    await new Promise((resolve, reject) => {

      const sock  = net.createConnection({ path: this.socketPath });
      let settled = false;

      const ignore_stale_error = () => {};

      const silence_socket_errors = () => {

        if (sock.listenerCount("error") === 0) sock.on("error", ignore_stale_error);

      };

      const cleanup_connect = () => {

        sock.removeListener("connect", on_connect);
        sock.removeListener("error", on_connect_error);
        sock.removeListener("close", on_connect_close);

      };

      const on_data = (chunk) => {

        if (this._session_generation !== generation || this._socket !== sock) return;
        this._onData(chunk, sock, generation);

      };

      const on_end = () => {

        if (this._session_generation !== generation || this._socket !== sock) return;
        this._buffer = "";

      };

      const on_close = () => {

        this._resetSession(new Error("Host closed the IPC connection."), {

          destroy_socket:      false,
          expected_socket:     sock,
          expected_generation: generation,

        });

      };

      const on_error = (err) => {

        if (this._session_generation !== generation || this._socket !== sock) return;
        this._rejectPending(err);

      };

      const detach_active = () => {

        sock.removeListener("data", on_data);
        sock.removeListener("end", on_end);
        sock.removeListener("close", on_close);
        sock.removeListener("error", on_error);
        silence_socket_errors();

      };

      const on_connect_error = (err) => {

        cleanup_connect();
        silence_socket_errors();
        if (this._connecting_socket === sock) this._connecting_socket = null;
        if (!settled) {

          settled = true;
          reject(err);

        }

      };

      const on_connect_close = () => {

        cleanup_connect();
        silence_socket_errors();
        if (this._connecting_socket === sock) this._connecting_socket = null;
        if (!settled) {

          settled = true;
          reject(new Error("MacHooClient closed."));

        }

      };

      const on_connect = () => {

        cleanup_connect();
        if (this._connecting_socket === sock) this._connecting_socket = null;

        if (this._session_generation !== generation) {

          silence_socket_errors();
          sock.destroy();
          if (!settled) {

            settled = true;
            reject(new Error("MacHooClient closed."));

          }

          return;

        }

        this._socket        = sock;
        this._detach_socket = detach_active;
        this._buffer        = "";
        this._inbox.length  = 0;
        this._permission_report.reset();
        this._permission_report.active = true;

        sock.on("data", on_data);
        sock.on("end", on_end);
        sock.on("close", on_close);
        sock.on("error", on_error);

        if (!settled) {

          settled = true;
          resolve();

        }

      };

      this._connecting_socket = sock;
      sock.setEncoding("utf8");
      sock.once("connect", on_connect);
      sock.once("error", on_connect_error);
      sock.once("close", on_connect_close);

    });

    try {

      return await this.send("handshake", handshake);

    } catch (err) {

      this._resetSession(err, { expected_generation: generation });
      throw err;

    }

  }

  close() {

    this._resetSession(new Error("MacHooClient closed."));

  }

  _resetSession(error, { destroy_socket = true, expected_socket = null, expected_generation = null } = {}) {

    if (expected_generation !== null && this._session_generation !== expected_generation) return false;
    if (expected_socket !== null && this._socket !== expected_socket) return false;

    // bump generation before teardown so any queued socket callback or in-flight connect sees stale state
    this._session_generation += 1;

    const active_socket     = this._socket;
    const connecting_socket = this._connecting_socket;
    const detach            = this._detach_socket;

    this._socket                   = null;
    this._connecting_socket        = null;
    this._detach_socket            = null;
    this._buffer                   = "";
    this._inbox.length             = 0;
    this._permission_report.active = false;
    this._permission_report.reset();

    if (detach) detach();
    if (destroy_socket && active_socket) active_socket.destroy();
    if (destroy_socket && connecting_socket && connecting_socket !== active_socket) connecting_socket.destroy();

    this._rejectPending(error);

    return true;

  }

  _rejectPending(error) {

    const waiters = Array.from(this._pending.values());
    this._pending.clear();
    for (const waiter of waiters) waiter.reject(error);

  }

  _handleUnsolicitedFrame(frame) {

    if (frame.type === "host.event") {

      const payload = frame.payload;
      if (typeof payload !== "object" || payload === null) return;
      const target = payload.targetPluginID;
      if (target !== undefined && target !== null && target !== this.pluginID) return;
      if (typeof payload.kind !== "string") return;

      let kind;
      try {

        kind = normalize_host_event_kind(payload.kind);

      } catch {

        return;

      }

      if (kind === "permissionsChanged") {

        if (target !== this.pluginID) return;
        let decoded = null;
        try {

          decoded = decode_host_event_data(payload);

        } catch {

          decoded = null;

        }

        this._permission_report.apply_wire_update(decoded);

      } else if (!is_host_event_allowed(kind, this._permission_report.granted)) {

        return;

      }

    }

    if (this._inbox.length >= __max_inbox_events) this._inbox.shift();
    this._inbox.push(frame);
    if (this.onEvent !== null) this.onEvent(frame);

  }

  _dispatchFrame(raw_frame) {

    if (typeof raw_frame !== "object" || raw_frame === null || Array.isArray(raw_frame)) {

      this._rejectPending(new Error("Incoming wire frame must be a JSON object."));

      return;

    }

    let received;
    try {

      received = parse_protocol_version(raw_frame.protocolVersion);

    } catch (err) {

      this._rejectPending(err);

      return;

    }

    if (!is_compatible_protocol_version(received, this._parsed_version)) {

      this._rejectPending(
        new Error(`Unsupported host protocolVersion '${received.raw}' (client supports '${this.protocolVersion}').`)
      );

      return;

    }

    const frame   = normalize_incoming_frame(raw_frame);
    const payload = typeof frame.payload === "object" && frame.payload !== null ? frame.payload : null;

    if (
      payload !== null
      && (frame.type === "ack" || frame.type === "capability.response" || frame.type === "error")
    ) {

      const reply_id = payload.inReplyTo;
      if (typeof reply_id === "string" && this._pending.has(reply_id)) {

        const waiter = this._pending.get(reply_id);
        this._pending.delete(reply_id);
        waiter.resolve(frame);

        return;

      }

      if ((reply_id === undefined || reply_id === null) && this._pending.size > 0) {

        const first_key = this._pending.keys().next().value;
        const waiter    = this._pending.get(first_key);
        this._pending.delete(first_key);
        waiter.resolve(frame);

        return;

      }

    }

    this._handleUnsolicitedFrame(frame);

  }

  _onData(chunk, sock = this._socket, generation = this._session_generation) {

    if (this._session_generation !== generation || this._socket !== sock) return;
    this._buffer += chunk;
    if (Buffer.byteLength(this._buffer, "utf8") > MAX_FRAME_BYTES) {

      this._rejectPending(new Error("Incoming wire frame exceeded 1 MiB ceiling."));
      this.close();

      return;

    }

    let idx;
    while ((idx = this._buffer.indexOf("\n")) !== -1) {

      if (this._session_generation !== generation || this._socket !== sock) return;
      const line = this._buffer.slice(0, idx);
      this._buffer = this._buffer.slice(idx + 1);
      if (!line.trim()) continue;
      let parsed;
      try {

        parsed = JSON.parse(line);

      } catch (err) {

        this._rejectPending(new Error(`Malformed incoming JSON frame: ${err.message}`));
        this.close();

        return;

      }

      this._dispatchFrame(parsed);

    }

  }

  async send(type, payload) {

    if (!this._socket) throw new Error("MacHooClient is not connected.");

    const request_id = crypto.randomUUID();
    const envelope   = {

      protocolVersion: this.protocolVersion,
      requestID:       request_id,
      sentAt:          new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
      type,
      payload,

    };
    const wire = JSON.stringify(envelope) + "\n";
    if (Buffer.byteLength(wire, "utf8") > MAX_FRAME_BYTES) {

      throw new Error("Wire frame exceeds 1 MiB ceiling.");

    }

    const reply = new Promise((resolve, reject) => {

      const timer = setTimeout(() => {

        this._pending.delete(request_id);
        reject(new Error("Timed out waiting for host frame."));

      }, 5000);
      this._pending.set(request_id, {

        resolve: (value) => {

          clearTimeout(timer);
          resolve(value);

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

  async upsertSurface({
    surfaceID,
    kind,
    title,
    node,
    cameraCutoutLayout = "belowCamera",
    subtitle,
    symbolName,
    badgeText,
    preferredWidth,
    preferredHeight,
    acceptsFileDrops = false,
    acceptedFileTypes = [],
    metadata = {},
    floatingPolicy,
    handoffPolicy,
    validate = true,
  }) {

    if (validate) {

      validate_identifier(surfaceID, "surface surfaceID");
      if (!is_valid_surface_kind(kind)) throw new TypeError(`Unknown surface kind '${kind}'.`);
      if (typeof title !== "string" || title.trim().length === 0 || title.length > 128) {

        throw new TypeError("Surface title must be 1...128 characters.");

      }

      if (!is_valid_camera_cutout_layout(cameraCutoutLayout)) {

        throw new TypeError(`Unknown cameraCutoutLayout '${cameraCutoutLayout}'.`);

      }

      if (preferredWidth !== undefined && preferredWidth !== null) {

        if (typeof preferredWidth !== "number" || !Number.isFinite(preferredWidth) || preferredWidth < 40 || preferredWidth > 1_200) {

          throw new TypeError("Surface preferredWidth must be finite and within 40...1200.");

        }

      }

      if (preferredHeight !== undefined && preferredHeight !== null) {

        if (typeof preferredHeight !== "number" || !Number.isFinite(preferredHeight) || preferredHeight < 24 || preferredHeight > 900) {

          throw new TypeError("Surface preferredHeight must be finite and within 24...900.");

        }

      }

      if (handoffPolicy !== undefined && handoffPolicy !== null) {

        const handoff_keys = typeof handoffPolicy === "object" && !Array.isArray(handoffPolicy)
          ? Object.keys(handoffPolicy)
          : [];
        if (
          handoff_keys.length !== 2
          || !Object.hasOwn(handoffPolicy, "domain")
          || !Object.hasOwn(handoffPolicy, "preserveAuxiliaryHostSurfaces")
          || typeof handoffPolicy.preserveAuxiliaryHostSurfaces !== "boolean"
        ) {

          throw new TypeError("handoffPolicy requires valid 'domain' and boolean 'preserveAuxiliaryHostSurfaces'.");

        }

        validate_identifier(handoffPolicy.domain, "handoffPolicy.domain");

      }

      validate_node(node, { protocolVersion: this.protocolVersion });

    }

    const payload = {

      pluginID:          this.pluginID,
      surfaceID,
      kind,
      title,
      cameraCutoutLayout,
      acceptsFileDrops,
      acceptedFileTypes: [...acceptedFileTypes],
      node,
      metadata:          { ...metadata },

    };
    if (subtitle !== undefined) payload.subtitle = subtitle;
    if (symbolName !== undefined) payload.symbolName = symbolName;
    if (badgeText !== undefined) payload.badgeText = badgeText;
    if (preferredWidth !== undefined) payload.preferredWidth = preferredWidth;
    if (preferredHeight !== undefined) payload.preferredHeight = preferredHeight;
    if (floatingPolicy !== undefined) payload.floatingPolicy = floatingPolicy;
    if (handoffPolicy !== undefined) payload.handoffPolicy = handoffPolicy;

    return this.send("surface.upsert", payload);

  }

  async patchSurface({ surfaceID, kind, patches, validate = true }) {

    if (validate) {

      validate_identifier(surfaceID, "surface surfaceID");
      if (!is_valid_surface_kind(kind)) throw new TypeError(`Unknown surface kind '${kind}'.`);
      if (!Array.isArray(patches) || patches.length === 0 || patches.length > ui_validation_limits.max_patches_per_batch) {

        throw new TypeError(`Surface patch batch must contain 1...${ui_validation_limits.max_patches_per_batch} entries.`);

      }

      const seen = new Set();
      for (const [target_id, replacement] of patches) {

        validate_identifier(target_id, "patch targetNodeID");
        if (seen.has(target_id)) throw new TypeError(`Duplicate targetNodeID '${target_id}' in surface patch.`);
        seen.add(target_id);
        validate_node(replacement, { protocolVersion: this.protocolVersion });

      }

    }

    return this.send("surface.patch", {

      pluginID: this.pluginID,
      surfaceID,
      kind,
      patches:  patches.map(([targetNodeID, replacement]) => ({ targetNodeID, replacement })),

    });

  }

  async dismissSurface({ surfaceID, kind } = {}) {

    const payload = { pluginID: this.pluginID };
    if (surfaceID !== undefined) payload.surfaceID = surfaceID;
    if (kind !== undefined) {

      if (!is_valid_surface_kind(kind)) throw new TypeError(`Unknown surface kind '${kind}'.`);
      payload.kind = kind;

    }

    return this.send("surface.dismiss", payload);

  }

  async capabilityRequest(capabilityAction, args = {}) {

    return this.send("capability.request", {

      pluginID:         this.pluginID,
      capabilityAction,
      arguments:        args,

    });

  }

}
