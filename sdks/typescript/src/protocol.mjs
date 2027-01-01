const __protocol_version           = "1.8.0";
const __max_frame_bytes            = 1_048_576;
const __max_permission_grant_items = 128;

const __ascii_digits_re = /^(?:0|[1-9][0-9]*)$/;
const __semver_ext_re   = /^[0-9A-Za-z.-]+$/;
const __uuid_re         = /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/;

const __wire_message_types = Object.freeze([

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

]);

const __wire_error_codes = Object.freeze([

  "unsupportedVersion",
  "invalidPayload",
  "unauthorizedPlugin",
  "unauthorizedCapability",
  "rateLimited",
  "timeout",
  "notFound",
  "internalError",
  "unknown",

]);

const __plugin_permissions = Object.freeze([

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

]);

const __host_event_kinds = Object.freeze([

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

]);

const __surface_kinds = Object.freeze([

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

]);

const __camera_cutout_layouts = Object.freeze([

  "automatic",
  "flankCamera",
  "belowCamera",

]);

const __wire_error_code_set  = new Set(__wire_error_codes);
const __plugin_perm_set      = new Set(__plugin_permissions);
const __host_event_kind_set  = new Set(__host_event_kinds);
const __surface_kind_set     = new Set(__surface_kinds);
const __camera_layout_set    = new Set(__camera_cutout_layouts);

const __host_event_required_permission = Object.freeze({

  batteryChanged:         "systemEvents",
  capsLockChanged:        "systemEvents",
  screenLockChanged:      "systemEvents",
  displaySleepChanged:    "systemEvents",
  notificationRequest:    "notifications",
  notificationCode:       "notifications",
  outgoingTransfer:       "transfer",
  mediaPlayback:          "mediaRead",
  mediaLyrics:            "mediaLyrics",
  weather:                "weather",
  vpnChanged:             "vpn",
  networkChanged:         "network",
  driveEvent:             "drives",
  overlayChanged:         "overlay",
  clipboardChanged:       "clipboard",
  activeAppChanged:       "activeApp",
  systemStatsChanged:     "systemStats",
  calendarChanged:        "calendar",
  focusChanged:           "focus",
  audioDeviceChanged:     "audioDevice",
  urlRoute:               "urlRoutes",
  mcpToolInvoked:         "mcpTools",
  launcherQuery:          "launcher",
  devicesChanged:         "devices",
  extensionIntentInvoked: "extensionIntents",
  hotkeyTriggered:        "runShortcuts",
  permissionsChanged:     null,
  environmentChanged:     null,
  mediaCommandResult:     null,
  capabilityResponse:     null,
  extensionIntentResult:  null,
  shelfFileDropped:       null,

});

const __modern_opt_in_events = Object.freeze([

  ["systemEvents", "capsLockChanged"],
  ["vpn", "vpnChanged"],
  ["drives", "driveEvent"],
  ["network", "networkChanged"],

]);

const __handshake_allowed_keys = new Set([

  "pluginID",
  "clientName",
  "clientVersion",
  "requestedPermissions",
  "additionalEvents",
  "reloadGeneration",
  "predecessorGeneration",
  "developmentSession",

]);

export const PROTOCOL_VERSION = __protocol_version;
export const MAX_FRAME_BYTES  = __max_frame_bytes;

export const wire_vocabularies = Object.freeze({

  wire_message_types:    __wire_message_types,
  wire_error_codes:      __wire_error_codes,
  plugin_permissions:    __plugin_permissions,
  host_event_kinds:      __host_event_kinds,
  surface_kinds:         __surface_kinds,
  camera_cutout_layouts: __camera_cutout_layouts,

});

/**begin parse protocol version */
export function parse_protocol_version(raw) {

  if (typeof raw === "object" && raw !== null) {

    const { major, minor, patch } = raw;
    if (
      Number.isInteger(major)
      && Number.isInteger(minor)
      && Number.isInteger(patch)
      && major >= 0
      && minor >= 0
      && patch >= 0
    ) {

      return Object.freeze({ major, minor, patch, raw: `${major}.${minor}.${patch}` });

    }

  }

  if (typeof raw !== "string") {

    throw new TypeError("Protocol version must be a MAJOR.MINOR.PATCH string.");

  }

  const parts = raw.split(".");
  if (parts.length !== 3 || !parts.every((part) => __ascii_digits_re.test(part))) {

    throw new TypeError(`Invalid MacHooProtocolVersion string '${raw}'.`);

  }

  const major = Number(parts[0]);
  const minor = Number(parts[1]);
  const patch = Number(parts[2]);

  return Object.freeze({ major, minor, patch, raw: `${major}.${minor}.${patch}` });

}

/**begin compare protocol version */
export function compare_protocol_versions(lhs, rhs) {

  const left  = parse_protocol_version(lhs);
  const right = parse_protocol_version(rhs);

  if (left.major !== right.major) return left.major - right.major;
  if (left.minor !== right.minor) return left.minor - right.minor;

  return left.patch - right.patch;

}

/**begin check protocol version compatibility */
export function is_compatible_protocol_version(client_version, host_version = __protocol_version) {

  const client = parse_protocol_version(client_version);
  const host   = parse_protocol_version(host_version);

  return client.major === host.major && client.minor <= host.minor;

}

/**begin normalize wire error code */
export function normalize_wire_error_code(code) {

  if (typeof code !== "string" || code.length === 0) return "unknown";

  return __wire_error_code_set.has(code) ? code : "unknown";

}

/**begin normalize host event kind */
export function normalize_host_event_kind(raw) {

  if (typeof raw !== "string") {

    throw new TypeError("HostEventKind must be a string.");

  }

  const canonical = raw === "weatherChanged" ? "weather" : raw;
  if (!__host_event_kind_set.has(canonical)) {

    throw new TypeError(`Unknown HostEventKind '${raw}'.`);

  }

  return canonical;

}

/**begin check host event grant eligibility */
export function is_host_event_allowed(kind, granted) {

  const canonical = normalize_host_event_kind(kind);

  // nil grants mean the host does not report grants yet; allow events through.
  if (granted == null) return true;

  const grant_set = granted instanceof Set ? granted : new Set(granted);
  if (canonical === "hotkeyTriggered") {

    return grant_set.has("runShortcuts") || grant_set.has("shortcuts");

  }

  const required = __host_event_required_permission[canonical];
  if (required === null) return true;

  return grant_set.has(required);

}

/**begin build default additional events */
export function default_additional_events(permissions, { report_permissions = true } = {}) {

  const perm_set = new Set(permissions);
  const events   = [];

  if (report_permissions) events.push("permissionsChanged");
  for (const [permission, event_kind] of __modern_opt_in_events) {

    if (perm_set.has(permission)) events.push(event_kind);

  }

  return events;

}

/**begin validate plugin id */
export function validate_plugin_id(plugin_id) {

  if (typeof plugin_id !== "string" || plugin_id.length === 0 || plugin_id.length > 128) {

    throw new TypeError("Plugin ID must be between 1 and 128 characters.");

  }

  const segments = plugin_id.split(".");
  if (segments.length < 2) {

    throw new TypeError(`Plugin ID '${plugin_id}' must use reverse-DNS format (e.g. 'com.example.plugin').`);

  }

  for (const segment of segments) {

    if (segment.length === 0) {

      throw new TypeError(`Plugin ID '${plugin_id}' must not contain empty segments.`);

    }

    const first = segment.charCodeAt(0);
    if (!((first >= 97 && first <= 122) || (first >= 48 && first <= 57))) {

      throw new TypeError(`Each segment of plugin ID '${plugin_id}' must start with a lowercase ASCII letter or digit.`);

    }

    if (segment.endsWith("-")) {

      throw new TypeError(`Segments in plugin ID '${plugin_id}' must not end with a hyphen.`);

    }

    for (let i = 0; i < segment.length; i += 1) {

      const code = segment.charCodeAt(i);
      if (!((code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code === 45)) {

        throw new TypeError(`Plugin ID '${plugin_id}' contains invalid character '${segment[i]}'.`);

      }

    }

  }

}

/**begin validate semver */
export function is_valid_semver(version) {

  if (typeof version !== "string" || version.length === 0) return false;

  const plus_idx = version.indexOf("+");
  const pre_part = plus_idx === -1 ? version : version.slice(0, plus_idx);
  if (plus_idx !== -1) {

    const build = version.slice(plus_idx + 1);
    if (build.length === 0 || !__semver_ext_re.test(build)) return false;

  }

  const dash_idx = pre_part.indexOf("-");
  const core     = dash_idx === -1 ? pre_part : pre_part.slice(0, dash_idx);
  if (dash_idx !== -1) {

    const pre = pre_part.slice(dash_idx + 1);
    if (pre.length === 0 || !__semver_ext_re.test(pre)) return false;

  }

  const parts = core.split(".");
  if (parts.length !== 3) return false;

  return parts.every((part) => __ascii_digits_re.test(part));

}

/**begin validate handshake payload */
export function validate_handshake_payload(payload) {

  if (typeof payload !== "object" || payload === null || Array.isArray(payload)) {

    throw new TypeError("Handshake payload must be a JSON object.");

  }

  for (const key of Object.keys(payload)) {

    if (!__handshake_allowed_keys.has(key)) {

      throw new TypeError(`Unknown handshake field '${key}'.`);

    }

  }

  validate_plugin_id(payload.pluginID);

  if (typeof payload.clientName !== "string" || payload.clientName.trim().length === 0) {

    throw new TypeError("Handshake clientName must not be empty.");

  }

  if (typeof payload.clientVersion !== "string" || !is_valid_semver(payload.clientVersion)) {

    throw new TypeError(`Handshake clientVersion '${payload.clientVersion}' must follow semantic versioning.`);

  }

  if (
    !Array.isArray(payload.requestedPermissions)
    || !payload.requestedPermissions.every((item) => typeof item === "string" && __plugin_perm_set.has(item))
  ) {

    throw new TypeError("Handshake requestedPermissions must be an array of known PluginPermission values.");

  }

  if (payload.additionalEvents !== undefined && payload.additionalEvents !== null) {

    if (
      !Array.isArray(payload.additionalEvents)
      || !payload.additionalEvents.every((item) => typeof item === "string" && __host_event_kind_set.has(item))
    ) {

      throw new TypeError("Handshake additionalEvents must be an array of canonical HostEventKind values.");

    }

  }

  const generation  = payload.reloadGeneration;
  const predecessor = payload.predecessorGeneration;
  const dev_session = payload.developmentSession;

  if (generation !== undefined && generation !== null) {

    if (!Number.isInteger(generation) || generation <= 0) {

      throw new TypeError("Invalid reloadGeneration: must be a positive integer.");

    }

    if (predecessor !== undefined && predecessor !== null) {

      if (!Number.isInteger(predecessor) || predecessor <= 0 || predecessor >= generation) {

        throw new TypeError("Invalid predecessorGeneration: must be positive and < reloadGeneration.");

      }

    }

    if (dev_session !== undefined && dev_session !== null) {

      if (typeof dev_session !== "string" || !__uuid_re.test(dev_session)) {

        throw new TypeError("Handshake developmentSession must be a valid UUID string.");

      }

    }

  } else if (
    (predecessor !== undefined && predecessor !== null)
    || (dev_session !== undefined && dev_session !== null)
  ) {

    throw new TypeError("Reload metadata requires reloadGeneration.");

  }

}

/**begin decode host event data */
export function decode_host_event_data(event_payload) {

  if (typeof event_payload !== "object" || event_payload === null || Array.isArray(event_payload)) {

    throw new TypeError("HostEventPayload must be an object.");

  }

  const raw_data = event_payload.data;
  if (typeof raw_data !== "string") {

    throw new TypeError("HostEventPayload.data must be a base64 string.");

  }

  if (raw_data.length > Math.ceil(__max_frame_bytes / 3) * 4 + 16) {

    throw new TypeError("HostEventPayload.data exceeds frame limit.");

  }

  if (raw_data.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(raw_data)) {

    throw new TypeError("HostEventPayload.data is not valid base64.");

  }

  const bytes = Buffer.from(raw_data, "base64");
  if (bytes.length > __max_frame_bytes) {

    throw new TypeError("Decoded HostEventPayload.data exceeds frame limit.");

  }

  return JSON.parse(bytes.toString("utf8"));

}

/**begin create permission report */
export function create_permission_report(declared_permissions, { active = true } = {}) {

  const declared           = new Set(declared_permissions);
  const effective_declared = new Set(declared);
  if (effective_declared.has("mediaControl")) effective_declared.add("mediaRead");

  let granted                = null;
  let permits_player_handoff = false;
  let is_active              = active;

  function status(permission) {

    if (!is_active) return "inactive";
    if (!effective_declared.has(permission)) return "undeclared";
    if (granted === null) return "unknown";

    return granted.has(permission) ? "granted" : "denied";

  }

  return {

    get declared() {

      return new Set(declared);

    },
    get granted() {

      return granted === null ? null : new Set(granted);

    },
    get active() {

      return is_active;

    },
    set active(value) {

      is_active = Boolean(value);

    },
    get permits_player_handoff() {

      if (!is_active || !declared.has("surfaceOverride")) return false;
      if (status("surfaceOverride") === "granted") return true;

      return permits_player_handoff && status("mediaRead") === "granted";

    },
    status,
    apply_wire_update(update) {

      if (typeof update !== "object" || update === null || Array.isArray(update)) {

        granted                = new Set();
        permits_player_handoff = false;

        return new Set();

      }

      const raw_granted = update.granted;
      if (
        !Array.isArray(raw_granted)
        || raw_granted.length > __max_permission_grant_items
        || !raw_granted.every((item) => typeof item === "string")
      ) {

        granted                = new Set();
        permits_player_handoff = false;

        return new Set();

      }

      const next = new Set();
      for (const item of raw_granted) {

        if (__plugin_perm_set.has(item) && effective_declared.has(item)) next.add(item);

      }

      granted                = next;
      permits_player_handoff = declared.has("surfaceOverride") && raw_granted.includes("floatingMediaPlayer");

      return new Set(next);

    },
    reset() {

      granted                = null;
      permits_player_handoff = false;

    },

  };

}

/**begin check surface kind */
export function is_valid_surface_kind(kind) {

  return typeof kind === "string" && __surface_kind_set.has(kind);

}

/**begin check camera cutout layout */
export function is_valid_camera_cutout_layout(layout) {

  return typeof layout === "string" && __camera_layout_set.has(layout);

}
