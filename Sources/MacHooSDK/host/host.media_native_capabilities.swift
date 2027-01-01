import Foundation

// MARK: - Media Catalog, Search & Artist Browsing

/// Classifies an entry returned by host-mediated media library or catalog search.
public enum MediaCatalogItemKind: String, CaseIterable, Sendable, Hashable, Codable {

    case track
    case album
    case artist
    case playlist

}

/// Describes a playable or browsable item in a host media catalog, search result, or history list.
public struct MediaCatalogItem: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let kind: MediaCatalogItemKind
    public let title: String
    public let subtitle: String
    public let album: String?
    public let duration: TimeInterval?
    public let isExplicit: Bool
    public let artworkData: Data?

    public init(
        id: String,
        kind: MediaCatalogItemKind,
        title: String,
        subtitle: String = "",
        album: String? = nil,
        duration: TimeInterval? = nil,
        isExplicit: Bool = false,
        artworkData: Data? = nil
    ) {

        self.id          = id
        self.kind        = kind
        self.title       = title
        self.subtitle    = subtitle
        self.album       = album
        self.duration    = duration.map { $0.isFinite ? max(0, $0) : 0 }
        self.isExplicit  = isExplicit
        self.artworkData = artworkData

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            kind: c.decode(MediaCatalogItemKind.self, forKey: .kind),
            title: c.decode(String.self, forKey: .title),
            subtitle: c.decodeIfPresent(String.self, forKey: .subtitle) ?? "",
            album: c.decodeIfPresent(String.self, forKey: .album),
            duration: c.decodeIfPresent(TimeInterval.self, forKey: .duration),
            isExplicit: c.decodeIfPresent(Bool.self, forKey: .isExplicit) ?? false,
            artworkData: c.decodeIfPresent(Data.self, forKey: .artworkData)
        )

    }

}

/// Groups search hits returned by `MediaCatalogCapability.search(_:limit:)`.
public struct MediaSearchResults: Sendable, Hashable, Codable {

    public let query: String
    public let tracks: [MediaCatalogItem]
    public let artists: [MediaCatalogItem]
    public let albums: [MediaCatalogItem]
    public let playlists: [MediaCatalogItem]

    public static let empty = MediaSearchResults(query: "", tracks: [], artists: [], albums: [], playlists: [])

    public init(
        query: String,
        tracks: [MediaCatalogItem] = [],
        artists: [MediaCatalogItem] = [],
        albums: [MediaCatalogItem] = [],
        playlists: [MediaCatalogItem] = []
    ) {

        self.query     = query
        self.tracks    = tracks
        self.artists   = artists
        self.albums    = albums
        self.playlists = playlists

    }

    public var isEmpty: Bool {

        tracks.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty

    }

}

/// Represents an artist profile resolved through the host media catalog provider.
public struct MediaArtistDetail: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let bio: String?
    public let accentHex: String?
    public let artworkData: Data?
    public let topTracks: [MediaCatalogItem]
    public let albums: [MediaCatalogItem]

    public init(
        id: String,
        name: String,
        bio: String? = nil,
        accentHex: String? = nil,
        artworkData: Data? = nil,
        topTracks: [MediaCatalogItem] = [],
        albums: [MediaCatalogItem] = []
    ) {

        self.id          = id
        self.name        = name
        self.bio         = bio
        self.accentHex   = accentHex
        self.artworkData = artworkData
        self.topTracks   = topTracks
        self.albums      = albums

    }

}

/// Summarizes a user playlist exposed for quick track addition.
public struct MediaPlaylistSummary: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let trackCount: Int?

    public init(id: String, name: String, trackCount: Int? = nil) {

        self.id         = id
        self.name       = name
        self.trackCount = trackCount

    }

}

/// Provides host-mediated media catalog search, artist browsing, listening history, and playlist actions.
@MainActor
public protocol MediaCatalogCapability: AnyObject {

    func search(query: String, limit: Int) async throws -> MediaSearchResults
    func loadArtist(id: String) async throws -> MediaArtistDetail?
    func loadMostPlayed(limit: Int) async throws -> [MediaCatalogItem]
    func loadPlaylists() async throws -> [MediaPlaylistSummary]
    func playCatalogItem(id: String, kind: MediaCatalogItemKind) async throws
    func addTrackToPlaylist(trackID: String, playlistID: String) async throws

}

public extension MediaCatalogCapability {

    func search(query: String, limit: Int) async throws -> MediaSearchResults { .empty }
    func search(query: String) async throws -> MediaSearchResults { try await search(query: query, limit: 20) }
    func loadArtist(id: String) async throws -> MediaArtistDetail? { nil }
    func loadMostPlayed(limit: Int) async throws -> [MediaCatalogItem] { [] }
    func loadMostPlayed() async throws -> [MediaCatalogItem] { try await loadMostPlayed(limit: 12) }
    func loadPlaylists() async throws -> [MediaPlaylistSummary] { [] }
    func playCatalogItem(id: String, kind: MediaCatalogItemKind) async throws {}
    func addTrackToPlaylist(trackID: String, playlistID: String) async throws {}

}

// MARK: - Media Equalizer, Automix & Live Spectrum

/// Captures host-managed audio equalizer bands, preamp, active preset, and automix state.
public struct MediaEqualizerSnapshot: Sendable, Hashable, Codable {

    public let isEnabled: Bool
    public let presetName: String
    public let availablePresets: [String]
    /// Ordered gain values in decibels (`-12.0...12.0`), typically 10 ISO bands (`32 Hz` – `16 kHz`).
    public let bandGainsDB: [Double]
    public let preampDB: Double
    public let isAutomixEnabled: Bool

    public static let flat = MediaEqualizerSnapshot(
        isEnabled: false,
        presetName: "Flat",
        availablePresets: ["Flat", "Acoustic", "Bass Booster", "Electronic", "Jazz", "Late Night", "Vocal Booster"],
        bandGainsDB: Array(repeating: 0, count: 10),
        preampDB: 0,
        isAutomixEnabled: false
    )

    public init(
        isEnabled: Bool,
        presetName: String,
        availablePresets: [String] = MediaEqualizerSnapshot.flat.availablePresets,
        bandGainsDB: [Double] = Array(repeating: 0, count: 10),
        preampDB: Double = 0,
        isAutomixEnabled: Bool = false
    ) {

        self.isEnabled        = isEnabled
        self.presetName       = presetName
        self.availablePresets = availablePresets
        self.bandGainsDB      = bandGainsDB.map { $0.isFinite ? min(max($0, -12), 12) : 0 }
        self.preampDB         = preampDB.isFinite ? min(max(preampDB, -12), 12) : 0
        self.isAutomixEnabled = isAutomixEnabled

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            isEnabled: c.decode(Bool.self, forKey: .isEnabled),
            presetName: c.decode(String.self, forKey: .presetName),
            availablePresets: c.decodeIfPresent([String].self, forKey: .availablePresets) ?? Self.flat.availablePresets,
            bandGainsDB: c.decodeIfPresent([Double].self, forKey: .bandGainsDB) ?? Array(repeating: 0, count: 10),
            preampDB: c.decodeIfPresent(Double.self, forKey: .preampDB) ?? 0,
            isAutomixEnabled: c.decodeIfPresent(Bool.self, forKey: .isAutomixEnabled) ?? false
        )

    }

}

/// Provides host-owned equalizer, automix, and on-demand live audio spectrum sampling.
@MainActor
public protocol MediaEqualizerCapability: AnyObject {

    var currentEqualizer: MediaEqualizerSnapshot? { get }
    var onEqualizerChanged: MacHooSignal<MediaEqualizerSnapshot?> { get }

    func liveSpectrumLevels() -> [Double]
    func setEnabled(_ enabled: Bool) async throws
    func selectPreset(_ name: String) async throws
    func setBandGains(_ gainsDB: [Double]) async throws
    func setPreamp(_ preampDB: Double) async throws
    func setAutomixEnabled(_ enabled: Bool) async throws

}

public extension MediaEqualizerCapability {

    var currentEqualizer: MediaEqualizerSnapshot? { nil }
    var onEqualizerChanged: MacHooSignal<MediaEqualizerSnapshot?> { DefaultHostCapabilities.noop.onEqualizerChanged }

    func liveSpectrumLevels() -> [Double] { [] }
    func setEnabled(_ enabled: Bool) async throws {}
    func selectPreset(_ name: String) async throws {}
    func setBandGains(_ gainsDB: [Double]) async throws {}
    func setPreamp(_ preampDB: Double) async throws {}
    func setAutomixEnabled(_ enabled: Bool) async throws {}

}

// MARK: - Native Media Artwork Assets

/// Provides host-validated artwork bytes and local/cached animated artwork stream URLs to in-process views.
@MainActor
public protocol MediaArtworkCapability: AnyObject {

    /// Resolves host-cached artwork image bytes for `trackID`, or `nil` when unavailable.
    func artworkData(forTrackID trackID: String) -> Data?

    /// Resolves an opaque `artworkMotionReference` from `MediaPlaybackSnapshot` to a host-validated
    /// animated artwork media URL, returning `nil` if the reference is stale or unauthorized.
    func motionArtworkURL(forReference reference: String) -> URL?

}

public extension MediaArtworkCapability {

    func artworkData(forTrackID trackID: String) -> Data? { nil }
    func motionArtworkURL(forReference reference: String) -> URL? { nil }

}

// MARK: - Rich Audio Output & Multi-Route Switching

/// Classifies the physical or wireless transport for an audio output route.
public enum AudioRouteTransport: String, CaseIterable, Sendable, Hashable, Codable {

    case builtIn
    case headphones
    case bluetooth
    case airPlay
    case wirelessTV
    case usb
    case hdmi
    case virtual
    case unknown

    public var defaultSymbolName: String {

        switch self {
        case .builtIn:    "laptopcomputer"
        case .headphones: "headphones"
        case .bluetooth:  "airpodspro"
        case .airPlay:    "airplayaudio"
        case .wirelessTV: "appletv.fill"
        case .usb:        "cable.connector"
        case .hdmi:       "display"
        case .virtual:    "waveform.circle"
        case .unknown:    "hifispeaker"
        }

    }

}

/// Describes a selectable audio output route, including wireless multi-route targets and per-route volume.
public struct AudioOutputRoute: Sendable, Hashable, Codable, Identifiable {

    public let id: String
    public let name: String
    public let transport: AudioRouteTransport
    public let symbolName: String
    public let isCurrent: Bool
    public let isSelected: Bool
    public let supportsMultiRoute: Bool
    public let volume: Double?
    public let batteryPercent: Int?

    public init(
        id: String,
        name: String,
        transport: AudioRouteTransport = .unknown,
        symbolName: String? = nil,
        isCurrent: Bool = false,
        isSelected: Bool = false,
        supportsMultiRoute: Bool = false,
        volume: Double? = nil,
        batteryPercent: Int? = nil
    ) {

        self.id                 = id
        self.name               = name
        self.transport          = transport
        self.symbolName         = symbolName ?? transport.defaultSymbolName
        self.isCurrent          = isCurrent
        self.isSelected         = isSelected || isCurrent
        self.supportsMultiRoute = supportsMultiRoute
        self.volume             = volume.map { $0.isFinite ? min(max($0, 0), 1) : 0 }
        self.batteryPercent     = batteryPercent.map { min(max($0, 0), 100) }

    }

    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            name: c.decode(String.self, forKey: .name),
            transport: c.decodeIfPresent(AudioRouteTransport.self, forKey: .transport) ?? .unknown,
            symbolName: c.decodeIfPresent(String.self, forKey: .symbolName),
            isCurrent: c.decodeIfPresent(Bool.self, forKey: .isCurrent) ?? false,
            isSelected: c.decodeIfPresent(Bool.self, forKey: .isSelected) ?? false,
            supportsMultiRoute: c.decodeIfPresent(Bool.self, forKey: .supportsMultiRoute) ?? false,
            volume: c.decodeIfPresent(Double.self, forKey: .volume),
            batteryPercent: c.decodeIfPresent(Int.self, forKey: .batteryPercent)
        )

    }

}

/// Provides rich audio output route enumeration, single-route switching, and multi-route volume control.
@MainActor
public protocol AudioRoutingCapability: AnyObject {

    var currentRoutes: [AudioOutputRoute] { get }
    var onRoutesChanged: MacHooSignal<[AudioOutputRoute]> { get }

    func selectRoute(id: String) async throws
    func setRouteSelected(id: String, selected: Bool) async throws
    func setRouteVolume(id: String, volume: Double) async throws

}

public extension AudioRoutingCapability {

    var currentRoutes: [AudioOutputRoute] { [] }
    var onRoutesChanged: MacHooSignal<[AudioOutputRoute]> { DefaultHostCapabilities.noop.onRoutesChanged }

    func selectRoute(id: String) async throws {}
    func setRouteSelected(id: String, selected: Bool) async throws {}
    func setRouteVolume(id: String, volume: Double) async throws {}

}
