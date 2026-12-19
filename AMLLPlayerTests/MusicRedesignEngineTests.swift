import UIKit
import XCTest
@testable import AMLLPlayer

@MainActor
final class MusicRedesignEngineTests: XCTestCase {
    func testArtworkThemeExtractsBottomEdgeAndAdaptsLightDarkLuminance() throws {
        let size = CGSize(width: 96, height: 96)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            // Upper half bright crimson, lower half deep teal.
            UIColor(red: 0.90, green: 0.12, blue: 0.24, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.6))
            UIColor(red: 0.08, green: 0.56, blue: 0.64, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.6, width: size.width, height: size.height * 0.4))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let theme = MusicArtworkTheme.extract(from: cg)

        // Bottom edge must reflect the teal lower region (blue/green dominant over red).
        XCTAssertGreaterThan(theme.bottomEdge.z, theme.bottomEdge.x)
        XCTAssertGreaterThan(theme.bottomEdge.y, theme.bottomEdge.x)
        // Top edge must reflect the crimson upper region.
        XCTAssertGreaterThan(theme.topEdge.x, theme.topEdge.z)

        let darkMesh = theme.meshColors(for: .dark)
        let lightMesh = theme.meshColors(for: .light)
        XCTAssertEqual(darkMesh.count, 9)
        XCTAssertEqual(lightMesh.count, 9)
        // Bottom mesh row must converge identically to the ambient canvas floor colors to prevent edge seams.
        XCTAssertEqual(darkMesh[6], darkMesh[7])
        XCTAssertEqual(darkMesh[7], darkMesh[8])
        XCTAssertEqual(lightMesh[6], lightMesh[7])
        XCTAssertEqual(lightMesh[7], lightMesh[8])
    }

    func testArtistBottomDominantExtractsCrimsonAndNavyDespiteWhiteClothing() throws {
        let size = CGSize(width: 120, height: 120)

        // img3366-like composition: dark crimson lower backdrop + bright white dresses + dark boots at bottom.
        let crimsonImage = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.42, green: 0.03, blue: 0.05, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            // Center white clothing highlight band in lower half
            UIColor(red: 0.96, green: 0.95, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(x: 44, y: 40, width: 32, height: 48))
            // Small dark boots near bottom
            UIColor(red: 0.03, green: 0.03, blue: 0.03, alpha: 1).setFill()
            context.fill(CGRect(x: 48, y: 96, width: 24, height: 24))
        }
        let crimsonTheme = MusicArtworkTheme.extract(from: try XCTUnwrap(crimsonImage.cgImage))
        XCTAssertGreaterThan(crimsonTheme.artistBottomDominant.x, crimsonTheme.artistBottomDominant.y * 2.5)
        XCTAssertGreaterThan(crimsonTheme.artistBottomDominant.x, crimsonTheme.artistBottomDominant.z * 2.0)

        let crimsonPalette = crimsonTheme.artistBackdropPalette()
        XCTAssertGreaterThan(crimsonPalette.topRGB.x, crimsonPalette.topRGB.y * 2.5)
        XCTAssertGreaterThan(MusicArtworkTheme.luminance(crimsonPalette.topRGB), MusicArtworkTheme.luminance(crimsonPalette.bottomRGB))
        XCTAssertLessThan(MusicArtworkTheme.luminance(crimsonPalette.topRGB), 0.22)

        // Laufey-like composition: deep midnight navy curtain + silver-white dress in center.
        let navyImage = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.07, green: 0.09, blue: 0.28, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.92, green: 0.93, blue: 0.96, alpha: 1).setFill()
            context.fill(CGRect(x: 46, y: 24, width: 28, height: 74))
        }
        let navyTheme = MusicArtworkTheme.extract(from: try XCTUnwrap(navyImage.cgImage))
        XCTAssertGreaterThan(navyTheme.artistBottomDominant.z, navyTheme.artistBottomDominant.x * 1.8)
        let navyPalette = navyTheme.artistBackdropPalette()
        XCTAssertGreaterThan(navyPalette.topRGB.z, navyPalette.topRGB.x * 1.8)
        XCTAssertGreaterThan(MusicArtworkTheme.luminance(navyPalette.topRGB), MusicArtworkTheme.luminance(navyPalette.bottomRGB))
    }

    func testArtistBackdropPaletteHandlesBrightPastelAndMonochromePortraits() throws {
        let size = CGSize(width: 96, height: 96)

        // Bright warm pink/beige portrait: must preserve warm hue while adapting dark enough for white titles.
        let pastelImage = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.94, green: 0.72, blue: 0.76, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let pastelPalette = MusicArtworkTheme.extract(from: try XCTUnwrap(pastelImage.cgImage)).artistBackdropPalette()
        XCTAssertGreaterThan(pastelPalette.topRGB.x, pastelPalette.topRGB.y)
        XCTAssertLessThan(MusicArtworkTheme.luminance(pastelPalette.topRGB), 0.24)
        XCTAssertGreaterThan(MusicArtworkTheme.luminance(pastelPalette.topRGB), 0.02)

        // Monochrome grayscale portrait: stays neutral charcoal with no NaN or bogus color cast.
        let monoImage = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(white: 0.28, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let monoPalette = MusicArtworkTheme.extract(from: try XCTUnwrap(monoImage.cgImage)).artistBackdropPalette()
        XCTAssertTrue(monoPalette.topRGB.x.isFinite && monoPalette.topRGB.y.isFinite && monoPalette.topRGB.z.isFinite)
        XCTAssertEqual(monoPalette.topRGB.x, monoPalette.topRGB.y, accuracy: 0.03)
        XCTAssertEqual(monoPalette.topRGB.y, monoPalette.topRGB.z, accuracy: 0.03)
        XCTAssertGreaterThan(MusicArtworkTheme.luminance(monoPalette.topRGB), MusicArtworkTheme.luminance(monoPalette.bottomRGB))
    }

    func testArtistHeroBackdropMetricsEnsuresSeamlessBottomFusion() {
        let stops = ArtistHeroBackdropMetrics.upwardColorFadeStops
        XCTAssertGreaterThanOrEqual(stops.count, 5)
        XCTAssertEqual(stops.first?.location ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(stops.first?.opacity ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.location ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.opacity ?? -1, 1.0, accuracy: 0.0001)
        // Must reach 1.0 before the bottom edge and stay solid 1.0 to eliminate any horizontal seam.
        let penultimate = stops[stops.count - 2]
        XCTAssertLessThan(penultimate.location, 0.95)
        XCTAssertEqual(penultimate.opacity, 1.0, accuracy: 0.0001)

        for index in 1 ..< stops.count {
            XCTAssertGreaterThan(stops[index].location, stops[index - 1].location)
            XCTAssertGreaterThanOrEqual(stops[index].opacity, stops[index - 1].opacity)
        }

        let heroH = ArtistHeroBackdropMetrics.heroHeight(width: 393, isWide: false)
        let zoneH = ArtistHeroBackdropMetrics.transitionZoneHeight(heroHeight: heroH)
        let profile = ArtistHeroBackdropMetrics.blurProfile(width: 393, transitionHeight: zoneH)
        XCTAssertGreaterThan(zoneH, 180)
        XCTAssertEqual(profile.strength(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: zoneH), 1, accuracy: 0.001)
    }

    func testArtistDisplayTypographySelectsExpandedForLatinAndBalancedForCJK() {
        let latin = ArtistDisplayTypography.spec(for: "Laufey", baseSize: 44)
        XCTAssertTrue(latin.usesExpandedWidth)
        XCTAssertTrue(latin.isHeavy)
        XCTAssertFalse(latin.isCJK)
        XCTAssertLessThan(latin.tracking, 0)

        let cjk = ArtistDisplayTypography.spec(for: "周杰伦", baseSize: 44)
        XCTAssertFalse(cjk.usesExpandedWidth)
        XCTAssertFalse(cjk.isHeavy)
        XCTAssertTrue(cjk.isCJK)
        XCTAssertLessThan(cjk.tracking, 0)
        XCTAssertGreaterThan(cjk.tracking, latin.tracking)
    }

    func testAppleMusicArtistDetailDecodesViewsEditorialNotesAndHeroArtwork() throws {
        let payload: [String: Any] = [
            "id": "12345",
            "type": "artists",
            "attributes": [
                "name": "Laufey",
                "genreNames": ["Jazz", "Music", "Pop"],
                "artwork": ["url": "https://is1-ssl.mzstatic.com/image/thumb/{w}x{h}bb.{f}"],
                "editorialArtwork": [
                    "centeredFullscreenBackground": [
                        "url": "https://is1-ssl.mzstatic.com/image/thumb/hero/{w}x{h}bb.{f}",
                        "width": 3200,
                        "height": 1800,
                    ]
                ],
                "editorialNotes": [
                    "standard": "<p>Icelandic-Chinese <b>singer</b> &amp; composer.</p>"
                ],
            ],
            "views": [
                "top-songs": [
                    "data": [
                        [
                            "id": "s1",
                            "type": "songs",
                            "attributes": [
                                "name": "From The Start",
                                "artistName": "Laufey",
                                "playParams": ["id": "s1"],
                            ],
                        ]
                    ]
                ],
                "latest-release": [
                    "data": [
                        [
                            "id": "a1",
                            "type": "albums",
                            "attributes": [
                                "name": "A Matter of Time",
                                "artistName": "Laufey",
                                "releaseDate": "2026-08-22",
                                "playParams": ["id": "a1"],
                            ],
                        ]
                    ]
                ],
                "similar-artists": [
                    "data": [
                        [
                            "id": "ar2",
                            "type": "artists",
                            "attributes": ["name": "Clairo"],
                        ]
                    ]
                ],
                "featured-playlists": [
                    "data": [
                        [
                            "id": "pl1",
                            "type": "playlists",
                            "attributes": [
                                "name": "Laufey Essentials",
                                "curatorName": "Apple Music",
                                "playParams": ["id": "pl1"],
                            ],
                        ]
                    ]
                ],
            ],
        ]

        let resource = MusicResourceID(service: .appleMusic, kind: .artist, scope: .catalog, rawValue: "12345")
        let detail = try XCTUnwrap(AppleMusicCatalogDecoder.detail(payload, resource: resource))

        XCTAssertEqual(detail.item.name, "Laufey")
        XCTAssertEqual(detail.heroArtworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/hero/1600x900bb.jpg")
        XCTAssertEqual(detail.about, "Icelandic-Chinese singer & composer.")
        XCTAssertEqual(detail.genres, ["Jazz", "Pop"])
        XCTAssertEqual(detail.highlights.map(\.item.name), ["From The Start"])
        XCTAssertEqual(detail.latestRelease?.item.name, "A Matter of Time")
        XCTAssertEqual(detail.relatedArtists.map(\.item.name), ["Clairo"])
        XCTAssertEqual(detail.featuredCollections.map(\.item.name), ["Laufey Essentials"])

        // Backward-compatible minimal artist payload must still decode cleanly.
        let minimal: [String: Any] = ["id": "99", "type": "artists", "attributes": ["name": "Minimal Artist"]]
        let fallback = try XCTUnwrap(AppleMusicCatalogDecoder.detail(minimal, resource: .init(service: .appleMusic, kind: .artist, scope: .library, rawValue: "99")))
        XCTAssertNil(fallback.about)
        XCTAssertTrue(fallback.highlights.isEmpty)
        XCTAssertNil(fallback.latestRelease)
        XCTAssertTrue(fallback.relatedArtists.isEmpty)
        XCTAssertTrue(fallback.genres.isEmpty)
    }

    func testSearchTopHitSelectorPrioritizesExactArtistOrTrackMatch() {
        func row(_ id: String, kind: MusicCatalogKind, name: String) -> MusicCatalogRow {
            let item = MusicCatalogItem(spotifyID: id, kind: kind, name: name, subtitle: "", artworkURL: nil, availability: .available)
            return MusicCatalogRow(id: id, item: item, position: nil)
        }

        let map: [MusicCatalogKind: [MusicCatalogRow]] = [
            .album: [row("a1", kind: .album, name: "Lover Girl")],
            .artist: [row("ar1", kind: .artist, name: "Laufey")],
            .track: [row("t1", kind: .track, name: "Lover Girl")],
        ]
        // Exact match wins over higher-priority non-matching artist.
        let exact = MusicSearchTopHitSelector.pick(term: "lover girl", rowsByKind: map)
        XCTAssertEqual(exact?.item.name, "Lover Girl")
        XCTAssertEqual(exact?.item.kind, .track)

        // Exact artist match beats exact track/album.
        let artistExact = MusicSearchTopHitSelector.pick(term: "laufey", rowsByKind: map)
        XCTAssertEqual(artistExact?.item.kind, .artist)
        XCTAssertEqual(artistExact?.item.name, "Laufey")

        XCTAssertNil(MusicSearchTopHitSelector.pick(term: "   ", rowsByKind: map))
    }

    func testLibrary3DShelfCurveBoundsAndMotionReduction() {
        let center = Library3DShelfCurve.stageTransform(phase: 0, reduceMotion: false)
        XCTAssertEqual(center.rotationDegrees, 0, accuracy: 0.001)
        XCTAssertEqual(center.blurRadius, 0, accuracy: 0.001)
        XCTAssertEqual(center.scale, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(center.vinylRevealOffset, 25)

        let side = Library3DShelfCurve.stageTransform(phase: 1.0, reduceMotion: false)
        XCTAssertEqual(side.rotationDegrees, -26, accuracy: 0.001)
        XCTAssertEqual(side.blurRadius, 4.0, accuracy: 0.001)
        XCTAssertEqual(side.scale, 0.82, accuracy: 0.001)
        XCTAssertEqual(side.vinylRevealOffset, 0, accuracy: 0.001)

        let reduced = Library3DShelfCurve.stageTransform(phase: 1.0, reduceMotion: true)
        XCTAssertEqual(reduced.rotationDegrees, 0)
        XCTAssertEqual(reduced.blurRadius, 0)
        XCTAssertEqual(reduced.scale, 1.0)
        XCTAssertEqual(reduced.vinylRevealOffset, 0)

        XCTAssertEqual(Library3DShelfCurve.shelfPitchDegrees(normalizedY: 0.0, reduceMotion: false), -3.5, accuracy: 0.001)
        XCTAssertEqual(Library3DShelfCurve.shelfPitchDegrees(normalizedY: 1.0, reduceMotion: false), 3.5, accuracy: 0.001)
        XCTAssertEqual(Library3DShelfCurve.shelfPitchDegrees(normalizedY: 0.0, reduceMotion: true), 0)
    }

    func testHomeFeaturedPrioritizesRecentlyPlayedTracksAndFallsBackCleanly() async {
        // Generic provider (Spotify): .recent tracks beat .recommendations playlists.
        let spotifyProvider = RecentPriorityFixture(service: .spotify)
        let spotifyStore = MusicHomeStore(provider: spotifyProvider)
        spotifyStore.configure(connected: true, browsing: true)
        await spotifyStore.prime()
        XCTAssertTrue(spotifyStore.hasRecentFeaturedTracks)
        XCTAssertEqual(spotifyStore.featured.first?.0.item.kind, .track)
        XCTAssertEqual(spotifyStore.featured.first?.0.item.name, "Recent Track")

        // Apple Music provider: .recentTracks endpoint beats .recommendations and skips non-track items.
        let appleProvider = AppleRecentPriorityFixture()
        let appleStore = MusicHomeStore(provider: appleProvider)
        appleStore.configure(connected: true, browsing: true)
        await appleStore.prime()
        XCTAssertTrue(appleStore.hasRecentFeaturedTracks)
        XCTAssertEqual(appleStore.featured.first?.0.item.name, "AM Recent Track")
        XCTAssertFalse(appleStore.featured.contains { $0.0.item.name == "AM Recent Album" && $0.1 == String(localized: "最近播放") })

        // Empty .recentTracks falls back cleanly to recommendations.
        appleProvider.emptyRecentTracks = true
        let fallbackStore = MusicHomeStore(provider: appleProvider)
        fallbackStore.configure(connected: true, browsing: true)
        await fallbackStore.prime()
        XCTAssertFalse(fallbackStore.hasRecentFeaturedTracks)
        XCTAssertEqual(fallbackStore.featured.first?.0.item.name, "Recommended Playlist")
    }

    func testScrollBlurRevealCurveBlursAndSlidesUpFromBottomOnly() {
        let entering = MusicCardScrollRevealCurve.evaluate(phase: 1.0, reduceMotion: false)
        XCTAssertEqual(entering.blurRadius, 3.5, accuracy: 0.001)
        XCTAssertEqual(entering.offsetY, 14.0, accuracy: 0.001)
        XCTAssertEqual(entering.scale, 0.98, accuracy: 0.001)
        XCTAssertEqual(entering.opacity, 0.74, accuracy: 0.001)

        // Inside the viewport dead-zone: completely crisp with zero transform.
        let visible = MusicCardScrollRevealCurve.evaluate(phase: 0.30, reduceMotion: false)
        XCTAssertEqual(visible.blurRadius, 0.0, accuracy: 0.001)
        XCTAssertEqual(visible.offsetY, 0.0, accuracy: 0.001)
        XCTAssertEqual(visible.scale, 1.0, accuracy: 0.001)
        XCTAssertEqual(visible.opacity, 1.0, accuracy: 0.001)

        let settled = MusicCardScrollRevealCurve.evaluate(phase: 0.0, reduceMotion: false)
        XCTAssertEqual(settled.blurRadius, 0.0, accuracy: 0.001)
        XCTAssertEqual(settled.offsetY, 0.0, accuracy: 0.001)
        XCTAssertEqual(settled.scale, 1.0, accuracy: 0.001)
        XCTAssertEqual(settled.opacity, 1.0, accuracy: 0.001)

        let exitingTop = MusicCardScrollRevealCurve.evaluate(phase: -1.0, reduceMotion: false)
        XCTAssertEqual(exitingTop.blurRadius, 0.0, accuracy: 0.001)
        XCTAssertEqual(exitingTop.offsetY, 0.0, accuracy: 0.001)
        XCTAssertEqual(exitingTop.scale, 1.0, accuracy: 0.001)
        XCTAssertEqual(exitingTop.opacity, 1.0, accuracy: 0.001)

        let reduced = MusicCardScrollRevealCurve.evaluate(phase: 1.0, reduceMotion: true)
        XCTAssertEqual(reduced.blurRadius, 0.0)
        XCTAssertEqual(reduced.offsetY, 0.0)
        XCTAssertEqual(reduced.scale, 1.0)
        XCTAssertEqual(reduced.opacity, 0.86, accuracy: 0.001)
    }

    func testAppleMusicDecoderExtractsAlbumTrackCountAlbumNameAndArtistFavorite() throws {
        let raw: [String: Any] = [
            "id": "12345",
            "type": "artists",
            "attributes": [
                "name": "Laufey",
                "inFavorites": true,
            ],
            "views": [
                "latest-release": [
                    "data": [[
                        "id": "999",
                        "type": "albums",
                        "attributes": [
                            "name": "Have Yourself a Merry Little Christmas",
                            "artistName": "Laufey",
                            "releaseDate": "2026-11-13",
                            "trackCount": 1,
                        ],
                    ]],
                ],
                "top-songs": [
                    "data": [[
                        "id": "555",
                        "type": "songs",
                        "attributes": [
                            "name": "From The Start",
                            "artistName": "Laufey",
                            "albumName": "Bewitched",
                            "releaseDate": "2023-09-08",
                            "playParams": ["id": "555"],
                        ],
                    ]],
                ],
            ],
        ]
        let resource = MusicResourceID(service: .appleMusic, kind: .artist, scope: .catalog, rawValue: "12345")
        let detail = try XCTUnwrap(AppleMusicCatalogDecoder.detail(raw, resource: resource))
        XCTAssertEqual(detail.item.inFavorites, true)
        XCTAssertEqual(detail.latestRelease?.item.albumTrackCount, 1)
        XCTAssertEqual(detail.latestRelease?.item.releaseDate, "2026-11-13")
        XCTAssertEqual(detail.highlights.first?.item.albumName, "Bewitched")
        XCTAssertEqual(detail.highlights.first?.item.releaseDate, "2023-09-08")
    }

    func testNetEaseDecoderExtractsArtistFollowedAlbumSizeAndPublishDate() throws {
        let artist = try XCTUnwrap(NetEaseDecoder.item(["id": 77, "name": "Singer", "followed": true], kind: .artist))
        XCTAssertEqual(artist.inFavorites, true)

        let album = try XCTUnwrap(NetEaseDecoder.item([
            "id": 88,
            "name": "Album",
            "size": 12,
            "publishTime": 1_704_067_200_000.0, // 2024-01-01T00:00:00Z
        ], kind: .album))
        XCTAssertEqual(album.albumTrackCount, 12)
        XCTAssertEqual(album.releaseDate, "2024-01-01")

        let track = try XCTUnwrap(NetEaseDecoder.item([
            "id": 99,
            "name": "Song",
            "dt": 180_000,
            "al": ["id": 88, "name": "Album"],
            "ar": [["id": 77, "name": "Singer"]],
        ], kind: .track))
        XCTAssertEqual(track.albumName, "Album")
    }

    func testAppleMusicLibraryFavoritesArtistEndpoint() async throws {
        let api = StubAppleMusicAPI()
        let account = StubAppleMusicAccount()
        let session = AppleMusicSession(api: api, defaults: UserDefaults(suiteName: "am-fav-\(UUID().uuidString)")!, account: account)
        await session.connect()
        let catalog = AppleMusicCatalog(session: session, defaults: UserDefaults(suiteName: "am-cat-\(UUID().uuidString)")!)
        let library = AppleMusicLibrary(session: session, playback: AppleMusicPlayback(session: session), catalog: catalog)

        let artist = MusicCatalogItem(
            spotifyID: "1527622854",
            kind: .artist,
            name: "Laufey",
            subtitle: "",
            artworkURL: nil,
            availability: .metadataOnly,
            service: .appleMusic,
            scope: .catalog,
            catalogID: "1527622854"
        )
        try await library.favorite(artist)

        let favRequest = try XCTUnwrap(api.requests.first { $0.url?.path == "/v1/me/favorites" })
        XCTAssertEqual(favRequest.httpMethod, "POST")
        let query = URLComponents(url: favRequest.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "ids[artists]" }?.value, "1527622854")
    }

    func testNetEaseLibraryFollowsAndUnfollowsArtist() async throws {
        let api = StubNetEaseFollowAPI()
        let session = NetEaseSession(api: api, store: StubSessionDataStore())
        try await session.importCookie("MUSIC_U=x")
        let catalog = NetEaseCatalog(session: session)
        let library = NetEaseLibrary(session: session, catalog: catalog)

        let artist = MusicCatalogItem(
            spotifyID: "77",
            kind: .artist,
            name: "Singer",
            subtitle: "",
            artworkURL: nil,
            availability: .metadataOnly,
            service: .netease,
            catalogID: "77"
        )
        try await library.setFavorite(artist, enabled: true)
        XCTAssertTrue(api.paths.contains("/artist/sub"))
        XCTAssertTrue(api.followed)

        try await library.setFavorite(artist, enabled: false)
        XCTAssertTrue(api.paths.contains("/artist/unsub"))
        XCTAssertFalse(api.followed)
    }

    func testTrackActionResolverUsesEmbeddedMetadataAndResolvesMissingAppleIDsOnDemand() async {
        let resolver = MusicTrackActionResolver()
        let provider = StubTrackResolverProvider()

        let embeddedTrack = MusicCatalogItem(
            spotifyID: "t-embedded",
            kind: .track,
            name: "Embedded",
            subtitle: "Known",
            artworkURL: nil,
            availability: .available,
            track: MusicTrack(durationMS: 1000, artists: [.init(id: "ar1", name: "Known")], album: .init(id: "al1", name: "Album"), isrc: nil),
            artists: [.init(id: "ar1", name: "Known")],
            service: .appleMusic,
            scope: .catalog
        )
        let fast = await resolver.resolve(item: embeddedTrack, provider: provider)
        XCTAssertEqual(fast.artists.first?.id, "ar1")
        XCTAssertEqual(fast.album?.id, "al1")
        XCTAssertEqual(provider.detailCalls, 0)

        let missingIDs = MusicCatalogItem(
            spotifyID: "t-missing",
            kind: .track,
            name: "Missing",
            subtitle: "Laufey",
            artworkURL: nil,
            availability: .available,
            track: MusicTrack(durationMS: 1000, artists: [.init(id: "", name: "Laufey")], album: nil, isrc: nil),
            artists: [],
            service: .appleMusic,
            scope: .catalog
        )
        let resolved = await resolver.resolve(item: missingIDs, provider: provider)
        XCTAssertEqual(resolved.artists.first?.id, "resolved-ar")
        XCTAssertEqual(resolved.album?.id, "resolved-al")
        XCTAssertEqual(provider.detailCalls, 1)

        // Second call hits LRU cache without issuing a second network call.
        let cached = await resolver.resolve(item: missingIDs, provider: provider)
        XCTAssertEqual(cached, resolved)
        XCTAssertEqual(provider.detailCalls, 1)
    }

    func testSpotifyWebAPIClientEnqueuesTrackURI() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [QueueStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = SpotifyWebAPIClient(session: session, baseURL: URL(string: "https://api.spotify.com/v1/")!)

        QueueStubURLProtocol.captured = nil
        try await client.enqueue(accessToken: "tok", uri: "spotify:track:abc123", deviceID: "dev1")

        let req = try XCTUnwrap(QueueStubURLProtocol.captured)
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.path, "/v1/me/player/queue")
        let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "uri" }?.value, "spotify:track:abc123")
        XCTAssertEqual(items.first { $0.name == "device_id" }?.value, "dev1")
    }
}

@MainActor private final class StubAppleMusicAPI: AppleMusicRequesting {
    var requests: [URLRequest] = []
    func send(_ request: URLRequest) async throws -> Data {
        requests.append(request)
        if request.url?.path == "/v1/me/storefront" {
            return Data(#"{"data":[{"id":"us"}]}"#.utf8)
        }
        return Data("{}".utf8)
    }
}

@MainActor private final class StubAppleMusicAccount: AppleMusicAccountChecking {
    var authorization: MusicAuthorizationState = .authorized
    var subscriptionUpdates: AsyncStream<MusicServiceCapabilities> { AsyncStream { $0.finish() } }
    func requestAuthorization() async {}
    func subscription() async throws -> MusicServiceCapabilities {
        .init(canBrowse: true, canPlayCatalog: true, canModifyLibrary: true, canFavorite: true)
    }
}

@MainActor private final class StubNetEaseFollowAPI: NetEaseRequesting {
    var paths: [String] = []
    var followed = false
    func send(_ path: String, _ parameters: [String: Any], cookie: String?) async throws -> NetEaseResponse {
        paths.append(path)
        switch path {
        case "/w/nuser/account/get", "/nuser/account/get":
            return .init(object: ["code": 200, "profile": ["userId": 1, "nickname": "Tester"]], cookie: nil)
        case "/artist/sub":
            followed = true
            return .init(object: ["code": 200], cookie: nil)
        case "/artist/unsub":
            followed = false
            return .init(object: ["code": 200], cookie: nil)
        default:
            if path.hasPrefix("/v1/artist/") {
                return .init(object: ["code": 200, "artist": ["id": 77, "name": "Singer", "followed": followed]], cookie: nil)
            }
            return .init(object: ["code": 200], cookie: nil)
        }
    }
}

private final class StubSessionDataStore: SpotifySessionDataStoring, @unchecked Sendable {
    private var storage: Data?
    private let lock = NSLock()
    func load() throws -> Data? { lock.withLock { storage } }
    func save(_ data: Data) throws { lock.withLock { storage = data } }
    func remove() throws { lock.withLock { storage = nil } }
}

@MainActor private final class StubTrackResolverProvider: MusicCatalogProviding {
    var service: MusicServiceID { .appleMusic }
    var detailCalls = 0
    func profile() async throws -> MusicProfile { .init(accountID: "t", displayName: "T") }
    func invalidate() {}
    func page(_ query: MusicCatalogQuery, next: URL?) async throws -> MusicPage<MusicCatalogRow> { .init(items: [], next: nil, total: 0) }
    func detail(kind: MusicCatalogKind, id: String) async throws -> MusicCatalogDetail {
        try await detail(resource: .init(service: .appleMusic, kind: kind, scope: .catalog, rawValue: id))
    }
    func detail(resource: MusicResourceID) async throws -> MusicCatalogDetail {
        detailCalls += 1
        let enriched = MusicCatalogItem(
            spotifyID: resource.rawValue,
            kind: .track,
            name: "Missing",
            subtitle: "Laufey",
            artworkURL: nil,
            availability: .available,
            track: MusicTrack(durationMS: 1000, artists: [.init(id: "resolved-ar", name: "Laufey")], album: .init(id: "resolved-al", name: "Bewitched"), isrc: nil),
            artists: [.init(id: "resolved-ar", name: "Laufey")],
            service: .appleMusic,
            scope: .catalog
        )
        return .init(item: enriched, children: nil, availability: .available)
    }
}

private final class QueueStubURLProtocol: URLProtocol, @unchecked Sendable {
    private final class Storage: @unchecked Sendable {
        static let shared = Storage()
        private let lock = NSLock()
        private var request: URLRequest?
        func get() -> URLRequest? { lock.withLock { request } }
        func set(_ value: URLRequest?) { lock.withLock { request = value } }
    }
    static var captured: URLRequest? {
        get { Storage.shared.get() }
        set { Storage.shared.set(newValue) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.captured = request
        let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor private final class RecentPriorityFixture: MusicCatalogProviding {
    let service: MusicServiceID
    init(service: MusicServiceID) { self.service = service }
    func profile() async throws -> MusicProfile { .init(accountID: "test", displayName: "Test") }
    func invalidate() {}
    func detail(kind: MusicCatalogKind, id: String) async throws -> MusicCatalogDetail { throw MusicCatalogError.unavailable }
    func page(_ query: MusicCatalogQuery, next: URL?) async throws -> MusicPage<MusicCatalogRow> {
        switch query {
        case .collection(.recent):
            let item = MusicCatalogItem(spotifyID: "rt1", kind: .track, name: "Recent Track", subtitle: "Artist", artworkURL: nil, availability: .available, service: service)
            return .init(items: [.init(id: "rt1", item: item, position: nil)], next: nil, total: 1)
        case .collection(.recommendations):
            let item = MusicCatalogItem(spotifyID: "pl1", kind: .playlist, name: "Rec Playlist", subtitle: "", artworkURL: nil, availability: .available, service: service)
            return .init(items: [.init(id: "pl1", item: item, position: nil)], next: nil, total: 1)
        default:
            return .init(items: [], next: nil, total: 0)
        }
    }
}

@MainActor private final class AppleRecentPriorityFixture: MusicHomeProviding {
    var service: MusicServiceID { .appleMusic }
    var emptyRecentTracks = false
    func profile() async throws -> MusicProfile { .init(accountID: "test", displayName: "Test") }
    func invalidate() {}
    func detail(kind: MusicCatalogKind, id: String) async throws -> MusicCatalogDetail { throw MusicCatalogError.unavailable }
    func page(_ query: MusicCatalogQuery, next: URL?) async throws -> MusicPage<MusicCatalogRow> { .init(items: [], next: nil, total: 0) }
    func homePage(_ query: MusicHomeQuery, next: URL?) async throws -> MusicHomePage {
        switch query {
        case .recentTracks:
            if emptyRecentTracks { return .init() }
            let song = MusicCatalogItem(spotifyID: "am-t1", kind: .track, name: "AM Recent Track", subtitle: "Singer", artworkURL: nil, availability: .available, service: .appleMusic)
            let album = MusicCatalogItem(spotifyID: "am-a1", kind: .album, name: "AM Recent Album", subtitle: "Singer", artworkURL: nil, availability: .available, service: .appleMusic)
            return .init(items: [
                .init(id: "am-a1", item: album, position: nil),
                .init(id: "am-t1", item: song, position: nil),
            ])
        case .recommendations:
            return .init(groups: [.init(id: "g1", title: "For You", query: .recommendation("g1"))],
                         groupPages: ["g1": .init(items: [.init(id: "rec-p1", item: .init(spotifyID: "rec-p1", kind: .playlist, name: "Recommended Playlist", subtitle: "", artworkURL: nil, availability: .available, service: .appleMusic), position: nil)])])
        default:
            return .init()
        }
    }
}
