@testable import AMLLPlayer
import AVFoundation
import MediaPlayer
import UIKit
import XCTest

@MainActor final class NetEasePlaybackCallbackTests: XCTestCase {
    func testNowPlayingArtworkCanBeRequestedOffMainActorAfterPlaybackStarts() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let artwork = ArtworkReference(NetEaseNowPlayingArtwork.make(image))
        let size = await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            return artwork.value.image(at: CGSize(width: 16, height: 16))?.size
        }.value
        XCTAssertEqual(try XCTUnwrap(size), image.size)
    }

    func testAnimatedNowPlayingArtworkConstructsOffMainActorOnIOS26() async {
        guard #available(iOS 26.0, *) else { return }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("test-lockscreen-\(UUID().uuidString).mp4")
        let item = LockScreenAnimatedArtworkItem(artworkID: "unit-test-1x1", previewImage: image, videoFileURL: tempURL)

        let constructed = await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            let animated = NetEaseNowPlayingArtwork.makeAnimated(item)
            let info: [String: Any] = [
                MPNowPlayingInfoProperty1x1AnimatedArtwork: animated,
                MPNowPlayingInfoProperty3x4AnimatedArtwork: animated,
            ]
            return info[MPNowPlayingInfoProperty1x1AnimatedArtwork] != nil
                && info[MPNowPlayingInfoProperty3x4AnimatedArtwork] != nil
        }.value
        XCTAssertTrue(constructed)
    }

    func testMusicAudioSessionPrefersLongFormAudioUnlessPiPActive() {
        XCTAssertEqual(MusicAudioSession.preferredPlaybackPolicy(pictureInPictureActive: false), .longFormAudio)
        XCTAssertEqual(MusicAudioSession.preferredPlaybackPolicy(pictureInPictureActive: true), .default)
    }

    func testNowPlayingSyncSignatureThrottlesSteadyTicksAndFiresOnTransitions() {
        let base = NowPlayingSyncSignature(
            trackURI: "netease:track:1",
            title: "Song",
            artist: "Artist",
            album: "Album",
            duration: 210,
            isPlaying: true,
            playbackRate: 1.0,
            positionRevision: 1,
            staticArtworkURL: URL(string: "https://example.com/a.jpg"),
            hasStaticArtwork: true,
            animated1x1ID: nil,
            animated3x4ID: nil
        )

        // Initial publish always runs.
        XCTAssertTrue(NowPlayingSyncSignature.shouldPublish(
            previous: nil, next: base,
            previousPosition: 0, previousUptime: 100,
            currentPosition: 0, currentUptime: 100,
            force: false
        ))

        // Steady 250ms sampler tick must NOT rewrite MPNowPlayingInfoCenter.
        XCTAssertFalse(NowPlayingSyncSignature.shouldPublish(
            previous: base, next: base,
            previousPosition: 10.0, previousUptime: 100.0,
            currentPosition: 10.25, currentUptime: 100.25,
            force: false
        ))

        // Significant clock drift (>= 1.5s) triggers resync.
        XCTAssertTrue(NowPlayingSyncSignature.shouldPublish(
            previous: base, next: base,
            previousPosition: 10.0, previousUptime: 100.0,
            currentPosition: 12.0, currentUptime: 100.25,
            force: false
        ))

        // Animated artwork arrival triggers immediate update.
        let withAnimated = NowPlayingSyncSignature(
            trackURI: base.trackURI,
            title: base.title,
            artist: base.artist,
            album: base.album,
            duration: base.duration,
            isPlaying: base.isPlaying,
            playbackRate: base.playbackRate,
            positionRevision: base.positionRevision,
            staticArtworkURL: base.staticArtworkURL,
            hasStaticArtwork: base.hasStaticArtwork,
            animated1x1ID: "abc123",
            animated3x4ID: "def456"
        )
        XCTAssertTrue(NowPlayingSyncSignature.shouldPublish(
            previous: base, next: withAnimated,
            previousPosition: 10.0, previousUptime: 100.0,
            currentPosition: 10.25, currentUptime: 100.25,
            force: false
        ))

        // Background/foreground handoff with force=true always publishes exact elapsed time.
        XCTAssertTrue(NowPlayingSyncSignature.shouldPublish(
            previous: withAnimated, next: withAnimated,
            previousPosition: 10.25, previousUptime: 100.25,
            currentPosition: 10.50, currentUptime: 100.50,
            force: true
        ))
    }

    func testLockScreenAnimatedArtworkGeometryValidatesAndCropsAspectRatios() {
        XCTAssertTrue(LockScreenAnimatedArtworkGeometry.matchesAspectRatio(CGSize(width: 1080, height: 1080), slot: .square1x1))
        XCTAssertTrue(LockScreenAnimatedArtworkGeometry.matchesAspectRatio(CGSize(width: 1080, height: 1440), slot: .tall3x4))
        XCTAssertFalse(LockScreenAnimatedArtworkGeometry.matchesAspectRatio(CGSize(width: 1080, height: 1920), slot: .tall3x4))

        // 9:16 portrait video center-cropped to strict 3:4 (1080x1440, even dimensions).
        let tallCrop = LockScreenAnimatedArtworkGeometry.targetCropRect(
            displaySize: CGSize(width: 1080, height: 1920),
            slot: .tall3x4
        )
        XCTAssertEqual(tallCrop.width, 1080, accuracy: 0.01)
        XCTAssertEqual(tallCrop.height, 1440, accuracy: 0.01)
        XCTAssertEqual(tallCrop.minY, 240, accuracy: 0.01)
        XCTAssertEqual(Int(tallCrop.width) % 2, 0)
        XCTAssertEqual(Int(tallCrop.height) % 2, 0)

        // 16:9 landscape video center-cropped to strict 1:1.
        let squareCrop = LockScreenAnimatedArtworkGeometry.targetCropRect(
            displaySize: CGSize(width: 1920, height: 1080),
            slot: .square1x1
        )
        XCTAssertEqual(squareCrop.width, 1080, accuracy: 0.01)
        XCTAssertEqual(squareCrop.height, 1080, accuracy: 0.01)
        XCTAssertEqual(squareCrop.minX, 420, accuracy: 0.01)

        // Rotated video track dimensions resolve via preferredTransform.
        let rotated = LockScreenAnimatedArtworkGeometry.displaySize(
            naturalSize: CGSize(width: 1920, height: 1080),
            preferredTransform: CGAffineTransform(rotationAngle: .pi / 2)
        )
        XCTAssertEqual(rotated.width, 1080, accuracy: 0.5)
        XCTAssertEqual(rotated.height, 1920, accuracy: 0.5)
    }
}

// MediaPlayer owns the immutable artwork and can request its image concurrently.
private final class ArtworkReference: @unchecked Sendable {
    let value: MPMediaItemArtwork
    init(_ value: MPMediaItemArtwork) { self.value = value }
}
