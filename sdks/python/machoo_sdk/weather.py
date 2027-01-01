"""Optional weather observations from the existing host event stream."""

from __future__ import annotations

from datetime import datetime, timezone
import math
import re
from typing import Literal, TypedDict, cast, get_args
from urllib.parse import urlsplit

from .client import MacHooClient
from .protocol import PermissionReport, decode_host_event_data, normalize_host_event_kind


_Condition = Literal[
    "clear", "mostlyClear", "partlyCloudy", "mostlyCloudy", "cloudy", "fog", "haze", "smoke", "dust", "windy",
    "breezy", "drizzle", "freezingDrizzle", "rain", "heavyRain", "freezingRain", "showers", "sleet", "wintryMix",
    "hail", "flurries", "snow", "heavySnow", "blowingSnow", "blizzard", "thunderstorms", "strongStorms",
    "tropicalStorm", "hurricane", "tornado", "hot", "frigid",
]
_Moon = Literal[
    "newMoon", "waxingCrescent", "firstQuarter", "waxingGibbous",
    "fullMoon", "waningGibbous", "lastQuarter", "waningCrescent",
]


class WeatherSky(TypedDict, total=False):
    isDaylight: bool
    cloudCoverFraction: float
    cloudAltitude: Literal["low", "medium", "high"]
    condition: _Condition


class _AirIndex(TypedDict):
    index: int


class WeatherAirQuality(_AirIndex, total=False):
    label: str


class _Provider(TypedDict):
    providerName: str


class WeatherAttribution(_Provider, total=False):
    legalURL: str
    markURL: str


class _Hour(TypedDict):
    date: str
    temperatureCelsius: float
    conditionSymbol: str


class WeatherHour(_Hour, total=False):
    precipitationChancePercent: int
    uvIndex: int
    windSpeedKilometersPerHour: float


class _Day(TypedDict):
    date: str
    lowCelsius: float
    highCelsius: float
    conditionSymbol: str


class WeatherDay(_Day, total=False):
    precipitationChancePercent: int
    precipitationMillimeters: float
    sunrise: str
    sunset: str


class WeatherDetail(TypedDict, total=False):
    feelsLikeCelsius: float
    dewPointCelsius: float
    humidityPercent: int
    uvIndex: float
    windSpeedKilometersPerHour: float
    windGustKilometersPerHour: float
    windDirectionDegrees: float
    visibilityMeters: float
    pressureHectopascals: float
    pressureTrend: Literal["rising", "falling", "steady"]
    precipitationLast24HoursMillimeters: float
    precipitationNext24HoursMillimeters: float
    moonPhase: _Moon
    moonrise: str
    moonset: str
    averageHighCelsius: float


class _Series(TypedDict):
    hourly: list[WeatherHour]
    daily: list[WeatherDay]


class WeatherForecast(_Series, total=False):
    """Up to 24 hours and 10 days. Missing measurements are omitted, percentages use 0–100."""

    timeZoneIdentifier: str
    expiresAt: str
    highCelsius: float
    lowCelsius: float
    sunrise: str
    sunset: str
    sky: WeatherSky
    detail: WeatherDetail
    airQuality: WeatherAirQuality
    attribution: WeatherAttribution


class WeatherSnapshot(TypedDict):
    """Current conditions with ISO 8601 timestamps and optional forecast details."""

    locationName: str
    temperatureCelsius: float
    conditionSymbol: str
    conditionSummary: str
    updatedAt: str
    forecast: WeatherForecast | None


_iso = re.compile(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,3}))?(Z|[+-]\d\d:[0-5]\d)", re.ASCII)


def _timestamp(value: object) -> float:
    match = _iso.fullmatch(value) if isinstance(value, str) else None
    if not match:
        raise ValueError("Expected an ISO 8601 timestamp with a time zone.")
    # Python 3.9 requires exactly three or six fractional digits and an explicit UTC offset.
    date, fraction, zone = match.groups("")
    zone = "+00:00" if zone == "Z" else zone
    return datetime.fromisoformat(f"{date}.{fraction.ljust(3, '0')}{zone}").timestamp()


def fresh_weather_forecast(
    sample: WeatherSnapshot | None, at: datetime | None = None
) -> WeatherForecast | None:
    """Read details before expiry, or indefinitely if no expiry was provided. Pass a timezone-aware time."""
    forecast = sample["forecast"] if sample else None
    if forecast is None or "expiresAt" not in forecast:
        return forecast
    now = at or datetime.now(timezone.utc)
    if now.utcoffset() is None:
        raise ValueError("Expected a timezone-aware time.")
    return forecast if now.timestamp() < _timestamp(forecast["expiresAt"]) else None


def _number(low, high, *, integer=False):
    def valid(value):
        return type(value) in (int, float) and low <= value <= high and (not integer or int(value) == value)
    return valid


def _date(value):
    return 0 <= _timestamp(value) <= 7_258_118_400


def _label(value, limit):
    return (
        isinstance(value, str) and len(value.encode()) <= limit and bool(value.strip())
        and not re.search(r"[\x00-\x1f\x7f-\x9f]", value)
    )


def _time_zone(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_+/-]{0,127}", value):
        return False
    # Keep the client usable when the optional system time zone database is missing.
    try:
        from zoneinfo import ZoneInfo

        ZoneInfo(value)
        return True
    except (ImportError, KeyError, OSError, ValueError):
        return False


def _https(value):
    if not _label(value, 2048) or re.search(r"[\s\\]", value):
        return False
    url = urlsplit(value)
    host = url.hostname or ""
    return (
        url.scheme == "https" and url.username is None and url.port != 0
        and len(host.encode()) <= 253 and re.search(r"[a-zA-Z0-9]", host) is not None
    )


def _symbol(value):
    return isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9._-]{1,128}", value) is not None


_temperature = _number(-150, 100)
_percent = _number(0, 100, integer=True)
_speed = _number(0, 1000)
_rain = _number(0, 10_000)
_high_low = {"lowCelsius": _temperature, "highCelsius": _temperature, "sunrise": _date, "sunset": _date}
_row = {"date": _date, "conditionSymbol": _symbol, "precipitationChancePercent": _percent}
_hour = {
    **_row, "temperatureCelsius": _temperature, "uvIndex": _number(0, 50, integer=True),
    "windSpeedKilometersPerHour": _speed,
}
_day = {**_row, **_high_low, "precipitationMillimeters": _rain}
_sky = {
    "isDaylight": lambda v: isinstance(v, bool), "cloudCoverFraction": _number(0, 1),
    "cloudAltitude": lambda v: v in ("low", "medium", "high"), "condition": lambda v: v in get_args(_Condition),
}
_detail = {
    "feelsLikeCelsius": _temperature, "dewPointCelsius": _temperature, "averageHighCelsius": _temperature,
    "humidityPercent": _percent, "uvIndex": _number(0, 50), "windSpeedKilometersPerHour": _speed,
    "windGustKilometersPerHour": _speed, "windDirectionDegrees": _number(0, 360),
    "visibilityMeters": _number(0, 1_000_000), "pressureHectopascals": _number(300, 1200),
    "pressureTrend": lambda v: v in ("rising", "falling", "steady"),
    "precipitationLast24HoursMillimeters": _rain, "precipitationNext24HoursMillimeters": _rain,
    "moonPhase": lambda v: v in get_args(_Moon), "moonrise": _date, "moonset": _date,
}
_air = {"index": _number(0, 1000, integer=True), "label": lambda v: _label(v, 64)}
_attribution = {"providerName": lambda v: _label(v, 128), "legalURL": _https, "markURL": _https}


def _fields(value, rules, *required):
    if not isinstance(value, dict) or any(value.get(k) is None for k in required):
        raise ValueError("Missing weather fields.")
    result = {}
    for key, valid in rules.items():
        item = value.get(key)
        if item is not None:
            if not valid(item):
                raise ValueError("Invalid weather field.")
            result[key] = int(item) if isinstance(item, float) and item.is_integer() else item
    if "lowCelsius" in result and "highCelsius" in result and result["lowCelsius"] > result["highCelsius"]:
        raise ValueError("Inverted temperatures.")
    return result


def _series(rows, limit, rules, *required):
    if rows is None:
        return []
    if not isinstance(rows, list) or len(rows) > limit:
        raise ValueError("Invalid forecast series.")
    result = [_fields(row, rules, "date", "conditionSymbol", *required) for row in rows]
    if len({_timestamp(row["date"]) for row in result}) != len(rows):
        raise ValueError("Duplicate forecast timestamp.")
    return result


def _forecast(value: object) -> WeatherForecast | None:
    if not isinstance(value, dict):
        return None
    try:
        result = _fields(value, {**_high_low, "timeZoneIdentifier": _time_zone, "expiresAt": _date})
        result["hourly"] = _series(value.get("hourly"), 24, _hour, "temperatureCelsius")
        result["daily"] = _series(value.get("daily"), 10, _day, "lowCelsius", "highCelsius")
        for key, rules, required in (
            ("sky", _sky, ()), ("detail", _detail, ()), ("airQuality", _air, ("index",)),
            ("attribution", _attribution, ("providerName",)),
        ):
            if value.get(key) is not None:
                result[key] = _fields(value[key], rules, *required)
        return cast(WeatherForecast, result)
    except (ValueError, OverflowError):
        # A bad optional section must never keep the previous location on screen.
        return None


def decode_weather_event(
    client: MacHooClient, event_payload: object, current: WeatherSnapshot | None = None
) -> WeatherSnapshot | None:
    """In on_event, apply each host.event payload in order with
    current = decode_weather_event(client, frame["payload"], current).

    Declare weather and opt into report_permissions for revocations. Older hosts may leave the grant
    unknown. Unrelated events keep current. Invalid observations, null and denied access clear it.
    Missing or invalid forecast details preserve the new summary with forecast set to None.
    Reset current on disconnect. No location is cached by this decoder.
    """
    if client.permission_status("weather") not in ("granted", "unknown"):
        return None
    if not isinstance(event_payload, dict):
        return current
    target = event_payload.get("targetPluginID")
    if target is not None and target != client.plugin_id:
        return current
    try:
        kind = normalize_host_event_kind(event_payload.get("kind", ""))
    except ValueError:
        return current
    try:
        if kind == "permissionsChanged" and target == client.plugin_id and current is not None:
            # A buffered revocation can precede a regrant already reflected in the live client.
            update = decode_host_event_data(event_payload)
            grants = PermissionReport(["weather"]).apply_wire_update(update)
            return current if "weather" in grants else None
        if kind != "weather":
            return current
        value = decode_host_event_data(event_payload)
        if not isinstance(value, dict):
            return None
        if not all(isinstance(value.get(k), str) for k in ("locationName", "conditionSymbol", "conditionSummary")):
            return None
        temperature = value.get("temperatureCelsius")
        if type(temperature) not in (int, float) or not math.isfinite(temperature):
            return None
        _timestamp(value.get("updatedAt"))
    except (ValueError, OverflowError):
        return None
    return WeatherSnapshot(
        locationName=value["locationName"],
        temperatureCelsius=temperature,
        conditionSymbol=value["conditionSymbol"],
        conditionSummary=value["conditionSummary"],
        updatedAt=value["updatedAt"],
        forecast=_forecast(value.get("forecast")),
    )
