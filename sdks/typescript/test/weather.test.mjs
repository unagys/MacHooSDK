import assert from "node:assert/strict";
import test   from "node:test";

import {
  create_permission_report, decode_host_event_data, decode_weather_event, fresh_weather_forecast,
} from "../src/index.mjs";

const __now     = "2026-01-01T00:00:00Z";
const __summary = {

  locationName: "Coast",
  temperatureCelsius: 20,
  conditionSymbol: "sun.max",
  conditionSummary: "Clear",
  updatedAt: __now,

};
const __hour     = { date: __now, temperatureCelsius: 20.5, conditionSymbol: "sun.max", uvIndex: 3 };
const __day      = { date: __now, lowCelsius: 10, highCelsius: 23, conditionSymbol: "sun.max" };
const __forecast = {

  expiresAt: "2026-01-01T01:00:00Z",
  timeZoneIdentifier: "Asia/Tokyo",
  hourly: [{ ...__hour, precipitationChancePercent: 14, windSpeedKilometersPerHour: 7.5 }],
  daily: [{ ...__day, precipitationMillimeters: 2.5 }],
  sky: { condition: "clear", isDaylight: true, cloudCoverFraction: 0.25 },
  detail: { uvIndex: 3.5, pressureHectopascals: 1021, visibilityMeters: 6500, moonPhase: "waxingGibbous" },
  airQuality: { index: 36, label: "Good" },
  attribution: { providerName: "Example", legalURL: "https://example.org/" },

};

function event(value, kind = "weather") {

  return { kind, data: Buffer.from(JSON.stringify(value)).toString("base64") };

}

function session(report = create_permission_report(["ipc", "weather"])) {

  return { pluginID: "com.example.weather", permissionStatus: report.status };

}

test("legacy observations replace the previous location and leave raw data unchanged", () => {

  const client  = session();
  const payload = event(__summary, "weatherChanged");
  const sample  = decode_weather_event(client, payload);
  assert.deepEqual(sample, { ...__summary, forecast: null });
  assert.deepEqual(decode_host_event_data(payload), __summary);
  assert.equal(decode_weather_event(client, event(null), sample), null);
  assert.equal(decode_weather_event(client, event({ locationName: "Other" }), sample), null);
  assert.equal(decode_weather_event(client, { kind: "weather", data: "!" }, sample), null);

});

test("forecast units and inclusive expiry are independent of the current summary", () => {

  const client = session();
  const sample = decode_weather_event(client, event({ ...__summary, forecast: __forecast }));
  assert.deepEqual(sample.forecast, __forecast);
  assert.deepEqual(fresh_weather_forecast(sample, new Date(__now)), __forecast);
  assert.equal(fresh_weather_forecast(sample, new Date(__forecast.expiresAt)), null);
  assert.deepEqual(sample.forecast, __forecast);
  const partial = decode_weather_event(client, event({ ...__summary, forecast: { daily: null } }));
  assert.deepEqual(fresh_weather_forecast(partial), { hourly: [], daily: [] });
  const zoned = event({ ...__summary, forecast: { timeZoneIdentifier: "Etc/GMT+8" } });
  assert.equal(decode_weather_event(client, zoned).forecast.timeZoneIdentifier, "Etc/GMT+8");
  const fractional = event({ ...__summary, forecast: { expiresAt: "2026-01-01T00:00:00.1Z" } });
  const timed      = decode_weather_event(client, fractional);
  assert.ok(fresh_weather_forecast(timed, new Date(__now)));
  assert.equal(fresh_weather_forecast(timed, new Date(Date.parse(__now) + 100)), null);

});

test("invalid details keep only the replacement summary", () => {

  const client      = session();
  const previous    = decode_weather_event(client, event({ ...__summary, forecast: __forecast }));
  const replacement = { ...__summary, locationName: "Valley" };
  for (const forecast of [
    [], { hourly: [__hour, { ...__hour, date: "2026-01-01T01:00:00+01:00" }] },
    { daily: [{ ...__day, lowCelsius: 24 }] }, { sky: { condition: "unknownSky" } },
    { detail: { humidityPercent: 101 } }, { airQuality: { index: true } },
    { hourly: [{ ...__hour, uvIndex: 2.5 }] }, { daily: [{ ...__day, conditionSymbol: "bad symbol" }] },
    { airQuality: { index: 50, label: "é".repeat(33) } }, { lowCelsius: -151 },
    { sky: { cloudCoverFraction: 2 } }, { detail: { pressureTrend: "sideways" } },
    { timeZoneIdentifier: "Unknown/Zone" }, { timeZoneIdentifier: "+05" },
    { expiresAt: "2026-02-30T01:00:00Z" },
    { attribution: { providerName: "Example", legalURL: "https://user@example.org" } },
  ]) {

    const sample = decode_weather_event(client, event({ ...replacement, forecast }), previous);
    assert.deepEqual(sample, { ...replacement, forecast: null });

  }

});

test("series limits are inclusive and never truncate", () => {

  const client = session();
  for (const [name, row, limit] of [["hourly", __hour, 24], ["daily", __day, 10]]) {

    const rows = Array.from({ length: limit + 1 }, (_, i) => ({

      ...row, date: new Date(Date.parse(__now) + i * 60_000).toISOString(),

    }));
    const full   = event({ ...__summary, forecast: { [name]: rows.slice(0, limit) } });
    const excess = event({ ...__summary, forecast: { [name]: rows } });
    assert.deepEqual(decode_weather_event(client, full).forecast[name], rows.slice(0, limit));
    assert.equal(decode_weather_event(client, excess).forecast, null);

  }

});

test("grants, targets and disconnect constrain the location", () => {

  const report  = create_permission_report(["ipc", "weather"]);
  const client  = session(report);
  const payload = event({ ...__summary, forecast: __forecast });
  assert.equal(decode_weather_event(session(create_permission_report(["ipc", "network"])), payload), null);
  report.apply_wire_update({ granted: ["ipc", "weather"] });
  const sample = decode_weather_event(client, payload);
  const other  = { ...event(null), targetPluginID: "com.example.other" };
  assert.deepEqual(sample.forecast, __forecast);
  assert.equal(decode_weather_event(client, other, sample), sample);
  assert.equal(decode_weather_event(client, event({}, "batteryChanged"), sample), sample);
  report.apply_wire_update({ granted: ["ipc"] });
  assert.equal(decode_weather_event(client, payload, sample), null);
  report.active = false;
  assert.equal(decode_weather_event(client, payload, sample), null);

});

test("draining a revocation after regrant cannot restore a previous location", () => {

  const report = create_permission_report(["weather"]);
  const client = session(report);
  report.apply_wire_update({ granted: ["weather"] });
  const sample  = decode_weather_event(client, event(__summary));
  const revoked = { ...event({ granted: [] }, "permissionsChanged"), targetPluginID: client.pluginID };
  const granted = { ...event({ granted: ["weather"] }, "permissionsChanged"), targetPluginID: client.pluginID };
  assert.equal(decode_weather_event(client, granted, sample), sample);
  const cleared = decode_weather_event(client, revoked, sample);
  assert.equal(decode_weather_event(client, granted, cleared), null);

});
