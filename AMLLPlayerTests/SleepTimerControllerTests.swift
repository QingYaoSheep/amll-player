@testable import AMLLPlayer
import XCTest

@MainActor
private final class SleepProbe {
    var now: Date
    var recordedDelay: TimeInterval?
    var delays: [TimeInterval] = []
    var pauseCount = 0
    var continuation: CheckedContinuation<Void, Error>?

    init(now: Date = Date(timeIntervalSince1970: 1_000)) {
        self.now = now
    }
}

@MainActor
final class SleepTimerControllerTests: XCTestCase {
    func testCountdownExpiresTriggersPauseOnceAndResetsToOff() async throws {
        let probe = SleepProbe(now: Date(timeIntervalSince1970: 1_000))

        let controller = SleepTimerController(
            now: { probe.now },
            sleep: { seconds in
                await MainActor.run {
                    probe.recordedDelay = seconds
                }
                try await withCheckedThrowingContinuation { continuation in
                    Task { @MainActor in
                        probe.continuation = continuation
                    }
                }
            },
            onTriggerPause: {
                probe.pauseCount += 1
            }
        )

        controller.start(minutes: 15)
        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(controller.remainingSeconds(at: probe.now), 900)

        for _ in 0 ..< 20 where probe.continuation == nil {
            await Task.yield()
        }
        XCTAssertEqual(probe.recordedDelay, 900)
        probe.continuation?.resume()
        for _ in 0 ..< 20 where probe.pauseCount == 0 {
            await Task.yield()
        }

        XCTAssertEqual(probe.pauseCount, 1)
        XCTAssertEqual(controller.mode, .off)
        XCTAssertFalse(controller.isActive)
        XCTAssertNil(controller.remainingSeconds(at: probe.now))
    }

    func testExtendMovesDeadlineAndCancelPreventsPause() async throws {
        let probe = SleepProbe(now: Date(timeIntervalSince1970: 2_000))

        let controller = SleepTimerController(
            now: { probe.now },
            sleep: { seconds in
                await MainActor.run {
                    probe.delays.append(seconds)
                }
                try await Task.sleep(for: .seconds(60))
            },
            onTriggerPause: { probe.pauseCount += 1 }
        )

        controller.start(minutes: 15)
        await Task.yield()
        XCTAssertEqual(controller.remainingSeconds(at: probe.now), 900)

        controller.extend(minutes: 5)
        await Task.yield()
        XCTAssertEqual(controller.remainingSeconds(at: probe.now), 1_200)
        XCTAssertEqual(probe.delays, [900, 1_200])

        controller.cancel()
        XCTAssertEqual(controller.mode, .off)
        XCTAssertFalse(controller.isActive)
        XCTAssertEqual(probe.pauseCount, 0)
    }

    func testEndOfTrackOnlyPausesWhenTrackChangesWhilePlaying() async throws {
        let probe = SleepProbe()
        let controller = SleepTimerController(onTriggerPause: { probe.pauseCount += 1 })

        controller.startEndOfTrack(currentTrackURI: "track-1")
        XCTAssertEqual(controller.mode, .endOfTrack(trackURI: "track-1"))

        controller.handleTrackChange(previousURI: "track-1", currentURI: "track-1", isPlaying: true)
        await Task.yield()
        XCTAssertEqual(probe.pauseCount, 0)
        XCTAssertEqual(controller.mode, .endOfTrack(trackURI: "track-1"))

        controller.handleTrackChange(previousURI: "track-1", currentURI: "track-2", isPlaying: true)
        for _ in 0 ..< 20 where probe.pauseCount == 0 {
            await Task.yield()
        }
        XCTAssertEqual(probe.pauseCount, 1)
        XCTAssertEqual(controller.mode, .off)

        controller.startEndOfTrack(currentTrackURI: "track-2")
        controller.handleTrackChange(previousURI: "track-2", currentURI: "track-3", isPlaying: false)
        await Task.yield()
        XCTAssertEqual(probe.pauseCount, 1)
        XCTAssertEqual(controller.mode, .off)
    }

    func testReconcileOnForegroundClearsExpiredDeadlineSilently() async throws {
        let probe = SleepProbe(now: Date(timeIntervalSince1970: 5_000))
        let controller = SleepTimerController(
            now: { probe.now },
            sleep: { _ in try await Task.sleep(for: .seconds(60)) },
            onTriggerPause: { probe.pauseCount += 1 }
        )

        controller.start(minutes: 15)
        probe.now = Date(timeIntervalSince1970: 6_500)
        controller.reconcileOnForeground()
        await Task.yield()

        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(probe.pauseCount, 0)
    }

    func testFormattedDurationCoversMinutesAndHours() {
        XCTAssertEqual(SleepTimerController.formattedDuration(-5), "0:00")
        XCTAssertEqual(SleepTimerController.formattedDuration(59), "0:59")
        XCTAssertEqual(SleepTimerController.formattedDuration(60), "1:00")
        XCTAssertEqual(SleepTimerController.formattedDuration(899), "14:59")
        XCTAssertEqual(SleepTimerController.formattedDuration(3_600), "1:00:00")
        XCTAssertEqual(SleepTimerController.formattedDuration(3_661), "1:01:01")
    }
}
