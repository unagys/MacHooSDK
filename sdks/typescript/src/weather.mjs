import { create_permission_report, decode_host_event_data, normalize_host_event_kind } from "./protocol.mjs";

function timestamp(value) {

  const iso = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,3})?(?:Z|[+-]\d\d:\d\d)$/;
  if (typeof value !== "string" || !iso.test(value)) throw new TypeError("Expected an ISO 8601 timestamp.");

  // Date.parse can silently roll invalid days into the next month.
  const local = value.slice(0, 19);
  const epoch = Date.parse(value);
  if (!Number.isFinite(epoch) || new Date(local + "Z").toISOString().slice(0, 19) !== local) {

    throw new TypeError("Invalid ISO 8601 timestamp.");

  }
  return epoch;

}

/** Read freshness at the point of use. Expiry never schedules a timer or mutates the observation. */
export function fresh_weather_forecast(sample, at = new Date()) {

  const forecast = sample?.forecast ?? null;
  if (!forecast?.expiresAt) return forecast;
  return at.getTime() < Date.parse(forecast.expiresAt) ? forecast : null;

}

function range(low, high, integer = false) {

  return (v) => Number.isFinite(v) && low <= v && v <= high && (!integer || Number.isInteger(v));

}

function date(value) {

  const epoch = timestamp(value);
  return 0 <= epoch && epoch <= 7_258_118_400_000;

}

function label(value, limit) {

  return typeof value === "string" && Buffer.byteLength(value) <= limit
    && value.trim().length > 0 && !/[\x00-\x1f\x7f-\x9f]/.test(value);

}

function time_zone(value) {

  if (typeof value !== "string" || !/^[A-Za-z][A-Za-z0-9_+/-]{0,127}$/.test(value)) return false;
  // Intl also accepts bare offsets. Only named zones may reach this lookup.
  return Boolean(new Intl.DateTimeFormat("en", { timeZone: value }).resolvedOptions().timeZone);

}

function https(value) {

  // URL alone accepts empty credentials and repairs missing hosts or backslashes.
  if (!label(value, 2048) || /[\s\\]/.test(value)) return false;
  const authority = /^https:\/\/([^/?#]+)/i.exec(value)?.[1];
  if (!authority || authority.includes("@")) return false;
  const url = new URL(value);
  return url.port !== "0" && Buffer.byteLength(url.hostname) <= 253 && /[a-z0-9]/i.test(url.hostname);

}

const __temperature = range(-150, 100);
const __percent     = range(0, 100, true);
const __speed       = range(0, 1000);
const __rain        = range(0, 10_000);
const __high_low    = { lowCelsius: __temperature, highCelsius: __temperature, sunrise: date, sunset: date };
const __row         = {

  date,
  conditionSymbol: (v) => typeof v === "string" && /^[a-zA-Z0-9._-]{1,128}$/.test(v),
  precipitationChancePercent: __percent,

};
const __hour = {

  ...__row, temperatureCelsius: __temperature, uvIndex: range(0, 50, true), windSpeedKilometersPerHour: __speed,

};
const __day        = { ...__row, ...__high_low, precipitationMillimeters: __rain };
const __conditions = new Set([
  "clear", "mostlyClear", "partlyCloudy", "mostlyCloudy", "cloudy", "fog", "haze", "smoke", "dust", "windy",
  "breezy", "drizzle", "freezingDrizzle", "rain", "heavyRain", "freezingRain", "showers", "sleet", "wintryMix",
  "hail", "flurries", "snow", "heavySnow", "blowingSnow", "blizzard", "thunderstorms", "strongStorms",
  "tropicalStorm", "hurricane", "tornado", "hot", "frigid",
]);
const __sky = {

  isDaylight: (v) => typeof v === "boolean",
  cloudCoverFraction: range(0, 1),
  cloudAltitude: (v) => ["low", "medium", "high"].includes(v),
  condition: (v) => __conditions.has(v),

};
const __detail = {

  feelsLikeCelsius: __temperature,
  dewPointCelsius: __temperature,
  averageHighCelsius: __temperature,
  humidityPercent: __percent,
  uvIndex: range(0, 50),
  windSpeedKilometersPerHour: __speed,
  windGustKilometersPerHour: __speed,
  windDirectionDegrees: range(0, 360),
  visibilityMeters: range(0, 1_000_000),
  pressureHectopascals: range(300, 1200),
  pressureTrend: (v) => ["rising", "falling", "steady"].includes(v),
  precipitationLast24HoursMillimeters: __rain,
  precipitationNext24HoursMillimeters: __rain,
  moonPhase: (v) => [
    "newMoon", "waxingCrescent", "firstQuarter", "waxingGibbous",
    "fullMoon", "waningGibbous", "lastQuarter", "waningCrescent",
  ].includes(v),
  moonrise: date,
  moonset: date,

};
const __air         = { index: range(0, 1000, true), label: (v) => label(v, 64) };
const __attribution = { providerName: (v) => label(v, 128), legalURL: https, markURL: https };

function fields(value, rules, ...required) {

  if (!value || typeof value !== "object" || Array.isArray(value) || required.some((k) => value[k] == null)) {

    throw new TypeError("Missing weather fields.");

  }
  const result = {};
  for (const key of Object.keys(rules)) {

    const item = value[key];
    if (item == null) continue;
    if (!rules[key](item)) throw new TypeError("Invalid weather field.");
    result[key] = item;

  }
  if (result.lowCelsius > result.highCelsius) throw new TypeError("Inverted temperatures.");
  return result;

}

function series(rows, limit, rules, ...required) {

  if (rows == null) return [];
  if (!Array.isArray(rows) || rows.length > limit) throw new TypeError("Invalid forecast series.");
  const seen = new Set();
  return rows.map((row) => {

    const entry = fields(row, rules, "date", "conditionSymbol", ...required);
    const epoch = Date.parse(entry.date);
    if (seen.has(epoch)) throw new TypeError("Duplicate forecast timestamp.");
    seen.add(epoch);
    return entry;

  });

}

function decode_forecast(value) {

  if (value == null) return null;
  try {

    const result  = fields(value, { ...__high_low, timeZoneIdentifier: time_zone, expiresAt: date });
    result.hourly = series(value.hourly, 24, __hour, "temperatureCelsius");
    result.daily  = series(value.daily, 10, __day, "lowCelsius", "highCelsius");
    if (value.sky != null) result.sky = fields(value.sky, __sky);
    if (value.detail != null) result.detail = fields(value.detail, __detail);
    if (value.airQuality != null) result.airQuality = fields(value.airQuality, __air, "index");
    if (value.attribution != null) result.attribution = fields(value.attribution, __attribution, "providerName");
    return result;

  } catch {

    // A bad optional section must never keep the previous location on screen.
    return null;

  }

}

/**
 * In onEvent, apply each host.event payload in order with
 * current = decode_weather_event(client, frame.payload, current).
 * Declare weather and use reportPermissions for revocations. Older hosts may leave the grant unknown.
 * Unrelated events keep current. Invalid observations, null and denied access clear it.
 * Missing or invalid forecast details preserve the new summary with forecast set to null.
 * Reset current on disconnect. No location is cached by this decoder.
 */
export function decode_weather_event(client, event_payload, current = null) {

  const status = client.permissionStatus("weather");
  if (status !== "granted" && status !== "unknown") return null;
  const target = event_payload?.targetPluginID;
  if (target != null && target !== client.pluginID) return current;
  let kind;
  try {

    kind = normalize_host_event_kind(event_payload?.kind);

  } catch {

    return current;

  }
  try {

    if (kind === "permissionsChanged" && target === client.pluginID && current !== null) {

      // A buffered revocation can precede a regrant already reflected in the live client.
      const update = decode_host_event_data(event_payload);
      const grants = create_permission_report(["weather"]).apply_wire_update(update);
      return grants.has("weather") ? current : null;

    }
    if (kind !== "weather") return current;
    const value = decode_host_event_data(event_payload);
    const { locationName, temperatureCelsius, conditionSymbol, conditionSummary, updatedAt } = value;
    if (typeof locationName !== "string" || typeof conditionSymbol !== "string"
      || typeof conditionSummary !== "string" || !Number.isFinite(temperatureCelsius)) return null;
    timestamp(updatedAt);
    const forecast = decode_forecast(value.forecast);
    return { locationName, temperatureCelsius, conditionSymbol, conditionSummary, updatedAt, forecast };

  } catch {

    return null;

  }

}
