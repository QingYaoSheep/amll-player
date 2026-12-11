@testable import AMLLPlayer
import XCTest
import UIKit
import MetalKit

final class LyricsBlossomFamilyTwoTests: XCTestCase {
    private typealias Schedule = LyricsBlossomSelectionSchedule
    private typealias Cursor = LyricsBlossomRunSweep.Cursor
    private struct Point: Decodable {
        var now: Double
        var selected: [Int]
        var pending: Int
        var kind: Int
        var catchUp: [Int]
        var enter: Int
        var removed: Int
        var active: [Int]
        var display: [Int]
        var next: Int
        var lead: Double
    }
    private struct Transition: Decodable {
        var now: Double?
        var delta: Double?
        var eligible: Bool?
        var before: [[Double]]
        var after: [[Double]]
        var segments: [Int]
    }
    private struct Draw: Decodable {
        var cursor: Double
        var left: Double
        var right: Double
        var colors: [Double]
    }
    private struct Capture: Decodable {
        var preset: String
        var wordVersion: Int
        var frames: Int
        var records: [Schedule.Record]
        var points: [Point]
        var gates: [[Int]]
        var calls: [Transition]
        var steps: [Transition]
        var segments: [[[Double]]]
        var draws: [Draw]

        func timed(_ index: Int) -> [LyricsBlossomRunSweep.Segment] {
            segments[index].map {
                .init(start: Float($0[0]), end: Float($0[1]), distance: Float($0[2]),
                      nonSpaceByteCount: Int($0[3]), final: $0[4] != 0)
            }
        }
    }
    private func captures() throws -> [Capture] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "blossom-family2-trace", withExtension: "json"))
        return try JSONDecoder().decode([Capture].self, from: Data(contentsOf: url))
    }
    private func cursor(_ values: [Double]) -> Cursor {
        .init(value: Float(values[0]), from: Float(values[1]), to: Float(values[2]),
              elapsed: Float(values[3]), duration: Float(values[4]), active: values[5] != 0,
              lastIndex: Int(values[6]), suppressed: values[7] != 0)
    }
    private func compare(_ actual: Cursor, _ expected: [Double], file: StaticString = #filePath, line: UInt = #line) {
        for (value, reference) in zip([actual.value, actual.from, actual.to, actual.elapsed, actual.duration], expected) {
            XCTAssertEqual(value, Float(reference), accuracy: 0.00015, file: file, line: line)
        }
        XCTAssertEqual(actual.active, expected[5] != 0, file: file, line: line)
        XCTAssertEqual(actual.lastIndex, Int(expected[6]), file: file, line: line)
        XCTAssertEqual(actual.suppressed, expected[7] != 0, file: file, line: line)
    }

    func testCapturedFamilyTwoSelectorsAndRunTrajectories() throws {
        XCTAssertTrue(Schedule.supported(2))
        var pointCount = 0, gateCount = 0, armCounts: [Int] = []
        for capture in try captures() {
            var options = LyricsBlossomAnimationOptions()
            options.apply(capture.preset == "26.4" ? .appleMusic264 : .appleMusic27)
            XCTAssertEqual(options.selectionFamily, 2)
            XCTAssertEqual(options.word, capture.wordVersion)
            XCTAssertEqual(capture.points.count, capture.preset == "26.4" ? 506 : 500)
            for point in capture.points {
                let result = Schedule.dispatch(family: 2, now: point.now, records: capture.records,
                    selected: point.selected, pending: point.pending >= 0 ? point.pending : nil,
                    capacity: 2, mainHold: false, ticketHold: false, deadline: -1, adaptive: true)
                XCTAssertEqual(result.kind.rawValue, point.kind)
                XCTAssertEqual(result.catchUp, point.catchUp)
                XCTAssertEqual(result.selected, point.active)
                XCTAssertEqual(result.active, point.active)
                XCTAssertEqual(result.enterIndex ?? -1, point.enter)
                XCTAssertEqual(result.removed ?? -1, point.removed)
                XCTAssertEqual(result.pending ?? -1, point.next)
                XCTAssertEqual(capture.records.isEmpty ? 0 : Schedule.lead(family: 2,
                    gap: point.selected.last.flatMap { key in
                        capture.records.first(where: { $0.index == key }).flatMap { current in
                            capture.records.first(where: { $0.index == point.pending }).map { $0.start - current.end }
                        }
                    } ?? 0, adaptive: true), point.lead, accuracy: 1e-7)
                pointCount += 1
            }
            for gate in capture.gates {
                XCTAssertEqual(gate[0] == 0 && gate[1] > 0, gate[2] != 0)
                gateCount += 1
            }
            var arms = 0
            for call in capture.calls {
                for index in call.before.indices {
                    var state = cursor(call.before[index])
                    if call.eligible == true { state.catchUp(segments: capture.timed(call.segments[index])) }
                    compare(state, call.after[index])
                    if call.before[index][7] == 0 && call.after[index][7] != 0 { arms += 1 }
                }
            }
            armCounts.append(arms)
            for step in capture.steps {
                for index in step.before.indices {
                    var state = cursor(step.before[index])
                    state.stepRow(now: Float(try XCTUnwrap(step.now)), delta: Float(try XCTUnwrap(step.delta)),
                        segments: capture.timed(step.segments[index]), flag40: false, flag41: true, force: false)
                    compare(state, step.after[index])
                }
            }
            for draw in capture.draws {
                XCTAssertEqual(draw.right, max(0, draw.cursor) - 2, accuracy: 0.0001)
                XCTAssertEqual(draw.left, draw.right - 30, accuracy: 0.0001)
                XCTAssertEqual(draw.colors, [1, 1, 1, 0.85, 1, 1, 1, 0])
            }
        }
        XCTAssertEqual(pointCount, 1_006)
        XCTAssertEqual(gateCount, 1_428)
        XCTAssertEqual(armCounts, [9, 9])
    }

    func testFamilyTwoExitWithoutEntryUpdatesDisplayAndInstallsTickets() {
        let records: [Schedule.Record] = [
            .init(index: 0, start: 9.1, end: 10.1, lastWordEnd: 10.1),
            .init(index: 1, start: 9.5, end: 13, lastWordEnd: 13),
            .init(index: 2, start: 16, end: 22, lastWordEnd: 22)
        ]
        var scheduler = Schedule()
        scheduler.rebase(records: records, now: 9.1, bypassClock: false)
        _ = scheduler.update(family: 2, now: 9.8, wall: 0.9, records: records, capacity: 1,
            running: true, rebased: false, browsing: false, adaptive: true, isPending: { _ in false })
        XCTAssertEqual(scheduler.state.selected, [0, 1])
        let exit = scheduler.update(family: 2, now: 10.45, wall: 1, records: records, capacity: 1,
            running: true, rebased: false, browsing: false, adaptive: true, isPending: { _ in false })
        XCTAssertEqual(exit.kind, .none)
        XCTAssertEqual(exit.removed, 0)
        XCTAssertEqual(exit.left, [0])
        XCTAssertEqual(exit.active, [1])
        XCTAssertEqual(exit.selected, [1])
        XCTAssertTrue(exit.entered.isEmpty)
        XCTAssertTrue(exit.catchUp.isEmpty)
        let ticket = Schedule.Ticket(row: 1, channel: .position, generation: 7)
        scheduler.installed(ticket, family: 2, kind: exit.kind)
        let held = scheduler.update(family: 2, now: 12.3, wall: 2, records: records, capacity: 1,
            running: true, rebased: false, browsing: false, adaptive: true, isPending: { $0 == ticket })
        XCTAssertEqual(held.selected, [1])
        XCTAssertTrue(held.catchUp.isEmpty)
        let released = scheduler.update(family: 2, now: 15.4, wall: 3, records: records, capacity: 1,
            running: true, rebased: false, browsing: false, adaptive: true, isPending: { $0.generation == 8 })
        XCTAssertEqual(released.selected, [2])
        XCTAssertFalse(released.takeover)
    }

    func testSourceFillStopsAndUniformRest() {
        let fill = LyricsBlossomRunFill(bright: 1, dark: 0.3 / 0.85)
        XCTAssertEqual(fill.base, 0.3, accuracy: 0.000001)
        XCTAssertEqual(fill.overlay, 0.85, accuracy: 0.000001)
        let rest = LyricsBlossomRunFill(bright: 0.2, dark: 0.2)
        XCTAssertEqual(rest.overlay, 0)
        XCTAssertEqual(rest.base, 0.2, accuracy: 0.000001)
    }

    func testSharedTTMLExercisesFourRowChannelsAcrossAllPresetsAndCadences() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "blossom-family2", withExtension: "ttml"))
        let lines = try TTMLLyricsParser.parse(String(contentsOf: url, encoding: .utf8), duration: 26)
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic164, .advance, .appleMusic264, .appleMusic27] {
            var options = LyricsBlossomAnimationOptions()
            options.apply(preset)
            for cadence in [[1.0 / 60], [1.0 / 120], [0.013, 0.041, 0.009]] {
                var environment = AMLLRenderEnvironment(width: 402, height: 874, screenWidth: 402, fontSize: 32)
                environment.animationStyle = .appleMusic164
                environment.appleMusicAnimation = options
                var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment,
                                             heights: Array(repeating: 80, count: lines.count))
                let first = engine.render(.init(position: 1.0, playing: true), delta: 0)
                let tail = lines[1].words
                var offset = 0
                let pieces: [LyricsBlossomRunLayout.Piece] = tail.map { word in
                    defer { offset += word.text.utf16.count }
                    return .init(range: .init(location: offset, length: word.text.utf16.count),
                                 width: Double(word.text.utf16.count * 10), start: word.start, end: word.end, group: 0)
                }
                let run = LyricsBlossomRunLayout(text: tail.map(\.text).joined(), pieces: pieces, pixelsPerPoint: 1)
                _ = engine.runStore.sample(key: "common-tail", row: 1, layout: run)
                var time = 1.0, frameIndex = 0
                var movingY = false, movingScale = false, movingBase = false, movingFront = false
                var armedWhileSelected = false, leftWhileArmed = false
                var prior = first.rows[1]
                while time < 9.0 {
                    let dt = cadence[frameIndex % cadence.count]
                    frameIndex += 1; time += dt
                    let frame = engine.render(.init(position: time, playing: true), delta: dt)
                    let current = frame.rows[1]
                    let ink = try XCTUnwrap(current.blossomInk)
                    let oldInk = try XCTUnwrap(prior.blossomInk)
                    movingY = movingY || abs(current.y - prior.y) > 0.01
                    movingScale = movingScale || abs(current.scale - prior.scale) > 0.0001
                    movingBase = movingBase || abs(ink.base - oldInk.base) > 0.0001
                    movingFront = movingFront || abs(ink.front - oldInk.front) > 0.0001
                    let schedule = try XCTUnwrap(engine.blossomSchedule)
                    let cursor = try XCTUnwrap(engine.runStore.cursorStates(key: "common-tail").first)
                    if cursor.suppressed, schedule.selected.contains(1) { armedWhileSelected = true }
                    if schedule.left.contains(1), cursor.suppressed { leftWhileArmed = true }
                    prior = current
                }
                XCTAssertTrue(movingY && movingScale && movingBase && movingFront, preset.title)
                XCTAssertTrue(armedWhileSelected && leftWhileArmed, preset.title)
            }
        }
    }

    func testProductionFamilyTwoTailAndIndependentExitAcrossFrameRates() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "blossom-family2", withExtension: "ttml"))
        let lines = try TTMLLyricsParser.parse(String(contentsOf: url, encoding: .utf8), duration: 26)
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic264, .appleMusic27] {
            for cadence in [[1.0 / 60], [1.0 / 120], [0.013, 0.041, 0.009]] {
                var options = LyricsBlossomAnimationOptions()
                options.apply(preset)
                var environment = AMLLRenderEnvironment(width: 402, height: 874, screenWidth: 402, fontSize: 32)
                environment.animationStyle = .appleMusic164
                environment.appleMusicAnimation = options
                var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment,
                                             heights: Array(repeating: 80, count: lines.count))
                _ = engine.render(.init(position: 0, playing: true), delta: 0)
                for row in [1, 5] {
                    let text = lines[row].words.map(\.text).joined()
                    var position = 0
                    let pieces: [LyricsBlossomRunLayout.Piece] = lines[row].words.enumerated().map { index, word in
                        defer { position += word.text.utf16.count }
                        return .init(range: .init(location: position, length: word.text.utf16.count),
                            width: Double(word.text.utf16.count) * 10, start: word.start, end: word.end,
                            group: row == 5 ? index / 5 : 0)
                    }
                    let layout = LyricsBlossomRunLayout(text: text, pieces: pieces, pixelsPerPoint: 1)
                    _ = engine.runStore.sample(key: "main:\(row)", row: row, layout: layout)
                }
                var now = 0.0, tick = 0
                var sawEarly = false, sawExit = false, sawTailStep = false, sawWrapped = false
                var armedFrom: Float?
                var overlapY: Double?
                var overlapPitch: Double?
                var exitY: Double?
                var departureClock: LyricsBlossomEmphasisClock?
                var sawEmphasisReleaseAdvance = false
                var sawExitMovement = false
                while now < 24 {
                    let dt = cadence[tick % cadence.count]
                    now += dt; tick += 1
                    let frame = engine.render(.init(position: now, playing: true), delta: dt)
                    let schedule = try XCTUnwrap(engine.blossomSchedule)
                    if schedule.selected == [3, 4], frame.settled {
                        XCTAssertEqual(frame.focusGroup, 3)
                        overlapY = frame.rows[3].y
                        overlapPitch = frame.rows[4].y - frame.rows[3].y
                    }
                    if schedule.catchUp.contains(1), schedule.selected.contains(1) {
                        let state = try XCTUnwrap(engine.runStore.cursorStates(key: "main:1").first)
                        if armedFrom == nil {
                            armedFrom = state.from
                            XCTAssertEqual(state.elapsed, 0)
                            XCTAssertTrue(state.suppressed)
                        }
                        sawEarly = true
                    }
                    if let armedFrom, let state = engine.runStore.cursorStates(key: "main:1").first,
                       state.value > armedFrom, state.value < state.to, state.suppressed { sawTailStep = true }
                    if schedule.removed == 3, schedule.enterIndex == nil {
                        XCTAssertEqual(schedule.selected, [4])
                        XCTAssertEqual(schedule.left, [3])
                        XCTAssertTrue(schedule.catchUp.isEmpty)
                        let ink = try XCTUnwrap(frame.rows[3].blossomInk)
                        XCTAssertEqual(ink.front, 0)
                        XCTAssertGreaterThan(ink.base, 0)
                        let release = try XCTUnwrap(frame.rows[3].blossomWordExit)
                        XCTAssertEqual(release.elapsed, 0)
                        XCTAssertEqual(release.weight, 1)
                        departureClock = try XCTUnwrap(release.emphasisClock)
                        sawExit = true
                        exitY = frame.rows[3].y
                    }
                    if let departureClock, let release = frame.rows[3].blossomWordExit,
                       let elapsed = release.elapsed, elapsed > 0, elapsed < 0.25 {
                        XCTAssertEqual(release.emphasisClock, departureClock)
                        XCTAssertEqual(release.weight, 1 - elapsed / 0.25, accuracy: 0.000_001)
                        sawEmphasisReleaseAdvance = true
                    }
                    if let exitY, frame.rows[3].y < exitY - 1 { sawExitMovement = true }
                    if schedule.catchUp.contains(5) {
                        let runs = engine.runStore.cursorStates(key: "main:5")
                        XCTAssertEqual(runs.count, 4)
                        XCTAssertTrue(runs.allSatisfy(\.suppressed))
                        sawWrapped = true
                    }
                }
                XCTAssertTrue(sawEarly, preset.title)
                XCTAssertTrue(sawTailStep, preset.title)
                XCTAssertTrue(sawExit, preset.title)
                XCTAssertTrue(sawWrapped, preset.title)
                XCTAssertTrue(sawExitMovement, preset.title)
                XCTAssertTrue(sawEmphasisReleaseAdvance, preset.title)
                if let overlapY, let overlapPitch {
                    XCTAssertGreaterThan(overlapPitch, 0)
                    XCTAssertEqual(overlapY, environment.height * environment.alignPosition, accuracy: 1)
                }
                XCTAssertEqual(engine.runStore.armCount, 5)
                let before = engine.runStore.cursorStates(key: "main:1")
                _ = engine.render(.init(position: now, playing: false), delta: 1)
                XCTAssertEqual(engine.runStore.cursorStates(key: "main:1"), before)
                _ = engine.render(.init(position: 3.4, playing: false, seekRevision: 1), delta: 0)
                let replay = try XCTUnwrap(engine.runStore.cursorStates(key: "main:1").first)
                XCTAssertFalse(replay.suppressed)
                XCTAssertLessThan(replay.value, before[0].value)
                let overlapSeek = engine.render(.init(position: 9.6, playing: false, seekRevision: 2), delta: 0)
                XCTAssertEqual(overlapSeek.lyricTime, 9.6, accuracy: 0.0001)
                XCTAssertEqual(engine.blossomSchedule?.selected, [4])
                XCTAssertEqual(overlapSeek.focusGroup, 4)
                XCTAssertTrue(overlapSeek.rows[3].active)
                XCTAssertTrue(overlapSeek.rows[4].active)
            }
        }
    }

    @MainActor func testProductionCanvasComposesFillBeforeFadingAndKeepsParentNormalized() throws {
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic264, .appleMusic27] {
            for height in [700.0, 300.0] {
                let canvas = AMLLNativeCanvas(frame: .init(x: 0, y: 0, width: 402, height: height))
                let window = UIWindow(frame: canvas.bounds)
                window.addSubview(canvas)
                defer { canvas.stop(); canvas.removeFromSuperview(); window.isHidden = true }
                let line = LyricLine(id: "source-fill", text: "First second", start: 0, end: 4,
                    words: [.init(text: "First ", start: 0, end: 1), .init(text: "second", start: 1, end: 4)], precision: .word)
                let document = LyricsDocument(candidate: .init(source: .apple, sourceID: "source-fill", title: "Fill", artists: []),
                    lines: [line], language: "en", selectionReason: "Source-over production regression")
                var configuration = LyricsRenderConfiguration()
                configuration.selectAnimationStyle(.appleMusic164)
                var options = LyricsBlossomAnimationOptions(); options.apply(preset)
                configuration.appleMusicAnimation = options
                configuration.blurInactive = false
                configuration.emphasizeWords = false
                configuration.hdr = .init(enabled: false)
                canvas.position = { 1.5 }
                canvas.configure(document: document, configuration: configuration,
                    input: .init(position: 1.5, playing: false), active: false, reduceMotion: false)
                canvas.advanceFrame(delta: 0)
                func findGroup(_ layer: CALayer) -> CALayer? {
                    if layer.name == "blossomRunFill" { return layer }
                    return (layer.sublayers ?? []).compactMap(findGroup).first
                }
                let group = try XCTUnwrap(findGroup(canvas.layer))
                XCTAssertTrue(group.allowsGroupOpacity)
                XCTAssertEqual(try XCTUnwrap(group.superlayer).opacity, 1, accuracy: 0.00001)
                XCTAssertEqual(group.opacity, 1)
                let children = try XCTUnwrap(group.sublayers)
                XCTAssertTrue(children.contains { $0.mask == nil && abs($0.opacity - 0.3) < 0.00001 })
                let gradient = try XCTUnwrap(children.compactMap { $0.mask as? CAGradientLayer }.first)
                let colors = try XCTUnwrap(gradient.colors as? [CGColor])
                XCTAssertEqual(colors[0].alpha, 0.85, accuracy: 0.00001)
                XCTAssertEqual(colors[1].alpha, 0)
                XCTAssertTrue(children.filter { $0.mask != nil }.allSatisfy { $0.opacity == 1 })
                func maximumAlpha() throws -> Double {
                    let width = max(1, Int(ceil(group.bounds.width)))
                    let height = max(1, Int(ceil(group.bounds.height)))
                    var pixels = [UInt8](repeating: 0, count: width * height * 4)
                    try pixels.withUnsafeMutableBytes { buffer in
                        let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                        group.render(in: context)
                    }
                    return Double(stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max() ?? 0) / 255
                }
                let fullAlpha = try maximumAlpha()
                XCTAssertEqual(fullAlpha, 0.895, accuracy: 0.02)
                group.opacity = 0.5
                XCTAssertEqual(try maximumAlpha(), fullAlpha * 0.5, accuracy: 0.015)
                group.opacity = 1
                canvas.hdrCapabilitiesOverride = .init(supportsEDR: true, headroom: 2)
                configuration.hdr = .init(enabled: true)
                canvas.configure(document: document, configuration: configuration,
                    input: .init(position: 1.5, playing: false), active: false, reduceMotion: false)
                canvas.advanceFrame(delta: 0)
                func containsMetal(_ layer: CALayer) -> Bool {
                    layer is CAMetalLayer || (layer.sublayers ?? []).contains(where: containsMetal)
                }
                XCTAssertTrue(containsMetal(canvas.layer))
                configuration.hdr = .init(enabled: false)
                canvas.configure(document: document, configuration: configuration,
                    input: .init(position: 1.5, playing: false), active: false, reduceMotion: false)
                canvas.advanceFrame(delta: 0)
                XCTAssertFalse(containsMetal(canvas.layer))
                XCTAssertEqual(group.opacity, 1)
                XCTAssertEqual(try maximumAlpha(), fullAlpha, accuracy: 0.015)
                configuration.selectAnimationStyle(.amll)
                canvas.configure(document: document, configuration: configuration,
                    input: .init(position: 1.5, playing: false), active: false, reduceMotion: false)
                canvas.advanceFrame(delta: 0)
                XCTAssertNil(findGroup(canvas.layer))
            }
        }
    }
}
