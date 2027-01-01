import Foundation

// MARK: - Weather Forecast

/// Represents structured weather forecast data complementary to `WeatherSnapshot`.
///
/// Current location name, current temperature, condition summary, condition symbol, and observation
/// timestamp remain owned by `WeatherSnapshot` and are intentionally omitted here, along with
/// geographic coordinates and private provider identifiers. All forecast sections are optional or
/// default to empty so hosts may publish valid partial forecasts.
public struct WeatherForecast: Sendable, Hashable, Codable {

    // MARK: - Limits

    /// Documents the canonical array, string, timestamp, and physical bounds enforced on forecast payloads.
    public enum Limits {

        /// Maximum number of hourly forecast entries carried in a single forecast (`24`).
        public static let maxHourlyCount = 24

        /// Maximum number of daily forecast entries carried in a single forecast (`10`).
        public static let maxDailyCount = 10

        /// Valid finite temperature range in degrees Celsius (`-150.0...100.0`).
        public static let temperatureCelsiusRange: ClosedRange<Double> = -150.0...100.0

        /// Valid normalized cloud cover fraction (`0.0...1.0`).
        public static let cloudCoverRange: ClosedRange<Double> = 0.0...1.0

        /// Valid integer percentage range (`0...100`).
        public static let percentageRange: ClosedRange<Int> = 0...100

        /// Valid floating-point UV index range (`0.0...50.0`).
        public static let uvIndexRange: ClosedRange<Double> = 0.0...50.0

        /// Valid integer hourly UV index range (`0...50`).
        public static let hourlyUVIndexRange: ClosedRange<Int> = 0...50

        /// Valid wind and gust speed range in kilometers per hour (`0.0...1_000.0`).
        public static let windSpeedKilometersPerHourRange: ClosedRange<Double> = 0.0...1_000.0

        /// Valid meteorological wind bearing range in degrees clockwise from true north (`0.0...360.0`).
        public static let windDirectionDegreesRange: ClosedRange<Double> = 0.0...360.0

        /// Valid horizontal visibility range in meters (`0.0...1_000_000.0`).
        public static let visibilityMetersRange: ClosedRange<Double> = 0.0...1_000_000.0

        /// Valid atmospheric pressure range in hectopascals (`300.0...1_200.0`).
        public static let pressureHectopascalsRange: ClosedRange<Double> = 300.0...1_200.0

        /// Valid liquid precipitation accumulation range in millimeters (`0.0...10_000.0`).
        public static let precipitationMillimetersRange: ClosedRange<Double> = 0.0...10_000.0

        /// Valid air quality index range (`0...1_000`).
        public static let airQualityIndexRange: ClosedRange<Int> = 0...1_000

        /// Valid Unix timestamp range in seconds (`1970-01-01T00:00:00Z` through `2200-01-01T00:00:00Z`).
        public static let validEpochRange: ClosedRange<TimeInterval> = 0.0...7_258_118_400.0

        /// Maximum UTF-8 byte length for an IANA time zone identifier (`128`).
        public static let maxTimeZoneIdentifierUTF8Bytes = 128

        /// Maximum UTF-8 byte length for an SF Symbol name (`128`).
        public static let maxConditionSymbolUTF8Bytes = 128

        /// Maximum UTF-8 byte length for an air quality category label (`64`).
        public static let maxAirQualityLabelUTF8Bytes = 64

        /// Maximum UTF-8 byte length for a weather provider display name (`128`).
        public static let maxProviderNameUTF8Bytes = 128

        /// Maximum UTF-8 byte length for a validated HTTPS attribution URL (`2_048`).
        public static let maxURLUTF8Bytes = 2_048

    }

    // MARK: - Supporting Enums

    /// Classifies the dominant cloud deck altitude for provider-neutral sky presentation.
    public enum CloudAltitude: String, CaseIterable, Sendable, Hashable, Codable {

        /// Low-altitude cloud layer (such as stratus or cumulus).
        case low
        /// Mid-altitude cloud layer (such as altostratus or altocumulus).
        case medium
        /// High-altitude cloud layer (such as cirrus or cirrostratus).
        case high

    }

    /// Enumerates provider-neutral meteorological sky conditions for ambient background styling.
    public enum SkyCondition: String, CaseIterable, Sendable, Hashable, Codable {

        /// Clear sky with negligible cloud cover.
        case clear
        /// Predominantly clear sky with sparse cloud wisps.
        case mostlyClear
        /// Mix of clear sky and scattered clouds.
        case partlyCloudy
        /// Predominantly cloud-covered sky with brief breaks.
        case mostlyCloudy
        /// Full or near-full cloud cover.
        case cloudy
        /// Ground-level fog reducing visibility.
        case fog
        /// Atmospheric haze softening distant contrast.
        case haze
        /// Smoke suspended in the lower atmosphere.
        case smoke
        /// Blowing dust or sand reducing visibility.
        case dust
        /// Sustained strong wind conditions.
        case windy
        /// Light to moderate breezy wind conditions.
        case breezy
        /// Light fine drizzle precipitation.
        case drizzle
        /// Freezing drizzle forming surface glaze.
        case freezingDrizzle
        /// Steady rain precipitation.
        case rain
        /// Heavy rainfall.
        case heavyRain
        /// Freezing rain forming surface ice.
        case freezingRain
        /// Intermittent passing rain showers.
        case showers
        /// Ice pellets or sleet precipitation.
        case sleet
        /// Mixed rain, sleet, and snow precipitation.
        case wintryMix
        /// Hail precipitation.
        case hail
        /// Light brief snow flurries.
        case flurries
        /// Steady snowfall.
        case snow
        /// Heavy snowfall.
        case heavySnow
        /// Wind-driven blowing snow.
        case blowingSnow
        /// Severe winter blizzard conditions.
        case blizzard
        /// Active thunderstorm conditions.
        case thunderstorms
        /// Severe convective storm conditions.
        case strongStorms
        /// Tropical storm system conditions.
        case tropicalStorm
        /// Hurricane or typhoon conditions.
        case hurricane
        /// Tornado conditions.
        case tornado
        /// Extreme heat conditions.
        case hot
        /// Extreme cold conditions.
        case frigid

    }

    /// Describes the short-term directional trend of barometric pressure.
    public enum PressureTrend: String, CaseIterable, Sendable, Hashable, Codable {

        /// Barometric pressure is increasing.
        case rising
        /// Barometric pressure is decreasing.
        case falling
        /// Barometric pressure is steady.
        case steady

    }

    /// Enumerates the eight canonical astronomical lunar phases.
    public enum MoonPhase: String, CaseIterable, Sendable, Hashable, Codable {

        /// New moon phase.
        case newMoon
        /// Waxing crescent phase.
        case waxingCrescent
        /// First quarter phase.
        case firstQuarter
        /// Waxing gibbous phase.
        case waxingGibbous
        /// Full moon phase.
        case fullMoon
        /// Waning gibbous phase.
        case waningGibbous
        /// Last (third) quarter phase.
        case lastQuarter
        /// Waning crescent phase.
        case waningCrescent

    }

    // MARK: - Nested Data Models

    /// Describes nonproprietary sky presentation metadata without exposing geographic coordinates.
    public struct Sky: Sendable, Hashable, Codable {

        // MARK: - Properties

        /// Indicates whether the observed location is currently in daylight, or `nil` if unknown.
        public let isDaylight: Bool?

        /// Normalized fractional cloud cover in `0.0...1.0`, or `nil` if unavailable.
        public let cloudCoverFraction: Double?

        /// Dominant cloud deck altitude, or `nil` if unavailable.
        public let cloudAltitude: CloudAltitude?

        /// Provider-neutral sky condition category, or `nil` if unavailable.
        public let condition: SkyCondition?

        // MARK: - Lifecycle

        /// Creates a nonproprietary sky metadata payload.
        ///
        /// - Parameters:
        ///   - isDaylight: Whether the location is in daylight.
        ///   - cloudCoverFraction: Fractional cloud cover in `0.0...1.0`.
        ///   - cloudAltitude: Dominant cloud layer altitude.
        ///   - condition: Provider-neutral sky condition category.
        public init(
            isDaylight: Bool? = nil,
            cloudCoverFraction: Double? = nil,
            cloudAltitude: CloudAltitude? = nil,
            condition: SkyCondition? = nil
        ) {

            self.isDaylight         = isDaylight
            self.cloudCoverFraction = cloudCoverFraction
            self.cloudAltitude      = cloudAltitude
            self.condition          = condition

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case isDaylight, cloudCoverFraction, cloudAltitude, condition

        }

        /// Decodes sky metadata and validates finite cloud cover bounds.
        ///
        /// - Parameter decoder: Decoder supplying the encoded sky payload.
        ///
        /// - Throws: `DecodingError` if any field is malformed or out of bounds.
        public init(from decoder: any Decoder) throws {

            let c                   = try decoder.container(keyedBy: CodingKeys.self)
            self.isDaylight         = try c.decodeIfPresent(Bool.self, forKey: .isDaylight)
            self.cloudCoverFraction = try c.decodeIfPresent(Double.self, forKey: .cloudCoverFraction)
            self.cloudAltitude      = try c.decodeIfPresent(CloudAltitude.self, forKey: .cloudAltitude)
            self.condition          = try c.decodeIfPresent(SkyCondition.self, forKey: .condition)
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        // MARK: - Validation

        /// Validates that optional cloud cover is finite and within `0.0...1.0`.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when `cloudCoverFraction` is non-finite or out of range.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateOptionalFinite(
                cloudCoverFraction,
                in: Limits.cloudCoverRange,
                name: "Sky.cloudCoverFraction"
            )

        }

    }

    /// Represents a coarse air quality reading and optional display category label.
    public struct AirQuality: Sendable, Hashable, Codable {

        // MARK: - Properties

        /// Numeric air quality index within `0...1_000`.
        public let index: Int

        /// Optional short display label (such as `"Good"` or `"Moderate"`), bounded to `64` UTF-8 bytes.
        public let label: String?

        // MARK: - Lifecycle

        /// Creates an air quality reading.
        ///
        /// - Parameters:
        ///   - index: Numeric air quality index in `0...1_000`.
        ///   - label: Optional display label describing the air quality tier.
        public init(index: Int, label: String? = nil) {

            self.index = index
            self.label = label

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case index, label

        }

        /// Decodes an air quality reading and enforces index and label bounds.
        ///
        /// - Parameter decoder: Decoder supplying the encoded air quality payload.
        ///
        /// - Throws: `DecodingError` if any field is missing, malformed, or out of bounds.
        public init(from decoder: any Decoder) throws {

            let c      = try decoder.container(keyedBy: CodingKeys.self)
            self.index = try c.decode(Int.self, forKey: .index)
            self.label = try c.decodeIfPresent(String.self, forKey: .label)
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        // MARK: - Validation

        /// Validates that `index` is within `0...1_000` and any `label` is non-empty, printable, and bounded.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when the air quality reading violates bounds.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateInt(
                index,
                in: Limits.airQualityIndexRange,
                name: "AirQuality.index"
            )
            if let label {

                try WeatherForecastValidation.validateDisplayText(
                    label,
                    maxUTF8Bytes: Limits.maxAirQualityLabelUTF8Bytes,
                    name: "AirQuality.label"
                )

            }

        }

    }

    /// Carries provider attribution display metadata and structurally validated HTTPS links.
    ///
    /// Attribution URLs are validated lexically without performing network requests or loading remote assets.
    public struct Attribution: Sendable, Hashable, Codable {

        // MARK: - Properties

        /// Human-readable display name of the weather data provider, bounded to `128` UTF-8 bytes.
        public let providerName: String

        /// Optional HTTPS URL pointing to the provider's legal or attribution page.
        public let legalURL: URL?

        /// Optional HTTPS URL referencing a provider attribution mark asset (metadata only; never loaded).
        public let markURL: URL?

        // MARK: - Lifecycle

        /// Creates provider attribution display metadata.
        ///
        /// - Parameters:
        ///   - providerName: Human-readable weather provider display name.
        ///   - legalURL: Optional HTTPS URL linking to provider attribution details.
        ///   - markURL: Optional HTTPS URL referencing a provider mark asset.
        public init(providerName: String, legalURL: URL? = nil, markURL: URL? = nil) {

            self.providerName = providerName
            self.legalURL     = legalURL
            self.markURL      = markURL

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case providerName, legalURL, markURL

        }

        /// Decodes provider attribution metadata and validates HTTPS URL strings without resolving relative bases.
        ///
        /// - Parameter decoder: Decoder supplying the encoded attribution payload.
        ///
        /// - Throws: `DecodingError` if required fields are missing or any URL fails lexical HTTPS validation.
        public init(from decoder: any Decoder) throws {

            let c             = try decoder.container(keyedBy: CodingKeys.self)
            self.providerName = try c.decode(String.self, forKey: .providerName)
            self.legalURL     = try WeatherForecastValidation.decodeHTTPSURL(
                from: c, forKey: .legalURL, name: "Attribution.legalURL"
            )
            self.markURL      = try WeatherForecastValidation.decodeHTTPSURL(
                from: c, forKey: .markURL, name: "Attribution.markURL"
            )
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        /// Encodes provider attribution metadata using standalone URL strings.
        ///
        /// - Parameter encoder: Encoder receiving the attribution payload.
        ///
        /// - Throws: Any encoding error reported by `encoder`.
        public func encode(to encoder: any Encoder) throws {

            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(providerName, forKey: .providerName)
            try c.encodeIfPresent(legalURL?.absoluteString, forKey: .legalURL)
            try c.encodeIfPresent(markURL?.absoluteString, forKey: .markURL)

        }

        // MARK: - Validation

        /// Validates `providerName` bounds and lexical HTTPS constraints on `legalURL` and `markURL`.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when the provider name or either URL is invalid.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateDisplayText(
                providerName,
                maxUTF8Bytes: Limits.maxProviderNameUTF8Bytes,
                name: "Attribution.providerName"
            )
            try WeatherForecastValidation.validateOptionalHTTPSURL(legalURL, name: "Attribution.legalURL")
            try WeatherForecastValidation.validateOptionalHTTPSURL(markURL, name: "Attribution.markURL")

        }

    }

    /// Represents a single hourly forecast entry.
    public struct Hour: Sendable, Hashable, Codable, Identifiable {

        // MARK: - Properties

        /// Start timestamp of the forecast hour.
        public let date: Date

        /// Forecast temperature for this hour in degrees Celsius (`-150.0...100.0`).
        public let temperatureCelsius: Double

        /// SF Symbol name representing this hour's condition, bounded to `128` UTF-8 bytes.
        public let conditionSymbol: String

        /// Optional precipitation probability percentage in `0...100`.
        public let precipitationChancePercent: Int?

        /// Optional rounded UV index in `0...50`.
        public let uvIndex: Int?

        /// Optional forecast wind speed in kilometers per hour (`0.0...1_000.0`).
        public let windSpeedKilometersPerHour: Double?

        /// Stable `Identifiable` key matching `date`.
        public var id: Date { date }

        // MARK: - Lifecycle

        /// Creates an hourly forecast entry.
        ///
        /// - Parameters:
        ///   - date: Start timestamp of the forecast hour.
        ///   - temperatureCelsius: Forecast temperature in degrees Celsius.
        ///   - conditionSymbol: SF Symbol name for the hour's weather condition.
        ///   - precipitationChancePercent: Optional precipitation chance in `0...100`.
        ///   - uvIndex: Optional rounded UV index in `0...50`.
        ///   - windSpeedKilometersPerHour: Optional wind speed in kilometers per hour.
        public init(
            date: Date,
            temperatureCelsius: Double,
            conditionSymbol: String,
            precipitationChancePercent: Int? = nil,
            uvIndex: Int? = nil,
            windSpeedKilometersPerHour: Double? = nil
        ) {

            self.date                       = date
            self.temperatureCelsius         = temperatureCelsius
            self.conditionSymbol            = conditionSymbol
            self.precipitationChancePercent = precipitationChancePercent
            self.uvIndex                    = uvIndex
            self.windSpeedKilometersPerHour = windSpeedKilometersPerHour

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case date, temperatureCelsius, conditionSymbol
            case precipitationChancePercent, uvIndex, windSpeedKilometersPerHour

        }

        /// Decodes an hourly forecast entry and enforces timestamp, symbol, and range invariants.
        ///
        /// - Parameter decoder: Decoder supplying the encoded hourly entry.
        ///
        /// - Throws: `DecodingError` if any field is missing, malformed, or out of bounds.
        public init(from decoder: any Decoder) throws {

            let c                           = try decoder.container(keyedBy: CodingKeys.self)
            self.date                       = try c.decode(Date.self, forKey: .date)
            self.temperatureCelsius         = try c.decode(Double.self, forKey: .temperatureCelsius)
            self.conditionSymbol            = try c.decode(String.self, forKey: .conditionSymbol)
            self.precipitationChancePercent = try c.decodeIfPresent(Int.self, forKey: .precipitationChancePercent)
            self.uvIndex                    = try c.decodeIfPresent(Int.self, forKey: .uvIndex)
            self.windSpeedKilometersPerHour = try c.decodeIfPresent(Double.self, forKey: .windSpeedKilometersPerHour)
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        // MARK: - Validation

        /// Validates timestamp finiteness, temperature and metric bounds, and SF Symbol syntax.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when any field violates its contract bounds.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateDate(date, name: "Hour.date")
            try WeatherForecastValidation.validateFinite(
                temperatureCelsius, in: Limits.temperatureCelsiusRange, name: "Hour.temperatureCelsius"
            )
            try WeatherForecastValidation.validateSymbol(conditionSymbol, name: "Hour.conditionSymbol")
            try WeatherForecastValidation.validateOptionalInt(
                precipitationChancePercent, in: Limits.percentageRange, name: "Hour.precipitationChancePercent"
            )
            try WeatherForecastValidation.validateOptionalInt(
                uvIndex, in: Limits.hourlyUVIndexRange, name: "Hour.uvIndex"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                windSpeedKilometersPerHour,
                in: Limits.windSpeedKilometersPerHourRange,
                name: "Hour.windSpeedKilometersPerHour"
            )

        }

    }

    /// Represents a single daily forecast entry.
    public struct Day: Sendable, Hashable, Codable, Identifiable {

        // MARK: - Properties

        /// Start timestamp of the forecast day.
        public let date: Date

        /// Daily minimum temperature in degrees Celsius (`-150.0...100.0`, `<= highCelsius`).
        public let lowCelsius: Double

        /// Daily maximum temperature in degrees Celsius (`-150.0...100.0`, `>= lowCelsius`).
        public let highCelsius: Double

        /// SF Symbol name representing this day's condition, bounded to `128` UTF-8 bytes.
        public let conditionSymbol: String

        /// Optional precipitation probability percentage in `0...100`.
        public let precipitationChancePercent: Int?

        /// Optional expected liquid precipitation accumulation in millimeters (`0.0...10_000.0`).
        public let precipitationMillimeters: Double?

        /// Optional sunrise timestamp for this day.
        public let sunrise: Date?

        /// Optional sunset timestamp for this day.
        public let sunset: Date?

        /// Stable `Identifiable` key matching `date`.
        public var id: Date { date }

        // MARK: - Lifecycle

        /// Creates a daily forecast entry.
        ///
        /// - Parameters:
        ///   - date: Start timestamp of the forecast day.
        ///   - lowCelsius: Daily minimum temperature in degrees Celsius.
        ///   - highCelsius: Daily maximum temperature in degrees Celsius.
        ///   - conditionSymbol: SF Symbol name for the day's weather condition.
        ///   - precipitationChancePercent: Optional precipitation chance in `0...100`.
        ///   - precipitationMillimeters: Optional precipitation accumulation in millimeters.
        ///   - sunrise: Optional sunrise timestamp.
        ///   - sunset: Optional sunset timestamp.
        public init(
            date: Date,
            lowCelsius: Double,
            highCelsius: Double,
            conditionSymbol: String,
            precipitationChancePercent: Int? = nil,
            precipitationMillimeters: Double? = nil,
            sunrise: Date? = nil,
            sunset: Date? = nil
        ) {

            self.date                       = date
            self.lowCelsius                 = lowCelsius
            self.highCelsius                = highCelsius
            self.conditionSymbol            = conditionSymbol
            self.precipitationChancePercent = precipitationChancePercent
            self.precipitationMillimeters   = precipitationMillimeters
            self.sunrise                    = sunrise
            self.sunset                     = sunset

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case date, lowCelsius, highCelsius, conditionSymbol
            case precipitationChancePercent, precipitationMillimeters, sunrise, sunset

        }

        /// Decodes a daily forecast entry and enforces temperature ordering, symbol, and range invariants.
        ///
        /// - Parameter decoder: Decoder supplying the encoded daily entry.
        ///
        /// - Throws: `DecodingError` if any field is missing, malformed, or out of bounds.
        public init(from decoder: any Decoder) throws {

            let c                           = try decoder.container(keyedBy: CodingKeys.self)
            self.date                       = try c.decode(Date.self, forKey: .date)
            self.lowCelsius                 = try c.decode(Double.self, forKey: .lowCelsius)
            self.highCelsius                = try c.decode(Double.self, forKey: .highCelsius)
            self.conditionSymbol            = try c.decode(String.self, forKey: .conditionSymbol)
            self.precipitationChancePercent = try c.decodeIfPresent(Int.self, forKey: .precipitationChancePercent)
            self.precipitationMillimeters   = try c.decodeIfPresent(Double.self, forKey: .precipitationMillimeters)
            self.sunrise                    = try c.decodeIfPresent(Date.self, forKey: .sunrise)
            self.sunset                     = try c.decodeIfPresent(Date.self, forKey: .sunset)
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        // MARK: - Validation

        /// Validates timestamps, temperature bounds and ordering (`lowCelsius <= highCelsius`), and symbol syntax.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when any field violates its contract bounds.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateDate(date, name: "Day.date")
            try WeatherForecastValidation.validateFinite(
                lowCelsius, in: Limits.temperatureCelsiusRange, name: "Day.lowCelsius"
            )
            try WeatherForecastValidation.validateFinite(
                highCelsius, in: Limits.temperatureCelsiusRange, name: "Day.highCelsius"
            )
            guard lowCelsius <= highCelsius else {

                throw .invalidWirePayload(reason: "Day.lowCelsius must not exceed Day.highCelsius.")

            }

            try WeatherForecastValidation.validateSymbol(conditionSymbol, name: "Day.conditionSymbol")
            try WeatherForecastValidation.validateOptionalInt(
                precipitationChancePercent, in: Limits.percentageRange, name: "Day.precipitationChancePercent"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                precipitationMillimeters,
                in: Limits.precipitationMillimetersRange,
                name: "Day.precipitationMillimeters"
            )
            try WeatherForecastValidation.validateOptionalDate(sunrise, name: "Day.sunrise")
            try WeatherForecastValidation.validateOptionalDate(sunset, name: "Day.sunset")

        }

    }

    /// Represents optional atmospheric, wind, precipitation, and lunar metrics accompanying a forecast.
    public struct Detail: Sendable, Hashable, Codable {

        // MARK: - Properties

        /// Apparent ("feels like") temperature in degrees Celsius (`-150.0...100.0`).
        public let feelsLikeCelsius: Double?

        /// Dew point temperature in degrees Celsius (`-150.0...100.0`).
        public let dewPointCelsius: Double?

        /// Relative humidity percentage in `0...100`.
        public let humidityPercent: Int?

        /// Current UV index in `0.0...50.0`.
        public let uvIndex: Double?

        /// Sustained wind speed in kilometers per hour (`0.0...1_000.0`).
        public let windSpeedKilometersPerHour: Double?

        /// Peak wind gust speed in kilometers per hour (`0.0...1_000.0`).
        public let windGustKilometersPerHour: Double?

        /// Meteorological wind bearing in degrees clockwise from true north (`0.0...360.0`).
        public let windDirectionDegrees: Double?

        /// Horizontal visibility distance in meters (`0.0...1_000_000.0`).
        public let visibilityMeters: Double?

        /// Barometric pressure in hectopascals (`300.0...1_200.0`).
        public let pressureHectopascals: Double?

        /// Short-term barometric pressure direction trend.
        public let pressureTrend: PressureTrend?

        /// Liquid precipitation recorded over the past 24 hours in millimeters (`0.0...10_000.0`).
        public let precipitationLast24HoursMillimeters: Double?

        /// Liquid precipitation expected over the next 24 hours in millimeters (`0.0...10_000.0`).
        public let precipitationNext24HoursMillimeters: Double?

        /// Current astronomical lunar phase.
        public let moonPhase: MoonPhase?

        /// Moonrise timestamp for the current day.
        public let moonrise: Date?

        /// Moonset timestamp for the current day.
        public let moonset: Date?

        /// Historical baseline average daily high temperature in degrees Celsius (`-150.0...100.0`).
        public let averageHighCelsius: Double?

        // MARK: - Lifecycle

        /// Creates a detailed weather metrics payload with all fields optional for partial forecasts.
        ///
        /// - Parameters:
        ///   - feelsLikeCelsius: Apparent temperature in degrees Celsius.
        ///   - dewPointCelsius: Dew point temperature in degrees Celsius.
        ///   - humidityPercent: Relative humidity percentage (`0...100`).
        ///   - uvIndex: UV index (`0.0...50.0`).
        ///   - windSpeedKilometersPerHour: Sustained wind speed in kilometers per hour.
        ///   - windGustKilometersPerHour: Wind gust speed in kilometers per hour.
        ///   - windDirectionDegrees: Wind bearing in degrees (`0.0...360.0`).
        ///   - visibilityMeters: Horizontal visibility in meters.
        ///   - pressureHectopascals: Barometric pressure in hectopascals.
        ///   - pressureTrend: Directional barometric pressure trend.
        ///   - precipitationLast24HoursMillimeters: Past 24-hour precipitation in millimeters.
        ///   - precipitationNext24HoursMillimeters: Next 24-hour precipitation in millimeters.
        ///   - moonPhase: Current lunar phase.
        ///   - moonrise: Moonrise timestamp.
        ///   - moonset: Moonset timestamp.
        ///   - averageHighCelsius: Historical average daily high temperature in degrees Celsius.
        public init(
            feelsLikeCelsius: Double? = nil,
            dewPointCelsius: Double? = nil,
            humidityPercent: Int? = nil,
            uvIndex: Double? = nil,
            windSpeedKilometersPerHour: Double? = nil,
            windGustKilometersPerHour: Double? = nil,
            windDirectionDegrees: Double? = nil,
            visibilityMeters: Double? = nil,
            pressureHectopascals: Double? = nil,
            pressureTrend: PressureTrend? = nil,
            precipitationLast24HoursMillimeters: Double? = nil,
            precipitationNext24HoursMillimeters: Double? = nil,
            moonPhase: MoonPhase? = nil,
            moonrise: Date? = nil,
            moonset: Date? = nil,
            averageHighCelsius: Double? = nil
        ) {

            self.feelsLikeCelsius                    = feelsLikeCelsius
            self.dewPointCelsius                     = dewPointCelsius
            self.humidityPercent                     = humidityPercent
            self.uvIndex                             = uvIndex
            self.windSpeedKilometersPerHour          = windSpeedKilometersPerHour
            self.windGustKilometersPerHour           = windGustKilometersPerHour
            self.windDirectionDegrees                = windDirectionDegrees
            self.visibilityMeters                    = visibilityMeters
            self.pressureHectopascals                = pressureHectopascals
            self.pressureTrend                       = pressureTrend
            self.precipitationLast24HoursMillimeters = precipitationLast24HoursMillimeters
            self.precipitationNext24HoursMillimeters = precipitationNext24HoursMillimeters
            self.moonPhase                           = moonPhase
            self.moonrise                            = moonrise
            self.moonset                             = moonset
            self.averageHighCelsius                  = averageHighCelsius

        }

        // MARK: - Codable

        private enum CodingKeys: String, CodingKey {

            case feelsLikeCelsius, dewPointCelsius, humidityPercent, uvIndex
            case windSpeedKilometersPerHour, windGustKilometersPerHour, windDirectionDegrees
            case visibilityMeters, pressureHectopascals, pressureTrend
            case precipitationLast24HoursMillimeters, precipitationNext24HoursMillimeters
            case moonPhase, moonrise, moonset, averageHighCelsius

        }

        /// Decodes weather detail metrics and validates all present numeric and timestamp bounds.
        ///
        /// - Parameter decoder: Decoder supplying the encoded detail payload.
        ///
        /// - Throws: `DecodingError` if any present field is malformed or out of bounds.
        public init(from decoder: any Decoder) throws {

            let c                                    = try decoder.container(keyedBy: CodingKeys.self)
            self.feelsLikeCelsius                    = try c.decodeIfPresent(Double.self, forKey: .feelsLikeCelsius)
            self.dewPointCelsius                     = try c.decodeIfPresent(Double.self, forKey: .dewPointCelsius)
            self.humidityPercent                     = try c.decodeIfPresent(Int.self, forKey: .humidityPercent)
            self.uvIndex                             = try c.decodeIfPresent(Double.self, forKey: .uvIndex)
            self.windSpeedKilometersPerHour          = try c.decodeIfPresent(
                Double.self, forKey: .windSpeedKilometersPerHour
            )
            self.windGustKilometersPerHour           = try c.decodeIfPresent(
                Double.self, forKey: .windGustKilometersPerHour
            )
            self.windDirectionDegrees                = try c.decodeIfPresent(Double.self, forKey: .windDirectionDegrees)
            self.visibilityMeters                    = try c.decodeIfPresent(Double.self, forKey: .visibilityMeters)
            self.pressureHectopascals                = try c.decodeIfPresent(Double.self, forKey: .pressureHectopascals)
            self.pressureTrend                       = try c.decodeIfPresent(PressureTrend.self, forKey: .pressureTrend)
            self.precipitationLast24HoursMillimeters = try c.decodeIfPresent(
                Double.self, forKey: .precipitationLast24HoursMillimeters
            )
            self.precipitationNext24HoursMillimeters = try c.decodeIfPresent(
                Double.self, forKey: .precipitationNext24HoursMillimeters
            )
            self.moonPhase                           = try c.decodeIfPresent(MoonPhase.self, forKey: .moonPhase)
            self.moonrise                            = try c.decodeIfPresent(Date.self, forKey: .moonrise)
            self.moonset                             = try c.decodeIfPresent(Date.self, forKey: .moonset)
            self.averageHighCelsius                  = try c.decodeIfPresent(Double.self, forKey: .averageHighCelsius)
            try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

        }

        // MARK: - Validation

        /// Validates all present numeric metrics and celestial timestamps against physical bounds.
        ///
        /// - Throws: `MacHooError.invalidWirePayload` when any present field is non-finite or out of range.
        public func validate() throws(MacHooError) {

            try WeatherForecastValidation.validateOptionalFinite(
                feelsLikeCelsius, in: Limits.temperatureCelsiusRange, name: "Detail.feelsLikeCelsius"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                dewPointCelsius, in: Limits.temperatureCelsiusRange, name: "Detail.dewPointCelsius"
            )
            try WeatherForecastValidation.validateOptionalInt(
                humidityPercent, in: Limits.percentageRange, name: "Detail.humidityPercent"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                uvIndex, in: Limits.uvIndexRange, name: "Detail.uvIndex"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                windSpeedKilometersPerHour,
                in: Limits.windSpeedKilometersPerHourRange,
                name: "Detail.windSpeedKilometersPerHour"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                windGustKilometersPerHour,
                in: Limits.windSpeedKilometersPerHourRange,
                name: "Detail.windGustKilometersPerHour"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                windDirectionDegrees, in: Limits.windDirectionDegreesRange, name: "Detail.windDirectionDegrees"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                visibilityMeters, in: Limits.visibilityMetersRange, name: "Detail.visibilityMeters"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                pressureHectopascals, in: Limits.pressureHectopascalsRange, name: "Detail.pressureHectopascals"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                precipitationLast24HoursMillimeters,
                in: Limits.precipitationMillimetersRange,
                name: "Detail.precipitationLast24HoursMillimeters"
            )
            try WeatherForecastValidation.validateOptionalFinite(
                precipitationNext24HoursMillimeters,
                in: Limits.precipitationMillimetersRange,
                name: "Detail.precipitationNext24HoursMillimeters"
            )
            try WeatherForecastValidation.validateOptionalDate(moonrise, name: "Detail.moonrise")
            try WeatherForecastValidation.validateOptionalDate(moonset, name: "Detail.moonset")
            try WeatherForecastValidation.validateOptionalFinite(
                averageHighCelsius, in: Limits.temperatureCelsiusRange, name: "Detail.averageHighCelsius"
            )

        }

    }

    // MARK: - Properties

    /// Optional IANA time zone identifier for formatting forecast timestamps (for example `"Asia/Tokyo"`).
    public let timeZoneIdentifier: String?

    /// Optional timestamp after which the host considers this forecast stale.
    public let expiresAt: Date?

    /// Optional daily high temperature for today in degrees Celsius (`-150.0...100.0`).
    public let highCelsius: Double?

    /// Optional daily low temperature for today in degrees Celsius (`-150.0...100.0`).
    public let lowCelsius: Double?

    /// Optional sunrise timestamp for the current day.
    public let sunrise: Date?

    /// Optional sunset timestamp for the current day.
    public let sunset: Date?

    /// Optional provider-neutral sky presentation metadata.
    public let sky: Sky?

    /// Optional air quality reading and category label.
    public let airQuality: AirQuality?

    /// Optional provider attribution display metadata and HTTPS links.
    public let attribution: Attribution?

    /// Hourly forecast entries, bounded to `Limits.maxHourlyCount` (`24`) with unique timestamps.
    public let hourly: [Hour]

    /// Daily forecast entries, bounded to `Limits.maxDailyCount` (`10`) with unique timestamps.
    public let daily: [Day]

    /// Optional current atmospheric, wind, precipitation, and lunar metrics.
    public let detail: Detail?

    /// Resolves `timeZoneIdentifier` into a `TimeZone`, or returns `nil` when absent or unrecognized.
    public var timeZone: TimeZone? {

        timeZoneIdentifier.flatMap(TimeZone.init(identifier:))

    }

    // MARK: - Lifecycle

    /// Creates a weather forecast payload.
    ///
    /// - Parameters:
    ///   - timeZoneIdentifier: Optional IANA time zone identifier.
    ///   - expiresAt: Optional forecast staleness expiration timestamp.
    ///   - highCelsius: Optional daily high temperature in degrees Celsius.
    ///   - lowCelsius: Optional daily low temperature in degrees Celsius.
    ///   - sunrise: Optional current-day sunrise timestamp.
    ///   - sunset: Optional current-day sunset timestamp.
    ///   - sky: Optional nonproprietary sky metadata.
    ///   - airQuality: Optional air quality reading.
    ///   - attribution: Optional provider attribution display metadata.
    ///   - hourly: Hourly forecast entries (`0...24`); defaults to `[]`.
    ///   - daily: Daily forecast entries (`0...10`); defaults to `[]`.
    ///   - detail: Optional atmospheric and celestial details.
    public init(
        timeZoneIdentifier: String? = nil,
        expiresAt: Date? = nil,
        highCelsius: Double? = nil,
        lowCelsius: Double? = nil,
        sunrise: Date? = nil,
        sunset: Date? = nil,
        sky: Sky? = nil,
        airQuality: AirQuality? = nil,
        attribution: Attribution? = nil,
        hourly: [Hour] = [],
        daily: [Day] = [],
        detail: Detail? = nil
    ) {

        self.timeZoneIdentifier = timeZoneIdentifier
        self.expiresAt          = expiresAt
        self.highCelsius        = highCelsius
        self.lowCelsius         = lowCelsius
        self.sunrise            = sunrise
        self.sunset             = sunset
        self.sky                = sky
        self.airQuality         = airQuality
        self.attribution        = attribution
        self.hourly             = hourly
        self.daily              = daily
        self.detail             = detail

    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {

        case timeZoneIdentifier, expiresAt, highCelsius, lowCelsius
        case sunrise, sunset, sky, airQuality, attribution, hourly, daily, detail

    }

    /// Decodes a forecast payload, defaulting omitted series to empty arrays and validating all bounds.
    ///
    /// - Parameter decoder: Decoder supplying the encoded forecast payload.
    ///
    /// - Throws: `DecodingError` if any field is malformed, non-finite, or violates bounds.
    public init(from decoder: any Decoder) throws {

        let c                   = try decoder.container(keyedBy: CodingKeys.self)
        self.timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        self.expiresAt          = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.highCelsius        = try c.decodeIfPresent(Double.self, forKey: .highCelsius)
        self.lowCelsius         = try c.decodeIfPresent(Double.self, forKey: .lowCelsius)
        self.sunrise            = try c.decodeIfPresent(Date.self, forKey: .sunrise)
        self.sunset             = try c.decodeIfPresent(Date.self, forKey: .sunset)
        self.sky                = try c.decodeIfPresent(Sky.self, forKey: .sky)
        self.airQuality         = try c.decodeIfPresent(AirQuality.self, forKey: .airQuality)
        self.attribution        = try c.decodeIfPresent(Attribution.self, forKey: .attribution)
        self.hourly             = try Self.decodeSeries(from: c, key: .hourly, limit: Limits.maxHourlyCount)
        self.daily              = try Self.decodeSeries(from: c, key: .daily, limit: Limits.maxDailyCount)
        self.detail             = try c.decodeIfPresent(Detail.self, forKey: .detail)
        try WeatherForecastValidation.validateDecoding(self.validate, codingPath: decoder.codingPath)

    }

    // Check the cap before decoding any surplus rows, even for decoders that cannot report a count.
    private static func decodeSeries<Row: Decodable>(
        from fields: KeyedDecodingContainer<CodingKeys>, key: CodingKeys, limit: Int
    ) throws -> [Row] {

        guard fields.contains(key), try !fields.decodeNil(forKey: key) else { return [] }
        var series = try fields.nestedUnkeyedContainer(forKey: key)
        var rows: [Row] = []
        while !series.isAtEnd {

            guard rows.count < limit, (series.count ?? 0) <= limit else {

                throw DecodingError.dataCorruptedError(in: series, debugDescription: "Forecast exceeds \(limit) rows.")

            }
            rows.append(try series.decode(Row.self))

        }
        return rows

    }

    // MARK: - Public API

    /// Returns `true` when `expiresAt` is set and at or before `date`.
    ///
    /// - Parameter date: Reference instant to evaluate against; defaults to the current date.
    ///
    /// - Returns: `true` if `expiresAt` has elapsed; `false` when `expiresAt` is `nil` or in the future.
    public func isExpired(asOf date: Date = Date()) -> Bool {

        guard let expiresAt else { return false }
        return date >= expiresAt

    }

    // MARK: - Validation

    /// Validates all top-level and nested forecast invariants, array caps, timestamp uniqueness, and URLs.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` when any field violates its schema or bounds.
    public func validate() throws(MacHooError) {

        if let timeZoneIdentifier {

            try WeatherForecastValidation.validateTimeZone(timeZoneIdentifier)

        }
        try WeatherForecastValidation.validateOptionalDate(expiresAt, name: "WeatherForecast.expiresAt")
        try WeatherForecastValidation.validateOptionalFinite(
            highCelsius, in: Limits.temperatureCelsiusRange, name: "WeatherForecast.highCelsius"
        )
        try WeatherForecastValidation.validateOptionalFinite(
            lowCelsius, in: Limits.temperatureCelsiusRange, name: "WeatherForecast.lowCelsius"
        )
        if let lowCelsius, let highCelsius, lowCelsius > highCelsius {

            throw .invalidWirePayload(reason: "WeatherForecast.lowCelsius must not exceed highCelsius.")

        }
        try WeatherForecastValidation.validateOptionalDate(sunrise, name: "WeatherForecast.sunrise")
        try WeatherForecastValidation.validateOptionalDate(sunset, name: "WeatherForecast.sunset")
        try sky?.validate()
        try airQuality?.validate()
        try attribution?.validate()
        try WeatherForecastValidation.validateSeries(
            hourly,
            maxCount: Limits.maxHourlyCount,
            name: "WeatherForecast.hourly",
            date: \.date,
            validateElement: { (entry) throws(MacHooError) in try entry.validate() }
        )
        try WeatherForecastValidation.validateSeries(
            daily,
            maxCount: Limits.maxDailyCount,
            name: "WeatherForecast.daily",
            date: \.date,
            validateElement: { (entry) throws(MacHooError) in try entry.validate() }
        )
        try detail?.validate()

    }

}

// MARK: - Private Validation

private enum WeatherForecastValidation {

    static func validateFinite(
        _ value: Double,
        in range: ClosedRange<Double>,
        name: String
    ) throws(MacHooError) {

        // WARNING: Check isFinite explicitly alongside ClosedRange.contains so IEEE 754 NaN and
        // infinities never slip past boundary assertions.
        guard value.isFinite, range.contains(value) else {

            throw .invalidWirePayload(
                reason: "\(name) must be finite and within \(range.lowerBound)...\(range.upperBound)."
            )

        }

    }

    static func validateOptionalFinite(
        _ value: Double?,
        in range: ClosedRange<Double>,
        name: String
    ) throws(MacHooError) {

        if let value { try validateFinite(value, in: range, name: name) }

    }

    static func validateInt(
        _ value: Int,
        in range: ClosedRange<Int>,
        name: String
    ) throws(MacHooError) {

        guard range.contains(value) else {

            throw .invalidWirePayload(reason: "\(name) must be within \(range.lowerBound)...\(range.upperBound).")

        }

    }

    static func validateOptionalInt(
        _ value: Int?,
        in range: ClosedRange<Int>,
        name: String
    ) throws(MacHooError) {

        if let value { try validateInt(value, in: range, name: name) }

    }

    static func validateDate(_ value: Date, name: String) throws(MacHooError) {

        let epoch = value.timeIntervalSince1970
        guard epoch.isFinite, WeatherForecast.Limits.validEpochRange.contains(epoch) else {

            throw .invalidWirePayload(reason: "\(name) must be a finite timestamp within supported bounds.")

        }

    }

    static func validateOptionalDate(_ value: Date?, name: String) throws(MacHooError) {

        if let value { try validateDate(value, name: name) }

    }

    static func validateSeries<Element>(
        _ elements: [Element],
        maxCount: Int,
        name: String,
        date: (Element) -> Date,
        validateElement: (Element) throws(MacHooError) -> Void
    ) throws(MacHooError) {

        guard elements.count <= maxCount else {

            throw .invalidWirePayload(reason: "\(name) exceeds maximum count of \(maxCount).")

        }

        // Duplicate timestamps break Identifiable row identity in SwiftUI ForEach views downstream.
        var seen = Set<Date>()
        seen.reserveCapacity(elements.count)
        for element in elements {

            try validateElement(element)
            guard seen.insert(date(element)).inserted else {

                throw .invalidWirePayload(reason: "\(name) contains duplicate timestamps.")

            }

        }

    }

    static func validateDisplayText(
        _ value: String,
        maxUTF8Bytes: Int,
        name: String
    ) throws(MacHooError) {

        guard value.utf8.count <= maxUTF8Bytes else {

            throw .invalidWirePayload(reason: "\(name) exceeds maximum length of \(maxUTF8Bytes) UTF-8 bytes.")

        }
        guard value.unicodeScalars.contains(where: { !$0.properties.isWhitespace }) else {

            throw .invalidWirePayload(reason: "\(name) must not be empty or whitespace-only.")

        }
        guard !containsControlScalars(value) else {

            throw .invalidWirePayload(reason: "\(name) must not contain control characters.")

        }

    }

    static func validateSymbol(_ value: String, name: String) throws(MacHooError) {

        let limit = WeatherForecast.Limits.maxConditionSymbolUTF8Bytes
        guard !value.isEmpty, value.utf8.count <= limit else {

            throw .invalidWirePayload(reason: "\(name) must be non-empty and at most \(limit) UTF-8 bytes.")

        }

        let validScalars = value.unicodeScalars.allSatisfy { scalar in

            let v = scalar.value
            return (v >= 48 && v <= 57)
                || (v >= 65 && v <= 90)
                || (v >= 97 && v <= 122)
                || v == 46 || v == 95 || v == 45

        }
        guard validScalars else {

            throw .invalidWirePayload(reason: "\(name) must contain only ASCII symbol identifier characters.")

        }

    }

    static func validateTimeZone(_ value: String) throws(MacHooError) {

        guard !value.isEmpty,
              value.utf8.count <= WeatherForecast.Limits.maxTimeZoneIdentifierUTF8Bytes,
              !containsWhitespaceOrControlScalars(value),
              TimeZone(identifier: value) != nil
        else {

            throw .invalidWirePayload(reason: "WeatherForecast.timeZoneIdentifier is not a valid IANA time zone.")

        }

    }

    static func decodeHTTPSURL<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key,
        name: String
    ) throws -> URL? {

        guard let raw = try container.decodeIfPresent(String.self, forKey: key) else { return nil }

        // SAFETY: Decode as a raw String rather than URL(from:) to reject relative-URL JSON objects
        // and stop Foundation's permissive URL(string:) from silently percent-encoding spaces or
        // control characters before lexical validation runs.
        try validateDecoding(
            { try validateHTTPSURLString(raw, name: name) },
            codingPath: container.codingPath + [key]
        )

        guard let url = URL(string: raw) else {

            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "\(name) could not be parsed as an HTTPS URL."
            )

        }

        return url

    }

    static func validateOptionalHTTPSURL(_ url: URL?, name: String) throws(MacHooError) {

        if let url { try validateHTTPSURL(url, name: name) }

    }

    static func validateHTTPSURL(_ url: URL, name: String) throws(MacHooError) {

        guard url.baseURL == nil else {

            throw .invalidWirePayload(reason: "\(name) must be an absolute HTTPS URL without a relative base.")

        }
        try validateHTTPSURLString(url.absoluteString, name: name)

    }

    static func validateHTTPSURLString(_ raw: String, name: String) throws(MacHooError) {

        guard !raw.isEmpty,
              raw.utf8.count <= WeatherForecast.Limits.maxURLUTF8Bytes,
              !containsWhitespaceOrControlScalars(raw),
              !raw.contains("\\"),
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.percentEncodedUser == nil,
              components.percentEncodedPassword == nil,
              let host = components.host,
              !host.isEmpty,
              host.utf8.count <= 253,
              host != ".",
              host != "..",
              host.unicodeScalars.contains(where: isASCIIAlphanumeric)
        else {

            throw .invalidWirePayload(reason: "\(name) must be a valid credential-free HTTPS URL with a host.")

        }

        if let port = components.port, !(1...65_535).contains(port) {

            throw .invalidWirePayload(reason: "\(name) port must be within 1...65535.")

        }

    }

    static func validateDecoding(
        _ check: () throws -> Void,
        codingPath: [any CodingKey]
    ) throws {

        do {

            try check()

        } catch {

            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: codingPath,
                    debugDescription: error.localizedDescription,
                    underlyingError: error
                )
            )

        }

    }

    private static func containsControlScalars(_ string: String) -> Bool {

        string.unicodeScalars.contains { scalar in

            scalar.value < 0x20 || scalar.value == 0x7F || (scalar.value >= 0x80 && scalar.value <= 0x9F)

        }

    }

    private static func containsWhitespaceOrControlScalars(_ string: String) -> Bool {

        string.unicodeScalars.contains { scalar in

            scalar.value <= 0x20
                || scalar.value == 0x7F
                || (scalar.value >= 0x80 && scalar.value <= 0x9F)
                || scalar.properties.isWhitespace

        }

    }

    private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {

        let v = scalar.value
        return (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122)

    }

}
