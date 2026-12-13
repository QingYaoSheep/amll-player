@testable import AMLLPlayer
import AVFoundation
import MetalKit
import SwiftUI
import UIKit
import XCTest

@MainActor final class LyricsSeekPageTests: XCTestCase {
    func testGlobalDelayUpdatesTheLiveCanvasAndLyricSeekUsesTheCombinedOffset() async throws {
        let (model, player, song) = try await makeModel()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        try await pauseFixture(model, player)
        await model.seek(to: 8.75)
        let canvas = try await waitForCanvas(host.view)
        let item = player.currentItem, seekRevision = model.lyricsSeekRevision, documentRevision = model.lyrics.documentRevision
        model.lyrics.setOffset(0.2)
        for delay in [0.5, -0.5, 0] {
            model.lyrics.setGlobalDelay(delay)
            try await wait("live global lyric delay \(delay)") {
                abs((canvas.frameState?.lyricTime ?? -100) - (8.75 - 0.2 - delay)) < 0.01
            }
            XCTAssertEqual(player.currentTime().seconds, 8.75, accuracy: 0.1)
            XCTAssertEqual(model.lyricsSeekRevision, seekRevision)
            XCTAssertEqual(model.lyrics.documentRevision, documentRevision)
            XCTAssertTrue(findCanvas(host.view) === canvas)
            XCTAssertTrue(player.currentItem === item)
        }
        model.lyrics.setGlobalDelay(0.5)
        let row = try XCTUnwrap(descendants(canvas).first { $0.isAccessibilityElement && $0.accessibilityLabel?.contains("Marker 4") == true })
        XCTAssertTrue(row.accessibilityActivate())
        try await wait("lyric seek includes global and per-song delay once") {
            abs(player.currentTime().seconds - 16.7) < 0.1 && abs(model.progress() - 16.7) < 0.1
                && abs((canvas.frameState?.lyricTime ?? 0) - 16) < 0.1
        }
        XCTAssertEqual(model.lyrics.selection.offset, 0.2)
        XCTAssertEqual(model.lyrics.globalDelay, 0.5)
    }

    func testImmersiveFocusUsesEighteenPercentAndRestoresTheOrdinaryAnchor() async throws {
        let (model, player, song) = try await makeModel()
        model.renderPreferences.configuration.anchor = 0.62
        model.renderPreferences.configuration.sizePreset = nil
        model.renderPreferences.configuration.fontSize = 40
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        try await pauseFixture(model, player)
        await model.seek(to: 0.75)
        try await wait("known first-line playback position") { abs(model.progress() - 0.75) < 0.01 }
        let canvas = try await waitForCanvas(host.view)
        let item = player.currentItem, revision = model.lyricsSeekRevision
        for immersive in [true, false] {
            model.renderPreferences.configuration.immersiveLyrics = immersive
            let expected = immersive ? ImmersiveLyricsLayout.focusAnchor : 0.62
            try await wait("production focus at \(expected)") {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                guard let frame = canvas.frameState, frame.settled, let row = frame.rows.first,
                      (canvas.bounds.height < 500) == immersive else { return false }
                // The engine aligns the row container, then adds its existing
                // 0.4em text inset. Check the anchor without removing that inset.
                let inset = UIFontMetrics(forTextStyle: .title1).scaledValue(for: 40, compatibleWith: canvas.traitCollection) * 0.4
                return abs(row.y - inset - Double(canvas.bounds.height) * expected) < 1
            }
            XCTAssertTrue(findCanvas(host.view) === canvas)
            XCTAssertEqual(model.renderPreferences.configuration.anchor, 0.62)
            XCTAssertEqual(model.lyricsSeekRevision, revision)
            XCTAssertTrue(player.currentItem === item)
            if immersive { XCTAssertEqual(canvas.fadeTop, 0) }
        }
    }

    func testOrdinaryMeshForegroundBlendingSurvivesReentryAndLayoutChanges() async throws {
        try await verifyOrdinaryBlending(.meshColorMode2)
    }

    func testAppleBackgroundRestoresCompositingAndHDRWhenLeavingImmersive() async throws {
        try await verifyOrdinaryBlending(.flowing)
    }

    private func verifyOrdinaryBlending(_ mode: LyricsRenderConfiguration.BackgroundMode) async throws {
        let (model, player, song) = try await makeModel()
        model.renderPreferences.configuration.backgroundMode = mode
        if mode == .flowing { model.renderPreferences.configuration.hdr = .init(enabled: true) }
        try await start(model, song)
        // An item and lyric document can be ready while AVPlayer is still
        // buffering. Establish a live clock before testing layout continuity.
        try await wait("initial audio and playback clock are running") {
            model.playbackSnapshot?.isPlaying == true && player.currentTime().seconds > 0.3
                && abs(model.progress() - player.currentTime().seconds) < 0.4
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let presentation = LyricsQuickSettingsPresentation()
        let item = player.currentItem, revision = model.lyricsSeekRevision
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        for entry in 0 ..< 2 {
            let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model, presentation: presentation)
                .environment(\.scenePhase, .active))
            window.rootViewController = host; window.makeKeyAndVisible()
            host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
            let canvas = try await waitForCanvas(host.view)
            if mode == .flowing { canvas.hdrCapabilitiesOverride = .init(supportsEDR: true, headroom: 2) }
            try await assertMeshSurface(host.view, opaque: false)
            if entry == 0 {
                model.renderPreferences.configuration.immersiveLyrics = true
                try await assertMeshSurface(host.view, opaque: true)
                model.renderPreferences.configuration.immersiveLyrics = false
                try await assertMeshSurface(host.view, opaque: false)
                model.renderPreferences.configuration.showLyrics = false
                try await assertMeshSurface(host.view, opaque: true)
                model.renderPreferences.configuration.showLyrics = true
                try await assertMeshSurface(host.view, opaque: false)
            }
            if mode == .flowing {
                XCTAssertTrue(findCanvas(host.view) === canvas)
                try await wait("HDR after ordinary presentation") {
                    canvas.hdrFrameState?.outputBrightness == LyricsHDRConfiguration.targetBrightness
                }
                let container = try XCTUnwrap(descendants(host.view).compactMap { $0 as? AMLLFlowingBackgroundSurface }.first)
                XCTAssertFalse(container.isOpaque)
                XCTAssertFalse(container.layer.isOpaque)
            }
            XCTAssertTrue(player.currentItem === item)
            XCTAssertEqual(model.lyricsSeekRevision, revision)
            let previousTime = player.currentTime().seconds
            try await wait("audio continues through surface changes") { player.currentTime().seconds > previousTime + 0.3 }
            XCTAssertEqual(model.progress(), player.currentTime().seconds, accuracy: 0.4)
            // Discard the real host; the next entry constructs a fresh surface,
            // with the same presentation owner reset as on the production page.
            window.rootViewController = nil
            presentation.reset()
        }
    }

    private func assertMeshSurface(_ root: UIView, opaque: Bool) async throws {
        try await wait("Mesh surface opaque=\(opaque)") {
            root.setNeedsLayout(); root.layoutIfNeeded()
            let surfaces = descendants(root).compactMap { $0 as? MTKView }
            return surfaces.count == 1 && surfaces[0].window != nil
                && surfaces[0].isOpaque == opaque && surfaces[0].layer.isOpaque == opaque
        }
        let surface = try XCTUnwrap(descendants(root).compactMap { $0 as? MTKView }.first)
        XCTAssertEqual(surface.alpha, 1, "Foreground blending must preserve full background opacity")
        XCTAssertEqual(surface.colorPixelFormat, .bgra8Unorm)
        if !opaque { XCTAssertTrue(surface.framebufferOnly) }
    }

    func testCompatibilityImmersiveSwitchRetainsItsOriginalRenderer() async throws {
        let (model, player, song) = try await makeModel()
        model.renderPreferences.activate(.custom)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: FullscreenLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        func renderer() -> LyricsRenderView? { descendants(host.view).compactMap { $0 as? LyricsRenderView }.first }
        try await wait("compatibility canvas and real audio are running") {
            renderer()?.isDisplayLinkRunning == true && (renderer()?.bounds.height ?? 0) > 0
                && model.playbackSnapshot?.isPlaying == true && player.currentTime().seconds > 0.3
        }
        let original = try XCTUnwrap(renderer())
        let revision = model.lyricsSeekRevision, item = player.currentItem
        for enabled in [true, false] {
            let previousHeight = original.bounds.height
            model.renderPreferences.configuration.immersiveLyrics = enabled
            try await wait("resized compatibility canvas continues drawing") {
                host.view.setNeedsLayout(); host.view.layoutIfNeeded()
                return abs(original.bounds.height - previousHeight) > 20 && original.isDisplayLinkRunning
            }
            XCTAssertTrue(renderer() === original)
            XCTAssertTrue(original.isDisplayLinkRunning)
            XCTAssertTrue(player.currentItem === item)
            XCTAssertEqual(model.lyricsSeekRevision, revision)
        }
        XCTAssertGreaterThan(player.rate, 0)
    }

    func testImmersiveLyricsSwitchRetainsCanvasAndActualAudioTime() async throws {
        let (model, player, song) = try await makeModel()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        let canvas = try await waitForCanvas(host.view)
        try await wait("initial canvas frames") { canvas.frameState != nil && canvas.bounds.height > 500 }
        let revision = model.lyricsSeekRevision
        let item = try XCTUnwrap(player.currentItem)
        let originalTime = player.currentTime().seconds
        model.renderPreferences.configuration.immersiveLyrics = true
        try await wait("smaller immersive canvas") {
            host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            guard let mounted = findCanvas(host.view) else { return false }
            return mounted.bounds.height > 0 && mounted.bounds.height < 500
        }
        XCTAssertTrue(findCanvas(host.view) === canvas)
        XCTAssertEqual(model.lyricsSeekRevision, revision)
        XCTAssertTrue(player.currentItem === item)
        try await wait("audio and native lyric clock continue") { player.currentTime().seconds > originalTime + 0.4 }
        XCTAssertGreaterThan(player.rate, 0)
        XCTAssertEqual(model.progress(), player.currentTime().seconds, accuracy: 0.4)
        try await wait("resized canvas has presented the current audio time") {
            abs((canvas.frameState?.lyricTime ?? -100) - model.progress()) < 0.5
        }
        let state = try XCTUnwrap(canvas.frameState)
        XCTAssertEqual(state.lyricTime, model.progress(), accuracy: 0.5)
        XCTAssertNil(model.renderPreferences.configuration.animatedArtwork)
        model.renderPreferences.configuration.immersiveLyrics = false
        try await wait("restored canvas bounds") { canvas.bounds.height > 500 }
        XCTAssertTrue(findCanvas(host.view) === canvas)
        XCTAssertEqual(model.lyricsSeekRevision, revision)
        XCTAssertTrue(player.currentItem === item)
    }

    #if DEBUG
    func testQuickSettingsScrollAndNavigationBodyCounts() async throws {
        let (model, player, _) = try await makeModel()
        let presentation = LyricsQuickSettingsPresentation()
        presentation.open(reduceMotion: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 360)
        let panel = LyricsQuickSettingsPanel(model: model, presentation: presentation, floating: false,
            screenInsets: EdgeInsets(), topFadeHeight: 44, bottomSafeInset: 0, measuredContentHeight: .constant(0))
        let host = UIHostingController(rootView: panel)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        func scrollView() -> UIScrollView? {
            descendants(host.view).compactMap { $0 as? UIScrollView }.first { $0.contentSize.height > $0.bounds.height }
        }
        try await wait("scrollable quick settings") { host.view.layoutIfNeeded(); return scrollView() != nil }
        let scroll = try XCTUnwrap(scrollView())
        for trial in 1...3 {
            let initial = LyricsQuickSettingsPanel.evaluations
            for i in 0...10 {
                let y = (scroll.contentSize.height - scroll.bounds.height) * CGFloat(i) / 10
                scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                try await Task.sleep(for: .milliseconds(20))
            }
            let scrolled = LyricsQuickSettingsPanel.evaluations
            presentation.show(.queue, reduceMotion: true)
            try await Task.sleep(for: .milliseconds(350))
            presentation.back(reduceMotion: true)
            try await Task.sleep(for: .milliseconds(350))
            let returned = LyricsQuickSettingsPanel.evaluations
            XCTAssertGreaterThan(returned, scrolled)
            XCTAssertTrue(scroll.isDescendant(of: host.view))
            print("FollowupMetric panel trial/scroll/navigation", trial, scrolled - initial, returned - scrolled)
        }
    }
    #endif

    func testQuickSettingsKeepNativeAudioClockAndProductionCanvasRunning() async throws {
        let (model, player, song) = try await makeModel()
        let presentation = LyricsQuickSettingsPresentation()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model, presentation: presentation)
            .environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        try await wait("native audio is advancing") { player.currentTime().seconds > 0.3 && model.playbackSnapshot?.isPlaying == true }
        let canvas = try await waitForCanvas(host.view)
        // Finding a representable doesn't mean SwiftUI has assigned its
        // viewport yet. Open controls only after the actual display loop is ready.
        try await wait("production canvas is rendering") {
            host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            return canvas.frameState != nil && canvas.bounds.height > 0
        }
        let item = try XCTUnwrap(player.currentItem)
        let previous = player.currentTime().seconds, revision = model.lyricsSeekRevision
        let viewport = canvas.bounds
        var frames: [AMLLFrameState] = []
        canvas.frameObserver = { frames.append($0) }
        try await wait("baseline production display frames") { frames.count > 5 }
        frames.removeAll()
        presentation.open(reduceMotion: false)
        // Check continuing real frames, independent of a shared simulator's
        // wall-clock rendering throughput. The bounded wait still fails if
        // opening the menu stops the production display link.
        try await wait("live display frames while quick settings are open") {
            frames.count > 5 && (frames.last?.lyricTime ?? 0) - (frames.first?.lyricTime ?? 0) > 0.5
        }
        XCTAssertTrue(presentation.isPresented)
        XCTAssertTrue(findCanvas(host.view) === canvas)
        XCTAssertEqual(canvas.bounds, viewport)
        XCTAssertTrue(player.currentItem === item)
        XCTAssertGreaterThan(player.rate, 0)
        XCTAssertGreaterThan(player.currentTime().seconds - previous, 0.4)
        XCTAssertGreaterThan(frames.count, 5)
        XCTAssertGreaterThan(try XCTUnwrap(frames.last).lyricTime - (try XCTUnwrap(frames.first).lyricTime), 0.3)
        XCTAssertEqual(model.lyricsSeekRevision, revision)
        XCTAssertEqual(model.progress(), player.currentTime().seconds, accuracy: 0.4)
        presentation.close(reduceMotion: false)
        try await Task.sleep(for: .milliseconds(500))
        canvas.frameObserver = nil
        XCTAssertFalse(presentation.isPresented)
        XCTAssertTrue(findCanvas(host.view) === canvas)
        XCTAssertTrue(player.currentItem === item)
        XCTAssertGreaterThan(player.rate, 0)
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        })
        attachment.name = "Quick-settings-native-audio-continuity"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testProductionLyricClickKeepsTheReturnSpringAndStagger() async throws {
        let (model, player, song) = try await makeModel()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        try await wait("document and snapshot") { model.lyrics.document != nil && model.playbackSnapshot != nil }
        try await pauseFixture(model, player)
        await model.seek(to: 4.25)
        try await wait("initial seek") { abs(model.progress() - 4.25) < 1 }
        let canvas = try await waitForCanvas(host.view)
        try await wait("confirmed canvas settled") {
            canvas.frameState?.settled == true && abs((canvas.frameState?.lyricTime ?? 0) - 4.25) < 0.01
        }
        // Dispatch the same interactions as the production pan handler.
        canvas.handleInteraction(.beginBrowsing)
        canvas.handleInteraction(.browseBy(80))
        try await wait("dragged presentation") { canvas.frameState?.browsing == true }
        canvas.handleInteraction(.endBrowsing(velocity: 0))
        try await wait("browsed presentation") { canvas.frameState?.browsing == true }
        let before = try XCTUnwrap(canvas.frameState).rows
        let targetRow = try XCTUnwrap(descendants(canvas).first { $0.isAccessibilityElement && $0.accessibilityLabel?.contains("Marker 4") == true })
        var frames: [AMLLFrameState] = []
        canvas.frameObserver = { frames.append($0) }
        XCTAssertTrue(targetRow.accessibilityActivate(), "Activate the real production row callback")
        try await wait("clicked lyric confirmation") { model.progress() >= 16 && model.progress() < 17 && !model.isPerformingAction }
        try await Task.sleep(for: .milliseconds(1400))
        canvas.frameObserver = nil
        XCTAssertTrue(findCanvas(host.view) === canvas, "A seek must not replace the visible canvas")
        let confirmed = frames.filter { $0.lyricTime >= 16 && $0.lyricTime < 18 }
        XCTAssertGreaterThan(confirmed.count, 10, "CADisplayLink must animate after the actual click")
        let first = try XCTUnwrap(confirmed.first), last = try XCTUnwrap(confirmed.last)
        let initialY = before[4].y, finalY = last.rows[4].y
        XCTAssertGreaterThan(abs(initialY - finalY), 60)
        XCTAssertLessThan(abs(first.rows[4].y - initialY), abs(finalY - initialY) * 0.25, "First confirmed frame must retain the browsed presentation")
        XCTAssertGreaterThan(abs(first.rows[4].y - finalY), 30, "The click must not snap straight to the target")
        XCTAssertTrue(confirmed.contains { abs($0.rows[4].y - initialY) > 8 && abs($0.rows[4].y - finalY) > 8 })
        let focusStart = try XCTUnwrap(first.rows[4].positionMotion?.scheduledAt)
        let followingStart = try XCTUnwrap(first.rows[5].positionMotion?.scheduledAt)
        XCTAssertGreaterThan(followingStart, focusStart, "Following rows must retain the return action's stagger")
        print("[SEEK-V2] page frames=\(frames.count) first=\(first.rows[4].y) before=\(initialY) final=\(finalY)")
    }

    func testRetainedHiddenCanvasResumesAtTheLatestConfirmedAudioTime() async throws {
        let (model, player, song) = try await makeModel()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.loadViewIfNeeded(); host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; window.rootViewController = nil }
        try await start(model, song)
        let old = try await waitForCanvas(host.view)
        try await pauseFixture(model, player)
        model.renderPreferences.configuration.showLyrics = false
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(findCanvas(host.view) === old, "Visibility transitions must retain the real canvas")
        await model.seek(to: 20.25, entry: .progress, trackURI: song.uri)
        XCTAssertEqual(player.currentTime().seconds, 20.25, accuracy: 0.1)
        model.renderPreferences.configuration.showLyrics = true
        let current = try await waitForCanvas(host.view)
        XCTAssertTrue(current === old)
        try await wait { abs((current.frameState?.lyricTime ?? -1) - model.progress()) < 0.15 }
        let frame = try XCTUnwrap(current.frameState)
        XCTAssertEqual(frame.lyricTime, model.progress(), accuracy: 0.15)
        let displayStart = AMLLDisplayDocument(lines: try XCTUnwrap(model.lyrics.document).lines).lines[5].start
        XCTAssertEqual(frame.rows[5].wordClock.time + displayStart, frame.lyricTime, accuracy: 0.1)
        XCTAssertFalse(frame.rows[5].fillComplete)
    }

    func testRapidPresentationModesKeepDocumentClockAndTheSingleProductionCanvas() async throws {
        let (model, player, song) = try await makeModel()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; previous?.makeKey() }
        try await start(model, song); try await pauseFixture(model, player)
        await model.seek(to: 8.75)
        let canvas = try await waitForCanvas(host.view)
        let document = model.lyrics.documentRevision, seek = model.lyricsSeekRevision, audioItem = player.currentItem
        func enclosingScrollView() -> UIScrollView? {
            var parent = canvas.superview
            while let view = parent {
                if let scroll = view as? UIScrollView { return scroll }
                parent = view.superview
            }
            return nil
        }
        for (shown, immersive) in [(true, true), (false, true), (true, false), (true, true), (true, false)] {
            model.renderPreferences.configuration.showLyrics = shown
            model.renderPreferences.configuration.immersiveLyrics = immersive
            try await Task.sleep(for: .milliseconds(70))
            host.view.layoutIfNeeded()
            XCTAssertTrue(findCanvas(host.view) === canvas)
            XCTAssertEqual(descendants(host.view).filter { $0 is AMLLNativeCanvas }.count, 1)
            XCTAssertEqual(model.lyrics.documentRevision, document)
            XCTAssertEqual(model.lyricsSeekRevision, seek)
            XCTAssertTrue(player.currentItem === audioItem)
            XCTAssertEqual(player.currentTime().seconds, 8.75, accuracy: 0.1)
            if #available(iOS 26.0, *), shown, UIDevice.current.userInterfaceIdiom == .phone {
                try await wait("top scroll edge follows the immersive lyric mode") {
                    host.view.layoutIfNeeded()
                    return enclosingScrollView()?.topEdgeEffect.isHidden == immersive
                }
            }
        }
    }

    private func pauseFixture(_ model: AppModel, _ player: AVPlayer) async throws {
        // A buffering player's snapshot can say not playing even though play
        // is pending. Toggle would start it again rather than pause it.
        try await model.netEasePlayback.pause()
        try await wait("paused media and clock") {
            player.rate == 0 && model.playbackSnapshot?.isPlaying == false
                && abs(model.progress() - player.currentTime().seconds) < 0.01
        }
        print("[SEEK-V2] fixture paused media=\(player.currentTime().seconds) clock=\(model.progress())")
    }

    private func start(_ model: AppModel, _ song: MusicCatalogItem) async throws {
        model.prepare(); model.handleScenePhase(.active)
        // Let the real session stream install the account before starting media.
        try await Task.sleep(for: .seconds(1))
        print("[SEEK-V2] start connected=\(model.netEaseState.connected) active=\(model.catalog.active)")
        do { try await model.playCatalog(song) }
        catch {
            print("[SEEK-V2] start failed \(error) phases=\(PlaybackSeekDiagnostics.shared.events.map(\.phase))")
            throw error
        }
        try await wait("lyrics ready") { model.lyrics.document != nil && model.playbackSnapshot?.item != nil }
    }

    func testPhoneMetadataTravelsWithTheCoverInsteadOfOnlyCrossfading() async throws {
        let (model, player, song) = try await makeModel()
        model.renderPreferences.configuration.marquee = false
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: AMLLLyricsPlayer(model: model).environment(\.scenePhase, .active))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.view.frame = window.bounds; host.view.layoutIfNeeded()
        defer { player.pause(); model.netEasePlayback.deselect(); window.isHidden = true; previous?.makeKey() }
        try await start(model, song)
        try await pauseFixture(model, player)
        let canvas = try await waitForCanvas(host.view)
        try await Task.sleep(for: .milliseconds(400))
        let titles = descendants(host.view).compactMap { $0 as? AMLLMetadataText.Label }
            .filter { $0.label.text == "Markers" }.sorted { $0.label.font.pointSize < $1.label.font.pointSize }
        let compact = try XCTUnwrap(titles.first)
        func presentedY() -> CGFloat {
            let source = compact.layer.presentation() ?? compact.layer
            return source.convert(source.bounds, to: window.layer.presentation() ?? window.layer).midY
        }
        let startY = presentedY(), revision = model.lyricsSeekRevision, item = player.currentItem
        model.renderPreferences.configuration.showLyrics = false
        var samples: [CGFloat] = []
        for _ in 0 ..< 12 {
            try await Task.sleep(for: .milliseconds(15))
            samples.append(presentedY())
        }
        try await Task.sleep(for: .milliseconds(400))
        let endY = presentedY()
        XCTAssertGreaterThan(endY - startY, 100)
        XCTAssertTrue(samples.contains { $0 > startY + 2 && $0 < endY - 2 },
            "Metadata must have visible intermediate positions, not stationary opacity changes: \(samples)")
        model.renderPreferences.configuration.showLyrics = true
        try await wait("metadata returned with the cover") { abs(presentedY() - startY) <= 1 }
        XCTAssertEqual(presentedY(), startY, accuracy: 1)
        XCTAssertTrue(findCanvas(host.view) === canvas)
        XCTAssertEqual(model.lyricsSeekRevision, revision)
        XCTAssertTrue(player.currentItem === item)
    }

    private func makeModel() async throws -> (AppModel, AVPlayer, MusicCatalogItem) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "seek-markers", withExtension: "flac"))
        let session = NetEaseSession(api: SeekFixtureAPI(), store: SeekFixtureStore())
        try await session.importCookie("MUSIC_U=fixture-only")
        let defaults = UserDefaults(suiteName: "page-seek-" + UUID().uuidString)!
        let preferences = MusicSourcePreferences(defaults: defaults); preferences.selected = .netease
        let player = AVPlayer()
        let playback = NetEasePlayback(session: session, catalog: NetEaseCatalog(session: session), defaults: defaults,
                                       player: player, makeItem: { _ in NetEasePlayback.makeAudioItem(url) })
        let lyrics = LyricsCoordinator(providers: [SeekFixtureLyrics()], cache: MemoryLyricsCache(), settingsStore: LyricsSettingsStore(defaults: defaults))
        let model = AppModel(environment: .make(configuration: .preview), lyrics: lyrics,
                             renderPreferences: LyricsRenderPreferences(defaults: defaults), netEaseSession: session,
                             netEasePlayback: playback, musicPreferences: preferences)
        let song = try XCTUnwrap(NetEaseDecoder.item(SeekFixtureAPI.song, kind: .track))
        return (model, player, song)
    }
    private func wait(_ label: String = #function, _ condition: () -> Bool) async throws {
        for _ in 0..<500 { if condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Production page state timed out: \(label)"); throw CancellationError()
    }
    private func waitForCanvas(_ root: UIView) async throws -> AMLLNativeCanvas {
        try await wait("mounted production canvas") {
            root.setNeedsLayout(); root.layoutIfNeeded(); return findCanvas(root) != nil
        }
        return try XCTUnwrap(findCanvas(root))
    }
    private func findCanvas(_ root: UIView) -> AMLLNativeCanvas? { descendants(root).compactMap { $0 as? AMLLNativeCanvas }.first }
    private func descendants(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(descendants) }
}

@MainActor private final class SeekFixtureAPI: NetEaseRequesting {
    static let song: [String: Any] = ["id": 42, "name": "Markers", "dt": 48000]
    func send(_ path: String, _ parameters: [String: Any], cookie: String?) async throws -> NetEaseResponse {
        if path == "/w/nuser/account/get" { return .init(object: ["profile": ["userId": 1, "nickname": "Fixture"]]) }
        if path == "/v3/song/detail" { return .init(object: ["songs": [Self.song]]) }
        if path == "/song/enhance/player/url/v1" {
            return .init(object: ["data": [["id": 42, "code": 200, "url": "https://fixture.music.126.net/markers.flac", "level": "lossless"]]])
        }
        return .init(object: ["code": 200])
    }
}
private final class SeekFixtureLyrics: LyricsProvider, @unchecked Sendable {
    let source = LyricsSource.qq
    func search(track _: TrackIdentity, query _: String, settings _: LyricsSettings) async throws -> [LyricCandidate] {
        [.init(source: .qq, sourceID: "markers", title: "Markers", artists: [], score: 100)]
    }
    func lyrics(candidate _: LyricCandidate, settings _: LyricsSettings) async throws -> LyricsAssetBundle {
        let body = (0..<12).map { i in "<p begin=\"\(i * 4)s\" end=\"\(i * 4 + 3)s\"><span begin=\"\(i * 4)s\" end=\"\(i * 4 + 3)s\">Marker \(i)</span></p>" }.joined()
        return .init(format: .ttml, original: "<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>" + body + "</div></body></tt>")
    }
}
