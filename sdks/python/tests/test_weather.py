"""Typed observations over the existing host event and permission paths."""

import base64
from datetime import datetime, timezone
import json
from types import SimpleNamespace
import unittest

from machoo_sdk import PermissionReport, decode_host_event_data, decode_weather_event, fresh_weather_forecast


NOW = "2026-01-01T00:00:00Z"
SUMMARY = {
    "locationName": "Coast",
    "temperatureCelsius": 20,
    "conditionSymbol": "sun.max",
    "conditionSummary": "Clear",
    "updatedAt": NOW,
}
HOUR = {"date": NOW, "temperatureCelsius": 20.5, "conditionSymbol": "sun.max", "uvIndex": 3}
DAY = {"date": NOW, "lowCelsius": 10, "highCelsius": 23, "conditionSymbol": "sun.max"}
FORECAST = {
    "expiresAt": "2026-01-01T01:00:00Z",
    "timeZoneIdentifier": "Asia/Tokyo",
    "hourly": [{**HOUR, "precipitationChancePercent": 14, "windSpeedKilometersPerHour": 7.5}],
    "daily": [{**DAY, "precipitationMillimeters": 2.5}],
    "sky": {"condition": "clear", "isDaylight": True, "cloudCoverFraction": 0.25},
    "detail": {"uvIndex": 3.5, "pressureHectopascals": 1021, "visibilityMeters": 6500, "moonPhase": "waxingGibbous"},
    "airQuality": {"index": 36, "label": "Good"},
    "attribution": {"providerName": "Example", "legalURL": "https://example.org/"},
}


def event(value, kind="weather"):
    return {"kind": kind, "data": base64.b64encode(json.dumps(value).encode()).decode()}


def session(report):
    return SimpleNamespace(plugin_id="com.example.weather", permission_status=report.status)


class WeatherTests(unittest.TestCase):
    def setUp(self):
        self.report = PermissionReport(["ipc", "weather"])
        self.client = session(self.report)

    def test_legacy_summary_replaces_previous_location_and_keeps_raw_data(self):
        payload = event(SUMMARY, "weatherChanged")
        sample = decode_weather_event(self.client, payload)
        self.assertEqual(sample, {**SUMMARY, "forecast": None})
        self.assertEqual(decode_host_event_data(payload), SUMMARY)
        self.assertIsNone(decode_weather_event(self.client, event(None), sample))
        self.assertIsNone(decode_weather_event(self.client, event({"locationName": "Other"}), sample))
        self.assertIsNone(decode_weather_event(self.client, {"kind": "weather", "data": "!"}, sample))

    def test_forecast_preserves_units_and_expiry_is_inclusive(self):
        sample = decode_weather_event(self.client, event({**SUMMARY, "forecast": FORECAST}))
        self.assertEqual(sample["forecast"], FORECAST)
        before = datetime(2026, 1, 1, tzinfo=timezone.utc)
        self.assertEqual(fresh_weather_forecast(sample, before), FORECAST)
        self.assertIsNone(fresh_weather_forecast(sample, before.replace(hour=1)))
        self.assertEqual(sample["forecast"], FORECAST)
        partial = decode_weather_event(self.client, event({**SUMMARY, "forecast": {"daily": None}}))
        self.assertEqual(fresh_weather_forecast(partial), {"hourly": [], "daily": []})
        zoned = event({**SUMMARY, "forecast": {"timeZoneIdentifier": "Etc/GMT+8"}})
        self.assertEqual(decode_weather_event(self.client, zoned)["forecast"]["timeZoneIdentifier"], "Etc/GMT+8")
        fractional = event({**SUMMARY, "forecast": {"expiresAt": "2026-01-01T00:00:00.1Z"}})
        sample = decode_weather_event(self.client, fractional)
        self.assertIsNotNone(fresh_weather_forecast(sample, before))
        self.assertIsNone(fresh_weather_forecast(sample, before.replace(microsecond=100_000)))

    def test_invalid_details_keep_only_the_replacement_summary(self):
        previous = decode_weather_event(self.client, event({**SUMMARY, "forecast": FORECAST}))
        replacement = {**SUMMARY, "locationName": "Valley"}
        for invalid in (
            [], {"hourly": [HOUR, {**HOUR, "date": "2026-01-01T01:00:00+01:00"}]},
            {"daily": [{**DAY, "lowCelsius": 24}]}, {"sky": {"condition": "unknownSky"}},
            {"detail": {"humidityPercent": 101}}, {"airQuality": {"index": True}},
            {"hourly": [{**HOUR, "uvIndex": 2.5}]}, {"daily": [{**DAY, "conditionSymbol": "bad symbol"}]},
            {"airQuality": {"index": 50, "label": "é" * 33}}, {"lowCelsius": -151},
            {"sky": {"cloudCoverFraction": 2}}, {"detail": {"pressureTrend": "sideways"}},
            {"timeZoneIdentifier": "Unknown/Zone"}, {"timeZoneIdentifier": "+05"},
            {"expiresAt": "2026-02-30T01:00:00Z"},
            {"attribution": {"providerName": "Example", "legalURL": "https://user@example.org"}},
        ):
            with self.subTest(invalid=invalid):
                sample = decode_weather_event(self.client, event({**replacement, "forecast": invalid}), previous)
                self.assertEqual(sample, {**replacement, "forecast": None})

    def test_series_limits_are_inclusive_and_never_truncate(self):
        for name, row, limit in (("hourly", HOUR, 24), ("daily", DAY, 10)):
            rows = [{**row, "date": f"2026-01-01T00:{i:02d}:00Z"} for i in range(limit + 1)]
            full = event({**SUMMARY, "forecast": {name: rows[:limit]}})
            self.assertEqual(decode_weather_event(self.client, full)["forecast"][name], rows[:limit])
            excess = event({**SUMMARY, "forecast": {name: rows}})
            self.assertIsNone(decode_weather_event(self.client, excess)["forecast"])

    def test_grants_targets_and_disconnect(self):
        payload = event({**SUMMARY, "forecast": FORECAST})
        self.assertIsNone(decode_weather_event(session(PermissionReport(["ipc", "network"])), payload))
        self.report.apply_wire_update({"granted": ["ipc", "weather"]})
        sample = decode_weather_event(self.client, payload)
        self.assertEqual(sample["forecast"], FORECAST)
        other = {**event(None), "targetPluginID": "com.example.other"}
        self.assertIs(decode_weather_event(self.client, other, sample), sample)
        self.assertIs(decode_weather_event(self.client, event({}, "batteryChanged"), sample), sample)
        self.report.apply_wire_update({"granted": ["ipc"]})
        self.assertIsNone(decode_weather_event(self.client, payload, sample))
        self.report.active = False
        self.assertIsNone(decode_weather_event(self.client, payload, sample))

    def test_draining_a_revocation_after_regrant_cannot_restore_a_previous_location(self):
        self.report.apply_wire_update({"granted": ["weather"]})
        sample = decode_weather_event(self.client, event(SUMMARY))
        target = self.client.plugin_id
        revoked = {**event({"granted": []}, "permissionsChanged"), "targetPluginID": target}
        granted = {**event({"granted": ["weather"]}, "permissionsChanged"), "targetPluginID": target}
        self.assertIs(decode_weather_event(self.client, granted, sample), sample)
        cleared = decode_weather_event(self.client, revoked, sample)
        self.assertIsNone(decode_weather_event(self.client, granted, cleared))
