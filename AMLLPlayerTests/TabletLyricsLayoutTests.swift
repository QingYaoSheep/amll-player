@testable import AMLLPlayer
import XCTest

final class TabletLyricsLayoutTests: XCTestCase {
    func testPageKindBoundariesAndAnchorFormulasMatchReference() {
        let cases: [(CGFloat, CGFloat, LyricsPageKind)] = [
            (393, 852, .compact), (852, 393, .compactExtended), (600, 1100, .compact),
            (601, 1000, .regular), (601, 999, .compact), (1000, 800, .regularExtended),
            (999, 800, .compact), (1000, 668, .compactExtended), (1000, 669, .regularExtended),
            (834, 1194, .regular), (1194, 834, .regularExtended),
        ]
        for (w, h, expected) in cases {
            XCTAssertEqual(LyricsPageKind.resolve(CGSize(width: w, height: h)), expected, "Failed for \(w)×\(h)")
        }

        let rightAligned = LyricsPageKind.compact.rowXAndWidth(viewWidth: 540, left: 20, right: 20, reducedWidth: true, alignment: 2)
        XCTAssertEqual(rightAligned.0, 95, accuracy: 0.001)
        XCTAssertEqual(rightAligned.1, 425, accuracy: 0.001)
        let centerAligned = LyricsPageKind.compact.rowXAndWidth(viewWidth: 540, left: 20, right: 20, reducedWidth: true, alignment: 1)
        XCTAssertEqual(centerAligned.0, 57.5, accuracy: 0.001)
        XCTAssertEqual(centerAligned.1, 425, accuracy: 0.001)

        XCTAssertEqual(LyricsPageKind.compact.rowTop(container: CGSize(width: 393, height: 852),
                                                     viewportHeight: 500, ascent: 30, localArtwork: .zero, rowHeight: 40), 30, accuracy: 0.001)
        XCTAssertEqual(LyricsPageKind.compactExtended.rowTop(container: CGSize(width: 800, height: 500),
                                                             viewportHeight: 500, ascent: 30, localArtwork: .zero, rowHeight: 40), 70, accuracy: 0.001)
        XCTAssertEqual(LyricsPageKind.regularExtended.rowTop(container: CGSize(width: 1194, height: 834),
                                                             viewportHeight: 727, ascent: 46,
                                                             localArtwork: CGRect(x: 0, y: -70, width: 100, height: 100), rowHeight: 32), 0, accuracy: 0.001)
    }

    func testPadLyricsLayoutMatchesAllFourReferenceFixtures() {
        func makeInputs(_ w: CGFloat, _ h: CGFloat) -> AppleMusicPadLyricsLayout.Inputs {
            .init(size: CGSize(width: w, height: h), safeLeft: 0, safeRight: 0, edgeTop: 24,
                  edgeBottom: h - 20, edgeStartY: 0, titleHeight: 50, timeHeight: 42,
                  volumeHeight: 38, volumeLocalTrackY: 15.5, timeGuideMaxY: 17,
                  routeSize: CGSize(width: 112, height: 38), metadataButtonCount: 2,
                  controlsHidden: false, accessibilitySize: false, collapsedExtended: false,
                  splitView: w > h, showsLyrics: true, rtl: false)
        }

        let a = AppleMusicPadLyricsLayout.resolve(makeInputs(1194, 834))
        XCTAssertEqual(a.correction, .short)
        assertRect(a.guide, 567, 73, 575, 727)
        assertRect(a.lyrics, 559, 73, 591, 727)
        assertRect(a.artwork, 52, 56, 463, 463)
        XCTAssertEqual(a.metadataButtons.map(\.minX), [483, 435])
        let aLocalArt = a.artwork.offsetBy(dx: -a.lyrics.minX, dy: -a.lyrics.minY)
        XCTAssertEqual(a.type.rowTop(container: CGSize(width: 1194, height: 834),
                                     viewportHeight: a.lyrics.height, ascent: 46, localArtwork: aLocalArt, rowHeight: 64), 182.5, accuracy: 0.001)

        let b = AppleMusicPadLyricsLayout.resolve(makeInputs(834, 1194))
        XCTAssertEqual(b.correction, .normal)
        assertRect(b.artwork, 78, 76, 72, 72)
        assertRect(b.lyrics, 0, 148, 834, 732)
        XCTAssertEqual(b.type.rowTop(container: CGSize(width: 834, height: 1194),
                                     viewportHeight: b.lyrics.height, ascent: 46, localArtwork: .zero, rowHeight: 64), 100.4, accuracy: 0.001)
        XCTAssertEqual(b.lyrics.maxY, b.timeControl.minY + 10, accuracy: 0.001)

        let c = AppleMusicPadLyricsLayout.resolve(makeInputs(1280, 1000))
        XCTAssertEqual(c.correction, .tall)
        XCTAssertEqual(c.titleStack.minY, 674, accuracy: 0.001)

        let d = AppleMusicPadLyricsLayout.resolve(makeInputs(1366, 760))
        XCTAssertLessThan(d.artwork.width, d.timeControl.width)

        let standard = AppleMusicPadLyricsLayout.resolve(makeInputs(1024, 790))
        XCTAssertEqual(standard.correction, .normal)
        XCTAssertEqual(standard.titleStack.minY, standard.artwork.maxY + 44, accuracy: 0.001)

        var collapsedHidden = makeInputs(834, 1194)
        collapsedHidden.controlsHidden = true
        collapsedHidden.collapsedExtended = true
        XCTAssertEqual(AppleMusicPadLyricsLayout.resolve(collapsedHidden).lyrics.height, 1118, accuracy: 0.001)

        var accessible = makeInputs(834, 1194)
        accessible.accessibilitySize = true
        XCTAssertEqual(AppleMusicPadLyricsLayout.resolve(accessible).play.width, 50, accuracy: 0.001)

        var safe = makeInputs(1194, 834)
        safe = .init(size: safe.size, safeLeft: 82, safeRight: 64, edgeTop: 24, edgeBottom: 814,
                     edgeStartY: 0, titleHeight: 50, timeHeight: 42, volumeHeight: 38,
                     volumeLocalTrackY: 15.5, timeGuideMaxY: 17, routeSize: CGSize(width: 112, height: 38),
                     metadataButtonCount: 2, splitView: true, showsLyrics: true)
        let safeOut = AppleMusicPadLyricsLayout.resolve(safe)
        XCTAssertEqual(safeOut.artwork.minX, 82, accuracy: 0.001)
        XCTAssertEqual(safeOut.guide.maxX, 1194 - 64, accuracy: 0.001)

        // Portrait with lyrics hidden expands to uncollapsed large square cover.
        var portraitHidden = makeInputs(834, 1194)
        portraitHidden.showsLyrics = false
        XCTAssertGreaterThan(AppleMusicPadLyricsLayout.resolve(portraitHidden).artwork.width, 200)
    }

    func testWideReferenceAndCenteredCoverWhenLyricsAreHidden() throws {
        let size = CGSize(width: 1376, height: 1030)
        let layout = TabletLyricsLayout(size: size, showsLyrics: true, topInset: 24, bottomInset: 20)
        XCTAssertEqual(layout.pageKind, .regularExtended)
        XCTAssertEqual(layout.mode, .wide)
        XCTAssertEqual(layout.progressTrackThickness, 7.0, accuracy: 0.001)
        XCTAssertEqual(layout.typography.primarySize, 48.0, accuracy: 0.001)
        XCTAssertEqual(layout.grabber.width, 60, accuracy: 0.001)
        XCTAssertEqual(layout.grabber.height, 4, accuracy: 0.001)
        XCTAssertEqual(layout.cover.minX, 52, accuracy: 0.001)
        XCTAssertEqual(layout.lyricsGuide.maxX, size.width - 52, accuracy: 0.001)
        XCTAssertEqual(layout.lyrics.minY, layout.cover.minY, accuracy: 0.001)
        XCTAssertEqual(layout.lyrics.maxY, layout.lyricsButton.maxY, accuracy: 0.001)
        let ordinaryFeather = layout.typography.blossomFeather(height: Double(layout.lyrics.height), alternate: false)
        XCTAssertEqual(ordinaryFeather.top.lowerBound, 0, accuracy: 0.001)
        XCTAssertEqual(ordinaryFeather.bottom.upperBound, Double(layout.lyrics.height), accuracy: 0.001)
        let ordinaryAltFeather = layout.typography.blossomFeather(height: Double(layout.lyrics.height), alternate: true)
        XCTAssertLessThan(ordinaryAltFeather.bottom.lowerBound, ordinaryFeather.bottom.lowerBound)
        XCTAssertEqual(ordinaryAltFeather.bottom.upperBound, Double(layout.lyrics.height), accuracy: 0.001)
        XCTAssertNotNil(layout.volume)
        XCTAssertNotNil(layout.shuffle)
        XCTAssertNotNil(layout.repeatButton)
        // Floating search/translation visual circle (36pt) sits inside the 52pt right margin without overlapping text.
        let visualTrailingCircleMinX = size.width - layout.floatingActionsTrailing - 40
        XCTAssertGreaterThanOrEqual(visualTrailingCircleMinX, layout.lyricsGuide.maxX)

        let hidden = TabletLyricsLayout(size: size, showsLyrics: false, topInset: 24, bottomInset: 20)
        XCTAssertEqual(hidden.cover.midX, size.width / 2, accuracy: 0.001)
        XCTAssertEqual(hidden.lyrics, layout.lyrics)

        let compact11 = TabletLyricsLayout(size: CGSize(width: 1210, height: 834), showsLyrics: true, topInset: 24, bottomInset: 20)
        XCTAssertEqual(compact11.pageKind, .regularExtended)
        XCTAssertEqual(compact11.cover.minX, 52, accuracy: 0.001)
        XCTAssertEqual(compact11.lyrics.minY, compact11.cover.minY, accuracy: 0.001)
        XCTAssertEqual(compact11.lyrics.maxY, compact11.lyricsButton.maxY, accuracy: 0.001)
        XCTAssertNotNil(compact11.typography.localArtworkMidY)
        XCTAssertLessThanOrEqual(try XCTUnwrap(compact11.volume).maxY, 834 - 48)
    }

    func testNarrowPortraitRegularAndMiniGeometry() {
        let portrait = TabletLyricsLayout(size: CGSize(width: 834, height: 1194), showsLyrics: true, topInset: 24, bottomInset: 20)
        XCTAssertEqual(portrait.pageKind, .regular)
        XCTAssertEqual(portrait.mode, .narrow)
        XCTAssertEqual(portrait.progressTrackThickness, 7.0, accuracy: 0.001)
        XCTAssertEqual(portrait.typography.primarySize, 48.0, accuracy: 0.001)
        XCTAssertEqual(portrait.cover.width, 72, accuracy: 0.001)
        XCTAssertEqual(portrait.cover.minX, 78, accuracy: 0.001)
        XCTAssertNotNil(portrait.volume)
        XCTAssertNotNil(portrait.shuffle)
        XCTAssertNotNil(portrait.repeatButton)
        // Bottom buttons span the centered 266pt band.
        XCTAssertEqual(portrait.queueButton.maxX - portrait.lyricsButton.minX, 266, accuracy: 0.001)

        let hiddenPortrait = TabletLyricsLayout(size: CGSize(width: 834, height: 1194), showsLyrics: false, topInset: 24, bottomInset: 20)
        XCTAssertGreaterThan(hiddenPortrait.cover.width, 200)

        let mini = TabletLyricsLayout(size: CGSize(width: 720, height: 400), showsLyrics: true)
        XCTAssertEqual(mini.pageKind, .compactExtended)
        XCTAssertEqual(mini.mode, .mini)
        XCTAssertEqual(mini.cover.midX, 180, accuracy: 0.001)
        XCTAssertEqual(mini.cover.midY, 200, accuracy: 0.001)
        XCTAssertNil(mini.volume)
    }

    func testWindowBoundariesAndTouchTargets() {
        for (width, height, expectedKind) in [
            (1300.0, 1000.0, LyricsPageKind.regularExtended),
            (1000, 800, .regularExtended),
            (834, 1194, .regular),
            (720, 400, .compactExtended),
            (1000, 668, .compactExtended),
            (320, 620, .compact),
            (900, 800, .compact),
        ] {
            let layout = TabletLyricsLayout(size: CGSize(width: width, height: height), showsLyrics: true,
                                            topInset: 24, bottomInset: 20)
            XCTAssertEqual(layout.pageKind, expectedKind)
            XCTAssertGreaterThanOrEqual(layout.buttonSize, 44)
            XCTAssertGreaterThan(layout.lyrics.height, 0)
            XCTAssertLessThanOrEqual(layout.lyrics.maxY, CGFloat(height))
            XCTAssertEqual(layout.typography.fade, layout.typography.fade.sorted())
        }
    }

    func testConfigurationPreservesUserAdjustmentsAndAnchorModesApplyWithoutChangingImmersive() {
        let layout = TabletLyricsLayout(size: CGSize(width: 1194, height: 834), showsLyrics: true, topInset: 24, bottomInset: 20)
        var preferences = LyricsRenderConfiguration.amllDefault
        preferences.fontSize = 36
        preferences.anchor += 0.06
        preferences.paragraphSpacing = 12
        preferences.lyricBlurLevel = 4
        let value = layout.typography.configuration(preferences, in: layout.lyrics.size).validated()
        XCTAssertEqual(value.fontSize, 52)
        XCTAssertEqual(value.auxiliaryScale, 0.6)
        XCTAssertEqual(value.anchor, layout.typography.anchor + 0.06, accuracy: 0.001)
        XCTAssertEqual(value.paragraphSpacing, 12)
        XCTAssertEqual(value.lyricBlurLevel, 4)
        XCTAssertNil(preferences.tabletTypography)

        // Verify AMLLFrameEngine applies compact/regular/artworkCenter anchors.
        let lines = [
            LyricLine(id: "0", text: "Hello world", start: 0, end: 5,
                      words: [.init(text: "Hello world", start: 0, end: 5)], precision: .word),
        ]
        let doc = AMLLDisplayDocument(lines: lines)

        var compactEnv = AMLLRenderEnvironment(width: 402, height: 800, screenWidth: 402, fontSize: 32)
        compactEnv.alignPosition = LyricsRenderConfiguration().anchor
        compactEnv.primaryFontAscent = 30
        compactEnv.pageAnchorMode = .compact(viewportTopInset: 167)
        compactEnv.reduceMotion = true
        var compactEngine = AMLLFrameEngine(document: doc, environment: compactEnv, heights: [60])
        let compactRowY = compactEngine.render(.init(position: 1, playing: true), delta: 0).rows[0].y
        XCTAssertEqual(compactRowY - 32 * 0.4, 167 + (800 - 167) * 0.12 - 30, accuracy: 0.2)

        var regularEnv = AMLLRenderEnvironment(width: 834, height: 732, screenWidth: 834, fontSize: 48)
        regularEnv.alignPosition = 0.20
        regularEnv.tabletTypography = TabletLyricsLayout(size: CGSize(width: 834, height: 1194), showsLyrics: true, topInset: 24, bottomInset: 20).typography
        regularEnv.primaryFontAscent = 46
        regularEnv.pageAnchorMode = .regular
        regularEnv.reduceMotion = true
        var regularEngine = AMLLFrameEngine(document: doc, environment: regularEnv, heights: [64])
        let regularRowY = regularEngine.render(.init(position: 1, playing: true), delta: 0).rows[0].y
        XCTAssertEqual(regularRowY - 48 * 0.4, 732 * 0.20 - 46, accuracy: 0.2)

        var dualEnv = AMLLRenderEnvironment(width: 591, height: 727, screenWidth: 1194, fontSize: 48)
        dualEnv.alignPosition = 0.30
        dualEnv.tabletTypography = TabletLyricTypography(density: 1, mini: false, anchor: 0.30, centersFocus: true,
                                                         fade: [0, 0.1, 0.9, 1], pageKind: .regularExtended, localArtworkMidY: 214.5)
        dualEnv.pageAnchorMode = .artworkCenter(localMidY: 214.5)
        dualEnv.reduceMotion = true
        var dualEngine = AMLLFrameEngine(document: doc, environment: dualEnv, heights: [64])
        let dualRowY = dualEngine.render(.init(position: 1, playing: true), delta: 0).rows[0].y
        XCTAssertEqual(dualRowY - 48 * 0.4, 214.5 - 32, accuracy: 0.2)

        // Immersive layout remains untouched.
        XCTAssertEqual(ImmersiveLyricsLayout.focusAnchor, 0.15)
        XCTAssertEqual(ImmersiveLyricsLayout.portraitVideoFocusAnchor, 0.20)
    }

    func testTabletDualImmersiveLayoutPortraitAndSquareCoversAndFixedFocusAnchor() throws {
        let size = CGSize(width: 1376, height: 1030)
        let portrait = TabletLyricsLayout(
            size: size, showsLyrics: true, topInset: 24, bottomInset: 20,
            immersive: true, artworkSource: CGSize(width: 3, height: 4)
        )
        let square = TabletLyricsLayout(
            size: size, showsLyrics: true, topInset: 24, bottomInset: 20,
            immersive: true, artworkSource: CGSize(width: 1, height: 1)
        )

        XCTAssertTrue(portrait.isDualImmersive)
        XCTAssertFalse(portrait.isPortraitImmersive)
        XCTAssertEqual(portrait.immersiveStageFrame.minX, 0, accuracy: 0.001)
        XCTAssertEqual(portrait.immersiveStageFrame.minY, 0, accuracy: 0.001)
        XCTAssertEqual(portrait.lyrics.minY, 0, accuracy: 0.001)
        XCTAssertEqual(portrait.lyrics.maxY, portrait.lyricsButton.maxY, accuracy: 0.001)
        XCTAssertEqual(portrait.immersiveVisibleCover.width / portrait.immersiveVisibleCover.height, 0.75, accuracy: 0.01)
        XCTAssertEqual(square.immersiveVisibleCover.width / square.immersiveVisibleCover.height, 1.0, accuracy: 0.01)

        // Focus stays locked at 38% of window height regardless of artwork aspect ratio.
        let expectedMidY = Double(size.height * TabletLyricsLayout.immersiveFocusFraction)
        XCTAssertEqual(try XCTUnwrap(portrait.typography.localArtworkMidY), expectedMidY, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(square.typography.localArtworkMidY), expectedMidY, accuracy: 0.001)

        // Fade starts at status-bar inset and finishes at the bottom lyrics button edge.
        let feather = portrait.typography.blossomFeather(height: Double(portrait.lyrics.height), alternate: false)
        XCTAssertEqual(feather.top.lowerBound, 24, accuracy: 0.001)
        XCTAssertEqual(feather.bottom.upperBound, Double(portrait.lyrics.height), accuracy: 0.001)
        XCTAssertLessThanOrEqual(portrait.metadata.maxY, portrait.progress.minY)
    }

    func testTabletDualImmersiveHiddenLyricsCentersCoverAndKeepsLyricsStable() {
        let size = CGSize(width: 1376, height: 1030)
        let shown = TabletLyricsLayout(
            size: size, showsLyrics: true, topInset: 24, bottomInset: 20,
            immersive: true, artworkSource: CGSize(width: 3, height: 4)
        )
        let hidden = TabletLyricsLayout(
            size: size, showsLyrics: false, topInset: 24, bottomInset: 20,
            immersive: true, artworkSource: CGSize(width: 3, height: 4)
        )
        XCTAssertTrue(hidden.isDualImmersive)
        XCTAssertEqual(hidden.immersiveStageFrame.midX, size.width / 2, accuracy: 0.001)
        XCTAssertEqual(hidden.immersiveVisibleCover.midX, size.width / 2, accuracy: 0.001)
        XCTAssertEqual(hidden.lyrics, shown.lyrics)
    }

    func testTabletImmersiveEdgeProfileCoversAllFourSidesAndRampsBlurMonotonically() {
        let viewport = CGSize(width: 1376, height: 1030)
        let cover = CGRect(x: 40, y: 60, width: 540, height: 640)
        let profile = TabletImmersiveEdgeProfile.resolve(visibleCover: cover, viewport: viewport, showsLyrics: true)

        XCTAssertEqual(profile.blurStrength(at: CGPoint(x: profile.coreRect.midX, y: profile.coreRect.midY)), 0, accuracy: 0.001)
        XCTAssertGreaterThan(profile.blurStrength(at: CGPoint(x: profile.coreRect.midX, y: 0)), 0.7)
        XCTAssertGreaterThan(profile.blurStrength(at: CGPoint(x: profile.coreRect.midX, y: viewport.height)), 0.9)
        XCTAssertGreaterThan(profile.blurStrength(at: CGPoint(x: 0, y: profile.coreRect.midY)), 0.7)
        XCTAssertGreaterThan(profile.blurStrength(at: CGPoint(x: viewport.width, y: profile.coreRect.midY)), 0.99)

        let top = profile.reflectionFrame(for: .top)
        let bottom = profile.reflectionFrame(for: .bottom)
        let left = profile.reflectionFrame(for: .left)
        let right = profile.reflectionFrame(for: .right)
        XCTAssertEqual(top.minY, 0, accuracy: 0.001)
        XCTAssertGreaterThan(top.maxY, cover.minY)
        XCTAssertLessThan(bottom.minY, cover.maxY)
        XCTAssertEqual(bottom.maxY, viewport.height, accuracy: 0.001)
        XCTAssertEqual(left.minX, 0, accuracy: 0.001)
        XCTAssertGreaterThan(left.maxX, cover.minX)
        XCTAssertLessThan(right.minX, cover.maxX)
        XCTAssertGreaterThan(right.maxX, cover.maxX + 100)
    }

    func testTabletImmersiveVariableBlurMaskGeneratesValid2DAlphaImage() throws {
        let viewport = CGSize(width: 1376, height: 1030)
        let cover = CGRect(x: 40, y: 60, width: 540, height: 640)
        let profile = TabletImmersiveEdgeProfile.resolve(visibleCover: cover, viewport: viewport, showsLyrics: true)
        let mask = try XCTUnwrap(TabletImmersiveVariableBlurMask.make(profile: profile, resolution: 64))
        XCTAssertEqual(mask.width, 64)
        XCTAssertEqual(mask.height, 64)

        let bytes = try XCTUnwrap(mask.dataProvider?.data as Data?)
        let sampleAlpha: (Int, Int) -> UInt8 = { col, row in bytes[(row * 64 + col) * 4 + 3] }
        let coreCol = min(63, max(0, Int((profile.coreRect.midX / viewport.width) * 64)))
        let coreRow = min(63, max(0, Int((profile.coreRect.midY / viewport.height) * 64)))
        XCTAssertEqual(sampleAlpha(coreCol, coreRow), 0)
        XCTAssertGreaterThan(sampleAlpha(0, coreRow), 180)
        XCTAssertGreaterThan(sampleAlpha(63, coreRow), 240)
        XCTAssertGreaterThan(sampleAlpha(coreCol, 0), 180)
        XCTAssertGreaterThan(sampleAlpha(coreCol, 63), 240)

        let feather = try XCTUnwrap(
            TabletImmersiveVariableBlurMask.makeCoverEdgeFeather(size: cover.size, insetX: 20, insetY: 20, resolution: 64)
        )
        let fBytes = try XCTUnwrap(feather.dataProvider?.data as Data?)
        XCTAssertEqual(fBytes[(32 * 64 + 32) * 4 + 3], 255)
        XCTAssertLessThan(fBytes[3], 64)
    }

    func testTabletPortraitImmersiveLayoutAndFeatherBounds() {
        let size = CGSize(width: 834, height: 1194)
        let portrait = TabletLyricsLayout(
            size: size, showsLyrics: true, topInset: 24, bottomInset: 20,
            immersive: true, artworkSource: CGSize(width: 3, height: 4)
        )
        XCTAssertEqual(portrait.pageKind, .regular)
        XCTAssertFalse(portrait.isDualImmersive)
        XCTAssertTrue(portrait.isPortraitImmersive)

        let ordinaryFeather = portrait.typography.blossomFeather(height: Double(portrait.lyrics.height), alternate: false)
        XCTAssertEqual(ordinaryFeather.top.lowerBound, 0, accuracy: 0.001)
        XCTAssertEqual(ordinaryFeather.bottom.upperBound, Double(portrait.lyrics.height), accuracy: 0.001)

        // Confirm `ImmersiveLyricsLayout.isEnabled` stays false for iPad as existing tests require.
        var config = LyricsRenderConfiguration.amllDefault
        config.immersiveLyrics = true
        XCTAssertFalse(ImmersiveLyricsLayout.isEnabled(config, isPhone: false, viewport: size))
    }

    private func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.minY, y, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: 0.001, file: file, line: line)
    }
}
