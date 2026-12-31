# Observe weather and forecasts

Declare `.ipc` and `.weather` in the plugin manifest. The weather grant includes the configured
location name. It does not grant network access. The host owns observation and refresh.

The existing `weather` event on wire 1.8 can include an optional forecast. A negotiated wire version
alone does not guarantee a forecast. Check the value on every observation. A current-only host can
keep using the five-argument `WeatherSnapshot` initializer and an older client ignores the new key.

```swift
import MacHooSDK

@MainActor
func observeWeather(_ services: MacHooServices, display: @escaping (String?) -> Void) {

    var readings: MacHooSubscription?
    services.permission(.weather).observe { [weak services] status in

        readings?.disconnect()
        readings = nil
        guard let services, status == .granted || status == .unknown else {

            display(nil)
            return

        }
        readings = services.workspace.weather.state.observe { sample in

            guard let sample else { display(nil); return }
            let current = "\(sample.locationName) · \(sample.conditionSummary)"
            guard let forecast = sample.forecast, !forecast.isExpired(),
                  let high = forecast.highCelsius else {

                display(current)
                return

            }
            display("\(current) · High \(high) °C")

        }

    }

}
```

Pass a weakly captured UI owner to `display`. Disconnect the service lifetime on deactivation.
The permission observer stays active across revocation. The old weather subscription is retired,
so acquire a new one after a grant. An older host can report `.unknown` and still enforce its grants.

## Freshness and missing data

Read `weather.current` for the latest combined snapshot. Use `weather.forecast.observe` for
changes to the details alone. Both projections share the same underlying signal. An expiry
timestamp is data, and crossing it does not emit an event. Use `weather.freshForecast(at:)`
before a time-sensitive action. If no expiry was provided, apply the freshness policy for your UI.

The optional `forecast` object can contain up to 24 hourly rows and 10 daily rows with unique
timestamps. Missing arrays default to empty. Dates are ISO 8601 in the wire event. Use the supplied
time zone to label local dates. Temperatures use Celsius, precipitation uses millimeters, probabilities
use percentages from 0 to 100, cloud cover uses a fraction from 0 to 1, wind speed uses km/h,
visibility uses meters and pressure uses hPa. Missing values indicate unavailable measurements.

Attribution can include a provider label and absolute HTTPS links. The SDK does not fetch them.
Respect attribution requirements and link handling policy when presenting data. No coordinates
are part of the contract.

Invalid or unknown forecast details are dropped together while the new current conditions remain
available. An explicit null or unreadable current observation clears the runner's cache. Authors
constructing fixtures can call `try forecast.validate()` for a diagnostic. Preview with
`machoo preview --self-check --scenario weather` using the [standalone workflow](projects.md).
The scenario uses a fixed observation time. Compare against `sample.updatedAt` for deterministic tests.
