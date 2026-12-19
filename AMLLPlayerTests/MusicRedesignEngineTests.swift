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
}
