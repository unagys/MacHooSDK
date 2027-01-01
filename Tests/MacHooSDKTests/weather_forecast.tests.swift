import Foundation
import MacHooSDK
import MacHooSDKTesting
import MacHooSimulator
import Testing

/// Verifies `WeatherForecast` semantics, bounds, URL/timezone hygiene, partial decoding, and `.iso8601` round-trips.
@Suite("Weather forecast public SDK model")
struct WeatherForecastTests {

    // MARK: - Fixtures

    private static let baseTimestamp = Date(timeIntervalSince1970: 1_760_000_000)

    private static func makeISOEncoder() -> JSONEncoder {

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder

    }

    private static func makeISODecoder() -> JSONDecoder {

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder

    }

    private static func makeFullForecast() throws -> WeatherForecast {

        let base    = baseTimestamp
        let sunrise = base.addingTimeInterval(6 * 3_600)
        let sunset  = base.addingTimeInterval(18 * 3_600)

        let hourly = (0..<WeatherForecast.Limits.maxHourlyCount).map { index -> WeatherForecast.Hour in

            let date          = base.addingTimeInterval(Double(index) * 3_600)
            let temperature   = 18.5 + Double(index % 6)
            let symbol        = index.isMultiple(of: 2) ? "cloud.sun.fill" : "sun.max.fill"
            let precipitation = (index * 4) % 101
            let windSpeed     = 12.5 + Double(index)

            return WeatherForecast.Hour(
                date: date,
                temperatureCelsius: temperature,
                conditionSymbol: symbol,
                precipitationChancePercent: precipitation,
                uvIndex: index % 12,
                windSpeedKilometersPerHour: windSpeed
            )

        }

        let daily = (0..<WeatherForecast.Limits.maxDailyCount).map { index in

            let dayStart = base.addingTimeInterval(Double(index) * 86_400)
            return WeatherForecast.Day(
                date: dayStart,
                lowCelsius: 14.0 + Double(index % 3),
                highCelsius: 26.5 + Double(index % 4),
                conditionSymbol: index.isMultiple(of: 3) ? "cloud.rain.fill" : "sun.max.fill",
                precipitationChancePercent: index * 10,
                precipitationMillimeters: Double(index) * 1.25,
                sunrise: sunrise.addingTimeInterval(Double(index) * 86_400),
                sunset: sunset.addingTimeInterval(Double(index) * 86_400)
            )

        }

        let legalURL = try #require(URL(string: "https://weather.example.com/legal-attribution"))
        let markURL  = try #require(URL(string: "https://cdn.example.com/assets/provider-mark.png"))

        return WeatherForecast(
            timeZoneIdentifier: "Asia/Tokyo",
            expiresAt: base.addingTimeInterval(5_400),
            highCelsius: 27.5,
            lowCelsius: 16.0,
            sunrise: sunrise,
            sunset: sunset,
            sky: WeatherForecast.Sky(
                isDaylight: true,
                cloudCoverFraction: 0.45,
                cloudAltitude: .medium,
                condition: .partlyCloudy
            ),
            airQuality: WeatherForecast.AirQuality(index: 42, label: "Good"),
            attribution: WeatherForecast.Attribution(
                providerName: "Example Weather",
                legalURL: legalURL,
                markURL: markURL
            ),
            hourly: hourly,
            daily: daily,
            detail: WeatherForecast.Detail(
                feelsLikeCelsius: 23.2,
                dewPointCelsius: 15.8,
                humidityPercent: 68,
                uvIndex: 5.4,
                windSpeedKilometersPerHour: 14.2,
                windGustKilometersPerHour: 22.8,
                windDirectionDegrees: 135.0,
                visibilityMeters: 16_000.0,
                pressureHectopascals: 1_013.25,
                pressureTrend: .falling,
                precipitationLast24HoursMillimeters: 0.5,
                precipitationNext24HoursMillimeters: 8.4,
                moonPhase: .waxingCrescent,
                moonrise: base.addingTimeInterval(8 * 3_600),
                moonset: base.addingTimeInterval(20 * 3_600),
                averageHighCelsius: 25.0
            )
        )

    }

    // MARK: - Round-Trip & Value Semantics

    @Test("Weather events retain optional details without changing the current conditions contract")
    func eventRoundTrip() throws {

        let legacy: (String, Double, String, String, Date) -> WeatherSnapshot = WeatherSnapshot.init
        let summary = legacy("Bay", 20, "sun.max", "Clear", Self.baseTimestamp)
        let initial = try HostEventPayload.encode(kind: .weather, value: summary)
        let original = try #require(JSONSerialization.jsonObject(with: initial.data) as? [String: Any])
        #expect(original["forecast"] == nil)
        var payload = original
        payload["forecast"] = try JSONSerialization.jsonObject(with: Self.makeISOEncoder().encode(Self.makeFullForecast()))
        let event = HostEventPayload(kind: .weather, data: try JSONSerialization.data(withJSONObject: payload))
        let sample = try event.decode(WeatherSnapshot.self)
        let encoded = try HostEventPayload.encode(kind: .weather, value: sample)
        let result = try #require(JSONSerialization.jsonObject(with: encoded.data) as? [String: Any])
        let details = try #require(result["forecast"] as? [String: Any])
        #expect((details["hourly"] as? [Any])?.count == 24)
        #expect((details["daily"] as? [Any])?.count == 10)
        #expect(sample.locationName == summary.locationName)
        #expect(sample.updatedAt == summary.updatedAt)
        #expect(try initial.decode(WeatherSnapshot.self) == summary)
        #expect(try sample.forecast == Self.makeFullForecast())

        // The current-only client knows exactly the original five keys.
        struct CurrentOnly: Decodable {

            let locationName: String
            let temperatureCelsius: Double
            let conditionSymbol: String
            let conditionSummary: String
            let updatedAt: Date

        }
        let old = try encoded.decode(CurrentOnly.self)
        #expect(legacy(old.locationName, old.temperatureCelsius, old.conditionSymbol, old.conditionSummary, old.updatedAt) == summary)
        payload["forecast"] = ["hourly": Array(repeating: [:] as [String: Int], count: 25)]
        let oversized = try Self.makeISODecoder().decode(
            WeatherSnapshot.self, from: JSONSerialization.data(withJSONObject: payload)
        )
        #expect(oversized == summary)
        let invalid = WeatherSnapshot(
            locationName: "Bay", temperatureCelsius: 20, conditionSymbol: "sun.max", conditionSummary: "Clear",
            updatedAt: Self.baseTimestamp, forecast: .init(highCelsius: 2, lowCelsius: 3)
        )
        #expect(invalid == summary)

    }

    @MainActor
    @Test("A projected forecast shares one signal and obeys declarations, duplicate suppression and expiration")
    func scopedForecast() throws {

        let context = MockHostContext(pluginID: "dev.machoo.test.weather")
        let mock = context.mockCapabilities
        mock.simulatePermissions([.ipc, .network, .weather])
        let services = MacHooServices(context: context, permissions: [.ipc, .weather])
        let denied = MacHooServices(context: context, permissions: [.ipc, .network])
        defer { services.lifetime.disconnect(); denied.lifetime.disconnect() }
        let weather = services.weatherConditions
        let stream = weather.forecast
        var details: [Double?] = []
        var locations: [String?] = []
        stream.observe { details.append($0?.highCelsius) }
        weather.changes.connect { locations.append($0?.locationName) }
        denied.weatherConditions.forecast.changes.connect { _ in Issue.record("Undeclared weather delivered") }
        #expect(mock.weather.onWeatherChanged.listenerCount == 1)
        let forecast = try Self.makeFullForecast()
        func sample(_ name: String, _ forecast: WeatherForecast?) -> WeatherSnapshot {

            WeatherSnapshot(
                locationName: name, temperatureCelsius: 20, conditionSymbol: "sun.max", conditionSummary: "Clear",
                updatedAt: Self.baseTimestamp, forecast: forecast
            )

        }
        mock.simulateWeather(sample("Bay", forecast))
        mock.simulateWeather(sample("Bay", forecast))
        mock.simulateWeather(sample("Hill", forecast))
        #expect(weather.freshForecast(at: Self.baseTimestamp) == forecast)
        #expect(weather.freshForecast(at: Self.baseTimestamp.addingTimeInterval(5_400)) == nil)
        #expect(denied.weatherConditions.forecast.current == nil)
        mock.simulateWeather(sample("Hill", nil))
        #expect(stream.current == nil)
        #expect(details == [nil, 27.5, nil])
        #expect(locations == ["Bay", "Hill", "Hill"])
        mock.simulateWeather(sample("Bay", forecast))
        mock.simulatePermissions([.ipc])
        #expect(mock.weather.onWeatherChanged.listenerCount == 0)
        #expect(stream.current == nil)
        mock.simulatePermissions([.ipc, .weather])
        mock.simulateWeather(sample("Hill", forecast))
        #expect(stream.current == nil)
        #expect(weather.forecast.current == forecast)
        services.lifetime.disconnect()
        #expect(weather.forecast.current == nil)

    }

    @MainActor
    @Test("A simulator event crosses real IPC, drops invalid details and clears on revocation or disconnect")
    func forecastSocket() async throws {

        let directory = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)")
        let socket = directory.appending(path: "forecast.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        server.resolvePermissions = { _ in [.ipc] }
        try server.start()
        let manifest = PluginManifest(
            id: "dev.machoo.test.weather", name: "Forecast", version: "1.0.0",
            summary: "Weather events", requiredPermissions: [.ipc, .weather]
        )
        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socket)
        try await runner.start()
        let services = try #require(plugin.services)
        let weather = services.weatherConditions
        let step = try #require(SimulatorScenarioCatalog.buildSteps(for: "weather").first)
        let original = try step.payload.decode(WeatherSnapshot.self)
        let expected = try #require(original.forecast)
        #expect(expected.hourly.count == 1)
        #expect(expected.daily.first?.highCelsius == 23)
        #expect(services.status(for: .weather) == .denied)
        server.broadcastEvent(step.payload)
        #expect(server.setGrantedPermissions([.ipc, .weather], for: manifest.id))
        try await until { services.status(for: .weather) == .granted }
        #expect(runner.capabilities.currentWeather == nil)
        let granted = weather.forecast
        var updates: [WeatherForecast?] = []
        granted.changes.connect { updates.append($0) }
        server.broadcastEvent(step.payload)
        try await until { updates == [expected] }
        var payload = try #require(JSONSerialization.jsonObject(with: step.payload.data) as? [String: Any])
        payload["locationName"] = "Another location"
        payload["forecast"] = ["sky": ["condition": "futureValue"]]
        server.broadcastEvent(.init(kind: .weather, data: try JSONSerialization.data(withJSONObject: payload)))
        try await until { weather.locationName == "Another location" }
        #expect(updates == [expected, nil])
        server.broadcastEvent(.init(kind: .weather, data: Data("{}".utf8)))
        try await until { weather.current == nil }
        server.broadcastEvent(step.payload)
        try await until { granted.current == expected }
        server.broadcastEvent(.init(kind: .weather, data: Data("null".utf8)))
        try await until { weather.current == nil }
        server.broadcastEvent(step.payload)
        try await until { granted.current == expected }
        #expect(server.setGrantedPermissions([.ipc], for: manifest.id))
        try await until { services.status(for: .weather) == .denied }
        #expect(granted.current == nil)
        #expect(runner.capabilities.currentWeather == nil)
        #expect(runner.capabilities.onWeatherChanged.listenerCount == 0)
        #expect(server.setGrantedPermissions([.ipc, .weather], for: manifest.id))
        server.broadcastEvent(step.payload)
        try await until { weather.forecast.current == expected }
        #expect(granted.current == nil)
        server.stop()
        try await until { plugin.services == nil }
        #expect(weather.current == nil)
        #expect(runner.capabilities.currentWeather == nil)
        await runner.stop()

    }

    @MainActor
    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {

            if ContinuousClock.now >= deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

    @Test("Full WeatherForecast validates, preserves Hashable equality, and round-trips with .iso8601")
    func fullForecastISO8601RoundTrip() throws {

        let forecast = try Self.makeFullForecast()
        try forecast.validate()

        #expect(forecast.timeZone == TimeZone(identifier: "Asia/Tokyo"))
        #expect(forecast.isExpired(asOf: Self.baseTimestamp.addingTimeInterval(5_399)) == false)
        #expect(forecast.isExpired(asOf: Self.baseTimestamp.addingTimeInterval(5_400)) == true)
        #expect(forecast.isExpired(asOf: Self.baseTimestamp.addingTimeInterval(7_200)) == true)
        #expect(forecast.hourly.first?.id == Self.baseTimestamp)
        #expect(forecast.daily.first?.id == Self.baseTimestamp)

        let data    = try Self.makeISOEncoder().encode(forecast)
        let decoded = try Self.makeISODecoder().decode(WeatherForecast.self, from: data)

        #expect(decoded == forecast)
        #expect(Set([forecast]).contains(decoded))

        // Confirm neither duplicated WeatherSnapshot fields nor private coordinates leak into the wire payload.
        let rawJSON = try #require(String(data: data, encoding: .utf8))
        #expect(!rawJSON.contains("\"latitude\""))
        #expect(!rawJSON.contains("\"longitude\""))
        #expect(!rawJSON.contains("\"locationName\""))
        #expect(!rawJSON.contains("\"conditionSummary\""))
        #expect(!rawJSON.contains("\"updatedAt\""))

    }

    @Test("All forecast enum cases round-trip cleanly via JSON Codable")
    func allEnumCasesRoundTrip() throws {

        let encoder = Self.makeISOEncoder()
        let decoder = Self.makeISODecoder()

        for condition in WeatherForecast.SkyCondition.allCases {

            let encoded = try encoder.encode(condition)
            #expect(try decoder.decode(WeatherForecast.SkyCondition.self, from: encoded) == condition)

        }

        for altitude in WeatherForecast.CloudAltitude.allCases {

            let encoded = try encoder.encode(altitude)
            #expect(try decoder.decode(WeatherForecast.CloudAltitude.self, from: encoded) == altitude)

        }

        for trend in WeatherForecast.PressureTrend.allCases {

            let encoded = try encoder.encode(trend)
            #expect(try decoder.decode(WeatherForecast.PressureTrend.self, from: encoded) == trend)

        }

        for phase in WeatherForecast.MoonPhase.allCases {

            let encoded = try encoder.encode(phase)
            #expect(try decoder.decode(WeatherForecast.MoonPhase.self, from: encoded) == phase)

        }

    }

    // MARK: - Valid Partial Forecasts & Exact Bounds

    @Test("Partial forecasts and empty JSON objects decode, validate, and round-trip cleanly")
    func validPartialForecasts() throws {

        let encoder = Self.makeISOEncoder()
        let decoder = Self.makeISODecoder()

        let emptyFromJSON = try decoder.decode(WeatherForecast.self, from: Data("{}".utf8))
        #expect(emptyFromJSON == WeatherForecast())
        #expect(emptyFromJSON.hourly.isEmpty)
        #expect(emptyFromJSON.daily.isEmpty)
        #expect(emptyFromJSON.timeZone == nil)
        #expect(emptyFromJSON.isExpired(asOf: Self.baseTimestamp) == false)
        try emptyFromJSON.validate()

        let upperHTTPSURL = try #require(URL(string: "HTTPS://weather.example.com:443/legal?lang=en#top"))
        let ipv6HTTPSURL  = try #require(URL(string: "https://[2001:db8::1]/legal"))

        let partials: [WeatherForecast] = [
            WeatherForecast(highCelsius: 24.0, lowCelsius: 14.0),
            WeatherForecast(highCelsius: 19.0, lowCelsius: 19.0, sunset: Self.baseTimestamp),
            WeatherForecast(
                sunrise: Self.baseTimestamp.addingTimeInterval(21_600),
                sky: WeatherForecast.Sky(isDaylight: false)
            ),
            WeatherForecast(sky: WeatherForecast.Sky()),
            WeatherForecast(airQuality: WeatherForecast.AirQuality(index: 0)),
            WeatherForecast(attribution: WeatherForecast.Attribution(providerName: "National Met Service")),
            WeatherForecast(
                attribution: WeatherForecast.Attribution(
                    providerName: "Example Weather",
                    legalURL: upperHTTPSURL,
                    markURL: ipv6HTTPSURL
                )
            ),
            WeatherForecast(
                hourly: [
                    WeatherForecast.Hour(
                        date: Self.baseTimestamp,
                        temperatureCelsius: 20.0,
                        conditionSymbol: "cloud.fill"
                    )
                ]
            ),
            WeatherForecast(
                daily: [
                    WeatherForecast.Day(
                        date: Self.baseTimestamp,
                        lowCelsius: 15.0,
                        highCelsius: 15.0,
                        conditionSymbol: "sun.max.fill"
                    )
                ]
            ),
            WeatherForecast(detail: WeatherForecast.Detail()),
            WeatherForecast(detail: WeatherForecast.Detail(humidityPercent: 52, pressureTrend: .steady))
        ]

        for partial in partials {

            try partial.validate()
            let data    = try encoder.encode(partial)
            let decoded = try decoder.decode(WeatherForecast.self, from: data)
            #expect(decoded == partial)

        }

    }

    @Test("Inclusive numeric, string, date, and URL boundary values pass validation and round-trip")
    func exactInclusiveBoundariesPass() throws {

        let epochStart  = Date(timeIntervalSince1970: WeatherForecast.Limits.validEpochRange.lowerBound)
        let epochEnd    = Date(timeIntervalSince1970: WeatherForecast.Limits.validEpochRange.upperBound)
        let maxSymbol   = String(repeating: "a", count: WeatherForecast.Limits.maxConditionSymbolUTF8Bytes)
        let maxLabel    = String(repeating: "b", count: WeatherForecast.Limits.maxAirQualityLabelUTF8Bytes)
        let maxProvider = String(repeating: "c", count: WeatherForecast.Limits.maxProviderNameUTF8Bytes)
        let urlPrefix   = "https://weather.example.com/"
        let urlFillLen  = WeatherForecast.Limits.maxURLUTF8Bytes - urlPrefix.utf8.count
        let maxURL      = try #require(URL(string: urlPrefix + String(repeating: "x", count: urlFillLen)))

        let minBoundary = WeatherForecast(
            timeZoneIdentifier: "UTC",
            expiresAt: epochStart,
            highCelsius: -150.0,
            lowCelsius: -150.0,
            sunrise: epochStart,
            sunset: epochEnd,
            sky: WeatherForecast.Sky(
                isDaylight: false,
                cloudCoverFraction: 0.0,
                cloudAltitude: .low,
                condition: .clear
            ),
            airQuality: WeatherForecast.AirQuality(index: 0, label: maxLabel),
            attribution: WeatherForecast.Attribution(providerName: maxProvider, legalURL: maxURL, markURL: maxURL),
            hourly: [
                WeatherForecast.Hour(
                    date: epochStart,
                    temperatureCelsius: -150.0,
                    conditionSymbol: maxSymbol,
                    precipitationChancePercent: 0,
                    uvIndex: 0,
                    windSpeedKilometersPerHour: 0.0
                )
            ],
            daily: [
                WeatherForecast.Day(
                    date: epochStart,
                    lowCelsius: -150.0,
                    highCelsius: 100.0,
                    conditionSymbol: maxSymbol,
                    precipitationChancePercent: 0,
                    precipitationMillimeters: 0.0,
                    sunrise: epochStart,
                    sunset: epochEnd
                )
            ],
            detail: WeatherForecast.Detail(
                feelsLikeCelsius: -150.0,
                dewPointCelsius: -150.0,
                humidityPercent: 0,
                uvIndex: 0.0,
                windSpeedKilometersPerHour: 0.0,
                windGustKilometersPerHour: 0.0,
                windDirectionDegrees: 0.0,
                visibilityMeters: 0.0,
                pressureHectopascals: 300.0,
                pressureTrend: .steady,
                precipitationLast24HoursMillimeters: 0.0,
                precipitationNext24HoursMillimeters: 0.0,
                moonPhase: .newMoon,
                moonrise: epochStart,
                moonset: epochEnd,
                averageHighCelsius: -150.0
            )
        )

        let maxBoundary = WeatherForecast(
            timeZoneIdentifier: "GMT",
            expiresAt: epochEnd,
            highCelsius: 100.0,
            lowCelsius: 100.0,
            sky: WeatherForecast.Sky(isDaylight: true, cloudCoverFraction: 1.0, cloudAltitude: .high, condition: .hot),
            airQuality: WeatherForecast.AirQuality(index: 1_000, label: "Severe"),
            hourly: [
                WeatherForecast.Hour(
                    date: epochEnd,
                    temperatureCelsius: 100.0,
                    conditionSymbol: "sun.max.fill",
                    precipitationChancePercent: 100,
                    uvIndex: 50,
                    windSpeedKilometersPerHour: 1_000.0
                )
            ],
            daily: [
                WeatherForecast.Day(
                    date: epochEnd,
                    lowCelsius: 100.0,
                    highCelsius: 100.0,
                    conditionSymbol: "sun.max.fill",
                    precipitationChancePercent: 100,
                    precipitationMillimeters: 10_000.0
                )
            ],
            detail: WeatherForecast.Detail(
                feelsLikeCelsius: 100.0,
                dewPointCelsius: 100.0,
                humidityPercent: 100,
                uvIndex: 50.0,
                windSpeedKilometersPerHour: 1_000.0,
                windGustKilometersPerHour: 1_000.0,
                windDirectionDegrees: 360.0,
                visibilityMeters: 1_000_000.0,
                pressureHectopascals: 1_200.0,
                precipitationLast24HoursMillimeters: 10_000.0,
                precipitationNext24HoursMillimeters: 10_000.0,
                averageHighCelsius: 100.0
            )
        )

        for candidate in [minBoundary, maxBoundary] {

            try candidate.validate()
            let data = try Self.makeISOEncoder().encode(candidate)
            #expect(try Self.makeISODecoder().decode(WeatherForecast.self, from: data) == candidate)

        }

    }

    // MARK: - Array Bounds & Uniqueness

    @Test("Over-bounded hourly/daily arrays and duplicate timestamps fail validation and decoding")
    func arrayBoundsAndDuplicateTimestampsRejected() throws {

        let base = Self.baseTimestamp

        let tooManyHours = (0...WeatherForecast.Limits.maxHourlyCount).map { index in

            WeatherForecast.Hour(
                date: base.addingTimeInterval(Double(index) * 3_600),
                temperatureCelsius: 20.0,
                conditionSymbol: "cloud.fill"
            )

        }

        let duplicateHours = [
            WeatherForecast.Hour(date: base, temperatureCelsius: 20.0, conditionSymbol: "cloud.fill"),
            WeatherForecast.Hour(date: base, temperatureCelsius: 21.0, conditionSymbol: "sun.max.fill")
        ]

        let tooManyDays = (0...WeatherForecast.Limits.maxDailyCount).map { index in

            WeatherForecast.Day(
                date: base.addingTimeInterval(Double(index) * 86_400),
                lowCelsius: 15.0,
                highCelsius: 25.0,
                conditionSymbol: "cloud.fill"
            )

        }

        let duplicateDays = [
            WeatherForecast.Day(date: base, lowCelsius: 15.0, highCelsius: 25.0, conditionSymbol: "cloud.fill"),
            WeatherForecast.Day(date: base, lowCelsius: 16.0, highCelsius: 26.0, conditionSymbol: "sun.max.fill")
        ]

        let invalidForecasts = [
            WeatherForecast(hourly: tooManyHours),
            WeatherForecast(hourly: duplicateHours),
            WeatherForecast(daily: tooManyDays),
            WeatherForecast(daily: duplicateDays)
        ]

        let encoder = Self.makeISOEncoder()
        let decoder = Self.makeISODecoder()

        for invalid in invalidForecasts {

            #expect(throws: MacHooError.self) {

                try invalid.validate()

            }

            let data = try encoder.encode(invalid)
            #expect(throws: DecodingError.self) {

                _ = try decoder.decode(WeatherForecast.self, from: data)

            }

        }

    }

    // MARK: - Non-Finite Values & Invalid Dates

    @Test("Non-finite doubles and out-of-range dates fail validation and string-encoded non-finite JSON decoding")
    func nonFiniteNumbersAndInvalidDatesRejected() {

        let nonFinites: [Double] = [.nan, .infinity, -.infinity]
        let validDate            = Self.baseTimestamp

        for bad in nonFinites {

            let samples: [WeatherForecast] = [
                WeatherForecast(highCelsius: bad),
                WeatherForecast(lowCelsius: bad),
                WeatherForecast(sky: WeatherForecast.Sky(cloudCoverFraction: bad)),
                WeatherForecast(
                    hourly: [.init(date: validDate, temperatureCelsius: bad, conditionSymbol: "sun.max.fill")]
                ),
                WeatherForecast(
                    hourly: [
                        .init(
                            date: validDate,
                            temperatureCelsius: 20.0,
                            conditionSymbol: "sun.max.fill",
                            windSpeedKilometersPerHour: bad
                        )
                    ]
                ),
                WeatherForecast(
                    daily: [.init(date: validDate, lowCelsius: bad, highCelsius: 25.0, conditionSymbol: "sun.max.fill")]
                ),
                WeatherForecast(
                    daily: [.init(date: validDate, lowCelsius: 15.0, highCelsius: bad, conditionSymbol: "sun.max.fill")]
                ),
                WeatherForecast(
                    daily: [
                        .init(
                            date: validDate,
                            lowCelsius: 15.0,
                            highCelsius: 25.0,
                            conditionSymbol: "sun.max.fill",
                            precipitationMillimeters: bad
                        )
                    ]
                ),
                WeatherForecast(detail: .init(feelsLikeCelsius: bad)),
                WeatherForecast(detail: .init(dewPointCelsius: bad)),
                WeatherForecast(detail: .init(uvIndex: bad)),
                WeatherForecast(detail: .init(windSpeedKilometersPerHour: bad)),
                WeatherForecast(detail: .init(windGustKilometersPerHour: bad)),
                WeatherForecast(detail: .init(windDirectionDegrees: bad)),
                WeatherForecast(detail: .init(visibilityMeters: bad)),
                WeatherForecast(detail: .init(pressureHectopascals: bad)),
                WeatherForecast(detail: .init(precipitationLast24HoursMillimeters: bad)),
                WeatherForecast(detail: .init(precipitationNext24HoursMillimeters: bad)),
                WeatherForecast(detail: .init(averageHighCelsius: bad))
            ]

            for sample in samples {

                #expect(throws: MacHooError.self) {

                    try sample.validate()

                }

            }

        }

        let badDates: [Date] = [
            Date(timeIntervalSince1970: .nan),
            Date(timeIntervalSince1970: .infinity),
            Date(timeIntervalSince1970: -.infinity),
            Date(timeIntervalSince1970: -1),
            Date(timeIntervalSince1970: WeatherForecast.Limits.validEpochRange.upperBound + 1),
            .distantPast,
            .distantFuture
        ]

        for badDate in badDates {

            let samples: [WeatherForecast] = [
                WeatherForecast(expiresAt: badDate),
                WeatherForecast(sunrise: badDate),
                WeatherForecast(sunset: badDate),
                WeatherForecast(
                    hourly: [.init(date: badDate, temperatureCelsius: 20.0, conditionSymbol: "cloud.fill")]
                ),
                WeatherForecast(
                    daily: [.init(date: badDate, lowCelsius: 10.0, highCelsius: 20.0, conditionSymbol: "cloud.fill")]
                ),
                WeatherForecast(
                    daily: [
                        .init(
                            date: validDate,
                            lowCelsius: 10.0,
                            highCelsius: 20.0,
                            conditionSymbol: "cloud.fill",
                            sunrise: badDate
                        )
                    ]
                ),
                WeatherForecast(
                    daily: [
                        .init(
                            date: validDate,
                            lowCelsius: 10.0,
                            highCelsius: 20.0,
                            conditionSymbol: "cloud.fill",
                            sunset: badDate
                        )
                    ]
                ),
                WeatherForecast(detail: .init(moonrise: badDate)),
                WeatherForecast(detail: .init(moonset: badDate))
            ]

            for sample in samples {

                #expect(throws: MacHooError.self) {

                    try sample.validate()

                }

            }

        }

        // Even when a decoder opts into string-encoded IEEE 754 specials, decoding must reject them.
        let nonConformingDecoder = Self.makeISODecoder()
        nonConformingDecoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity",
            negativeInfinity: "-Infinity",
            nan: "NaN"
        )

        let specialPayloads = [
            #"{"highCelsius":"NaN"}"#,
            #"{"lowCelsius":"Infinity"}"#,
            #"{"sky":{"cloudCoverFraction":"-Infinity"}}"#,
            #"{"detail":{"pressureHectopascals":"NaN"}}"#,
            #"{"detail":{"windDirectionDegrees":"Infinity"}}"#
        ]

        for json in specialPayloads {

            #expect(throws: DecodingError.self) {

                _ = try nonConformingDecoder.decode(WeatherForecast.self, from: Data(json.utf8))

            }

        }

    }

    // MARK: - Range & Ordering Invariants

    @Test("Out-of-range numeric values and inverted high/low temperatures fail validation and decoding")
    func outOfRangeValuesRejected() throws {

        let base = Self.baseTimestamp

        let invalidForecasts: [WeatherForecast] = [
            WeatherForecast(highCelsius: 100.1),
            WeatherForecast(lowCelsius: -150.1),
            WeatherForecast(highCelsius: 18.0, lowCelsius: 19.0),
            WeatherForecast(sky: .init(cloudCoverFraction: -0.01)),
            WeatherForecast(sky: .init(cloudCoverFraction: 1.01)),
            WeatherForecast(airQuality: .init(index: -1)),
            WeatherForecast(airQuality: .init(index: 1_001)),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 101.0, conditionSymbol: "sun.max.fill")]),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: -151.0, conditionSymbol: "sun.max.fill")]),
            WeatherForecast(
                hourly: [
                    .init(
                        date: base,
                        temperatureCelsius: 20.0,
                        conditionSymbol: "sun.max.fill",
                        precipitationChancePercent: -1
                    )
                ]
            ),
            WeatherForecast(
                hourly: [
                    .init(
                        date: base,
                        temperatureCelsius: 20.0,
                        conditionSymbol: "sun.max.fill",
                        precipitationChancePercent: 101
                    )
                ]
            ),
            WeatherForecast(
                hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "sun.max.fill", uvIndex: -1)]
            ),
            WeatherForecast(
                hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "sun.max.fill", uvIndex: 51)]
            ),
            WeatherForecast(
                hourly: [
                    .init(
                        date: base,
                        temperatureCelsius: 20.0,
                        conditionSymbol: "sun.max.fill",
                        windSpeedKilometersPerHour: -0.1
                    )
                ]
            ),
            WeatherForecast(
                hourly: [
                    .init(
                        date: base,
                        temperatureCelsius: 20.0,
                        conditionSymbol: "sun.max.fill",
                        windSpeedKilometersPerHour: 1_000.1
                    )
                ]
            ),
            WeatherForecast(
                daily: [.init(date: base, lowCelsius: 26.0, highCelsius: 25.0, conditionSymbol: "cloud.fill")]
            ),
            WeatherForecast(
                daily: [.init(date: base, lowCelsius: -151.0, highCelsius: 10.0, conditionSymbol: "cloud.fill")]
            ),
            WeatherForecast(
                daily: [.init(date: base, lowCelsius: 10.0, highCelsius: 101.0, conditionSymbol: "cloud.fill")]
            ),
            WeatherForecast(
                daily: [
                    .init(
                        date: base,
                        lowCelsius: 10.0,
                        highCelsius: 20.0,
                        conditionSymbol: "cloud.fill",
                        precipitationChancePercent: 105
                    )
                ]
            ),
            WeatherForecast(
                daily: [
                    .init(
                        date: base,
                        lowCelsius: 10.0,
                        highCelsius: 20.0,
                        conditionSymbol: "cloud.fill",
                        precipitationMillimeters: -0.1
                    )
                ]
            ),
            WeatherForecast(
                daily: [
                    .init(
                        date: base,
                        lowCelsius: 10.0,
                        highCelsius: 20.0,
                        conditionSymbol: "cloud.fill",
                        precipitationMillimeters: 10_000.1
                    )
                ]
            ),
            WeatherForecast(detail: .init(feelsLikeCelsius: 105.0)),
            WeatherForecast(detail: .init(dewPointCelsius: -155.0)),
            WeatherForecast(detail: .init(humidityPercent: -1)),
            WeatherForecast(detail: .init(humidityPercent: 101)),
            WeatherForecast(detail: .init(uvIndex: -0.1)),
            WeatherForecast(detail: .init(uvIndex: 50.1)),
            WeatherForecast(detail: .init(windSpeedKilometersPerHour: -1.0)),
            WeatherForecast(detail: .init(windSpeedKilometersPerHour: 1_001.0)),
            WeatherForecast(detail: .init(windGustKilometersPerHour: -1.0)),
            WeatherForecast(detail: .init(windGustKilometersPerHour: 1_001.0)),
            WeatherForecast(detail: .init(windDirectionDegrees: -0.1)),
            WeatherForecast(detail: .init(windDirectionDegrees: 360.1)),
            WeatherForecast(detail: .init(visibilityMeters: -1.0)),
            WeatherForecast(detail: .init(visibilityMeters: 1_000_001.0)),
            WeatherForecast(detail: .init(pressureHectopascals: 299.9)),
            WeatherForecast(detail: .init(pressureHectopascals: 1_200.1)),
            WeatherForecast(detail: .init(precipitationLast24HoursMillimeters: -1.0)),
            WeatherForecast(detail: .init(precipitationLast24HoursMillimeters: 10_001.0)),
            WeatherForecast(detail: .init(precipitationNext24HoursMillimeters: -1.0)),
            WeatherForecast(detail: .init(precipitationNext24HoursMillimeters: 10_001.0)),
            WeatherForecast(detail: .init(averageHighCelsius: 101.0))
        ]

        let encoder = Self.makeISOEncoder()
        let decoder = Self.makeISODecoder()

        for invalid in invalidForecasts {

            #expect(throws: MacHooError.self) {

                try invalid.validate()

            }

            let data = try encoder.encode(invalid)
            #expect(throws: DecodingError.self) {

                _ = try decoder.decode(WeatherForecast.self, from: data)

            }

        }

    }

    // MARK: - String Bounds, Time Zones & HTTPS URL Validation

    @Test("Malformed time zones, symbols, labels, and provider names fail validation and decoding")
    func stringBoundsAndTimeZoneHygiene() throws {

        let base            = Self.baseTimestamp
        let over128ASCII    = String(repeating: "a", count: 129)
        let over64MultiByte = String(repeating: "é", count: 33) // 66 UTF-8 bytes despite 33 characters.
        let over128Unicode  = String(repeating: "é", count: 65) // 130 UTF-8 bytes despite 65 characters.

        let invalidForecasts: [WeatherForecast] = [
            WeatherForecast(timeZoneIdentifier: ""),
            WeatherForecast(timeZoneIdentifier: "   "),
            WeatherForecast(timeZoneIdentifier: "Not/A_Real_Zone"),
            WeatherForecast(timeZoneIdentifier: " UTC "),
            WeatherForecast(timeZoneIdentifier: "UTC\n"),
            WeatherForecast(timeZoneIdentifier: over128ASCII),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "")]),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "cloud fill")]),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "cloud\nfill")]),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: "<script>")]),
            WeatherForecast(hourly: [.init(date: base, temperatureCelsius: 20.0, conditionSymbol: over128ASCII)]),
            WeatherForecast(daily: [.init(date: base, lowCelsius: 10.0, highCelsius: 20.0, conditionSymbol: "")]),
            WeatherForecast(
                daily: [.init(date: base, lowCelsius: 10.0, highCelsius: 20.0, conditionSymbol: "bad symbol")]
            ),
            WeatherForecast(
                daily: [.init(date: base, lowCelsius: 10.0, highCelsius: 20.0, conditionSymbol: over128ASCII)]
            ),
            WeatherForecast(airQuality: .init(index: 30, label: "")),
            WeatherForecast(airQuality: .init(index: 30, label: "   ")),
            WeatherForecast(airQuality: .init(index: 30, label: "Good\nBad")),
            WeatherForecast(airQuality: .init(index: 30, label: "Good\u{0000}")),
            WeatherForecast(airQuality: .init(index: 30, label: over64MultiByte)),
            WeatherForecast(attribution: .init(providerName: "")),
            WeatherForecast(attribution: .init(providerName: "   ")),
            WeatherForecast(attribution: .init(providerName: "Weather\tProvider")),
            WeatherForecast(attribution: .init(providerName: over128Unicode))
        ]

        let encoder = Self.makeISOEncoder()
        let decoder = Self.makeISODecoder()

        for invalid in invalidForecasts {

            #expect(throws: MacHooError.self) {

                try invalid.validate()

            }

            let data = try encoder.encode(invalid)
            #expect(throws: DecodingError.self) {

                _ = try decoder.decode(WeatherForecast.self, from: data)

            }

        }

    }

    @Test("Non-HTTPS, credentialed, hostless, relative, and overlong attribution URLs are rejected without loading")
    func attributionURLValidation() throws {

        let badURLStrings = [
            "http://weather.example.com/legal",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "data:text/plain,weather",
            "ftp://weather.example.com/legal",
            "https://",
            "https:///path-without-host",
            "https://.",
            "https://..",
            "https://user@weather.example.com/legal",
            "https://user:pass@weather.example.com/legal",
            "https://:pass@weather.example.com/legal",
            "https://@weather.example.com/legal",
            "https://weather.example.com:0/legal",
            "https://weather.example.com\\@evil.example.com/legal",
            "https://weather.example.com/" + String(repeating: "a", count: WeatherForecast.Limits.maxURLUTF8Bytes)
        ]

        for raw in badURLStrings {

            if let url = URL(string: raw) {

                let badLegal = WeatherForecast(
                    attribution: .init(providerName: "Example Weather", legalURL: url)
                )
                let badMark = WeatherForecast(
                    attribution: .init(providerName: "Example Weather", markURL: url)
                )

                #expect(throws: MacHooError.self) {

                    try badLegal.validate()

                }
                #expect(throws: MacHooError.self) {

                    try badMark.validate()

                }

            }

            let escapedRaw = raw.replacingOccurrences(of: "\\", with: "\\\\")
            let legalJSON  = #"{"attribution":{"providerName":"Example Weather","legalURL":"\#(escapedRaw)"}}"#
            let markJSON   = #"{"attribution":{"providerName":"Example Weather","markURL":"\#(escapedRaw)"}}"#

            #expect(throws: DecodingError.self) {

                _ = try Self.makeISODecoder().decode(WeatherForecast.self, from: Data(legalJSON.utf8))

            }
            #expect(throws: DecodingError.self) {

                _ = try Self.makeISODecoder().decode(WeatherForecast.self, from: Data(markJSON.utf8))

            }

        }

        // Relative Foundation URLs and JSON relative-URL objects must be rejected instead of resolved implicitly.
        let baseURL     = try #require(URL(string: "https://weather.example.com"))
        let relativeURL = try #require(URL(string: "/legal", relativeTo: baseURL))
        let badRelative = WeatherForecast(
            attribution: .init(providerName: "Example Weather", legalURL: relativeURL)
        )
        #expect(throws: MacHooError.self) {

            try badRelative.validate()

        }

        let relativeJSON =
            #"{"attribution":{"providerName":"Example Weather","#
            + #""legalURL":{"relative":"/legal","base":"https://weather.example.com"}}}"#
        let malformedURLJSONs = [
            #"{"attribution":{"providerName":"Example Weather","legalURL":""}}"#,
            #"{"attribution":{"providerName":"Example Weather","legalURL":"https://weather.example.com/has space"}}"#,
            #"{"attribution":{"providerName":"Example Weather","legalURL":"https://weather.example.com/\nline"}}"#,
            relativeJSON
        ]

        for json in malformedURLJSONs {

            #expect(throws: DecodingError.self) {

                _ = try Self.makeISODecoder().decode(WeatherForecast.self, from: Data(json.utf8))

            }

        }

    }

    // MARK: - Malformed JSON & Unknown Enum Payloads

    @Test("Malformed JSON structures, invalid ISO-8601 dates, and unknown enum values fail decoding")
    func malformedJSONAndUnknownEnumsRejected() {

        let decoder = Self.makeISODecoder()

        let payloads = [
            #"not json"#,
            #"{"expiresAt":"not-a-date"}"#,
            #"{"expiresAt":"2026-13-45T99:00:00Z"}"#,
            #"{"highCelsius":"warm"}"#,
            #"{"hourly":"invalid"}"#,
            #"{"hourly":[{"temperatureCelsius":20.0,"conditionSymbol":"sun.max.fill"}]}"#,
            #"{"daily":[{"date":"2025-10-09T08:53:20Z","lowCelsius":10.0,"conditionSymbol":"sun.max.fill"}]}"#,
            #"{"sky":{"condition":"notACondition"}}"#,
            #"{"sky":{"cloudAltitude":"stratosphere"}}"#,
            #"{"detail":{"pressureTrend":"SIDEWAYS"}}"#,
            #"{"detail":{"moonPhase":"BLUE_MOON"}}"#,
            #"{"airQuality":{"label":"Good"}}"#,
            #"{"attribution":{"legalURL":"https://weather.example.com/legal"}}"#
        ]

        for payload in payloads {

            #expect(throws: Error.self) {

                _ = try decoder.decode(WeatherForecast.self, from: Data(payload.utf8))

            }

        }

    }

}
