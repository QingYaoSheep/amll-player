import Foundation
import MusicKit

@MainActor
final class AppleMusicSession: MusicSessionProviding {
    private(set) var currentState = MusicConnectionState()
    let connectionStates: AsyncStream<MusicConnectionState>
    private let continuation: AsyncStream<MusicConnectionState>.Continuation
    let api: any AppleMusicRequesting
    private let modePreferences: AppleMusicModePreferences
    private let defaults: UserDefaults
    private var generation = UUID()
    private var refreshGeneration = UUID()
    private let webAccount: any AppleMusicAccountChecking
    private let musicKitAccount: any AppleMusicAccountChecking
    private let webCredentials: AppleLyricsCredentials?
    private let webBearerProbe: (@MainActor () async throws -> Void)?
    private let lyricsStorefront: @MainActor () -> String?
    private var subscriptionTask: Task<Void, Never>?
    private(set) var connectionID = UUID()
    private var wantsConnection: Bool
    private(set) var mode: AppleMusicConnectionMode

    private var activeAccount: any AppleMusicAccountChecking {
        mode == .webAlternative ? webAccount : musicKitAccount
    }

    init(
        modePreferences: AppleMusicModePreferences = AppleMusicModePreferences(),
        webAPI: any AppleMusicRequesting,
        musicKitAPI: any AppleMusicRequesting = AppleMusicAPI(),
        webAccount: any AppleMusicAccountChecking = AppleMusicMediaLibraryAccount(),
        musicKitAccount: any AppleMusicAccountChecking = AppleMusicAccount(),
        webCredentials: AppleLyricsCredentials? = nil,
        webBearerProbe: (@MainActor () async throws -> Void)? = nil,
        lyricsStorefront: @escaping @MainActor () -> String? = { nil },
        defaults: UserDefaults = .standard
    ) {
        self.modePreferences = modePreferences
        self.mode = modePreferences.mode
        self.api = AppleMusicRoutingAPI(
            mode: { modePreferences.mode },
            webAPI: webAPI,
            musicKitAPI: musicKitAPI
        )
        self.webAccount = webAccount
        self.musicKitAccount = musicKitAccount
        self.webCredentials = webCredentials
        if let webBearerProbe {
            self.webBearerProbe = webBearerProbe
        } else if let concrete = webAPI as? AppleMusicWebAPI {
            self.webBearerProbe = { try await concrete.ensurePublicCatalogAvailable() }
        } else {
            self.webBearerProbe = nil
        }
        self.lyricsStorefront = lyricsStorefront
        self.defaults = defaults
        wantsConnection = defaults.bool(forKey: "appleMusic.connected.v1")
        currentState.mode = mode
        let stream = AsyncStream<MusicConnectionState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        connectionStates = stream.stream
        continuation = stream.continuation
    }

    /// Backward-compatible initializer used by existing MusicKit unit tests.
    init(
        api: any AppleMusicRequesting = AppleMusicAPI(),
        defaults: UserDefaults = .standard,
        account: any AppleMusicAccountChecking = AppleMusicAccount()
    ) {
        let preferences = AppleMusicModePreferences(defaults: defaults)
        self.modePreferences = preferences
        self.mode = .musicKit
        self.api = api
        self.webAccount = account
        self.musicKitAccount = account
        self.webCredentials = nil
        self.webBearerProbe = nil
        self.lyricsStorefront = { nil }
        self.defaults = defaults
        wantsConnection = defaults.bool(forKey: "appleMusic.connected.v1")
        currentState.mode = .musicKit
        let stream = AsyncStream<MusicConnectionState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        connectionStates = stream.stream
        continuation = stream.continuation
    }

    deinit { subscriptionTask?.cancel(); continuation.finish() }

    func setMode(_ next: AppleMusicConnectionMode) async {
        guard next != mode else { return }
        modePreferences.mode = next
        mode = next
        generation = UUID()
        refreshGeneration = UUID()
        connectionID = UUID()
        subscriptionTask?.cancel()
        subscriptionTask = nil
        currentState.mode = next
        currentState.webAccountAuthenticated = false
        currentState.storefront = nil
        currentState.capabilities = .init()
        currentState.catalogChecking = false
        currentState.error = nil
        currentState.requesting = false
        if wantsConnection {
            await refresh()
        } else {
            currentState.connected = false
            currentState.authorization = activeAccount.authorization
            publish()
        }
    }

    func setWebStorefront(_ storefront: String?) async {
        modePreferences.webStorefront = storefront
        guard mode == .webAlternative, wantsConnection else { return }
        await refresh()
    }

    func connect() async {
        guard !currentState.requesting else { return }
        generation = UUID()
        connectionID = UUID()
        let token = generation
        subscriptionTask?.cancel()
        subscriptionTask = nil
        wantsConnection = true
        currentState.mode = mode
        currentState.requesting = true
        currentState.connected = false
        currentState.catalogChecking = false
        currentState.storefront = nil
        currentState.capabilities = .init()
        currentState.webAccountAuthenticated = false
        currentState.error = nil
        publish()
        await activeAccount.requestAuthorization()
        guard generation == token else { return }
        defaults.set(true, forKey: "appleMusic.connected.v1")
        await refresh()
    }

    func refresh() async {
        guard wantsConnection else { return }
        let token = generation
        refreshGeneration = UUID()
        let refreshToken = refreshGeneration
        let activeMode = mode
        let account = activeAccount
        let status = account.authorization
        currentState.mode = activeMode
        currentState.authorization = status
        currentState.requesting = false
        guard status == .authorized else {
            currentState.connected = false
            currentState.catalogChecking = false
            currentState.storefront = nil
            currentState.capabilities = .init()
            currentState.webAccountAuthenticated = false
            currentState.error = status == .restricted ? .musicPermissionRestricted : .musicPermissionDenied
            subscriptionTask?.cancel()
            subscriptionTask = nil
            publish()
            return
        }

        // System observation depends on authorization, not on catalog tokens.
        currentState.connected = true
        currentState.catalogChecking = true
        currentState.capabilities.usesSystemRoutes = true
        currentState.error = nil
        publish()

        if activeMode == .webAlternative {
            await refreshWebAlternative(token: token, refreshToken: refreshToken)
            return
        }

        do {
            let capabilities = try await account.subscription()
            let data = try await api.send(AppleMusicAPI.request("/v1/me/storefront"))
            try Task.checkCancellation()
            guard token == generation, refreshToken == refreshGeneration, mode == .musicKit else { return }
            guard account.authorization == .authorized else { await refresh(); return }
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let rows = root?["data"] as? [[String: Any]], let region = rows.first?["id"] as? String,
                  region.count == 2, region.allSatisfy(\.isLetter) else { throw MusicCatalogError.invalidResponse }
            if currentState.storefront != nil, currentState.storefront != region {
                connectionID = UUID()
            }
            currentState.catalogChecking = false
            currentState.storefront = region
            currentState.capabilities = capabilities
            currentState.webAccountAuthenticated = false
            currentState.error = nil
            observeSubscription()
        } catch is CancellationError {
            guard token == generation, refreshToken == refreshGeneration, mode == .musicKit else { return }
            guard account.authorization == .authorized else { await refresh(); return }
            currentState.catalogChecking = false
            publish()
            return
        } catch {
            guard token == generation, refreshToken == refreshGeneration, mode == .musicKit else { return }
            guard account.authorization == .authorized else { await refresh(); return }
            if currentState.capabilities.canBrowse {
                connectionID = UUID() // Reject obsolete private catalog results.
            }
            currentState.catalogChecking = false
            currentState.capabilities = .init(usesSystemRoutes: true)
            currentState.webAccountAuthenticated = false
            currentState.error = error as? MusicServiceError ?? .musicFailure(error.localizedDescription)
        }
        publish()
    }

    private func refreshWebAlternative(token: UUID, refreshToken: UUID) async {
        subscriptionTask?.cancel()
        subscriptionTask = nil
        let account = webAccount
        let hasMediaToken = (try? webCredentials?.optionalMediaToken()) != nil
        if hasMediaToken {
            do {
                let data = try await api.send(AppleMusicAPI.request("/v1/me/storefront"))
                try Task.checkCancellation()
                guard token == generation, refreshToken == refreshGeneration, mode == .webAlternative else { return }
                guard account.authorization == .authorized else { await refresh(); return }
                let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                guard let rows = root?["data"] as? [[String: Any]],
                      let rawRegion = rows.first?["id"] as? String,
                      let region = AppleMusicModePreferences.normalizedStorefront(rawRegion)
                else {
                    throw MusicCatalogError.invalidResponse
                }
                if (currentState.storefront != nil && currentState.storefront != region)
                    || !currentState.webAccountAuthenticated
                {
                    connectionID = UUID()
                }
                currentState.catalogChecking = false
                currentState.storefront = region
                currentState.webAccountAuthenticated = true
                currentState.capabilities = MusicServiceCapabilities(
                    canBrowse: true,
                    canPlayCatalog: true,
                    canModifyLibrary: true,
                    canFavorite: true,
                    canEditPlaylists: false,
                    usesSystemRoutes: true
                )
                currentState.error = nil
            } catch is CancellationError {
                guard token == generation, refreshToken == refreshGeneration, mode == .webAlternative else { return }
                guard account.authorization == .authorized else { await refresh(); return }
                currentState.catalogChecking = false
                publish()
                return
            } catch {
                guard token == generation, refreshToken == refreshGeneration, mode == .webAlternative else { return }
                guard account.authorization == .authorized else { await refresh(); return }
                let fallback = resolvedFallbackStorefront()
                if currentState.webAccountAuthenticated
                    || (currentState.storefront != nil && currentState.storefront != fallback)
                {
                    connectionID = UUID()
                }
                currentState.catalogChecking = false
                currentState.storefront = fallback
                currentState.webAccountAuthenticated = false
                currentState.capabilities = MusicServiceCapabilities(
                    canBrowse: true,
                    canPlayCatalog: true,
                    canModifyLibrary: false,
                    canFavorite: false,
                    canEditPlaylists: false,
                    usesSystemRoutes: true
                )
                currentState.error = error as? MusicServiceError ?? .musicFailure(error.localizedDescription)
            }
            publish()
            return
        }

        var bearerError: MusicServiceError?
        if let webBearerProbe {
            do {
                try await webBearerProbe()
            } catch is CancellationError {
                guard token == generation, refreshToken == refreshGeneration, mode == .webAlternative else { return }
                guard account.authorization == .authorized else { await refresh(); return }
                currentState.catalogChecking = false
                publish()
                return
            } catch {
                bearerError = error as? MusicServiceError ?? .musicFailure(error.localizedDescription)
            }
        }
        guard token == generation, refreshToken == refreshGeneration, mode == .webAlternative else { return }
        guard account.authorization == .authorized else { await refresh(); return }
        let fallback = resolvedFallbackStorefront()
        if currentState.webAccountAuthenticated
            || (currentState.storefront != nil && currentState.storefront != fallback)
        {
            connectionID = UUID()
        }
        currentState.catalogChecking = false
        currentState.storefront = fallback
        currentState.webAccountAuthenticated = false
        currentState.capabilities = MusicServiceCapabilities(
            canBrowse: true,
            canPlayCatalog: true,
            canModifyLibrary: false,
            canFavorite: false,
            canEditPlaylists: false,
            usesSystemRoutes: true
        )
        currentState.error = bearerError
        publish()
    }

    private func resolvedFallbackStorefront() -> String {
        if let override = modePreferences.webStorefront {
            return override
        }
        if let lyricsRegion = lyricsStorefront().flatMap(AppleMusicModePreferences.normalizedStorefront) {
            return lyricsRegion
        }
        if let localeRegion = Locale.current.region.flatMap({ AppleMusicModePreferences.normalizedStorefront($0.identifier) }) {
            return localeRegion
        }
        return "us"
    }

    func requireCatalog() throws {
        guard currentState.connected else { throw MusicCatalogError.signInRequired }
        guard currentState.capabilities.canBrowse else {
            throw currentState.error ?? MusicServiceError.musicFailure(
                currentState.catalogChecking ? String(localized: "正在检查 Apple Music 目录服务，请稍后重试。") : String(localized: "Apple Music 目录服务尚未验证。系统歌曲同步仍可使用。")
            )
        }
    }

    func disconnect() {
        generation = UUID()
        refreshGeneration = UUID()
        connectionID = UUID()
        wantsConnection = false
        defaults.removeObject(forKey: "appleMusic.connected.v1")
        subscriptionTask?.cancel()
        subscriptionTask = nil
        currentState = MusicConnectionState(mode: mode)
        publish()
    }

    private func observeSubscription() {
        guard mode == .musicKit, subscriptionTask == nil else { return }
        let token = generation
        subscriptionTask = Task { [weak self] in
            defer {
                if let self, generation == token {
                    subscriptionTask = nil
                }
            }
            guard let updates = self?.musicKitAccount.subscriptionUpdates else { return }
            for await capabilities in updates {
                guard !Task.isCancelled, let self, wantsConnection, generation == token, mode == .musicKit else { return }
                guard musicKitAccount.authorization == .authorized else { await refresh(); return }
                // A temporary network failure does not terminate the official update sequence.
                guard currentState.connected, currentState.capabilities.canBrowse else { continue }
                let old = currentState.capabilities
                currentState.capabilities = capabilities
                if old.canModifyLibrary != capabilities.canModifyLibrary {
                    connectionID = UUID()
                }
                publish()
            }
        }
    }

    private func publish() {
        currentState.mode = mode
        currentState.contextID = connectionID
        continuation.yield(currentState)
    }
}
