import { compare_protocol_versions, parse_protocol_version } from "./protocol.mjs";

const __max_depth                = 12;
const __max_nodes                = 128;
const __max_text_length          = 1_024;
const __max_markdown_length      = 2_048;
const __max_identifier_length    = 128;
const __max_image_bytes          = 262_144;
const __max_backdrop_bytes       = 65_536;
const __max_sparkline_samples    = 64;
const __max_waveform_bars        = 48;
const __max_activity_rings       = 4;
const __max_grid_columns         = 6;
const __max_picker_options       = 32;
const __max_patches_per_batch    = 32;
const __max_lyric_lines          = 400;
const __max_words_per_lyric_line = 64;
const __max_context_menu_items   = 16;
const __min_numeric_value        = -1_000_000_000;
const __max_numeric_value        = 1_000_000_000;
const __min_numeric_span         = 1e-6;

const __wire_1_7 = parse_protocol_version("1.7.0");
const __wire_1_8 = parse_protocol_version("1.8.0");

const __color_tokens = Object.freeze([

  "primary",
  "secondary",
  "tertiary",
  "accent",
  "positive",
  "warning",
  "destructive",
  "info",

]);

const __font_styles = Object.freeze([

  "title",
  "headline",
  "subheadline",
  "body",
  "caption",
  "monospaced",
  "monospacedDigit",

]);

const __font_weights        = Object.freeze(["regular", "medium", "semibold"]);
const __stack_alignments    = Object.freeze(["leading", "center", "trailing", "top", "bottom"]);
const __axes                = Object.freeze(["horizontal", "vertical"]);
const __action_roles        = Object.freeze(["standard", "primary", "destructive"]);
const __timer_styles        = Object.freeze(["timer", "relative", "offset"]);
const __transition_hints    = Object.freeze(["none", "smooth", "numericText", "crossfade", "cardSlide"]);
const __date_components     = Object.freeze(["date", "time", "dateAndTime"]);
const __presentation_dialog = Object.freeze(["popover", "alert"]);

const __binding_domains = Object.freeze([

  "mediaRead",
  "systemEvents",
  "activeApp",
  "weather",
  "devices",
  "calendar",
  "systemStats",

]);

const __binding_statuses = Object.freeze(["loading", "available", "empty", "failed"]);

const __text_sources = Object.freeze([

  "musicTitle",
  "musicArtist",
  "musicAlbum",
  "batteryPercentage",
  "activeAppName",
  "weatherLocation",
  "weatherCondition",
  "temperatureCelsius",
  "temperatureFahrenheit",
  "cpuPercentage",
  "memoryPercentage",

]);

const __image_sources     = Object.freeze(["musicArtwork", "activeAppIcon"]);
const __symbol_sources    = Object.freeze(["playPause", "battery", "weather"]);
const __progress_sources  = Object.freeze(["playback", "battery", "cpu", "memory"]);
const __list_sources      = Object.freeze(["queue", "devices", "calendar"]);
const __native_actions    = Object.freeze(["playPause", "nextTrack", "previousTrack"]);
const __native_toggles    = Object.freeze(["favorite", "shuffle"]);
const __simple_conditions = Object.freeze([

  "playing",
  "favorite",
  "shuffled",
  "charging",
  "lowPowerMode",
  "capsLock",
  "fullScreen",

]);

const __color_token_set      = new Set(__color_tokens);
const __font_style_set       = new Set(__font_styles);
const __font_weight_set      = new Set(__font_weights);
const __stack_alignment_set  = new Set(__stack_alignments);
const __axis_set             = new Set(__axes);
const __action_role_set      = new Set(__action_roles);
const __timer_style_set      = new Set(__timer_styles);
const __transition_hint_set  = new Set(__transition_hints);
const __date_component_set   = new Set(__date_components);
const __dialog_set           = new Set(__presentation_dialog);
const __binding_domain_set   = new Set(__binding_domains);
const __binding_status_set   = new Set(__binding_statuses);
const __text_source_set      = new Set(__text_sources);
const __image_source_set     = new Set(__image_sources);
const __symbol_source_set    = new Set(__symbol_sources);
const __progress_source_set  = new Set(__progress_sources);
const __list_source_set      = new Set(__list_sources);
const __native_action_set    = new Set(__native_actions);
const __native_toggle_set    = new Set(__native_toggles);
const __simple_condition_set = new Set(__simple_conditions);
const __leaf_binding_specs   = new Set(["text", "image", "symbol", "progress", "list", "action", "toggle"]);
const __mod_binding_specs    = new Set(["enabled", "tint"]);
const __safe_url_schemes     = new Set(["https:", "http:", "mailto:", "machoo:"]);

const __text_source_domains = Object.freeze({

  musicTitle:            "mediaRead",
  musicArtist:           "mediaRead",
  musicAlbum:            "mediaRead",
  batteryPercentage:     "systemEvents",
  activeAppName:         "activeApp",
  weatherLocation:       "weather",
  weatherCondition:      "weather",
  temperatureCelsius:    "weather",
  temperatureFahrenheit: "weather",
  cpuPercentage:         "systemStats",
  memoryPercentage:      "systemStats",

});

const __image_source_domains = Object.freeze({

  musicArtwork:  "mediaRead",
  activeAppIcon: "activeApp",

});

const __symbol_source_domains = Object.freeze({

  playPause: "mediaRead",
  battery:   "systemEvents",
  weather:   "weather",

});

const __progress_source_domains = Object.freeze({

  playback: "mediaRead",
  battery:  "systemEvents",
  cpu:      "systemStats",
  memory:   "systemStats",

});

const __list_source_domains = Object.freeze({

  queue:    "mediaRead",
  devices:  "devices",
  calendar: "calendar",

});

const __simple_condition_domains = Object.freeze({

  playing:      "mediaRead",
  favorite:     "mediaRead",
  shuffled:     "mediaRead",
  charging:     "systemEvents",
  lowPowerMode: "systemEvents",
  capsLock:     "systemEvents",
  fullScreen:   "activeApp",

});

const __presentation_style_keys = new Set([

  "fillWidth",
  "fillHeight",
  "liquidGlass",
  "replaceSymbols",
  "compactProgress",
  "liveSpectrum",
  "lyricLines",
  "lyricSeekActionID",
  "swipeLeftActionID",
  "swipeRightActionID",
  "backdropData",
  "dialog",

]);

const __presentation_bool_keys = [

  "fillWidth",
  "fillHeight",
  "liquidGlass",
  "replaceSymbols",
  "compactProgress",
  "liveSpectrum",

];

export const ui_validation_limits = Object.freeze({

  max_depth:                __max_depth,
  max_nodes:                __max_nodes,
  max_text_length:          __max_text_length,
  max_markdown_length:      __max_markdown_length,
  max_identifier_length:    __max_identifier_length,
  max_image_bytes:          __max_image_bytes,
  max_backdrop_bytes:       __max_backdrop_bytes,
  max_sparkline_samples:    __max_sparkline_samples,
  max_waveform_bars:        __max_waveform_bars,
  max_activity_rings:       __max_activity_rings,
  max_grid_columns:         __max_grid_columns,
  max_picker_options:       __max_picker_options,
  max_patches_per_batch:    __max_patches_per_batch,
  max_lyric_lines:          __max_lyric_lines,
  max_words_per_lyric_line: __max_words_per_lyric_line,
  max_context_menu_items:   __max_context_menu_items,
  min_numeric_value:        __min_numeric_value,
  max_numeric_value:        __max_numeric_value,
  min_numeric_span:         __min_numeric_span,

});

export const binding_vocabularies = Object.freeze({

  color_tokens:      __color_tokens,
  binding_domains:   __binding_domains,
  binding_statuses:  __binding_statuses,
  text_sources:      __text_sources,
  image_sources:     __image_sources,
  symbol_sources:    __symbol_sources,
  progress_sources:  __progress_sources,
  list_sources:      __list_sources,
  native_actions:    __native_actions,
  native_toggles:    __native_toggles,
  simple_conditions: __simple_conditions,

});

function is_plain_object(value) {

  return typeof value === "object" && value !== null && !Array.isArray(value);

}

function check_exact_keys(body, required, optional, node_name) {

  const keys = Object.keys(body);
  for (const key of required) {

    if (!Object.hasOwn(body, key)) throw new TypeError(`${node_name} is missing required key '${key}'.`);

  }

  for (const key of keys) {

    if (!required.includes(key) && !optional.includes(key)) {

      throw new TypeError(`${node_name} has unknown key '${key}'.`);

    }

  }

}

function validate_finite(value, name, minimum, maximum) {

  if (typeof value !== "number" || !Number.isFinite(value) || value < minimum || value > maximum) {

    throw new TypeError(`${name} must be finite and within ${minimum}...${maximum}.`);

  }

}

function validate_int_range(value, name, minimum, maximum) {

  if (typeof value !== "number" || !Number.isInteger(value) || value < minimum || value > maximum) {

    throw new TypeError(`${name} must be an integer within ${minimum}...${maximum}.`);

  }

}

/**begin validate hex color */
export function validate_hex_color(value) {

  if (typeof value !== "string") throw new TypeError("Hex color must be a string.");

  const stripped = value.startsWith("#") ? value.slice(1) : value;
  if ((stripped.length !== 6 && stripped.length !== 8) || !/^[0-9A-Fa-f]+$/.test(stripped)) {

    throw new TypeError(`Invalid hex color '${value}'.`);

  }

}

function validate_optional_hex(value) {

  if (value !== undefined && value !== null) validate_hex_color(value);

}

/**begin validate identifier */
export function validate_identifier(value, field) {

  if (typeof value !== "string") {

    throw new TypeError(`${field} must be a non-empty single-line identifier.`);

  }

  const trimmed = value.trim();
  if (
    trimmed.length === 0
    || trimmed.length > __max_identifier_length
    || value.includes("\0")
    || value.includes("\n")
    || value.includes("\r")
  ) {

    throw new TypeError(`${field} must be a non-empty single-line identifier.`);

  }

}

function validate_bundle_id(bundle_id) {

  if (
    typeof bundle_id !== "string"
    || bundle_id.length === 0
    || bundle_id.length > 128
    || !bundle_id.includes(".")
    || bundle_id.startsWith(".")
    || bundle_id.endsWith(".")
    || bundle_id.includes("..")
    || !/^[A-Za-z0-9._-]+$/.test(bundle_id)
  ) {

    throw new TypeError(`Invalid appIcon bundleID '${bundle_id}'.`);

  }

}

function validate_safe_external_url(raw) {

  if (typeof raw !== "string") {

    throw new TypeError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.");

  }

  const trimmed = raw.trim();
  if (
    trimmed.length === 0
    || trimmed.length > 1_024
    || trimmed.includes("\0")
    || trimmed.includes("\n")
    || trimmed.includes("\r")
  ) {

    throw new TypeError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.");

  }

  let parsed;
  try {

    parsed = new URL(trimmed);

  } catch {

    throw new TypeError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.");

  }

  if (!__safe_url_schemes.has(parsed.protocol)) {

    throw new TypeError("URL must use https, http, mailto, or machoo scheme and be <= 1024 chars.");

  }

  if ((parsed.protocol === "https:" || parsed.protocol === "http:") && parsed.hostname.length === 0) {

    throw new TypeError("HTTP/HTTPS URL must include a non-empty host.");

  }

}

function validate_base64_bytes(encoded, field, max_bytes) {

  if (typeof encoded !== "string" || encoded.length === 0) {

    throw new TypeError(`${field} must decode to 1...${max_bytes} bytes.`);

  }

  if (encoded.length > Math.ceil(max_bytes / 3) * 4 + 16) {

    throw new TypeError(`${field} must decode to 1...${max_bytes} bytes.`);

  }

  if (encoded.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) {

    throw new TypeError(`${field} must decode to 1...${max_bytes} bytes.`);

  }

  const decoded = Buffer.from(encoded, "base64");
  if (decoded.length === 0 || decoded.length > max_bytes) {

    throw new TypeError(`${field} must decode to 1...${max_bytes} bytes.`);

  }

}

function validate_numeric_bounds(value, min_val, max_val, label) {

  if (
    typeof value !== "number"
    || typeof min_val !== "number"
    || typeof max_val !== "number"
    || !Number.isFinite(value)
    || !Number.isFinite(min_val)
    || !Number.isFinite(max_val)
    || min_val < __min_numeric_value
    || max_val > __max_numeric_value
    || max_val <= min_val
    || !Number.isFinite(max_val - min_val)
    || max_val - min_val < __min_numeric_span
  ) {

    throw new TypeError(`${label} requires finite bounds with max > min.`);

  }

}

function validate_picker_options(options, selected_id, control_name) {

  if (!Array.isArray(options) || options.length === 0 || options.length > __max_picker_options) {

    throw new TypeError(`${control_name} options must contain 1...${__max_picker_options} entries.`);

  }

  const seen = new Set();
  for (const option of options) {

    if (!is_plain_object(option)) throw new TypeError(`${control_name} option must be an object.`);
    check_exact_keys(option, ["id", "label"], [], `${control_name} option`);
    validate_identifier(option.id, `${control_name} option id`);
    if (typeof option.label !== "string" || option.label.length === 0 || option.label.length > 128) {

      throw new TypeError(`${control_name} option label must be 1...128 characters.`);

    }

    if (seen.has(option.id)) throw new TypeError(`Duplicate ${control_name} option id '${option.id}'.`);
    seen.add(option.id);

  }

  if (typeof selected_id !== "string" || !seen.has(selected_id)) {

    throw new TypeError(`${control_name} selectedID '${selected_id}' does not match any option.`);

  }

}

function validate_color_token(token) {

  if (!is_plain_object(token)) throw new TypeError("Color token must be a single-key Swift Codable object.");

  const keys = Object.keys(token);
  if (keys.length !== 1) throw new TypeError("Color token must be a single-key Swift Codable object.");

  const kind = keys[0];
  const body = token[kind];

  if (__color_token_set.has(kind)) {

    if (!is_plain_object(body) || Object.keys(body).length !== 0) {

      throw new TypeError(`Semantic color token '${kind}' must map to an empty object.`);

    }

    return;

  }

  if (kind === "custom") {

    if (!is_plain_object(body)) throw new TypeError("Custom color token must have exact key 'hex'.");
    check_exact_keys(body, ["hex"], [], "custom color token");
    validate_hex_color(body.hex);

    return;

  }

  throw new TypeError(`Unknown color token '${kind}'.`);

}

function validate_condition(cond) {

  if (!is_plain_object(cond)) throw new TypeError("Binding condition must be a single-key Swift Codable object.");

  const keys = Object.keys(cond);
  if (keys.length !== 1) throw new TypeError("Binding condition must be a single-key Swift Codable object.");

  const kind = keys[0];
  const body = cond[kind];

  if (__simple_condition_set.has(kind)) {

    if (!is_plain_object(body) || Object.keys(body).length !== 0) {

      throw new TypeError(`Condition '${kind}' must map to an empty object.`);

    }

    return __simple_condition_domains[kind];

  }

  if (kind === "status") {

    if (!is_plain_object(body)) throw new TypeError("Status condition must have exact keys 'domain' and 'state'.");
    check_exact_keys(body, ["domain", "state"], [], "status condition");
    if (typeof body.domain !== "string" || !__binding_domain_set.has(body.domain)) {

      throw new TypeError(`Unknown binding domain '${body.domain}'.`);

    }

    if (typeof body.state !== "string" || !__binding_status_set.has(body.state)) {

      throw new TypeError(`Unknown binding status '${body.state}'.`);

    }

    return body.domain;

  }

  throw new TypeError(`Unknown binding condition '${kind}'.`);

}

function validate_binding_spec(spec, content, alternate) {

  if (!is_plain_object(spec)) throw new TypeError("Binding spec must be a single-key Swift Codable object.");

  const keys = Object.keys(spec);
  if (keys.length !== 1) throw new TypeError("Binding spec must be a single-key Swift Codable object.");

  const kind = keys[0];
  const body = spec[kind];
  if (!is_plain_object(body)) throw new TypeError(`Binding spec '${kind}' body must be an object.`);

  if (kind === "when") {

    if (content === undefined || content === null) throw new TypeError("A conditional needs content.");

  } else if (__mod_binding_specs.has(kind)) {

    if (content === undefined || content === null || (alternate !== undefined && alternate !== null)) {

      throw new TypeError("A binding modifier requires exactly one child.");

    }

  } else if (__leaf_binding_specs.has(kind)) {

    if ((content !== undefined && content !== null) || (alternate !== undefined && alternate !== null)) {

      throw new TypeError("A binding leaf cannot contain children.");

    }

  } else {

    throw new TypeError(`Unknown binding spec '${kind}'.`);

  }

  if (kind === "text") {

    check_exact_keys(body, ["source", "style", "weight", "color", "lineLimit"], [], "binding.text");
    if (typeof body.source !== "string" || !__text_source_set.has(body.source)) {

      throw new TypeError(`Unknown text binding source '${body.source}'.`);

    }

    if (typeof body.style !== "string" || !__font_style_set.has(body.style)) {

      throw new TypeError(`Unknown font style '${body.style}'.`);

    }

    if (typeof body.weight !== "string" || !__font_weight_set.has(body.weight)) {

      throw new TypeError(`Unknown font weight '${body.weight}'.`);

    }

    validate_color_token(body.color);
    validate_int_range(body.lineLimit, "binding text lineLimit", 1, 20);

    return { domain: __text_source_domains[body.source], requires_media_control: false, virtual_rows: 0 };

  }

  if (kind === "image") {

    check_exact_keys(body, ["source", "size", "cornerRadius"], [], "binding.image");
    if (typeof body.source !== "string" || !__image_source_set.has(body.source)) {

      throw new TypeError(`Unknown image binding source '${body.source}'.`);

    }

    validate_finite(body.size, "binding image size", 1, 256);
    validate_finite(body.cornerRadius, "binding image radius", 0, 128);

    return { domain: __image_source_domains[body.source], requires_media_control: false, virtual_rows: 0 };

  }

  if (kind === "symbol") {

    check_exact_keys(body, ["source", "size", "color"], [], "binding.symbol");
    if (typeof body.source !== "string" || !__symbol_source_set.has(body.source)) {

      throw new TypeError(`Unknown symbol binding source '${body.source}'.`);

    }

    validate_finite(body.size, "binding symbol size", 1, 128);
    validate_color_token(body.color);

    return { domain: __symbol_source_domains[body.source], requires_media_control: false, virtual_rows: 0 };

  }

  if (kind === "progress") {

    check_exact_keys(body, ["source", "color"], [], "binding.progress");
    if (typeof body.source !== "string" || !__progress_source_set.has(body.source)) {

      throw new TypeError(`Unknown progress binding source '${body.source}'.`);

    }

    validate_color_token(body.color);

    return { domain: __progress_source_domains[body.source], requires_media_control: false, virtual_rows: 0 };

  }

  if (kind === "list") {

    check_exact_keys(body, ["source", "limit"], [], "binding.list");
    if (typeof body.source !== "string" || !__list_source_set.has(body.source)) {

      throw new TypeError(`Unknown list binding source '${body.source}'.`);

    }

    validate_int_range(body.limit, "binding list limit", 1, 16);

    return { domain: __list_source_domains[body.source], requires_media_control: false, virtual_rows: body.limit };

  }

  if (kind === "action") {

    check_exact_keys(body, ["command", "title"], [], "binding.action");
    if (typeof body.command !== "string" || !__native_action_set.has(body.command)) {

      throw new TypeError(`Unknown native action '${body.command}'.`);

    }

    if (
      typeof body.title !== "string"
      || body.title.trim().length === 0
      || Buffer.byteLength(body.title, "utf8") > 128
    ) {

      throw new TypeError("A native control needs a short accessible label.");

    }

    return { domain: "mediaRead", requires_media_control: true, virtual_rows: 0 };

  }

  if (kind === "toggle") {

    check_exact_keys(body, ["control", "title"], [], "binding.toggle");
    if (typeof body.control !== "string" || !__native_toggle_set.has(body.control)) {

      throw new TypeError(`Unknown native toggle '${body.control}'.`);

    }

    if (
      typeof body.title !== "string"
      || body.title.trim().length === 0
      || Buffer.byteLength(body.title, "utf8") > 128
    ) {

      throw new TypeError("A native control needs a short accessible label.");

    }

    return { domain: "mediaRead", requires_media_control: true, virtual_rows: 0 };

  }

  if (kind === "when" || kind === "enabled") {

    check_exact_keys(body, ["condition"], [], `binding.${kind}`);
    const domain = validate_condition(body.condition);

    return { domain, requires_media_control: false, virtual_rows: 0 };

  }

  if (kind === "tint") {

    check_exact_keys(body, ["condition", "active", "inactive"], [], "binding.tint");
    const domain = validate_condition(body.condition);
    validate_color_token(body.active);
    validate_color_token(body.inactive);

    return { domain, requires_media_control: false, virtual_rows: 0 };

  }

  throw new TypeError(`Unknown binding spec '${kind}'.`);

}

/**begin validate presentation style */
export function validate_presentation_style(style, detail) {

  if (!is_plain_object(style)) throw new TypeError("Presentation style must be an object.");

  for (const key of Object.keys(style)) {

    if (!__presentation_style_keys.has(key)) throw new TypeError(`Unknown presentation style key '${key}'.`);

  }

  for (const key of __presentation_bool_keys) {

    if (style[key] !== undefined && style[key] !== null && typeof style[key] !== "boolean") {

      throw new TypeError(`Presentation ${key} must be a boolean.`);

    }

  }

  const dialog = style.dialog;
  if (dialog !== undefined && dialog !== null && (typeof dialog !== "string" || !__dialog_set.has(dialog))) {

    throw new TypeError("Presentation dialog must be 'popover' or 'alert'.");

  }

  if ((dialog != null) !== (detail != null)) {

    throw new TypeError("Pair dialog and detail. Compact lyrics show one or two lines.");

  }

  if (style.lyricLines !== undefined && style.lyricLines !== null) {

    validate_int_range(style.lyricLines, "presentation lyricLines", 1, 2);

  }

  for (const key of ["lyricSeekActionID", "swipeLeftActionID", "swipeRightActionID"]) {

    if (style[key] !== undefined && style[key] !== null) {

      validate_identifier(style[key], "presentation actionID");

    }

  }

  if (style.backdropData !== undefined && style.backdropData !== null) {

    validate_base64_bytes(style.backdropData, "presentation backdropData", __max_backdrop_bytes);

  }

}

/**begin build color token */
export function build_color_token(token) {

  if (typeof token === "string") {

    if (!__color_token_set.has(token)) throw new TypeError(`Unknown semantic color token '${token}'.`);

    return { [token]: {} };

  }

  validate_color_token(token);

  return token;

}

/**begin build custom color token */
export function build_custom_color(hex) {

  validate_hex_color(hex);

  return { custom: { hex } };

}

/**begin build binding condition */
export function build_condition(cond) {

  if (typeof cond === "string") {

    if (!__simple_condition_set.has(cond)) throw new TypeError(`Unknown simple binding condition '${cond}'.`);

    return { [cond]: {} };

  }

  validate_condition(cond);

  return cond;

}

/**begin build status condition */
export function build_status_condition(domain, state) {

  const built = { status: { domain, state } };
  validate_condition(built);

  return built;

}

/**begin build binding node */
export function build_binding(spec, { content, alternate } = {}) {

  validate_binding_spec(spec, content, alternate);
  const body = { spec };
  if (content !== undefined && content !== null) body.content = content;
  if (alternate !== undefined && alternate !== null) body.alternate = alternate;
  const node = { binding: body };
  validate_node(node);

  return node;

}

/**begin validate node tree */
export function validate_node(node, { protocolVersion } = {}) {

  const target_version = protocolVersion !== undefined && protocolVersion !== null
    ? parse_protocol_version(protocolVersion)
    : null;
  const state = {

    total_nodes:            0,
    keyed_ids:              new Set(),
    domains:                new Set(),
    requires_media_control: false,
    target_version,

  };

  validate_recursive(node, 1, state);

  return {

    domains:              Array.from(state.domains).sort(),
    requiresMediaControl: state.requires_media_control,

  };

}

/**begin validated binding requirements */
export function validated_binding_requirements(node, options = {}) {

  return validate_node(node, options);

}

function validate_string_map(value, field) {

  if (!is_plain_object(value)) throw new TypeError(`${field} must be a string-to-string map.`);
  for (const val of Object.values(value)) {

    if (typeof val !== "string") throw new TypeError(`${field} must be a string-to-string map.`);

  }

}

function validate_recursive(node, depth, state) {

  if (depth > __max_depth) {

    throw new TypeError(`MacHooViewNode depth exceeded maximum of ${__max_depth}.`);

  }

  state.total_nodes += 1;
  if (state.total_nodes > __max_nodes) {

    throw new TypeError(`MacHooViewNode count exceeded maximum of ${__max_nodes}.`);

  }

  if (!is_plain_object(node)) throw new TypeError("MacHooViewNode must be a single-key Swift Codable object.");

  const keys = Object.keys(node);
  if (keys.length !== 1) throw new TypeError("MacHooViewNode must be a single-key Swift Codable object.");

  const kind = keys[0];
  const body = node[kind];
  if (!is_plain_object(body)) throw new TypeError(`MacHooViewNode '${kind}' body must be an object.`);

  if (kind === "binding") {

    if (state.target_version !== null && compare_protocol_versions(state.target_version, __wire_1_8) < 0) {

      throw new TypeError(
        `Binding node requires wire protocol 1.8.0 or newer (target is ${state.target_version.raw}).`
      );

    }

    check_exact_keys(body, ["spec"], ["content", "alternate"], "binding");
    const result = validate_binding_spec(body.spec, body.content, body.alternate);
    state.total_nodes += result.virtual_rows;
    if (state.total_nodes > __max_nodes) throw new TypeError("Bound rows exceed the shared node limit.");
    state.domains.add(result.domain);
    if (result.requires_media_control) state.requires_media_control = true;
    if (body.content !== undefined && body.content !== null) validate_recursive(body.content, depth + 1, state);
    if (body.alternate !== undefined && body.alternate !== null) validate_recursive(body.alternate, depth + 1, state);

    return;

  }

  if (kind === "vstack" || kind === "hstack") {

    check_exact_keys(body, ["spacing", "alignment", "children"], [], kind);
    validate_finite(body.spacing, "spacing", 0, 120);
    if (typeof body.alignment !== "string" || !__stack_alignment_set.has(body.alignment)) {

      throw new TypeError(`Invalid ${kind} alignment '${body.alignment}'.`);

    }

    if (!Array.isArray(body.children)) throw new TypeError(`${kind} children must be an array.`);
    for (const child of body.children) validate_recursive(child, depth + 1, state);

    return;

  }

  if (kind === "zstack") {

    check_exact_keys(body, ["alignment", "children"], [], kind);
    if (typeof body.alignment !== "string" || !__stack_alignment_set.has(body.alignment)) {

      throw new TypeError(`Invalid zstack alignment '${body.alignment}'.`);

    }

    if (!Array.isArray(body.children)) throw new TypeError("zstack children must be an array.");
    for (const child of body.children) validate_recursive(child, depth + 1, state);

    return;

  }

  if (kind === "glassCard") {

    check_exact_keys(body, ["cornerRadius", "padding", "child"], ["accentHex"], kind);
    validate_finite(body.cornerRadius, "cornerRadius", 0, 64);
    validate_finite(body.padding, "padding", 0, 64);
    validate_optional_hex(body.accentHex);
    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "cameraKeepoutRow") {

    check_exact_keys(body, [], ["leading", "centerBelowCamera", "trailing"], kind);
    for (const slot of ["leading", "centerBelowCamera", "trailing"]) {

      if (body[slot] !== undefined && body[slot] !== null) validate_recursive(body[slot], depth + 1, state);

    }

    return;

  }

  if (kind === "scroll") {

    check_exact_keys(body, ["axis", "child"], ["maxHeight"], kind);
    if (typeof body.axis !== "string" || !__axis_set.has(body.axis)) {

      throw new TypeError(`Invalid scroll axis '${body.axis}'.`);

    }

    if (body.maxHeight !== undefined && body.maxHeight !== null) {

      validate_finite(body.maxHeight, "maxHeight", 24, 1_200);

    }

    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "text") {

    check_exact_keys(body, ["value", "style", "weight"], ["colorHex", "lineLimit"], kind);
    if (typeof body.value !== "string" || body.value.length > __max_text_length) {

      throw new TypeError(`Text node exceeded ${__max_text_length} characters.`);

    }

    if (typeof body.style !== "string" || !__font_style_set.has(body.style)) {

      throw new TypeError(`Invalid text style '${body.style}'.`);

    }

    if (typeof body.weight !== "string" || !__font_weight_set.has(body.weight)) {

      throw new TypeError(`Invalid text weight '${body.weight}'.`);

    }

    validate_optional_hex(body.colorHex);
    if (body.lineLimit !== undefined && body.lineLimit !== null) {

      validate_int_range(body.lineLimit, "text lineLimit", 1, 50);

    }

    return;

  }

  if (kind === "symbol") {

    check_exact_keys(body, ["name", "size", "weight"], ["colorHex"], kind);
    validate_identifier(body.name, "symbol name");
    validate_finite(body.size, "symbol size", 6, 128);
    if (typeof body.weight !== "string" || !__font_weight_set.has(body.weight)) {

      throw new TypeError(`Invalid symbol weight '${body.weight}'.`);

    }

    validate_optional_hex(body.colorHex);

    return;

  }

  if (kind === "badge") {

    check_exact_keys(body, ["text"], ["colorHex", "symbolName"], kind);
    if (typeof body.text !== "string" || body.text.length === 0 || body.text.length > 64) {

      throw new TypeError("Badge text must be 1...64 characters.");

    }

    validate_optional_hex(body.colorHex);
    if (body.symbolName !== undefined && body.symbolName !== null) {

      validate_identifier(body.symbolName, "badge symbolName");

    }

    return;

  }

  if (kind === "progress") {

    check_exact_keys(body, ["circular"], ["value", "label", "colorHex"], kind);
    if (typeof body.circular !== "boolean") throw new TypeError("Progress circular must be a boolean.");
    if (body.value !== undefined && body.value !== null) validate_finite(body.value, "progress", 0, 1);
    if (body.label !== undefined && body.label !== null) {

      if (typeof body.label !== "string" || body.label.length > 128) {

        throw new TypeError("Progress label exceeded 128 characters.");

      }

    }

    validate_optional_hex(body.colorHex);

    return;

  }

  if (kind === "gauge") {

    check_exact_keys(body, ["value", "min", "max", "label"], ["unit", "colorHex"], kind);
    validate_numeric_bounds(body.value, body.min, body.max, "Gauge");
    if (typeof body.label !== "string" || body.label.length === 0 || body.label.length > 128) {

      throw new TypeError("Gauge label must be 1...128 characters.");

    }

    if (body.unit !== undefined && body.unit !== null) {

      if (typeof body.unit !== "string" || body.unit.length > 32) {

        throw new TypeError("Gauge unit exceeded 32 characters.");

      }

    }

    validate_optional_hex(body.colorHex);

    return;

  }

  if (kind === "sparkline") {

    check_exact_keys(body, ["samples", "height"], ["colorHex"], kind);
    if (!Array.isArray(body.samples) || body.samples.length > __max_sparkline_samples) {

      throw new TypeError(`Sparkline exceeded ${__max_sparkline_samples} samples.`);

    }

    for (const sample of body.samples) {

      if (typeof sample !== "number" || !Number.isFinite(sample)) {

        throw new TypeError("Sparkline sample must be finite.");

      }

    }

    validate_finite(body.height, "sparkline height", 8, 200);
    validate_optional_hex(body.colorHex);

    return;

  }

  if (kind === "image") {

    check_exact_keys(body, ["base64Data", "width", "height", "cornerRadius"], [], kind);
    validate_finite(body.width, "image width", 8, 512);
    validate_finite(body.height, "image height", 8, 512);
    validate_finite(body.cornerRadius, "image cornerRadius", 0, 256);
    validate_base64_bytes(body.base64Data, "image base64Data", __max_image_bytes);

    return;

  }

  if (kind === "button") {

    check_exact_keys(body, ["id", "title", "role", "parameters"], ["symbolName"], kind);
    validate_identifier(body.id, "button id");
    if (typeof body.title !== "string" || body.title.length === 0 || body.title.length > 128) {

      throw new TypeError("Button title must be 1...128 characters.");

    }

    if (body.symbolName !== undefined && body.symbolName !== null) {

      validate_identifier(body.symbolName, "button symbolName");

    }

    if (typeof body.role !== "string" || !__action_role_set.has(body.role)) {

      throw new TypeError(`Invalid button role '${body.role}'.`);

    }

    validate_string_map(body.parameters, "button parameters");

    return;

  }

  if (kind === "toggle") {

    check_exact_keys(body, ["key", "title", "isOn", "actionID"], [], kind);
    validate_identifier(body.key, "toggle key");
    validate_identifier(body.actionID, "toggle actionID");
    if (typeof body.title !== "string" || body.title.length === 0 || body.title.length > 128) {

      throw new TypeError("Toggle title must be 1...128 characters.");

    }

    if (typeof body.isOn !== "boolean") throw new TypeError("Toggle isOn must be a boolean.");

    return;

  }

  if (kind === "slider") {

    check_exact_keys(body, ["key", "value", "min", "max", "actionID"], ["title", "step"], kind);
    validate_identifier(body.key, "slider key");
    validate_identifier(body.actionID, "slider actionID");
    validate_numeric_bounds(body.value, body.min, body.max, "Slider");
    if (body.step !== undefined && body.step !== null) {

      const span = body.max - body.min;
      if (typeof body.step !== "number" || !Number.isFinite(body.step) || body.step < __min_numeric_span || body.step > span) {

        throw new TypeError("Slider step must be finite, positive, and <= range span.");

      }

    }

    if (body.title !== undefined && body.title !== null) {

      if (typeof body.title !== "string" || body.title.length > 128) {

        throw new TypeError("Slider title exceeded 128 characters.");

      }

    }

    return;

  }

  if (kind === "picker") {

    check_exact_keys(body, ["key", "title", "options", "selectedID", "actionID"], [], kind);
    validate_identifier(body.key, "picker key");
    validate_identifier(body.actionID, "picker actionID");
    if (typeof body.title !== "string" || body.title.length === 0 || body.title.length > 128) {

      throw new TypeError("Picker title must be 1...128 characters.");

    }

    validate_picker_options(body.options, body.selectedID, "Picker");

    return;

  }

  if (kind === "textField") {

    check_exact_keys(body, ["key", "placeholder", "value", "submitActionID"], [], kind);
    validate_identifier(body.key, "textField key");
    validate_identifier(body.submitActionID, "textField submitActionID");
    if (
      typeof body.placeholder !== "string"
      || body.placeholder.length > 128
      || typeof body.value !== "string"
      || body.value.length > __max_text_length
    ) {

      throw new TypeError("TextField placeholder or value exceeded limits.");

    }

    return;

  }

  if (kind === "dropZone") {

    check_exact_keys(body, ["id", "title", "acceptedTypes", "actionID"], ["subtitle"], kind);
    validate_identifier(body.id, "dropZone id");
    validate_identifier(body.actionID, "dropZone actionID");
    if (typeof body.title !== "string" || body.title.length === 0 || body.title.length > 128) {

      throw new TypeError("DropZone title must be 1...128 characters.");

    }

    if (body.subtitle !== undefined && body.subtitle !== null) {

      if (typeof body.subtitle !== "string" || body.subtitle.length > 256) {

        throw new TypeError("DropZone subtitle exceeded 256 characters.");

      }

    }

    if (
      !Array.isArray(body.acceptedTypes)
      || body.acceptedTypes.length > 32
      || !body.acceptedTypes.every((item) => typeof item === "string")
    ) {

      throw new TypeError("DropZone acceptedTypes exceeded 32 entries.");

    }

    return;

  }

  if (kind === "divider") {

    check_exact_keys(body, [], [], kind);

    return;

  }

  if (kind === "spacer") {

    check_exact_keys(body, [], ["minLength"], kind);
    if (body.minLength !== undefined && body.minLength !== null) {

      validate_finite(body.minLength, "spacer minLength", 0, 400);

    }

    return;

  }

  if (kind === "padded") {

    check_exact_keys(body, ["top", "leading", "bottom", "trailing", "child"], [], kind);
    for (const edge of ["top", "leading", "bottom", "trailing"]) {

      validate_finite(body[edge], `padding ${edge}`, 0, 128);

    }

    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "keyed") {

    check_exact_keys(body, ["id", "child"], [], kind);
    validate_identifier(body.id, "keyed node id");
    if (state.keyed_ids.has(body.id)) throw new TypeError(`Duplicate keyed node id '${body.id}' in tree.`);
    state.keyed_ids.add(body.id);
    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "liveTimer") {

    check_exact_keys(body, ["referenceEpochSeconds", "style", "countingDown", "fontStyle"], ["color"], kind);
    validate_finite(body.referenceEpochSeconds, "liveTimer referenceEpochSeconds", 946_684_800, 7_258_118_400);
    if (typeof body.style !== "string" || !__timer_style_set.has(body.style)) {

      throw new TypeError(`Invalid liveTimer style '${body.style}'.`);

    }

    if (typeof body.countingDown !== "boolean") throw new TypeError("liveTimer countingDown must be a boolean.");
    if (typeof body.fontStyle !== "string" || !__font_style_set.has(body.fontStyle)) {

      throw new TypeError(`Invalid liveTimer fontStyle '${body.fontStyle}'.`);

    }

    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);

    return;

  }

  if (kind === "waveform") {

    check_exact_keys(body, ["levels", "height"], ["color"], kind);
    if (!Array.isArray(body.levels) || body.levels.length === 0 || body.levels.length > __max_waveform_bars) {

      throw new TypeError(`Waveform levels must contain 1...${__max_waveform_bars} bars.`);

    }

    for (const level of body.levels) validate_finite(level, "waveform level", 0, 1);
    validate_finite(body.height, "waveform height", 8, 120);
    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);

    return;

  }

  if (kind === "activityRings") {

    check_exact_keys(body, ["rings", "size", "lineWidth"], [], kind);
    if (!Array.isArray(body.rings) || body.rings.length === 0 || body.rings.length > __max_activity_rings) {

      throw new TypeError(`ActivityRings must contain 1...${__max_activity_rings} rings.`);

    }

    validate_finite(body.size, "activityRings size", 16, 160);
    validate_finite(body.lineWidth, "activityRings lineWidth", 2, 16);
    for (const ring of body.rings) {

      if (!is_plain_object(ring)) throw new TypeError("Activity ring must be an object.");
      check_exact_keys(ring, ["value", "color"], ["label"], "activityRing");
      validate_finite(ring.value, "ring value", 0, 1);
      validate_color_token(ring.color);
      if (ring.label !== undefined && ring.label !== null) {

        if (typeof ring.label !== "string" || ring.label.length > 64) {

          throw new TypeError("Ring label exceeded 64 characters.");

        }

      }

    }

    return;

  }

  if (kind === "appIcon") {

    check_exact_keys(body, ["bundleID", "size", "cornerRadius"], [], kind);
    validate_bundle_id(body.bundleID);
    validate_finite(body.size, "appIcon size", 12, 96);
    validate_finite(body.cornerRadius, "appIcon cornerRadius", 0, 48);

    return;

  }

  if (kind === "filePreview") {

    check_exact_keys(body, ["path", "size", "cornerRadius"], [], kind);
    if (typeof body.path !== "string") {

      throw new TypeError("filePreview path must be an absolute path without traversal segments.");

    }

    const trimmed = body.path.trim();
    if (
      trimmed.length === 0
      || !trimmed.startsWith("/")
      || trimmed.length > 1_024
      || trimmed.includes("\0")
      || trimmed.split("/").includes("..")
    ) {

      throw new TypeError("filePreview path must be an absolute path without traversal segments.");

    }

    validate_finite(body.size, "filePreview size", 16, 128);
    validate_finite(body.cornerRadius, "filePreview cornerRadius", 0, 48);

    return;

  }

  if (kind === "grid") {

    check_exact_keys(body, ["columns", "spacing", "children"], [], kind);
    validate_int_range(body.columns, "grid columns", 1, __max_grid_columns);
    validate_finite(body.spacing, "grid spacing", 0, 64);
    if (!Array.isArray(body.children)) throw new TypeError("grid children must be an array.");
    for (const child of body.children) validate_recursive(child, depth + 1, state);

    return;

  }

  if (kind === "segmented") {

    check_exact_keys(body, ["key", "options", "selectedID", "actionID"], [], kind);
    validate_identifier(body.key, "segmented key");
    validate_identifier(body.actionID, "segmented actionID");
    validate_picker_options(body.options, body.selectedID, "Segmented");

    return;

  }

  if (kind === "disclosure") {

    check_exact_keys(body, ["id", "title", "isExpanded", "child"], ["symbolName", "actionID"], kind);
    validate_identifier(body.id, "disclosure id");
    if (typeof body.title !== "string" || body.title.trim().length === 0 || body.title.length > 128) {

      throw new TypeError("Disclosure title must be 1...128 characters.");

    }

    if (typeof body.isExpanded !== "boolean") throw new TypeError("Disclosure isExpanded must be a boolean.");
    if (body.symbolName !== undefined && body.symbolName !== null) validate_identifier(body.symbolName, "disclosure symbolName");
    if (body.actionID !== undefined && body.actionID !== null) validate_identifier(body.actionID, "disclosure actionID");
    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "secureField") {

    check_exact_keys(body, ["key", "placeholder", "submitActionID"], [], kind);
    validate_identifier(body.key, "secureField key");
    validate_identifier(body.submitActionID, "secureField submitActionID");
    if (typeof body.placeholder !== "string" || body.placeholder.length > 128) {

      throw new TypeError("SecureField placeholder exceeded 128 characters.");

    }

    return;

  }

  if (kind === "textArea") {

    check_exact_keys(body, ["key", "placeholder", "value", "maxHeight", "submitActionID"], [], kind);
    validate_identifier(body.key, "textArea key");
    validate_identifier(body.submitActionID, "textArea submitActionID");
    if (
      typeof body.placeholder !== "string"
      || body.placeholder.length > 128
      || typeof body.value !== "string"
      || body.value.length > __max_markdown_length
    ) {

      throw new TypeError("TextArea placeholder or value exceeded limits.");

    }

    validate_finite(body.maxHeight, "textArea maxHeight", 40, 360);

    return;

  }

  if (kind === "stepper") {

    check_exact_keys(body, ["key", "title", "value", "min", "max", "step", "actionID"], ["unit"], kind);
    validate_identifier(body.key, "stepper key");
    validate_identifier(body.actionID, "stepper actionID");
    if (typeof body.title !== "string" || body.title.length === 0 || body.title.length > 128) {

      throw new TypeError("Stepper title must be 1...128 characters.");

    }

    validate_numeric_bounds(body.value, body.min, body.max, "Stepper");
    const span = body.max - body.min;
    if (typeof body.step !== "number" || !Number.isFinite(body.step) || body.step < __min_numeric_span || body.step > span) {

      throw new TypeError("Stepper step must be finite, positive, and <= range span.");

    }

    if (body.unit !== undefined && body.unit !== null) {

      if (typeof body.unit !== "string" || body.unit.length > 24) {

        throw new TypeError("Stepper unit exceeded 24 characters.");

      }

    }

    return;

  }

  if (kind === "markdown") {

    check_exact_keys(body, ["text"], ["maxLines", "color"], kind);
    if (typeof body.text !== "string" || body.text.length > __max_markdown_length) {

      throw new TypeError(`Markdown text exceeded ${__max_markdown_length} characters.`);

    }

    if (body.maxLines !== undefined && body.maxLines !== null) {

      validate_int_range(body.maxLines, "markdown maxLines", 1, 100);

    }

    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);

    return;

  }

  if (kind === "copyableCode") {

    check_exact_keys(body, ["text", "masked"], ["label"], kind);
    if (typeof body.text !== "string" || body.text.length === 0 || body.text.length > 512) {

      throw new TypeError("CopyableCode text must be 1...512 characters.");

    }

    if (typeof body.masked !== "boolean") throw new TypeError("CopyableCode masked must be a boolean.");
    if (body.label !== undefined && body.label !== null) {

      if (typeof body.label !== "string" || body.label.length > 64) {

        throw new TypeError("CopyableCode label exceeded 64 characters.");

      }

    }

    return;

  }

  if (kind === "timedLyrics") {

    check_exact_keys(
      body,
      ["lines", "clockAnchorEpoch", "elapsedAtAnchor", "playbackRate", "isPlaying", "showRomanization"],
      ["accent"],
      kind
    );
    if (!Array.isArray(body.lines) || body.lines.length > __max_lyric_lines) {

      throw new TypeError(`TimedLyrics exceeded maximum of ${__max_lyric_lines} lines.`);

    }

    if (
      typeof body.clockAnchorEpoch !== "number"
      || !Number.isFinite(body.clockAnchorEpoch)
      || typeof body.elapsedAtAnchor !== "number"
      || !Number.isFinite(body.elapsedAtAnchor)
      || body.elapsedAtAnchor < 0
      || typeof body.playbackRate !== "number"
      || !Number.isFinite(body.playbackRate)
      || body.playbackRate < 0
      || body.playbackRate > 4
    ) {

      throw new TypeError("TimedLyrics clock anchor, elapsed, or playbackRate is out of bounds.");

    }

    if (typeof body.isPlaying !== "boolean" || typeof body.showRomanization !== "boolean") {

      throw new TypeError("TimedLyrics boolean flags must be booleans.");

    }

    if (body.accent !== undefined && body.accent !== null) validate_color_token(body.accent);
    const seen_lines = new Set();
    for (const line of body.lines) {

      if (!is_plain_object(line)) throw new TypeError("TimedLyrics line must be an object.");
      check_exact_keys(line, ["id", "startSeconds", "endSeconds", "text", "words"], ["romanization"], "timedLyricLine");
      validate_identifier(line.id, "timedLyrics line id");
      if (seen_lines.has(line.id)) throw new TypeError(`Duplicate timedLyrics line id '${line.id}'.`);
      seen_lines.add(line.id);
      if (
        typeof line.startSeconds !== "number"
        || typeof line.endSeconds !== "number"
        || !Number.isFinite(line.startSeconds)
        || !Number.isFinite(line.endSeconds)
        || line.startSeconds < 0
        || line.endSeconds < line.startSeconds
        || typeof line.text !== "string"
        || line.text.length > 512
        || (line.romanization != null && (typeof line.romanization !== "string" || line.romanization.length > 512))
        || !Array.isArray(line.words)
        || line.words.length > __max_words_per_lyric_line
      ) {

        throw new TypeError(`Invalid timedLyrics line '${line.id}' bounds or timing.`);

      }

      for (const word of line.words) {

        if (!is_plain_object(word)) throw new TypeError(`Invalid timedLyrics word span inside line '${line.id}'.`);
        check_exact_keys(word, ["text", "startSeconds", "endSeconds"], [], "timedLyricWord");
        if (
          typeof word.startSeconds !== "number"
          || typeof word.endSeconds !== "number"
          || !Number.isFinite(word.startSeconds)
          || !Number.isFinite(word.endSeconds)
          || word.startSeconds < 0
          || word.endSeconds < word.startSeconds
          || typeof word.text !== "string"
          || word.text.length > 128
        ) {

          throw new TypeError(`Invalid timedLyrics word span inside line '${line.id}'.`);

        }

      }

    }

    return;

  }

  if (kind === "animated") {

    check_exact_keys(body, ["hint", "child"], [], kind);
    if (typeof body.hint !== "string" || !__transition_hint_set.has(body.hint)) {

      throw new TypeError(`Invalid animated transition hint '${body.hint}'.`);

    }

    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "localizedText") {

    check_exact_keys(body, ["content", "style", "weight"], ["color", "lineLimit"], kind);
    if (!is_plain_object(body.content)) throw new TypeError("LocalizedText content must be an object.");
    check_exact_keys(body.content, ["defaultValue", "translations"], [], "localizedText.content");
    if (typeof body.content.defaultValue !== "string" || body.content.defaultValue.length > __max_text_length) {

      throw new TypeError(`Localized defaultValue exceeds ${__max_text_length} characters.`);

    }

    if (!is_plain_object(body.content.translations) || Object.keys(body.content.translations).length > 32) {

      throw new TypeError("Localized text may declare at most 32 locale translations.");

    }

    for (const [loc, val] of Object.entries(body.content.translations)) {

      if (loc.length === 0 || loc.length > 24) throw new TypeError(`Invalid localization tag '${loc}'.`);
      if (typeof val !== "string" || val.length > __max_text_length) {

        throw new TypeError(`Localized translation for '${loc}' exceeds ${__max_text_length} characters.`);

      }

    }

    if (typeof body.style !== "string" || !__font_style_set.has(body.style)) {

      throw new TypeError(`Invalid localizedText style '${body.style}'.`);

    }

    if (typeof body.weight !== "string" || !__font_weight_set.has(body.weight)) {

      throw new TypeError(`Invalid localizedText weight '${body.weight}'.`);

    }

    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);
    if (body.lineLimit !== undefined && body.lineLimit !== null) {

      validate_int_range(body.lineLimit, "localizedText lineLimit", 1, 20);

    }

    return;

  }

  if (kind === "styled") {

    check_exact_keys(
      body,
      ["opacity", "borderWidth", "clipped", "child"],
      ["minWidth", "maxWidth", "minHeight", "maxHeight", "cornerRadius", "background", "border"],
      kind
    );
    if (body.minWidth !== undefined && body.minWidth !== null) validate_finite(body.minWidth, "styled minWidth", 0, 1_200);
    if (body.maxWidth !== undefined && body.maxWidth !== null) validate_finite(body.maxWidth, "styled maxWidth", 0, 1_200);
    if (body.minWidth != null && body.maxWidth != null && body.minWidth > body.maxWidth) {

      throw new TypeError("styled minWidth must not exceed maxWidth.");

    }

    if (body.minHeight !== undefined && body.minHeight !== null) validate_finite(body.minHeight, "styled minHeight", 0, 1_200);
    if (body.maxHeight !== undefined && body.maxHeight !== null) validate_finite(body.maxHeight, "styled maxHeight", 0, 1_200);
    if (body.minHeight != null && body.maxHeight != null && body.minHeight > body.maxHeight) {

      throw new TypeError("styled minHeight must not exceed maxHeight.");

    }

    validate_finite(body.opacity, "styled opacity", 0, 1);
    if (body.cornerRadius !== undefined && body.cornerRadius !== null) {

      validate_finite(body.cornerRadius, "styled cornerRadius", 0, 256);

    }

    if (body.background !== undefined && body.background !== null) validate_color_token(body.background);
    if (body.border !== undefined && body.border !== null) validate_color_token(body.border);
    validate_finite(body.borderWidth, "styled borderWidth", 0, 12);
    if (typeof body.clipped !== "boolean") throw new TypeError("styled clipped must be a boolean.");
    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "hoverOverlay") {

    check_exact_keys(body, ["scrimOpacity", "transition", "content", "overlay"], [], kind);
    validate_finite(body.scrimOpacity, "hoverOverlay scrimOpacity", 0, 0.85);
    if (typeof body.transition !== "string" || !__transition_hint_set.has(body.transition)) {

      throw new TypeError(`Invalid hoverOverlay transition '${body.transition}'.`);

    }

    validate_recursive(body.content, depth + 1, state);
    validate_recursive(body.overlay, depth + 1, state);

    return;

  }

  if (kind === "mediaArtwork") {

    check_exact_keys(body, ["size", "cornerRadius"], ["base64Data", "motionReference"], kind);
    validate_finite(body.size, "mediaArtwork size", 16, 600);
    validate_finite(body.cornerRadius, "mediaArtwork cornerRadius", 0, 256);
    if (body.base64Data !== undefined && body.base64Data !== null && body.base64Data !== "") {

      validate_base64_bytes(body.base64Data, "mediaArtwork base64Data", __max_image_bytes);

    }

    if (body.motionReference !== undefined && body.motionReference !== null) {

      if (
        typeof body.motionReference !== "string"
        || body.motionReference.length > 1_024
        || body.motionReference.includes("\0")
        || body.motionReference.includes("\n")
        || body.motionReference.includes("\r")
      ) {

        throw new TypeError("mediaArtwork motionReference must be <= 1024 single-line characters.");

      }

    }

    return;

  }

  if (kind === "mediaProgress") {

    check_exact_keys(
      body,
      ["clockAnchorEpoch", "elapsedAtAnchor", "duration", "playbackRate", "isPlaying"],
      ["seekActionID", "color"],
      kind
    );
    if (
      typeof body.clockAnchorEpoch !== "number"
      || !Number.isFinite(body.clockAnchorEpoch)
      || typeof body.elapsedAtAnchor !== "number"
      || !Number.isFinite(body.elapsedAtAnchor)
      || body.elapsedAtAnchor < 0
      || typeof body.duration !== "number"
      || !Number.isFinite(body.duration)
      || body.duration < 0
      || body.duration > 86_400
      || typeof body.playbackRate !== "number"
      || !Number.isFinite(body.playbackRate)
      || body.playbackRate < 0
      || body.playbackRate > 4
    ) {

      throw new TypeError("mediaProgress timing parameters are out of bounds.");

    }

    if (typeof body.isPlaying !== "boolean") throw new TypeError("mediaProgress isPlaying must be a boolean.");
    if (body.seekActionID !== undefined && body.seekActionID !== null) {

      validate_identifier(body.seekActionID, "mediaProgress seekActionID");

    }

    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);

    return;

  }

  if (kind === "presentation") {

    if (state.target_version !== null && compare_protocol_versions(state.target_version, __wire_1_7) < 0) {

      throw new TypeError(
        `Presentation node requires wire protocol 1.7.0 or newer (target is ${state.target_version.raw}).`
      );

    }

    check_exact_keys(body, ["style", "child"], ["detail"], kind);
    validate_presentation_style(body.style, body.detail);
    validate_recursive(body.child, depth + 1, state);
    if (body.detail !== undefined && body.detail !== null) validate_recursive(body.detail, depth + 1, state);

    return;

  }

  if (kind === "contextMenu") {

    check_exact_keys(body, ["items", "child"], [], kind);
    if (!Array.isArray(body.items) || body.items.length === 0 || body.items.length > __max_context_menu_items) {

      throw new TypeError(`contextMenu requires 1...${__max_context_menu_items} items.`);

    }

    const seen_menu = new Set();
    for (const item of body.items) {

      if (!is_plain_object(item)) throw new TypeError("contextMenu item must be an object.");
      check_exact_keys(item, ["id", "title", "role", "actionID", "parameters"], ["symbolName"], "contextMenuItem");
      validate_identifier(item.id, "contextMenu item id");
      validate_identifier(item.actionID, "contextMenu item actionID");
      if (typeof item.title !== "string" || item.title.trim().length === 0 || item.title.length > 128) {

        throw new TypeError("contextMenu item title must be 1...128 characters.");

      }

      if (item.symbolName !== undefined && item.symbolName !== null) validate_identifier(item.symbolName, "contextMenu symbolName");
      if (typeof item.role !== "string" || !__action_role_set.has(item.role)) {

        throw new TypeError(`Invalid contextMenu item role '${item.role}'.`);

      }

      validate_string_map(item.parameters, "contextMenu item parameters");
      if (seen_menu.has(item.id)) throw new TypeError(`Duplicate contextMenu item id '${item.id}'.`);
      seen_menu.add(item.id);

    }

    validate_recursive(body.child, depth + 1, state);

    return;

  }

  if (kind === "link") {

    check_exact_keys(body, ["title", "url"], ["symbolName", "color"], kind);
    if (typeof body.title !== "string" || body.title.trim().length === 0 || body.title.length > 128) {

      throw new TypeError("Link title must be 1...128 characters.");

    }

    validate_safe_external_url(body.url);
    if (body.symbolName !== undefined && body.symbolName !== null) validate_identifier(body.symbolName, "link symbolName");
    if (body.color !== undefined && body.color !== null) validate_color_token(body.color);

    return;

  }

  if (kind === "colorPicker") {

    check_exact_keys(body, ["key", "title", "hexValue", "actionID"], [], kind);
    validate_identifier(body.key, "colorPicker key");
    validate_identifier(body.actionID, "colorPicker actionID");
    if (typeof body.title !== "string" || body.title.trim().length === 0 || body.title.length > 128) {

      throw new TypeError("ColorPicker title must be 1...128 characters.");

    }

    validate_hex_color(body.hexValue);

    return;

  }

  if (kind === "datePicker") {

    check_exact_keys(body, ["key", "title", "epochSeconds", "components", "actionID"], [], kind);
    validate_identifier(body.key, "datePicker key");
    validate_identifier(body.actionID, "datePicker actionID");
    if (typeof body.title !== "string" || body.title.trim().length === 0 || body.title.length > 128) {

      throw new TypeError("DatePicker title must be 1...128 characters.");

    }

    validate_finite(body.epochSeconds, "datePicker epochSeconds", 0, 7_258_118_400);
    if (typeof body.components !== "string" || !__date_component_set.has(body.components)) {

      throw new TypeError(`Invalid datePicker components '${body.components}'.`);

    }

    return;

  }

  throw new TypeError(`Unknown MacHooViewNode case '${kind}'.`);

}

/**begin apply keyed node patches atomically */
export function apply_patches(node, patches, options = {}) {

  if (!Array.isArray(patches) || patches.length === 0 || patches.length > __max_patches_per_batch) {

    throw new TypeError(`Patch batch must contain 1...${__max_patches_per_batch} entries.`);

  }

  const patch_map = new Map();
  for (const entry of patches) {

    let target_id;
    let replacement;
    if (Array.isArray(entry) && entry.length === 2) {

      [target_id, replacement] = entry;

    } else if (is_plain_object(entry)) {

      check_exact_keys(entry, ["targetNodeID", "replacement"], [], "patch entry");
      target_id   = entry.targetNodeID;
      replacement = entry.replacement;

    } else {

      throw new TypeError("Patch entry must be [targetNodeID, replacement] or { targetNodeID, replacement }.");

    }

    validate_identifier(target_id, "patch targetNodeID");
    validate_node(replacement, options);
    if (patch_map.has(target_id)) throw new TypeError(`Duplicate targetNodeID '${target_id}' in patch batch.`);
    patch_map.set(target_id, replacement);

  }

  const matched = new Set();
  const updated = apply_recursive(node, patch_map, matched);

  if (matched.size !== patch_map.size) {

    const missing = Array.from(patch_map.keys()).filter((id) => !matched.has(id)).sort().join(", ");
    throw new TypeError(`Patch targetNodeID not found in surface: ${missing}.`);

  }

  validate_node(updated, options);

  return updated;

}

function apply_recursive(node, patch_map, matched) {

  const kind = Object.keys(node)[0];
  const body = node[kind];

  if (kind === "binding") {

    const next = { ...body };
    if (next.content !== undefined && next.content !== null) {

      next.content = apply_recursive(next.content, patch_map, matched);

    }

    if (next.alternate !== undefined && next.alternate !== null) {

      next.alternate = apply_recursive(next.alternate, patch_map, matched);

    }

    return { binding: next };

  }

  if (kind === "keyed") {

    const node_id = body.id;
    if (patch_map.has(node_id)) {

      matched.add(node_id);
      const replacement = patch_map.get(node_id);
      if (
        is_plain_object(replacement)
        && Object.keys(replacement).length === 1
        && is_plain_object(replacement.keyed)
        && replacement.keyed.id === node_id
      ) {

        return { keyed: { id: node_id, child: replacement.keyed.child } };

      }

      return { keyed: { id: node_id, child: replacement } };

    }

    return { keyed: { id: node_id, child: apply_recursive(body.child, patch_map, matched) } };

  }

  if (kind === "vstack" || kind === "hstack" || kind === "zstack" || kind === "grid") {

    return { [kind]: { ...body, children: body.children.map((child) => apply_recursive(child, patch_map, matched)) } };

  }

  if (
    kind === "glassCard"
    || kind === "scroll"
    || kind === "padded"
    || kind === "disclosure"
    || kind === "animated"
    || kind === "styled"
    || kind === "contextMenu"
  ) {

    return { [kind]: { ...body, child: apply_recursive(body.child, patch_map, matched) } };

  }

  if (kind === "cameraKeepoutRow") {

    const next = { ...body };
    for (const slot of ["leading", "centerBelowCamera", "trailing"]) {

      if (next[slot] !== undefined && next[slot] !== null) {

        next[slot] = apply_recursive(next[slot], patch_map, matched);

      }

    }

    return { cameraKeepoutRow: next };

  }

  if (kind === "hoverOverlay") {

    return {

      hoverOverlay: {

        ...body,
        content: apply_recursive(body.content, patch_map, matched),
        overlay: apply_recursive(body.overlay, patch_map, matched),

      },

    };

  }

  if (kind === "presentation") {

    const next = { ...body, child: apply_recursive(body.child, patch_map, matched) };
    if (next.detail !== undefined && next.detail !== null) {

      next.detail = apply_recursive(next.detail, patch_map, matched);

    }

    return { presentation: next };

  }

  return node;

}
