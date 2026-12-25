import Foundation

enum MusicServiceID: String, Codable, CaseIterable, Identifiable, Sendable {
    case spotify, appleMusic, netease
    var id: String {
        rawValue
    }

    var title: String {
        switch self { case .spotify: "Spotify"; case .appleMusic: "Apple Music"; case .netease: "网易云音乐" }
    }
}

enum MusicResourceScope: String, Codable, Hashable, Sendable { case catalog, library }

struct MusicResourceID: Hashable, Codable, Sendable {
    let service: MusicServiceID
    let kind: MusicCatalogKind
    let scope: MusicResourceScope
    let rawValue: String
    var key: String {
        "\(service.rawValue):\(scope.rawValue):\(kind.rawValue):\(rawValue)"
    }

    init(service: MusicServiceID, kind: MusicCatalogKind, scope: MusicResourceScope, rawValue: String) {
        self.service = service; self.kind = kind; self.scope = scope; self.rawValue = rawValue
    }

    init?(appleURI: String) {
        let parts = appleURI.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "applemusic", let scope = MusicResourceScope(rawValue: String(parts[1])),
              let kind = MusicCatalogKind(rawValue: String(parts[2])), !parts[3].isEmpty else { return nil }
        self.init(service: .appleMusic, kind: kind, scope: scope, rawValue: String(parts[3]))
    }
}

struct MusicServiceCapabilities: Equatable, Sendable {
    var canBrowse = false
    var canPlayCatalog = false
    var canModifyLibrary = false
    var canFavorite = false
    var canEditPlaylists = false
    var canEditQueue = false
    var canSelectQuality = false
    var usesSystemRoutes = false
    static let spotify = Self(canBrowse: true, canPlayCatalog: true)
}

enum MusicAuthorizationState: String, Sendable {
    case notDetermined, denied, restricted, authorized
}

enum AppleMusicConnectionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case webAlternative
    case musicKit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .webAlternative: String(localized: "免会员模式")
        case .musicKit: String(localized: "官方 MusicKit")
        }
    }

    var subtitle: String {
        switch self {
        case .webAlternative: String(localized: "使用系统播放器与 Apple Music 网页接口，无需 Apple 开发者会员")
        case .musicKit: String(localized: "使用官方 MusicKit，需已启用 MusicKit 的签名证书")
        }
    }
}

@MainActor
final class AppleMusicModePreferences {
    static let modeKey = "appleMusic.mode.v1"
    static let webStorefrontKey = "appleMusic.webStorefront.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var mode: AppleMusicConnectionMode {
        get {
            defaults.string(forKey: Self.modeKey)
                .flatMap(AppleMusicConnectionMode.init(rawValue:)) ?? .webAlternative
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.modeKey)
        }
    }

    var webStorefront: String? {
        get {
            defaults.string(forKey: Self.webStorefrontKey)
                .flatMap(Self.normalizedStorefront)
        }
        set {
            if let value = newValue.flatMap(Self.normalizedStorefront) {
                defaults.set(value, forKey: Self.webStorefrontKey)
            } else {
                defaults.removeObject(forKey: Self.webStorefrontKey)
            }
        }
    }

    nonisolated static func normalizedStorefront(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count == 2, trimmed.unicodeScalars.allSatisfy({
            ($0.value >= 97 && $0.value <= 122)
        }) else { return nil }
        return trimmed
    }
}

struct MusicConnectionState: Equatable, Sendable {
    var contextID = UUID()
    var connected = false
    var requesting = false
    /// System authorization enables observation independently of catalog token checks.
    var catalogChecking = false
    var authorization: MusicAuthorizationState = .notDetermined
    var storefront: String?
    var capabilities = MusicServiceCapabilities()
    var error: MusicServiceError?
    var mode: AppleMusicConnectionMode = .webAlternative
    var webAccountAuthenticated = false
}

@MainActor
protocol MusicSessionProviding: AnyObject {
    var currentState: MusicConnectionState { get }
    var connectionStates: AsyncStream<MusicConnectionState> { get }
    func connect() async
    func refresh() async
    func disconnect()
}

enum MusicRepeatMode: String, CaseIterable, Codable, Sendable {
    case off, all, one
    var title: String {
        switch self {
        case .off: String(localized: "关闭")
        case .all: String(localized: "全部循环")
        case .one: String(localized: "单曲循环")
        }
    }
}

@MainActor
protocol MusicPlaybackProviding: AnyObject {
    var playbackSnapshots: AsyncStream<PlaybackSnapshot> { get }
    func start()
    func stop()
    func enterForeground()
    func enterBackground()
    func setBackgroundLyricsEnabled(_ enabled: Bool)
    func refresh() async throws
    func play() async throws
    func pause() async throws
    func seek(to position: TimeInterval) async throws
    func skipNext() async throws
    func skipPrevious() async throws
    func play(item: MusicCatalogItem, context: MusicResourceID?, position: Int?) async throws
    func playShuffled(_ item: MusicCatalogItem) async throws
    func setVolume(percent: Int, on deviceID: String?) async throws
    func devices() async throws -> [PlaybackDevice]
    func transferPlayback(to deviceID: String) async throws
    func setShuffle(_ enabled: Bool) async throws
    func setRepeat(_ mode: MusicRepeatMode) async throws
    func enqueue(_ item: MusicCatalogItem, next: Bool) async throws
}

extension MusicPlaybackProviding {
    func setBackgroundLyricsEnabled(_: Bool) {}

    func playShuffled(_: MusicCatalogItem) async throws {
        throw MusicServiceError.unsupportedOperation
    }

    func setVolume(percent _: Int, on _: String?) async throws {
        throw MusicServiceError.unsupportedOperation
    }

    func devices() async throws -> [PlaybackDevice] {
        []
    }

    func transferPlayback(to _: String) async throws {
        throw MusicServiceError.unsupportedOperation
    }

    func setShuffle(_: Bool) async throws {
        throw MusicServiceError.unsupportedOperation
    }

    func setRepeat(_: MusicRepeatMode) async throws {
        throw MusicServiceError.unsupportedOperation
    }

    func enqueue(_: MusicCatalogItem, next _: Bool) async throws {
        throw MusicServiceError.unsupportedOperation
    }
}

@MainActor
protocol MusicLibraryMutating: AnyObject {
    func favorite(_ item: MusicCatalogItem) async throws
    func addToLibrary(_ item: MusicCatalogItem) async throws
    func createPlaylist(name: String, description: String) async throws -> MusicCatalogItem
    func append(_ item: MusicCatalogItem, to playlist: MusicCatalogItem) async throws
    func editPlaylist(_ playlist: MusicCatalogItem, name: String, description: String, entries: [MusicCatalogItem]?) async throws
}

/// Spotify's persisted ID remains byte-for-byte unchanged. New services use
/// namespaced IDs so all existing lyric selection/offset stores remain readable.
enum MusicTrackIdentity {
    static func key(service: MusicServiceID, scope: MusicResourceScope, id: String) -> String {
        service == .spotify ? id : "\(service.rawValue):\(scope.rawValue):\(id)"
    }
}

@MainActor
final class MusicSourcePreferences {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var selected: MusicServiceID {
        get { defaults.string(forKey: "music.source.v1").flatMap(MusicServiceID.init(rawValue:)) ?? .spotify }
        set { defaults.set(newValue.rawValue, forKey: "music.source.v1") }
    }

    var hasSelection: Bool {
        defaults.object(forKey: "music.source.v1") != nil
    }
}
