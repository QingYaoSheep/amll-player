import UIKit
import XCTest
@testable import AMLLPlayer

final class AMLLFramePerformanceTests: XCTestCase {
    @MainActor
    func testDocumentIndexPreservesBothClocksAcrossInterludes() throws {
        let lines = (0..<500).map { i in
            LyricLine(id: String(i), text: "A", start: Double(i * 10), end: Double(i * 10 + 2),
                      words: [], precision: .word)
        }
        let index = BlossomDocumentIndex(AMLLDisplayDocument(lines: lines, blossom: true))
        XCTAssertEqual(index.ordinary.count, 999)
        for records in [index.ordinary, index.associated] {
            var previous: Double?
            for record in records where !record.interlude {
                let entry = try XCTUnwrap(index.metadata[record.index])
                XCTAssertEqual(entry.end, record.end)
                let gap = previous.map { Double(Float(record.start - $0)) } ?? 0
                XCTAssertEqual(entry.ordinaryGap, gap)
                XCTAssertEqual(entry.associatedGap, gap)
                previous = record.end
            }
        }
    }

    @MainActor
    func testBoundedSamplesAndNearestRankPercentiles() {
        let recorder = AMLLFramePerformanceRecorder(capacity: 4)
        for value in 1 ... 5 {
            recorder.append(.init(interval: Double(value) * 4, cpu: Double(value),
                                  layout: 0, raster: 0, engine: 0, layers: 0,
                                  drawableWait: 0, gpuSubmission: 0, gpu: 0,
                                  cacheBytes: value * 100))
        }
        let result = recorder.summary(targetFPS: 120)
        XCTAssertEqual(result.frames, 4)
        XCTAssertEqual(recorder.samples.map(\.cpu), [2, 3, 4, 5])
        XCTAssertEqual(result.cpu.p50, 3)
        XCTAssertEqual(result.cpu.p95, 5)
        XCTAssertEqual(result.cpu.p99, 5)
        XCTAssertEqual(result.peakCacheBytes, 500)
        XCTAssertEqual(result.longFrames, 2)
        recorder.reset()
        XCTAssertEqual(recorder.summary(targetFPS: 120).frames, 0)
    }

    @MainActor
    func testLayoutLookupMatchesRepeatedScan() {
        let lines = (0..<500).map { i in
            LyricLine(id: String(i), text: "A", start: Double(i * 10), end: Double(i * 10 + 2),
                      words: [], precision: .word)
        }
        let document = AMLLDisplayDocument(lines: lines, blossom: true)
        let index = BlossomDocumentIndex(document)
        let records = index.associated
        // Both paths consume the same 500 layout descriptors. Report, never assert wall time.
        for trial in 1...3 {
            let start = ProcessInfo.processInfo.systemUptime
            var scan = 0.0
            for key in document.groups.indices {
                let rows = LyricsBlossomLineSchedule(rows: document.groups.map {
                    .init(time18: document.sourceLineEnds[$0.main], flag1B2: document.sourceBackgroundFlags[$0.main])
                })
                guard let i = records.firstIndex(where: { $0.index == key }) else { continue }
                let prev = records[..<i].last(where: { !$0.interlude })
                let gap = prev.map { Double(Float(records[i].start - $0.end)) } ?? 0
                scan += gap + rows.delay(after: 0, through: key)
            }
            let middle = ProcessInfo.processInfo.systemUptime
            var cached = 0.0
            for key in document.groups.indices {
                guard let entry = index.metadata[key] else { continue }
                cached += entry.associatedGap + index.scaleRows.delay(after: 0, through: key)
            }
            let end = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(scan, cached)
            print("LayoutLookup trial=\(trial) scanMS=\((middle-start)*1000) cachedMS=\((end-middle)*1000)")
        }
    }

    @MainActor
    func testCanvasReusesLayoutForHeightOnlyResize() {
        let line = LyricLine(id: "one", text: "A", start: 0, end: 5,
                             words: [.init(text: "A", start: 0, end: 5)], precision: .word)
        let doc = LyricsDocument(candidate: .init(source: .apple, sourceID: "resize", title: "Resize", artists: []),
                                 lines: [line], language: "en", selectionReason: "Resize")
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 402, height: 700))
        defer { canvas.stop() }
        canvas.drivesFramesExternally = true
        canvas.configure(document: doc, configuration: .init(), input: .init(position: 1, playing: false),
                         active: true, reduceMotion: false)
        canvas.layoutIfNeeded()
        let before = canvas.layoutBuildCount
        XCTAssertGreaterThan(before, 0)
        canvas.bounds.size.height = 600
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.layoutBuildCount, before)
        canvas.bounds.size.width = 310
        canvas.setNeedsLayout()
        canvas.layoutIfNeeded()
        XCTAssertGreaterThan(canvas.layoutBuildCount, before)
    }

    @MainActor
    func testBackgroundRasterMatchesVisibleRowRaster() async throws {
        let line = LyricLine(id: "raster", text: "歌って ✨", start: 0, end: 2,
                             words: [.init(text: "歌って", start: 0, end: 2)], precision: .word)
        let layout = AMLLCoreTextLayout(line: line, width: 320,
                                        font: .systemFont(ofSize: 32), configuration: .init())
        let expected = AMLLPreparedRowImages(snapshot: layout.rasterSnapshot(), scale: 2)
        let snapshot = layout.rasterSnapshot()
        let actual = await Task.detached(priority: .utility) {
            AMLLPreparedRowImages(snapshot: snapshot, scale: 2)
        }.value
        XCTAssertEqual(actual.sharp.pngData(), expected.sharp.pngData())
        XCTAssertEqual(actual.ruby.pngData(), expected.ruby.pngData())
        XCTAssertEqual(try XCTUnwrap(actual.blur).near.pngData(), try XCTUnwrap(expected.blur).near.pngData())
        let stale = AMLLPreparedCompositeImages(original: actual, romanization: nil, overlay: nil)
        let updated = stale.matchingBlur(maximum: 12)
        XCTAssertTrue(updated.original.sharp === actual.sharp)
        XCTAssertNil(updated.original.blur)
        XCTAssertNotNil(stale.matchingBlur(maximum: 5).original.blur)
    }

    @MainActor
    func testMaximumBlurUsesPaddedTwelvePointTexture() {
        let line = LyricLine(id: "wide-blur", text: "Focus", start: 0, end: 2)
        let layout = AMLLCoreTextLayout(line: line, width: 320, font: .systemFont(ofSize: 32), configuration: .init())
        let textures = AMLLPreparedBlurImages(snapshot: layout.rasterSnapshot(), scale: 3, maximum: 12)
        XCTAssertEqual(textures.maximum, 12)
        XCTAssertEqual(textures.far.size.width, ceil(layout.size.width + 74), accuracy: 1)
        XCTAssertEqual(textures.far.scale, 1)
        let maxWeights = LyricsAnimationBlur.weights(radius: 12, maximum: textures.maximum)
        XCTAssertEqual(maxWeights.sharp, 0)
        XCTAssertEqual(maxWeights.near, 0)
        XCTAssertEqual(maxWeights.far, 1)
    }
}
