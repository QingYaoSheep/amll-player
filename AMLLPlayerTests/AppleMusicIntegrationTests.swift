@testable import AMLLPlayer
import XCTest

@MainActor
final class AppleMusicIntegrationTests: XCTestCase {
    func testPlaylistDuplicatesKeepOriginalPositionsIncludingUnsupportedEntries() throws {
        let data = Data(#"{"data":[{"id":"42","type":"songs","attributes":{"name":"A","playParams":{"id":"42"}}},{"id":"x","type":"unknown"},{"id":"42","type":"songs","attributes":{"name":"A","playParams":{"id":"42"}}}],"next":"/v1/catalog/us/playlists/pl.1/tracks?offset=28"}"#.utf8)
        let resource = MusicResourceID(service: .appleMusic, kind: .playlist, scope: .catalog, rawValue: "pl.1")
        let url = try XCTUnwrap(URL(string: "https://api.music.apple.com/v1/catalog/us/playlists/pl.1/tracks?offset=25"))
        let page = try AppleMusicCatalogDecoder.page(data, query: .resourceChildren(resource), url: url)
        XCTAssertEqual(page.items.map(\.position), [25, 27])
        XCTAssertNotEqual(page.items[0].id, page.items[1].id)
        XCTAssertEqual(page.next?.host, "api.music.apple.com")
    }

    func testCatalogAndLibraryIdentitiesStayDistinctWithoutChangingSpotifyCacheKeys() throws {
        func item(_ scope: MusicResourceScope) -> PlaybackItem {
            .init(id: "42", uri: "applemusic:\(scope.rawValue):track:42", title: "Same", artists: ["Singer"],
                  albumTitle: nil, artworkURL: nil, duration: 180, isEpisode: false, isAdvertisement: false,
                  service: .appleMusic, resourceScope: scope)
        }
        XCTAssertEqual(TrackIdentity(item(.catalog))?.spotifyID, "appleMusic:catalog:42")
        XCTAssertEqual(TrackIdentity(item(.library))?.spotifyID, "appleMusic:library:42")
        XCTAssertEqual(MusicTrackIdentity.key(service: .spotify, scope: .catalog, id: "old-key"), "old-key")
        let legacy = Data(#"{"spotifyID":"old-key","title":"Song","artists":["Artist"],"album":"Album","duration":10}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(TrackIdentity.self, from: legacy).spotifyID, "old-key")
    }

    func testLibraryImportDoesNotInventCatalogIDAndReadonlyPlaylistIsNotEditable() throws {
        let raw: [String: Any] = ["id": "i.local", "type": "library-songs", "attributes": ["name": "Local", "artistName": "Owner", "playParams": ["id": "i.local"]]]
        let song = try XCTUnwrap(AppleMusicCatalogDecoder.item(raw))
        XCTAssertEqual(song.scope, .library)
        XCTAssertNil(song.catalogID)
        XCTAssertTrue(song.canPlay)
        let playlist = try XCTUnwrap(AppleMusicCatalogDecoder.item([
            "id": "p.1", "type": "library-playlists", "attributes": ["name": "Personal", "canEdit": true],
        ]))
        XCTAssertTrue(playlist.libraryWritable)
        XCTAssertFalse(playlist.editablePlaylist)
    }

    func testMusicVideoNeverStartsAnIndependentPlayerAndFavoritesComeFromService() throws {
        let video = try XCTUnwrap(AppleMusicCatalogDecoder.item([
            "id": "123", "type": "music-videos", "attributes": ["name": "Video", "playParams": ["id": "123"], "inFavorites": true],
        ]))
        XCTAssertFalse(video.canPlay)
        XCTAssertEqual(video.inFavorites, true)
    }

    func testPaginationRejectsCredentialRedirectsAndTraversal() throws {
        let good = try XCTUnwrap(URL(string: "https://api.music.apple.com/v1/catalog/us/songs"))
        for value in ["https://example.com/v1/songs", "http://api.music.apple.com/v1/songs", "https://a:b@api.music.apple.com/v1/songs", "https://api.music.apple.com/v1/songs#token", "https://api.music.apple.com/other"] {
            XCTAssertThrowsError(try AppleMusicAPI.next(value, from: good))
        }
        XCTAssertThrowsError(try AppleMusicAPI.resourcePath(.init(service: .appleMusic, kind: .track, scope: .catalog, rawValue: "../me"), storefront: "us"))
        XCTAssertThrowsError(try AppleMusicAPI.resourcePath(.init(service: .spotify, kind: .track, scope: .catalog, rawValue: "123"), storefront: "us"))
    }

    func testSearchContainersAndChartsDecodeTheirOwnPagination() throws {
        let url = try XCTUnwrap(URL(string: "https://api.music.apple.com/v1/catalog/us/search"))
        let data = Data(#"{"results":{"library-songs":{"data":[{"id":"i.1","type":"library-songs","attributes":{"name":"Local"}}],"next":"/v1/me/library/search?offset=25"},"songs":[{"data":[{"id":"2","type":"songs","attributes":{"name":"Chart"}}]}]}}"#.utf8)
        XCTAssertEqual(try AppleMusicCatalogDecoder.page(data, query: .librarySearch("x", .track), url: url).items.first?.item.name, "Local")
        XCTAssertEqual(try AppleMusicCatalogDecoder.page(data, query: .collection(.charts), url: url).items.first?.item.name, "Chart")
    }

    func testUpgradeDefaultsSpotifyAndSourceSwitchIssuesNoPlaybackCommands() async {
        let defaults = UserDefaults(suiteName: "music-test-" + UUID().uuidString)!
        let preferences = MusicSourcePreferences(defaults: defaults)
        let spotify = MusicTestPlayback()
        let apple = MusicTestPlayback()
        let session = MusicTestSession()
        let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                spotifySession: MusicTestSpotifySession(), spotifyPlayback: spotify),
                             catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()), appleSession: session, applePlayback: apple,
                             appleCatalog: MusicTestCatalog(service: .appleMusic), musicPreferences: preferences)
        XCTAssertEqual(model.selectedMusicService, .spotify)
        model.selectMusicService(.appleMusic)
        await Task.yield()
        XCTAssertEqual(preferences.selected, .appleMusic)
        XCTAssertEqual(spotify.commands, [])
        XCTAssertEqual(apple.commands, [])
        model.selectMusicService(.spotify)
        XCTAssertEqual(apple.commands, [])
        XCTAssertEqual(spotify.commands, [])
    }

    func testApplePlaybackSnapshotUpdatesLyricsSeekRevisionAndIgnoresSpotifySnapshot() async {
        let defaults = UserDefaults(suiteName: "music-test-" + UUID().uuidString)!
        let preferences = MusicSourcePreferences(defaults: defaults)
        preferences.selected = .appleMusic
        let apple = MusicTestPlayback()
        let spotify = MusicTestPlayback()
        let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                spotifySession: MusicTestSpotifySession(), spotifyPlayback: spotify),
                             catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()), appleSession: MusicTestSession(), applePlayback: apple,
                             appleCatalog: MusicTestCatalog(service: .appleMusic), musicPreferences: preferences)
        model.prepare()
        let item = PlaybackItem(id: "42", uri: "applemusic:catalog:track:42", title: "Song", artists: ["Artist"],
                                albumTitle: nil, artworkURL: nil, duration: 100, isEpisode: false, isAdvertisement: false,
                                isrc: "TEST", service: .appleMusic)
        let first = PlaybackSnapshot(item: item, isPlaying: false, position: 60, duration: 100, device: nil,
                                     restrictions: .unrestricted, source: .musicKit, sampledAtUptime: 10)
        apple.continuation.yield(first)
        for _ in 0 ..< 100 {
            await Task.yield(); if model.playbackSnapshot != nil {
                break
            }
        }
        XCTAssertEqual(model.playbackSnapshot?.position, 60)
        let seek = PlaybackSnapshot(item: item, isPlaying: true, position: 10, duration: 100, device: nil,
                                    restrictions: .unrestricted, source: .musicKit, sampledAtUptime: 11,
                                    playbackRate: 1, positionRevision: 1)
        let revision = model.lyricsSeekRevision
        apple.continuation.yield(seek)
        for _ in 0 ..< 100 {
            await Task.yield(); if model.lyricsSeekRevision != revision {
                break
            }
        }
        // The new position is an authoritative sample, not a pending seek.
        let frame = model.lyricsPlaybackFrame(at: 11.02)
        XCTAssertNil(frame.legacySeekPosition)
        XCTAssertGreaterThan(frame.position, 10)
        XCTAssertEqual(model.playbackSnapshot?.position, 10)
        XCTAssertEqual(model.lyricsSeekRevision, revision + 1)
        spotify.continuation.yield(.empty(source: .webAPI, sampledAtUptime: 12))
        await Task.yield()
        XCTAssertEqual(model.playbackSnapshot?.item?.service, .appleMusic)
        model.disconnectAppleMusic()
        XCTAssertNil(model.playbackSnapshot)
        XCTAssertTrue(apple.commands.isEmpty)
    }

    func testInvalidClockCannotAdvanceLyrics() {
        let invalid = PlaybackSnapshot(item: nil, isPlaying: true, position: .nan, duration: 100,
                                       device: nil, restrictions: .unrestricted, source: .musicKit, sampledAtUptime: 0)
        XCTAssertEqual(PlayerClock(anchor: invalid).position(at: 10), 0)
    }

    func testAppleMusicErrorsPreserveConfigurationAndCorrectServiceWording() {
        let configuration = MusicCatalogError.presenting(MusicServiceError.musicConfiguration, service: .appleMusic)
        XCTAssertEqual(configuration, .service(.musicConfiguration, retry: false))
        XCTAssertFalse(configuration.allowsRetry)
        XCTAssertTrue(configuration.localizedDescription.contains("MusicKit"))
        let denied = MusicCatalogError.presenting(MusicCatalogError.forbidden, service: .appleMusic)
        XCTAssertFalse(denied.allowsRetry)
        XCTAssertTrue(denied.localizedDescription.contains("Apple Music"))
        XCTAssertFalse(denied.localizedDescription.contains("Spotify"))
        XCTAssertEqual(MusicCatalogError.presenting(MusicCatalogError.forbidden, service: .spotify), .forbidden)
    }

    func testOlderAuthorizationRefreshCannotRestoreRevokedConnection() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI(), account = MusicTestAccount()
        let session = AppleMusicSession(api: api, defaults: defaults, account: account)
        let first = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        account.authorization = .denied
        await session.refresh()
        api.pending[0].resume(returning: Data(#"{"data":[{"id":"us"}]}"#.utf8))
        await first.value
        XCTAssertFalse(session.currentState.connected)
        XCTAssertEqual(session.currentState.authorization, .denied)
        XCTAssertFalse(session.currentState.capabilities.canPlayCatalog)
    }

    func testOldRefreshFailureCannotOverrideNewSuccessfulCheck() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI()
        let session = AppleMusicSession(api: api, defaults: defaults, account: MusicTestAccount())
        let old = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        let new = Task { await session.refresh() }
        await waitUntil { api.pending.count == 2 }
        api.pending[1].resume(returning: Data(#"{"data":[{"id":"us"}]}"#.utf8))
        await new.value
        api.pending[0].resume(throwing: MusicCatalogError.offline)
        await old.value
        XCTAssertTrue(session.currentState.connected)
        XCTAssertNil(session.currentState.error)
    }

    func testCancelledPlaylistLoadCannotUnlockOrOverwriteReplacementLoad() async {
        let state = MusicPlaylistEditingState(), catalog = MusicTestCatalog(service: .appleMusic)
        catalog.deferPages = true
        let resource = MusicResourceID(service: .appleMusic, kind: .playlist, scope: .library, rawValue: "p.1")
        let old = Task { await state.load(resource: resource, provider: catalog) }
        await waitUntil { catalog.pendingPages.count == 1 }
        state.cancel()
        let new = Task { await state.load(resource: resource, provider: catalog) }
        await waitUntil { catalog.pendingPages.count == 2 }
        catalog.pendingPages[0].resume(returning: .init(items: [], next: nil, total: 0))
        await old.value
        XCTAssertTrue(state.isLoading)
        XCTAssertFalse(state.isLoaded) // Saving a replacement remains forbidden.
        let item = MusicCatalogItem(spotifyID: "42", kind: .track, name: "Keep", subtitle: "", artworkURL: nil,
                                    availability: .available, service: .appleMusic)
        catalog.pendingPages[1].resume(returning: .init(items: [.init(id: "p.1:0", item: item, position: 0)], next: nil, total: 1))
        await new.value
        XCTAssertFalse(state.isLoading)
        XCTAssertTrue(state.isLoaded)
        XCTAssertEqual(state.entries.map(\.item.name), ["Keep"])
    }

    func testSubscriptionObservationSurvivesOfflineRefreshAndRecovers() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI(), account = MusicTestAccount()
        let session = AppleMusicSession(api: api, defaults: defaults, account: account)
        let initial = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        api.pending[0].resume(returning: Data(#"{"data":[{"id":"us"}]}"#.utf8))
        await initial.value
        let offline = Task { await session.refresh() }
        await waitUntil { api.pending.count == 2 }
        api.pending[1].resume(throwing: MusicCatalogError.offline)
        await offline.value
        XCTAssertTrue(session.currentState.connected)
        XCTAssertFalse(session.currentState.capabilities.canBrowse)
        account.updates.yield(.init(canBrowse: true))
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        XCTAssertFalse(session.currentState.capabilities.canBrowse)
        XCTAssertFalse(session.currentState.capabilities.canModifyLibrary)
        let recovery = Task { await session.refresh() }
        await waitUntil { api.pending.count == 3 }
        api.pending[2].resume(returning: Data(#"{"data":[{"id":"us"}]}"#.utf8))
        await recovery.value
        XCTAssertTrue(session.currentState.capabilities.canPlayCatalog)
        account.updates.yield(.init(canBrowse: true, canPlayCatalog: false, canModifyLibrary: false))
        await waitUntil { !session.currentState.capabilities.canPlayCatalog }
        XCTAssertFalse(session.currentState.capabilities.canModifyLibrary)
        session.disconnect()
    }

    func testCreatedPlaylistRegistrySurvivesRestartAndDisconnectWithoutGrantingOtherPlaylistsAccess() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let session = AppleMusicSession(api: MusicTestAPI(), defaults: defaults, account: MusicTestAccount())
        let first = AppleMusicCatalog(session: session, defaults: defaults)
        first.registerCreatedPlaylist("p.created")
        session.disconnect()
        let restored = AppleMusicCatalog(session: session, defaults: defaults)
        XCTAssertTrue(restored.isCreatedPlaylist("p.created"))
        XCTAssertFalse(restored.isCreatedPlaylist("p.personal"))
        let raw: [String: Any] = ["id": "p.personal", "type": "library-playlists", "attributes": ["name": "Other", "canEdit": true]]
        XCTAssertFalse(try XCTUnwrap(AppleMusicCatalogDecoder.item(raw, editableIDs: ["p.created"])).editablePlaylist)
    }

    func testLateDeviceResponseDoesNotPolluteNewMusicSource() async throws {
        for fails in [false, true] {
            let spotify = MusicTestPlayback(), apple = MusicTestPlayback()
            spotify.deferDevices = true
            let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
            let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                    spotifySession: MusicTestSpotifySession(), spotifyPlayback: spotify),
                                 catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()),
                                 appleSession: MusicTestSession(), applePlayback: apple, appleCatalog: MusicTestCatalog(service: .appleMusic),
                                 musicPreferences: .init(defaults: defaults))
            let request = Task { await model.loadDevices() }
            await waitUntil { spotify.pendingDevices != nil }
            model.selectMusicService(.appleMusic)
            if fails {
                spotify.pendingDevices?.resume(throwing: MusicServiceError.transport)
            } else {
                spotify.pendingDevices?.resume(returning: [.init(id: "old", name: "Old Spotify", type: "Speaker", isActive: true, isRestricted: false, volumePercent: 50, supportsVolume: true)])
            }
            await request.value
            if case .idle = model.devicesState {} else {
                XCTFail("An old service changed the device state")
            }
            XCTAssertNil(model.presentedError)
        }
    }

    func testShuffleStartIsOneProviderCommand() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let preferences = MusicSourcePreferences(defaults: defaults)
        preferences.selected = .appleMusic
        let apple = MusicTestPlayback()
        let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                spotifySession: MusicTestSpotifySession(), spotifyPlayback: MusicTestPlayback()),
                             catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()),
                             appleSession: MusicTestSession(), applePlayback: apple, appleCatalog: MusicTestCatalog(service: .appleMusic),
                             musicPreferences: preferences)
        let album = MusicCatalogItem(spotifyID: "123", kind: .album, name: "Album", subtitle: "", artworkURL: nil,
                                     availability: .available, service: .appleMusic)
        try await model.playCatalog(album, shuffled: true)
        XCTAssertEqual(apple.commands, ["shuffled:123"])
    }

    func testLateLibraryFailureBecomesCancellationAfterSourceSwitch() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let preferences = MusicSourcePreferences(defaults: defaults)
        preferences.selected = .appleMusic
        let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                spotifySession: MusicTestSpotifySession(), spotifyPlayback: MusicTestPlayback()),
                             catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()),
                             appleSession: MusicTestSession(), applePlayback: MusicTestPlayback(), appleCatalog: MusicTestCatalog(service: .appleMusic),
                             musicPreferences: preferences)
        var pending: CheckedContinuation<Void, Error>?
        let request = Task {
            do {
                try await model.mutateAppleLibrary { _ in try await withCheckedThrowingContinuation { pending = $0 } }
                XCTFail("Expected the obsolete request to be cancelled")
            } catch is CancellationError {} catch { XCTFail("Obsolete errors must not reach the active source: \(error)") }
        }
        await waitUntil { pending != nil }
        model.selectMusicService(.spotify)
        pending?.resume(throwing: MusicServiceError.cloudLibraryRequired)
        await request.value
        XCTAssertNil(model.presentedError)
    }

    func testAuthorizedSystemConnectionStartsBeforeCatalogCheckCompletes() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI()
        let session = AppleMusicSession(api: api, defaults: defaults, account: MusicTestAccount())
        let request = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        XCTAssertTrue(session.currentState.connected)
        XCTAssertFalse(session.currentState.capabilities.canBrowse)
        XCTAssertTrue(session.currentState.capabilities.usesSystemRoutes)
        api.pending[0].resume(throwing: MusicServiceError.musicConfiguration)
        await request.value
        XCTAssertTrue(session.currentState.connected)
        XCTAssertEqual(session.currentState.error, .musicConfiguration)
        XCTAssertFalse(session.currentState.capabilities.canPlayCatalog)
        let catalog = AppleMusicCatalog(session: session, defaults: defaults)
        let profile = try await catalog.profile()
        XCTAssertEqual(profile.displayName, "Apple Music")
        do {
            _ = try await catalog.page(.search("song", .track), next: nil)
            XCTFail("Unavailable catalog must not make another token request")
        } catch let error as MusicServiceError {
            XCTAssertEqual(error, .musicConfiguration)
        }
        XCTAssertEqual(api.pending.count, 1)
        session.disconnect()
    }

    func testSubscriptionTokenFailureStillAllowsSystemSongAndLyricsObservation() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let account = MusicTestAccount()
        account.subscriptionError = MusicServiceError.musicConfiguration
        let api = MusicTestAPI()
        let session = AppleMusicSession(api: api, defaults: defaults, account: account)
        let preferences = MusicSourcePreferences(defaults: defaults)
        preferences.selected = .appleMusic
        let apple = MusicTestPlayback()
        let model = AppModel(environment: .init(configuration: .preview, diagnostics: DiagnosticsStore(),
                                                spotifySession: MusicTestSpotifySession(), spotifyPlayback: MusicTestPlayback()),
                             catalogProvider: MusicTestCatalog(service: .spotify), lyrics: .init(providers: [], cache: MemoryLyricsCache()),
                             appleSession: session, applePlayback: apple, appleCatalog: AppleMusicCatalog(session: session, defaults: defaults),
                             musicPreferences: preferences)
        model.prepare()
        await waitUntil { model.appleMusicState.error != nil }
        XCTAssertTrue(model.currentServiceConnected)
        XCTAssertTrue(apple.started)
        XCTAssertTrue(api.pending.isEmpty)
        let item = PlaybackItem(id: "42", uri: "applemusic:catalog:track:42", title: "System song", artists: ["Artist"],
                                albumTitle: nil, artworkURL: nil, duration: 100, isEpisode: false, isAdvertisement: false,
                                service: .appleMusic)
        apple.continuation.yield(.init(item: item, isPlaying: true, position: 10, duration: 100, device: nil,
                                       restrictions: .unrestricted, source: .musicKit, sampledAtUptime: 10))
        await waitUntil { model.lyrics.track?.title == "System song" }
        XCTAssertEqual(model.playbackSnapshot?.position, 10)
        XCTAssertTrue(apple.commands.isEmpty)
        model.disconnectAppleMusic()
        XCTAssertFalse(apple.started)
        XCTAssertNil(model.playbackSnapshot)
    }

    func testDisconnectDuringCatalogCheckCannotRestoreSystemConnection() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI()
        let session = AppleMusicSession(api: api, defaults: defaults, account: MusicTestAccount())
        let request = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        session.disconnect()
        api.pending[0].resume(returning: Data(#"{"data":[{"id":"us"}]}"#.utf8))
        await request.value
        XCTAssertFalse(session.currentState.connected)
        XCTAssertFalse(session.currentState.capabilities.canBrowse)
        XCTAssertNil(session.currentState.error)
    }

    func testCancelledCatalogCheckRechecksRevokedAuthorization() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "appleMusic.connected.v1")
        let api = MusicTestAPI(), account = MusicTestAccount()
        let session = AppleMusicSession(api: api, defaults: defaults, account: account)
        let request = Task { await session.refresh() }
        await waitUntil { api.pending.count == 1 }
        account.authorization = .denied
        api.pending[0].resume(throwing: CancellationError())
        await request.value
        XCTAssertFalse(session.currentState.connected)
        XCTAssertEqual(session.currentState.authorization, .denied)
        XCTAssertEqual(session.currentState.error, .musicPermissionDenied)
        XCTAssertFalse(session.currentState.catalogChecking)
        XCTAssertFalse(session.currentState.capabilities.usesSystemRoutes)
    }

    func testAppleMusicAllowedURLAcceptsBothOfficialAndAmpAPIHostsAndBlocksInvalid() throws {
        let validOfficial = try XCTUnwrap(URL(string: "https://api.music.apple.com/v1/catalog/us/songs/1"))
        let validAmp = try XCTUnwrap(URL(string: "https://amp-api.music.apple.com/v1/me/storefront"))
        XCTAssertTrue(AppleMusicAPI.allowed(validOfficial))
        XCTAssertTrue(AppleMusicAPI.allowed(validAmp))

        let invalidURLs = [
            "http://amp-api.music.apple.com/v1/me/storefront",
            "https://amp-api.music.apple.com:8443/v1/me/storefront",
            "https://user:pass@amp-api.music.apple.com/v1/me/storefront",
            "https://amp-api.music.apple.com/v1/me/storefront#frag",
            "https://amp-api.music.apple.com/v2/catalog/us/songs",
            "https://amp-api.music.apple.com/v1/../v1/me/storefront",
            "https://evil.example.com/v1/catalog/us/songs",
        ]
        for raw in invalidURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(AppleMusicAPI.allowed(url), "Should reject \(raw)")
        }
    }

    func testAppleMusicWebAPIRewritesHostAttachesHeadersAndRetriesExpiredBearer() async throws {
        let bearer1 = Self.makeWebPlayJWT(tag: "one")
        let bearer2 = Self.makeWebPlayJWT(tag: "two")
        let creds = AppleLyricsCredentials(
            manual: InMemorySessionStore(),
            media: InMemorySessionStore(),
            automatic: InMemorySessionStore()
        )
        let http = WebBearerStubHTTP(tokens: [bearer1, bearer2])
        let provider = AppleLyricsProvider(http: http, credentials: creds)
        let recorder = WebAPITransportRecorder()
        let webAPI = AppleMusicWebAPI(lyricsProvider: provider) { request in
            try recorder.record(request)
        }

        // Private endpoint without media-user-token is rejected before hitting the network.
        do {
            _ = try await webAPI.send(AppleMusicAPI.request("/v1/me/storefront"))
            XCTFail("Expected signInRequired when media-user-token is missing")
        } catch let error as MusicCatalogError {
            XCTAssertEqual(error, .signInRequired)
        }
        XCTAssertEqual(recorder.count, 0)

        // Public request rewrites host, attaches WebPlay Bearer, refreshes on 401, and retries once.
        recorder.enqueue(status: 401, body: "{}")
        recorder.enqueue(status: 200, body: #"{"data":[{"id":"1"}]}"#)
        let publicData = try await webAPI.send(AppleMusicAPI.request("/v1/catalog/us/search", parameters: [.init(name: "term", value: "test")]))
        XCTAssertEqual(String(decoding: publicData, as: UTF8.self), #"{"data":[{"id":"1"}]}"#)
        let publicRequests = recorder.captured
        XCTAssertEqual(publicRequests.count, 2)
        XCTAssertEqual(publicRequests[0].url?.host, "amp-api.music.apple.com")
        XCTAssertEqual(publicRequests[0].value(forHTTPHeaderField: "Authorization"), "Bearer \(bearer1)")
        XCTAssertEqual(publicRequests[0].value(forHTTPHeaderField: "Origin"), "https://music.apple.com")
        XCTAssertEqual(publicRequests[0].value(forHTTPHeaderField: "Referer"), "https://music.apple.com/")
        XCTAssertNil(publicRequests[0].value(forHTTPHeaderField: "Media-User-Token"))
        XCTAssertEqual(publicRequests[1].value(forHTTPHeaderField: "Authorization"), "Bearer \(bearer2)")

        // Private request sends Media-User-Token when saved and reports expired token if public probe succeeds.
        try creds.saveMedia("fixture-media-token")
        recorder.enqueue(status: 200, body: #"{"data":[{"id":"cn"}]}"#)
        _ = try await webAPI.send(AppleMusicAPI.request("/v1/me/storefront"))
        XCTAssertEqual(recorder.captured.last?.value(forHTTPHeaderField: "Media-User-Token"), "fixture-media-token")

        recorder.enqueue(status: 401, body: "{}")
        recorder.enqueue(status: 200, body: #"{"results":{}}"#)
        do {
            _ = try await webAPI.send(AppleMusicAPI.request("/v1/me/storefront"))
            XCTFail("Expected expired media-user-token error")
        } catch let error as MusicServiceError {
            XCTAssertEqual(error, .musicFailure(AppleMusicWebAPI.expiredWebTokenMessage))
        }
    }

    func testWebAlternativeSessionConnectsImmediatelyWithoutMediaTokenAndUpgradesWhenSaved() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "web-session-\(UUID().uuidString)"))
        let modePrefs = AppleMusicModePreferences(defaults: defaults)
        XCTAssertEqual(modePrefs.mode, .webAlternative)
        let creds = AppleLyricsCredentials(
            manual: InMemorySessionStore(),
            media: InMemorySessionStore(),
            automatic: InMemorySessionStore()
        )
        let webAPI = MusicTestAPI()
        let account = MusicTestAccount()
        let session = AppleMusicSession(
            modePreferences: modePrefs,
            webAPI: webAPI,
            musicKitAPI: MusicTestAPI(),
            webAccount: account,
            musicKitAccount: account,
            webCredentials: creds,
            webBearerProbe: {},
            lyricsStorefront: { "jp" },
            defaults: defaults
        )

        await session.connect()
        XCTAssertEqual(session.currentState.mode, .webAlternative)
        XCTAssertTrue(session.currentState.connected)
        XCTAssertTrue(session.currentState.capabilities.canBrowse)
        XCTAssertTrue(session.currentState.capabilities.canPlayCatalog)
        XCTAssertFalse(session.currentState.webAccountAuthenticated)
        XCTAssertFalse(session.currentState.capabilities.canModifyLibrary)
        XCTAssertFalse(session.currentState.capabilities.canFavorite)
        XCTAssertFalse(session.currentState.capabilities.canEditPlaylists)
        XCTAssertEqual(session.currentState.storefront, "jp")
        XCTAssertNil(session.currentState.error)

        // Saving media-user-token and refreshing upgrades capabilities in place.
        try creds.saveMedia("valid-web-token")
        let refreshTask = Task { await session.refresh() }
        await waitUntil { webAPI.pending.count == 1 }
        webAPI.pending[0].resume(returning: Data(#"{"data":[{"id":"cn"}]}"#.utf8))
        await refreshTask.value

        XCTAssertTrue(session.currentState.connected)
        XCTAssertTrue(session.currentState.webAccountAuthenticated)
        XCTAssertTrue(session.currentState.capabilities.canModifyLibrary)
        XCTAssertTrue(session.currentState.capabilities.canFavorite)
        XCTAssertFalse(session.currentState.capabilities.canEditPlaylists)
        XCTAssertEqual(session.currentState.storefront, "cn")
        XCTAssertNil(session.currentState.error)
    }

    func testWebAlternativeLibraryCreateAndAppendPlaylistUseWebAPIAndRejectEdit() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "web-lib-\(UUID().uuidString)"))
        let modePrefs = AppleMusicModePreferences(defaults: defaults)
        let creds = AppleLyricsCredentials(
            manual: InMemorySessionStore(),
            media: InMemorySessionStore(),
            automatic: InMemorySessionStore()
        )
        try creds.saveMedia("valid-web-token")
        let api = RecordingAppleMusicAPI()
        let session = AppleMusicSession(
            modePreferences: modePrefs,
            webAPI: api,
            musicKitAPI: MusicTestAPI(),
            webAccount: MusicTestAccount(),
            musicKitAccount: MusicTestAccount(),
            webCredentials: creds,
            webBearerProbe: {},
            defaults: defaults
        )
        await session.connect()
        XCTAssertTrue(session.currentState.webAccountAuthenticated)

        let catalog = AppleMusicCatalog(session: session, defaults: defaults)
        let library = AppleMusicLibrary(session: session, playback: AppleMusicPlayback(session: session), catalog: catalog)

        let created = try await library.createPlaylist(name: "My Web List", description: "Desc")
        XCTAssertEqual(created.spotifyID, "p.web1")
        XCTAssertTrue(created.libraryWritable)
        XCTAssertFalse(created.editablePlaylist)
        XCTAssertTrue(catalog.isCreatedPlaylist("p.web1"))

        let createReq = try XCTUnwrap(api.requests.first { $0.url?.path == "/v1/me/library/playlists" })
        XCTAssertEqual(createReq.httpMethod, "POST")
        let createBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(createReq.httpBody)) as? [String: Any])
        let createAttrs = try XCTUnwrap(createBody["attributes"] as? [String: Any])
        XCTAssertEqual(createAttrs["name"] as? String, "My Web List")
        XCTAssertEqual(createAttrs["description"] as? String, "Desc")

        let track = MusicCatalogItem(
            spotifyID: "1440857781",
            kind: .track,
            name: "Track",
            subtitle: "Artist",
            artworkURL: nil,
            availability: .available,
            service: .appleMusic,
            scope: .catalog,
            catalogID: "1440857781"
        )
        try await library.append(track, to: created)
        let appendReq = try XCTUnwrap(api.requests.first { $0.url?.path == "/v1/me/library/playlists/p.web1/tracks" })
        XCTAssertEqual(appendReq.httpMethod, "POST")
        let appendBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(appendReq.httpBody)) as? [String: Any])
        let appendData = try XCTUnwrap(appendBody["data"] as? [[String: String]])
        XCTAssertEqual(appendData, [["id": "1440857781", "type": "songs"]])

        do {
            try await library.editPlaylist(created, name: "Renamed", description: "", entries: nil)
            XCTFail("Expected editPlaylist to be unsupported in webAlternative mode")
        } catch let error as MusicServiceError {
            guard case let .musicFailure(message) = error else {
                XCTFail("Expected musicFailure, got \(error)")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    private static func makeWebPlayJWT(tag: String) -> String {
        func encode(_ object: [String: Any]) -> String {
            let data = try! JSONSerialization.data(withJSONObject: object)
            return data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let header = encode(["alg": "ES256", "kid": "webplaykid"])
        let payload = encode([
            "iss": "AMPWebPlay",
            "exp": Date().timeIntervalSince1970 + 7200,
            "root_https_origin": "https://music.apple.com",
            "tag": tag,
        ])
        return "\(header).\(payload).sig-\(tag)"
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0 ..< 1000 {
            if predicate() {
                return
            }; await Task.yield()
        }
        XCTFail("Async fixture did not reach its expected suspension")
    }
}

@MainActor
private final class MusicTestSession: MusicSessionProviding {
    var currentState = MusicConnectionState(connected: true, authorization: .authorized, storefront: "us",
                                            capabilities: .init(canBrowse: true, canPlayCatalog: true))
    var connectionStates: AsyncStream<MusicConnectionState> {
        AsyncStream { $0.yield(currentState); $0.finish() }
    }

    func connect() async {}
    func refresh() async {}
    func disconnect() {
        currentState.connected = false
    }
}

@MainActor
private final class MusicTestSpotifySession: SpotifySessionProviding {
    var currentState: SpotifySessionState = .authenticated(expiresAt: .distantFuture)
    var sessionStates: AsyncStream<SpotifySessionState> {
        AsyncStream { $0.yield(currentState); $0.finish() }
    }

    var spotifyAppInstalled: Bool {
        false
    }

    func authorize() throws {}
    func authorizeInBrowser() async throws {}
    func refreshIfNeeded() async throws {}
    func validAccessToken() async throws -> String {
        "fixture"
    }

    func handleRedirectURL(_: URL) -> Bool {
        false
    }

    func logout() {}
}

@MainActor
private final class MusicTestPlayback: SpotifyPlaybackProviding {
    var deferDevices = false
    var pendingDevices: CheckedContinuation<[PlaybackDevice], Error>?
    var appRemoteState: SpotifyAppRemoteState {
        .disconnected
    }

    let playbackSnapshots: AsyncStream<PlaybackSnapshot>
    let continuation: AsyncStream<PlaybackSnapshot>.Continuation
    var commands: [String] = []
    init() {
        let stream = AsyncStream<PlaybackSnapshot>.makeStream()
        playbackSnapshots = stream.stream; continuation = stream.continuation
    }

    var started = false
    func start() {
        started = true
    }

    func stop() {
        started = false
    }

    func enterForeground() {}
    func enterBackground() {}
    func refresh() async throws {}
    func play() async throws {
        commands.append("play")
    }

    func pause() async throws {
        commands.append("pause")
    }

    func seek(to _: TimeInterval) async throws {
        commands.append("seek")
    }

    func skipNext() async throws {
        commands.append("next")
    }

    func skipPrevious() async throws {
        commands.append("previous")
    }

    func play(uri: String, on _: String?) async throws {
        commands.append(uri)
    }

    func setVolume(percent _: Int, on _: String?) async throws {}
    func devices() async throws -> [PlaybackDevice] {
        if deferDevices {
            return try await withCheckedThrowingContinuation { pendingDevices = $0 }
        }
        return []
    }

    func playShuffled(_ item: MusicCatalogItem) async throws {
        commands.append("shuffled:" + item.spotifyID)
    }

    func transferPlayback(to _: String) async throws {}
}

@MainActor
private final class MusicTestCatalog: MusicCatalogProviding {
    var deferPages = false
    var pendingPages: [CheckedContinuation<MusicPage<MusicCatalogRow>, Error>] = []
    let service: MusicServiceID
    init(service: MusicServiceID) {
        self.service = service
    }

    func profile() async throws -> MusicProfile {
        .init(accountID: "context", displayName: service.title)
    }

    func invalidate() {}
    func page(_: MusicCatalogQuery, next _: URL?) async throws -> MusicPage<MusicCatalogRow> {
        if deferPages {
            return try await withCheckedThrowingContinuation { pendingPages.append($0) }
        }
        return .init(items: [], next: nil, total: 0)
    }

    func detail(kind _: MusicCatalogKind, id _: String) async throws -> MusicCatalogDetail {
        throw MusicCatalogError.unavailable
    }
}

@MainActor private final class MusicTestAPI: AppleMusicRequesting {
    var pending: [CheckedContinuation<Data, Error>] = []
    func send(_: URLRequest) async throws -> Data {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }
}

@MainActor private final class MusicTestAccount: AppleMusicAccountChecking {
    var authorization: MusicAuthorizationState = .authorized
    let subscriptionUpdates: AsyncStream<MusicServiceCapabilities>
    let updates: AsyncStream<MusicServiceCapabilities>.Continuation
    init() {
        let stream = AsyncStream<MusicServiceCapabilities>.makeStream()
        subscriptionUpdates = stream.stream
        updates = stream.continuation
    }

    func requestAuthorization() async {}
    var subscriptionError: Error?
    func subscription() async throws -> MusicServiceCapabilities {
        if let subscriptionError {
            throw subscriptionError
        }
        return .init(canBrowse: true, canPlayCatalog: true, canModifyLibrary: true)
    }
}

private final class InMemorySessionStore: SpotifySessionDataStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    func load() throws -> Data? {
        lock.withLock { data }
    }

    func save(_ value: Data) throws {
        lock.withLock { data = value }
    }

    func remove() throws {
        lock.withLock { data = nil }
    }
}

private final class WebBearerStubHTTP: LyricsHTTPProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String]

    init(tokens: [String]) {
        self.tokens = tokens
    }

    func data(for _: URLRequest) async throws -> Data {
        let token = lock.withLock { () -> String in
            if tokens.count > 1 {
                return tokens.removeFirst()
            }
            return tokens[0]
        }
        let html = "<html><script>const t = \"\(token)\";</script></html>"
        return Data(html.utf8)
    }
}

private final class WebAPITransportRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Int, Data)] = []
    private var requests: [URLRequest] = []

    var count: Int {
        lock.withLock { requests.count }
    }

    var captured: [URLRequest] {
        lock.withLock { requests }
    }

    func enqueue(status: Int, body: String) {
        lock.withLock { responses.append((status, Data(body.utf8))) }
    }

    func record(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let (status, data) = lock.withLock { () -> (Int, Data) in
            requests.append(request)
            if responses.isEmpty {
                return (200, Data("{}".utf8))
            }
            return responses.removeFirst()
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else {
            throw MusicCatalogError.invalidResponse
        }
        return (data, response)
    }
}

@MainActor private final class RecordingAppleMusicAPI: AppleMusicRequesting {
    var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> Data {
        requests.append(request)
        if request.url?.path == "/v1/me/storefront" {
            return Data(#"{"data":[{"id":"us"}]}"#.utf8)
        }
        if request.url?.path == "/v1/me/library/playlists", request.httpMethod == "POST" {
            return Data(#"{"data":[{"id":"p.web1","type":"library-playlists","attributes":{"name":"My Web List","canEdit":true}}]}"#.utf8)
        }
        return Data(#"{"data":[]}"#.utf8)
    }
}
