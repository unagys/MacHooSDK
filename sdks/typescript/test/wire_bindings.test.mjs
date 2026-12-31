import assert from "node:assert/strict";
import fs     from "node:fs";
import net    from "node:net";
import os     from "node:os";
import path   from "node:path";
import test   from "node:test";
import { fileURLToPath } from "node:url";

import {
  MacHooClient,
  MacHooUI,
  PROTOCOL_VERSION,
  apply_patches,
  binding_vocabularies,
  create_permission_report,
  decode_host_event_data,
  default_additional_events,
  is_compatible_protocol_version,
  is_host_event_allowed,
  normalize_host_event_kind,
  normalize_wire_error_code,
  parse_protocol_version,
  validate_handshake_payload,
  validate_node,
  validated_binding_requirements,
} from "../src/index.mjs";

const __current_dir = path.dirname(fileURLToPath(import.meta.url));
const __schema_path = path.resolve(__current_dir, "../../../schemas/wire-protocol-v2.schema.json");
const __wire_schema = JSON.parse(fs.readFileSync(__schema_path, "utf8"));

function resolve_ref(root, ref) {

  assert.equal(ref.startsWith("#/"), true, `Unsupported ref: ${ref}`);
  let target = root;
  for (const part of ref.slice(2).split("/")) target = target[part];

  return target;

}

function matches_schema(instance, schema, root = __wire_schema) {

  const errors = [];
  if (schema.$ref) return matches_schema(instance, resolve_ref(root, schema.$ref), root);

  if (schema.type !== undefined) {

    if (schema.type === "object" && (typeof instance !== "object" || instance === null || Array.isArray(instance))) {

      return ["expected object"];

    }

    if (schema.type === "array" && !Array.isArray(instance)) return ["expected array"];
    if (schema.type === "string" && typeof instance !== "string") return ["expected string"];
    if (schema.type === "boolean" && typeof instance !== "boolean") return ["expected boolean"];
    if (schema.type === "integer" && (typeof instance !== "number" || !Number.isInteger(instance))) {

      return ["expected integer"];

    }

    if (schema.type === "number" && (typeof instance !== "number" || !Number.isFinite(instance))) {

      return ["expected number"];

    }

  }

  if ("const" in schema && instance !== schema.const) errors.push(`expected const ${schema.const}`);
  if ("enum" in schema && !schema.enum.includes(instance)) errors.push(`value ${String(instance)} not in enum`);

  if (typeof instance === "string") {

    if (schema.minLength !== undefined && instance.length < schema.minLength) errors.push("below minLength");
    if (schema.maxLength !== undefined && instance.length > schema.maxLength) errors.push("above maxLength");
    if (schema.pattern !== undefined && !new RegExp(schema.pattern).test(instance)) {

      errors.push(`pattern mismatch ${schema.pattern}`);

    }

  }

  if (typeof instance === "number") {

    if (schema.minimum !== undefined && instance < schema.minimum) errors.push("below minimum");
    if (schema.maximum !== undefined && instance > schema.maximum) errors.push("above maximum");

  }

  if (Array.isArray(instance)) {

    if (schema.minItems !== undefined && instance.length < schema.minItems) errors.push("below minItems");
    if (schema.maxItems !== undefined && instance.length > schema.maxItems) errors.push("above maxItems");
    if (schema.items !== undefined) {

      instance.forEach((item, idx) => {

        for (const err of matches_schema(item, schema.items, root)) errors.push(`[${idx}]: ${err}`);

      });

    }

  }

  if (typeof instance === "object" && instance !== null && !Array.isArray(instance)) {

    const keys = Object.keys(instance);
    if (schema.maxProperties !== undefined && keys.length > schema.maxProperties) errors.push("above maxProperties");
    for (const req of schema.required ?? []) {

      if (!(req in instance)) errors.push(`missing required '${req}'`);

    }

    for (const [prop, reqs] of Object.entries(schema.dependentRequired ?? {})) {

      if (prop in instance) {

        for (const req of reqs) {

          if (!(req in instance)) errors.push(`'${prop}' requires '${req}'`);

        }

      }

    }

    const props = schema.properties ?? {};
    const addl  = schema.additionalProperties ?? true;
    for (const [key, val] of Object.entries(instance)) {

      if (key in props) {

        for (const err of matches_schema(val, props[key], root)) errors.push(`.${key}: ${err}`);

      } else if (addl === false) {

        errors.push(`unexpected property '${key}'`);

      } else if (typeof addl === "object" && addl !== null) {

        for (const err of matches_schema(val, addl, root)) errors.push(`.${key}: ${err}`);

      }

    }

  }

  for (const sub of schema.allOf ?? []) errors.push(...matches_schema(instance, sub, root));

  if (schema.anyOf !== undefined) {

    if (!schema.anyOf.some((sub) => matches_schema(instance, sub, root).length === 0)) {

      errors.push("matched none of anyOf");

    }

  }

  if (schema.oneOf !== undefined) {

    const matches = schema.oneOf.filter((sub) => matches_schema(instance, sub, root).length === 0).length;
    if (matches !== 1) errors.push(`expected 1 oneOf match, got ${matches}`);

  }

  if (schema.not !== undefined && matches_schema(instance, schema.not, root).length === 0) {

    errors.push("matched forbidden not schema");

  }

  if (schema.if !== undefined) {

    if (matches_schema(instance, schema.if, root).length === 0) {

      if (schema.then !== undefined) errors.push(...matches_schema(instance, schema.then, root));

    } else if (schema.else !== undefined) {

      errors.push(...matches_schema(instance, schema.else, root));

    }

  }

  return errors;

}

function b64_json(value) {

  return Buffer.from(JSON.stringify(value), "utf8").toString("base64");

}

test("Protocol version 1.8.0 parsing and compatibility rules match Swift", () => {

  assert.equal(PROTOCOL_VERSION, "1.8.0");
  for (const ver of ["1.0.0", "1.5.0", "1.6.0", "1.7.0", "1.8.0", "1.8.9"]) {

    assert.equal(is_compatible_protocol_version(ver, "1.8.0"), true);

  }

  for (const ver of ["1.9.0", "2.0.0", "0.9.0"]) {

    assert.equal(is_compatible_protocol_version(ver, "1.8.0"), false);

  }

  assert.equal(is_compatible_protocol_version("1.7.0", "1.7.0"), true);
  assert.equal(is_compatible_protocol_version("1.8.0", "1.7.0"), false);

  for (const bad of ["01.0.0", "1.0", "1.8.0-beta.1", "+1.8.0", "1..0", "invalid"]) {

    assert.throws(() => parse_protocol_version(bad));

  }

});

test("Typed binding builders align with Swift synthesized Codable and round-trip against JSON schema", () => {

  const expected = '{"binding":{"spec":{"text":{"source":"musicTitle","style":"body","weight":"regular","color":{"primary":{}},"lineLimit":1}}}}';
  const built    = MacHooUI.boundText("musicTitle");
  assert.deepEqual(built, JSON.parse(expected));
  assert.deepEqual(validated_binding_requirements(built), { domains: ["mediaRead"], requiresMediaControl: false });

  const nodes = [

    ...binding_vocabularies.text_sources.map((src) => MacHooUI.boundText(src)),
    ...binding_vocabularies.image_sources.map((src) => MacHooUI.boundImage(src)),
    ...binding_vocabularies.symbol_sources.map((src) => MacHooUI.boundSymbol(src)),
    ...binding_vocabularies.progress_sources.map((src) => MacHooUI.boundProgress(src)),
    ...binding_vocabularies.list_sources.map((src) => MacHooUI.boundList(src)),
    ...binding_vocabularies.native_actions.map((cmd) => MacHooUI.boundAction(cmd, "Control")),
    ...binding_vocabularies.native_toggles.map((ctrl) => MacHooUI.boundToggle(ctrl, "Toggle")),
    ...binding_vocabularies.simple_conditions.map((cond) => MacHooUI.boundWhen(cond, MacHooUI.divider())),

  ];
  for (const domain of binding_vocabularies.binding_domains) {

    for (const state of binding_vocabularies.binding_statuses) {

      nodes.push(MacHooUI.boundWhen(MacHooUI.statusCondition(domain, state), MacHooUI.divider()));

    }

  }

  for (const node of nodes) {

    const decoded = JSON.parse(JSON.stringify(node));
    assert.deepEqual(decoded, node);
    const reqs = validated_binding_requirements(decoded);
    assert.equal(reqs.domains.length, 1);

    const envelope = {

      protocolVersion: "1.8.0",
      requestID:       "req-rt",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "surface.upsert",
      payload:         {

        pluginID:           "dev.machoo.example.bindings",
        surfaceID:          "panel",
        kind:               "expandedPanel",
        title:              "Bindings",
        cameraCutoutLayout: "belowCamera",
        acceptsFileDrops:   false,
        acceptedFileTypes:  [],
        node:               decoded,
        metadata:           {},

      },

    };
    assert.deepEqual(matches_schema(envelope, __wire_schema), []);

  }

});

test("Cross-branch requirements and atomic keyed patching match Swift semantics", () => {

  const song = MacHooUI.vstack([

    MacHooUI.boundImage("musicArtwork"),
    MacHooUI.boundText("musicTitle", { style: "headline" }),
    MacHooUI.boundProgress("playback"),
    MacHooUI.boundTint(
      "favorite",
      MacHooUI.boundEnabled("playing", MacHooUI.boundAction("playPause", "Play or pause")),
      { active: "positive" }
    ),

  ]);
  const tree = MacHooUI.boundWhen("charging", MacHooUI.keyed("location", MacHooUI.boundText("weatherLocation")), {

    alternate: MacHooUI.keyed("transport", song),

  });
  const reqs = MacHooUI.validatedBindingRequirements(tree);
  assert.deepEqual(reqs.domains, ["mediaRead", "systemEvents", "weather"]);
  assert.equal(reqs.requiresMediaControl, true);

  const replaced = apply_patches(tree, [

    ["location", MacHooUI.boundText("cpuPercentage")],
    ["transport", MacHooUI.boundImage("activeAppIcon")],

  ]);
  const updated = validated_binding_requirements(replaced);
  assert.deepEqual(updated.domains, ["activeApp", "systemEvents", "systemStats"]);
  assert.equal(updated.requiresMediaControl, false);

  const stripped = MacHooUI.applyPatches(tree, [

    { targetNodeID: "location", replacement: MacHooUI.keyed("location", MacHooUI.boundText("memoryPercentage")) },

  ]);
  assert.deepEqual(stripped.binding.content.keyed.child, MacHooUI.boundText("memoryPercentage"));

  assert.throws(() => MacHooUI.applyPatches(tree, [["transport", MacHooUI.keyed("location", MacHooUI.divider())]]));

});

test("Negative binding validation enforces Swift bounds, UTF-8 byte caps, and virtual row budget", () => {

  const row = MacHooUI.boundList("devices", { limit: 16 });
  validate_node(MacHooUI.vstack(Array.from({ length: 7 }, () => row)));

  const invalid_nodes = [

    { binding: { spec: { when: { condition: { charging: {} } } } } },
    { binding: { spec: { enabled: { condition: { playing: {} } } }, content: MacHooUI.divider(), alternate: MacHooUI.divider() } },
    { binding: { spec: { list: { source: "calendar", limit: 0 } } } },
    { binding: { spec: { list: { source: "queue", limit: 17 } } } },
    { binding: { spec: { action: { command: "playPause", title: "   " } } } },
    { binding: { spec: { action: { command: "openURL", title: "Open" } } } },
    { binding: { spec: { toggle: { control: "shuffle", title: "é".repeat(65) } } } },
    { binding: { spec: { progress: { source: "cpu", color: { accent: {} } } }, content: MacHooUI.divider() } },
    { binding: { spec: { symbol: { source: "weather", size: Number.NaN, color: { primary: {} } } } } },
    { binding: { spec: { symbol: { source: "battery", size: 16, color: { custom: { hex: "yellow" } } } } } },
    { binding: { spec: { image: { source: "activeAppIcon", size: Number.POSITIVE_INFINITY, cornerRadius: 8 } } } },
    { binding: { spec: { image: { source: "musicArtwork", size: 48, cornerRadius: -1 } } } },
    { binding: { spec: { text: { source: "musicTitle", style: "body", weight: "regular", color: { primary: {} }, lineLimit: 0 } } } },
    { binding: { spec: { text: { source: "musicArtist", style: "body", weight: "regular", color: { primary: {} }, lineLimit: 21 } } } },
    { binding: { spec: { tint: { condition: { playing: {} }, active: { custom: { hex: "red" } }, inactive: { secondary: {} } } }, content: MacHooUI.divider() } },
    MacHooUI.vstack(Array.from({ length: 8 }, () => row)),
    {
      binding: {
        spec:      { when: { condition: { favorite: {} } } },
        content:   MacHooUI.keyed("k", MacHooUI.divider()),
        alternate: MacHooUI.keyed("k", MacHooUI.divider()),
      },
    },
    { binding: { spec: { progress: { source: "cpu", color: "accent" } } } },
    { binding: { spec: { when: { condition: { eval: { expr: "1+1" } } } }, content: MacHooUI.divider() } },

  ];

  for (const bad of invalid_nodes) {

    assert.throws(() => validate_node(bad), `Expected rejection for ${JSON.stringify(bad)}`);

  }

  assert.throws(() => MacHooUI.boundAction("openURL", "Open"));
  assert.throws(() => MacHooUI.boundToggle("shuffle", "é".repeat(65)));
  assert.throws(() => MacHooUI.customColor("#123"));
  assert.throws(() => MacHooUI.colorToken("notAColor"));
  assert.throws(() => MacHooUI.condition("notACondition"));
  assert.throws(() => MacHooUI.statusCondition("unknownDomain", "available"));

});

test("Legacy protocol versions gate wire 1.8 binding and wire 1.7 presentation nodes", () => {

  const bound = MacHooUI.boundText("musicTitle");
  validate_node(bound, { protocolVersion: "1.8.0" });
  assert.throws(() => validate_node(bound, { protocolVersion: "1.7.0" }));
  assert.throws(() => validate_node(bound, { protocolVersion: "1.6.0" }));

  const pres = MacHooUI.presentation(MacHooUI.timedLyrics([], 50, 4), { lyricLines: 2 });
  validate_node(pres, { protocolVersion: "1.7.0" });
  validate_node(pres, { protocolVersion: "1.8.0" });
  assert.throws(() => validate_node(pres, { protocolVersion: "1.6.0" }));

});

test("Battery events preserve adapter state and omit unknown legacy fields", () => {

  const legacy = { percentage: 80, isCharging: false, isLowPowerMode: false };
  for (const value of [
    legacy,
    { ...legacy, isPlugged: true, chargeFraction: 0.803 },
    { ...legacy, isPlugged: false, timeRemainingSeconds: 1800 },
  ]) {

    const data = Buffer.from(JSON.stringify(value)).toString("base64");
    assert.deepEqual(decode_host_event_data({ kind: "batteryChanged", data }), value);

  }

});

test("Optional permission reporting keeps null grants unknown and handles narrow handoff", () => {

  const report = create_permission_report(["ipc", "systemEvents", "mediaControl", "surfaceOverride"]);
  assert.equal(report.granted, null);
  assert.equal(report.status("systemEvents"), "unknown");
  assert.equal(report.status("mediaRead"), "unknown");
  assert.equal(report.status("weather"), "undeclared");
  assert.equal(report.permits_player_handoff, false);
  assert.equal(is_host_event_allowed("batteryChanged", null), true);
  assert.equal(normalize_host_event_kind("weatherChanged"), "weather");
  assert.equal(normalize_wire_error_code("futureError"), "unknown");

  const effective = report.apply_wire_update({

    granted: ["ipc", "mediaRead", "floatingMediaPlayer", "futurePermissionV3"],

  });
  assert.deepEqual(Array.from(effective).sort(), ["ipc", "mediaRead"]);
  assert.equal(report.status("mediaRead"), "granted");
  assert.equal(report.status("systemEvents"), "denied");
  assert.equal(report.status("surfaceOverride"), "denied");
  assert.equal(report.permits_player_handoff, true);
  assert.equal(is_host_event_allowed("batteryChanged", report.granted), false);
  assert.equal(is_host_event_allowed("mediaPlayback", report.granted), true);

  report.apply_wire_update({ granted: Array.from({ length: 129 }, () => "ipc") });
  assert.equal(report.granted.size, 0);
  assert.equal(report.status("ipc"), "denied");
  assert.equal(report.permits_player_handoff, false);

  report.reset();
  assert.equal(report.granted, null);
  assert.equal(report.status("ipc"), "unknown");

  assert.deepEqual(
    default_additional_events(["ipc", "systemEvents", "vpn"]),
    ["permissionsChanged", "capsLockChanged", "vpnChanged"]
  );

});

test("JSON Schema accepts valid 1.5-1.8 wire envelopes and rejects malformed payloads", () => {

  function check_patterns_and_refs(node) {

    if (Array.isArray(node)) {

      for (const item of node) check_patterns_and_refs(item);

      return;

    }

    if (typeof node === "object" && node !== null) {

      if (typeof node.$ref === "string") resolve_ref(__wire_schema, node.$ref);
      if (typeof node.pattern === "string") new RegExp(node.pattern);
      for (const val of Object.values(node)) check_patterns_and_refs(val);

    }

  }

  check_patterns_and_refs(__wire_schema);

  const valid_envelopes = [

    {
      protocolVersion: "1.5.0",
      requestID:       "hs-legacy",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "handshake",
      payload:         {
        pluginID:             "dev.machoo.example.legacy",
        clientName:           "Legacy",
        clientVersion:        "1.0.0",
        requestedPermissions: ["ipc"],
      },
    },
    {
      protocolVersion: "1.8.0",
      requestID:       "hs-modern",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "handshake",
      payload:         {
        pluginID:              "dev.machoo.example.modern",
        clientName:            "Modern",
        clientVersion:         "2.2.0-beta.1",
        requestedPermissions:  ["ipc", "mediaRead", "systemEvents"],
        additionalEvents:      ["permissionsChanged", "capsLockChanged"],
        reloadGeneration:      2,
        predecessorGeneration: 1,
        developmentSession:    "11111111-2222-3333-4444-555555555555",
      },
    },
    {
      protocolVersion: "1.6.0",
      requestID:       "cap-resp-1",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "capability.response",
      payload:         {
        inReplyTo:   "req-1",
        pluginID:    "dev.machoo.example.modern",
        accepted:    true,
        payloadJSON: '{"ok":true}',
      },
    },
    {
      protocolVersion: "1.7.0",
      requestID:       "evt-weather",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "host.event",
      payload:         { kind: "weatherChanged", data: b64_json(null) },
    },

  ];

  for (const env of valid_envelopes) {

    assert.deepEqual(matches_schema(env, __wire_schema), []);

  }

  validate_handshake_payload(valid_envelopes[1].payload);

  const invalid_envelopes = [

    {
      protocolVersion: "01.8.0",
      requestID:       "bad-ver",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "ack",
      payload:         { inReplyTo: "x", accepted: true },
    },
    {
      protocolVersion: "1.8.0",
      requestID:       "bad-hs",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "handshake",
      payload:         {
        pluginID:              "dev.machoo.example.modern",
        clientName:            "Bad",
        clientVersion:         "1.0.0",
        requestedPermissions:  ["ipc"],
        predecessorGeneration: 1,
      },
    },
    {
      protocolVersion: "1.8.0",
      requestID:       "bad-action",
      sentAt:          "2026-01-01T00:00:00Z",
      type:            "surface.upsert",
      payload:         {
        pluginID:           "dev.machoo.example.modern",
        surfaceID:          "p",
        kind:               "expandedPanel",
        title:              "Bad",
        cameraCutoutLayout: "belowCamera",
        acceptsFileDrops:   false,
        acceptedFileTypes:  [],
        node:               { binding: { spec: { action: { command: "openURL", title: "Open" } } } },
        metadata:           {},
      },
    },

  ];

  for (const env of invalid_envelopes) {

    assert.notEqual(matches_schema(env, __wire_schema).length, 0);

  }

  assert.throws(() => validate_handshake_payload(invalid_envelopes[1].payload));

});

test("MacHooClient handles modern permissionsChanged, legacy 1.7 host, and incompatible future host", async () => {

  // 1) Modern 1.8.0 host interleaving permissionsChanged, weatherChanged, and denied batteryChanged before ack.
  const tmp_modern  = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-18-"));
  const sock_modern = path.join(tmp_modern, "host.sock");
  const received    = [];

  const modern_server = net.createServer((conn) => {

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

        if (frame.type === "handshake") {

          const frames = [

            {
              protocolVersion: "1.8.0",
              requestID:       "evt-1",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "host.event",
              payload:         {
                kind:           "permissionsChanged",
                targetPluginID: frame.payload.pluginID,
                data:           b64_json({ granted: ["ipc", "mediaRead", "weather", "futureGrant"] }),
              },
            },
            {
              protocolVersion: "1.8.0",
              requestID:       "evt-2",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "host.event",
              payload:         {
                kind: "weatherChanged",
                data: b64_json({ locationName: "Sample", temperatureCelsius: 22 }),
              },
            },
            {
              protocolVersion: "1.8.0",
              requestID:       "evt-3",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "host.event",
              payload:         {
                kind: "batteryChanged",
                data: b64_json({ percentage: 45, isCharging: false }),
              },
            },
            {
              protocolVersion: "1.8.0",
              requestID:       "ack-hs",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "ack",
              payload:         { inReplyTo: frame.requestID, accepted: true, message: "connected" },
            },

          ];
          for (const out of frames) conn.write(JSON.stringify(out) + "\n");

        } else if (frame.type === "capability.request") {

          conn.write(
            JSON.stringify({
              protocolVersion: "1.8.0",
              requestID:       "cap-1",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "capability.response",
              payload:         {
                inReplyTo:   frame.requestID,
                pluginID:    frame.payload.pluginID,
                accepted:    true,
                payloadJSON: '{"ok":true}',
              },
            }) + "\n"
          );

        } else {

          conn.write(
            JSON.stringify({
              protocolVersion: "1.8.0",
              requestID:       "ack-op",
              sentAt:          "2026-01-01T00:00:00Z",
              type:            "ack",
              payload:         { inReplyTo: frame.requestID, accepted: true },
            }) + "\n"
          );

        }

      }

    });

  });

  await new Promise((resolve) => modern_server.listen(sock_modern, resolve));
  fs.chmodSync(sock_modern, 0o600);

  const seen_events = [];
  const client = new MacHooClient({

    pluginID:          "dev.machoo.example.modern",
    clientName:        "ModernNode",
    permissions:       ["ipc", "mediaRead", "weather", "systemEvents"],
    socketPath:        sock_modern,
    reportPermissions: true,
    onEvent:           (evt) => seen_events.push(evt),

  });

  try {

    const hs = await client.connect();
    assert.equal(hs.type, "ack");
    assert.deepEqual(Array.from(client.grantedPermissions).sort(), ["ipc", "mediaRead", "weather"]);
    assert.equal(client.permissionStatus("weather"), "granted");
    assert.equal(client.permissionStatus("systemEvents"), "denied");
    assert.deepEqual(
      seen_events.map((evt) => evt.payload.kind),
      ["permissionsChanged", "weather"]
    );
    assert.equal(decode_host_event_data(seen_events[1].payload).temperatureCelsius, 22);

    const up = await client.upsertSurface({

      surfaceID: "now",
      kind:      "expandedPanel",
      title:     "Now Playing",
      node:      MacHooUI.boundWhen("playing", MacHooUI.boundText("musicTitle"), { alternate: MacHooUI.text("Idle") }),

    });
    assert.equal(up.type, "ack");

    const cap = await client.capabilityRequest("window.active");
    assert.equal(cap.type, "capability.response");

  } finally {

    client.close();
    await new Promise((resolve) => modern_server.close(resolve));
    fs.rmSync(tmp_modern, { recursive: true, force: true });

  }

  assert.equal(client.grantedPermissions, null);
  assert.equal(client.permissionStatus("weather"), "inactive");
  assert.equal(received[0].protocolVersion, "1.8.0");
  assert.deepEqual(received[0].payload.additionalEvents, ["permissionsChanged", "capsLockChanged"]);

  // 2) Legacy 1.7.0 host omits permission reporting (null grants remain unknown).
  const tmp_legacy  = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-17-"));
  const sock_legacy = path.join(tmp_legacy, "legacy.sock");
  const legacy_recv = [];

  const legacy_server = net.createServer((conn) => {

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
        legacy_recv.push(frame);
        conn.write(
          JSON.stringify({
            protocolVersion: "1.7.0",
            requestID:       "ack-17",
            sentAt:          "2026-01-01T00:00:00Z",
            type:            "ack",
            payload:         { inReplyTo: frame.requestID, accepted: true },
          }) + "\n"
        );

      }

    });

  });

  await new Promise((resolve) => legacy_server.listen(sock_legacy, resolve));
  fs.chmodSync(sock_legacy, 0o600);

  const legacy_client = new MacHooClient({

    pluginID:        "dev.machoo.example.legacy",
    clientName:      "LegacyNode",
    permissions:     ["ipc", "expandedPanel"],
    socketPath:      sock_legacy,
    protocolVersion: "1.7.0",

  });

  try {

    const hs = await legacy_client.connect();
    assert.equal(hs.type, "ack");
    assert.equal(legacy_client.grantedPermissions, null);
    assert.equal(legacy_client.permissionStatus("expandedPanel"), "unknown");

    await assert.rejects(() => legacy_client.upsertSurface({

      surfaceID: "p",
      kind:      "expandedPanel",
      title:     "Bad",
      node:      MacHooUI.boundText("musicTitle"),

    }));

    const ok = await legacy_client.upsertSurface({

      surfaceID: "p",
      kind:      "expandedPanel",
      title:     "Legacy",
      node:      MacHooUI.presentation(MacHooUI.timedLyrics([], 50, 4), { lyricLines: 2 }),

    });
    assert.equal(ok.type, "ack");

  } finally {

    legacy_client.close();
    await new Promise((resolve) => legacy_server.close(resolve));
    fs.rmSync(tmp_legacy, { recursive: true, force: true });

  }

  assert.equal(legacy_recv[0].protocolVersion, "1.7.0");
  assert.equal("additionalEvents" in legacy_recv[0].payload, false);

  // 3) Future incompatible major version 2.0.0 is rejected on connect.
  const tmp_future  = fs.mkdtempSync(path.join(os.tmpdir(), "mh-ts-20-"));
  const sock_future = path.join(tmp_future, "future.sock");
  const future_server = net.createServer((conn) => {

    conn.setEncoding("utf8");
    conn.once("data", (chunk) => {

      const frame = JSON.parse(chunk.trim());
      conn.write(
        JSON.stringify({
          protocolVersion: "2.0.0",
          requestID:       "ack-future",
          sentAt:          "2026-01-01T00:00:00Z",
          type:            "ack",
          payload:         { inReplyTo: frame.requestID, accepted: true },
        }) + "\n"
      );

    });

  });

  await new Promise((resolve) => future_server.listen(sock_future, resolve));
  fs.chmodSync(sock_future, 0o600);

  const future_client = new MacHooClient({

    pluginID:   "dev.machoo.example.future",
    clientName: "FutureNode",
    socketPath: sock_future,

  });

  try {

    await assert.rejects(() => future_client.connect(), /Unsupported host protocolVersion/);

  } finally {

    future_client.close();
    await new Promise((resolve) => future_server.close(resolve));
    fs.rmSync(tmp_future, { recursive: true, force: true });

  }

});
