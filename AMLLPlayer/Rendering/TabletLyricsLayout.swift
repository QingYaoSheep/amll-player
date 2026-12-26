import Foundation

/// Window-local layout for the ordinary iPad player. Routes `regular` and
/// `regularExtended` windows through the reconstructed iOS 27 `PadLyricsLayout`,
/// while keeping adaptive geometry for `compactExtended` and narrow `compact` windows.
struct TabletLyricsLayout: Equatable {
    enum Mode: Equatable { case wide, narrow, mini }

    /// Fixed right-column focus anchor for iPad `regularExtended` immersive mode
    /// so portrait (3:4) and square (1:1) artwork switches never shift the lyric eye line.
    static let immersiveFocusFraction: CGFloat = 0.38

    let mode: Mode
    let pageKind: LyricsPageKind
    let immersive: Bool
    let isDualImmersive: Bool
    let isPortraitImmersive: Bool
    let grabber: CGRect
    let cover: CGRect
    let immersiveVisibleCover: CGRect
    let immersiveStageFrame: CGRect
    let metadata: CGRect
    let titleStack: CGRect
    let metadataButtons: [CGRect]
    let progress: CGRect
    let previous: CGRect
    let play: CGRect
    let next: CGRect
    let shuffle: CGRect?
    let repeatButton: CGRect?
    let lyricsButton: CGRect
    let queueButton: CGRect
    let route: CGRect
    let transportCenter: CGPoint
    let transportWidth: CGFloat
    let transportSpacing: CGFloat
    let buttonSize: CGFloat
    let glyphSize: CGFloat
    let volume: CGRect?
    let lyricsGuide: CGRect
    let lyrics: CGRect
    let floatingActionsTrailing: CGFloat
    let floatingActionsTop: CGFloat
    let typography: TabletLyricTypography
    let scale: CGFloat
    let progressTrackThickness: CGFloat

    init(size: CGSize, showsLyrics: Bool, showsControls: Bool = true,
         topInset: CGFloat = 0, bottomInset: CGFloat = 0,
         safeLeft: CGFloat = 0, safeRight: CGFloat = 0, edgeStartY: CGFloat = 0,
         actionHeight: CGFloat = 44, accessibilitySize: Bool = false,
         metadataButtonCount: Int = 2, rtl: Bool = false,
         immersive: Bool = false, artworkSource: CGSize = CGSize(width: 1, height: 1))
    {
        let w = max(1, size.width)
        let h = max(1, size.height)
        let kind = LyricsPageKind.resolve(CGSize(width: w, height: h))
        pageKind = kind
        self.immersive = immersive

        let footer = max(0, h - bottomInset - actionHeight - 4)
        let metadataHeight: CGFloat = max(46, accessibilitySize ? 64 : 50)
        let usableTop = max(0, topInset)

        switch kind {
        case .regularExtended, .regular:
            let dual = kind == .regularExtended
            let dualImmersive = dual && immersive
            let portraitImmersive = !dual && immersive
            isDualImmersive = dualImmersive
            isPortraitImmersive = portraitImmersive
            mode = dual ? .wide : .narrow
            let d = dual ? min(w / 1194, h / 834) : min(w / 834, h / 1194)
            scale = max(0.75, min(1.25, d))
            let output = AppleMusicPadLyricsLayout.resolve(.init(
                size: CGSize(width: w, height: h),
                safeLeft: safeLeft,
                safeRight: safeRight,
                edgeTop: usableTop,
                edgeBottom: max(1, h - bottomInset),
                edgeStartY: edgeStartY,
                titleHeight: metadataHeight,
                timeHeight: 42,
                volumeHeight: 38,
                volumeLocalTrackY: 15.5,
                timeGuideMaxY: 17,
                routeSize: CGSize(width: 44, height: 38),
                metadataButtonCount: min(3, max(0, metadataButtonCount)),
                controlsHidden: !showsControls,
                accessibilitySize: accessibilitySize,
                collapsedExtended: false,
                splitView: true,
                showsLyrics: showsLyrics,
                rtl: rtl
            ))
            grabber = output.grabber
            titleStack = output.titleStack
            metadataButtons = output.metadataButtons
            progress = output.timeControl
            volume = output.volume
            previous = output.previous
            play = output.play
            next = output.next
            shuffle = output.shuffle
            repeatButton = output.repeatButton
            lyricsButton = output.lyricsButton
            queueButton = output.queueButton
            route = output.route
            buttonSize = max(44, output.play.width)
            transportCenter = CGPoint(x: output.play.midX, y: output.play.midY)
            transportWidth = output.timeControl.width
            transportSpacing = output.next.midX - output.play.midX
            glyphSize = accessibilitySize ? 32 : 26
            progressTrackThickness = 7.0

            let rightMargin = max(dual ? 52 : 78, safeRight)
            floatingActionsTrailing = max(4, (rightMargin - 44) / 2)

            if dualImmersive {
                let source = artworkSource.width.isFinite && artworkSource.height.isFinite
                    && artworkSource.width > 0 && artworkSource.height > 0
                    ? artworkSource : CGSize(width: 1, height: 1)
                let stageWidth: CGFloat
                if showsLyrics {
                    let proposed = max(w * 0.48, output.grabber.minX + 18)
                    stageWidth = min(w * 0.56, proposed)
                } else {
                    let proposed = max(output.timeControl.width + 120, h * 0.72)
                    stageWidth = min(w * 0.62, proposed)
                }
                let rawStageX: CGFloat = showsLyrics ? 0 : (w - stageWidth) / 2
                let stageX: CGFloat = rtl && showsLyrics ? w - stageWidth : rawStageX
                let stageRect = CGRect(x: stageX, y: 0, width: stageWidth, height: h)
                let topBand: CGFloat = max(24, usableTop)
                let leadingBand: CGFloat = showsLyrics
                    ? max(24, min(40, w * 0.022))
                    : max(28, min(48, w * 0.03))
                let trailingBand: CGFloat = showsLyrics
                    ? max(38, min(56, w * 0.036))
                    : leadingBand
                let verticalLimit: CGFloat = min(h * 0.74, output.timeControl.minY - 8)
                let maxCoverHeight: CGFloat = max(120, verticalLimit - topBand)
                let maxCoverWidth: CGFloat = max(120, stageWidth - leadingBand - trailingBand)
                let fitScale = min(maxCoverWidth / source.width, maxCoverHeight / source.height)
                let fittedW = source.width * fitScale
                let fittedH = source.height * fitScale
                let coverX = stageX + leadingBand + (maxCoverWidth - fittedW) / 2
                let coverY = topBand + (maxCoverHeight - fittedH) * 0.25
                let fittedRect = CGRect(x: coverX, y: coverY, width: fittedW, height: fittedH)
                immersiveStageFrame = stageRect
                immersiveVisibleCover = fittedRect
                cover = fittedRect

                let metadataY: CGFloat = max(topBand + 40, output.timeControl.minY - metadataHeight - 10)
                metadata = CGRect(
                    x: output.timeControl.minX,
                    y: metadataY,
                    width: output.timeControl.width,
                    height: metadataHeight
                )

                let liftedHeight: CGFloat = max(1, output.lyricsButton.maxY)
                lyricsGuide = CGRect(x: output.guide.minX, y: 0, width: output.guide.width, height: liftedHeight)
                lyrics = CGRect(x: output.lyrics.minX, y: 0, width: output.lyrics.width, height: liftedHeight)
                floatingActionsTop = max(usableTop + 12, grabber.maxY + 12)

                let featherSpec = TabletViewportFeatherSpec(
                    topStart: Double(usableTop),
                    topEnd: Double(usableTop + 48 * d),
                    bottomFade: Double(96 * d),
                    alternateBottomFade: Double(132 * d),
                    bottomEnd: Double(liftedHeight)
                )
                let resolvedFade = featherSpec.resolve(height: Double(liftedHeight), alternate: false)
                let fixedMidY = Double(h * Self.immersiveFocusFraction)
                let anchorRatio = min(0.85, max(0.15, fixedMidY / Double(liftedHeight)))
                typography = TabletLyricTypography(
                    density: Double(max(0.75, d)),
                    mini: false,
                    anchor: anchorRatio,
                    centersFocus: true,
                    fade: resolvedFade.normalizedStops(height: Double(liftedHeight)),
                    pageKind: kind,
                    localArtworkMidY: fixedMidY,
                    horizontalMargin: 8.0,
                    nativePrimarySize: 48.0,
                    customFeather: featherSpec
                )
            } else {
                cover = output.artwork
                immersiveVisibleCover = output.artwork
                immersiveStageFrame = output.artwork
                metadata = output.titleRegion

                let liftedMinY: CGFloat = dual ? output.artwork.minY : output.lyrics.minY
                let liftedMaxY: CGFloat = dual ? output.lyricsButton.maxY : output.lyrics.maxY
                let liftedHeight: CGFloat = max(1, liftedMaxY - liftedMinY)
                lyricsGuide = CGRect(x: output.guide.minX, y: liftedMinY, width: output.guide.width, height: liftedHeight)
                lyrics = CGRect(x: output.lyrics.minX, y: liftedMinY, width: output.lyrics.width, height: liftedHeight)
                floatingActionsTop = dual ? liftedMinY + 4 : liftedMinY + 12

                let topEnd: CGFloat = dual ? 48 * d : min(64 * d, liftedHeight * 0.2)
                let featherSpec = TabletViewportFeatherSpec(
                    topStart: 0,
                    topEnd: Double(topEnd),
                    bottomFade: Double(96 * d),
                    alternateBottomFade: Double(132 * d),
                    bottomEnd: Double(liftedHeight)
                )
                let resolvedFade = featherSpec.resolve(height: Double(liftedHeight), alternate: false)
                let localMidY: Double? = dual ? Double(output.artwork.midY - liftedMinY) : nil
                let anchorRatio: Double = dual
                    ? min(0.85, max(0.15, Double(max(0, output.artwork.midY - liftedMinY) / liftedHeight)))
                    : 0.20
                let margin: Double = dual ? 8.0 : Double(max(78, max(safeLeft, safeRight)))
                typography = TabletLyricTypography(
                    density: Double(max(0.75, d)),
                    mini: false,
                    anchor: anchorRatio,
                    centersFocus: dual,
                    fade: resolvedFade.normalizedStops(height: Double(liftedHeight)),
                    pageKind: kind,
                    localArtworkMidY: localMidY,
                    horizontalMargin: margin,
                    nativePrimarySize: 48.0,
                    customFeather: featherSpec
                )
            }

        case .compactExtended:
            isDualImmersive = false
            isPortraitImmersive = false
            mode = .mini
            let d = max(0.5, min(w / 1376, h / 1030))
            let s = 1.7 * d
            scale = s
            grabber = CGRect(x: (w - 60) / 2, y: max(8, usableTop) + 12, width: 60, height: 4)
            let margin = max(56 * s + 10 + 8 * d, 65 * d)
            let side = max(1, min(w / 2 - 48 * d, h - 2 * margin) / 1.03)
            cover = CGRect(x: w / 4 - side / 2, y: (h - side) / 2, width: side, height: side)
            immersiveVisibleCover = cover
            immersiveStageFrame = cover
            let left = w / 2 + 18
            let width = max(1, min(w / 2 - 72 * d, w - left - 12))
            let progressHeight = max(30, 20 * s)
            let seekY = min(h / 2 - progressHeight / 2 + 34 * s, max(usableTop, footer - 104))
            progress = CGRect(x: left, y: seekY, width: width, height: progressHeight)
            let metadataCeiling: CGFloat = h / 2 - 10 * d - 60 * s
            let metadataY: CGFloat = max(usableTop, min(metadataCeiling, seekY - metadataHeight - 8))
            metadata = CGRect(x: left, y: metadataY, width: width, height: metadataHeight)
            titleStack = metadata
            metadataButtons = []
            transportWidth = width
            transportSpacing = 95 * s
            buttonSize = max(44, 48 * s)
            transportCenter = CGPoint(x: left + width / 2, y: min(footer - buttonSize / 2, seekY + progressHeight + 30 + 24 * s))
            let playSide = max(44, buttonSize)
            play = CGRect(x: transportCenter.x - playSide / 2, y: transportCenter.y - playSide / 2, width: playSide, height: playSide)
            previous = play.offsetBy(dx: -transportSpacing, dy: 0)
            next = play.offsetBy(dx: transportSpacing, dy: 0)
            shuffle = nil
            repeatButton = nil
            let barY = max(0, h - bottomInset - 48)
            lyricsButton = CGRect(x: w / 4 - 92, y: barY + 3, width: 38, height: 38)
            route = CGRect(x: w / 4 - 44, y: barY + 3, width: 38, height: 38)
            queueButton = CGRect(x: w / 4 + 54, y: barY + 3, width: 38, height: 38)
            glyphSize = 32 * s
            volume = nil
            lyricsGuide = CGRect(x: left, y: 0, width: width, height: max(1, h - bottomInset))
            lyrics = lyricsGuide
            progressTrackThickness = 7.0
            floatingActionsTrailing = 8
            floatingActionsTop = max(usableTop, 12)

            let height = max(1, lyrics.height)
            let featherSpec = TabletViewportFeatherSpec(
                topStart: 0,
                topEnd: Double(min(height * 0.2, 48 * s)),
                bottomFade: Double(96 * d),
                alternateBottomFade: Double(132 * d),
                bottomEnd: Double(height)
            )
            let resolvedFade = featherSpec.resolve(height: Double(height), alternate: false)
            let aligns = kind.alignsToArtwork(container: CGSize(width: w, height: h))
            let localMidY: Double? = aligns ? Double(cover.midY - lyrics.minY) : nil
            let anchorRatio: Double = aligns
                ? min(0.85, max(0.15, Double((cover.midY - lyrics.minY) / height)))
                : 0.20
            typography = TabletLyricTypography(
                density: Double(d),
                mini: true,
                anchor: anchorRatio,
                centersFocus: aligns,
                fade: resolvedFade.normalizedStops(height: Double(height)),
                pageKind: kind,
                localArtworkMidY: localMidY,
                horizontalMargin: nil,
                nativePrimarySize: nil,
                customFeather: featherSpec
            )

        case .compact:
            isDualImmersive = false
            isPortraitImmersive = false
            mode = .narrow
            let d = max(0.65, min(w / 626, h / 1382))
            scale = d
            grabber = CGRect(x: (w - 60) / 2, y: max(8, usableTop) + 12, width: 60, height: 4)
            let margin = max(24, max(safeLeft, safeRight), min(78, 0.08 * w))
            let smallSide = min(max(0.1 * w, 72), w * 0.4)
            let controlsTop = max(0, min(h * 0.7, footer - 125))
            let collapsedTop = max(usableTop, h * 0.15)
            let remainingCoverHeight: CGFloat = max(1, controlsTop - collapsedTop - metadataHeight - 16)
            let halfHeightLimit: CGFloat = h * 0.5 - margin * d
            let largeSide: CGFloat = max(1, min(w * 0.8, min(halfHeightLimit, remainingCoverHeight)))
            let side = showsLyrics ? smallSide : largeSide
            let headerTop = max(usableTop + 16, grabber.maxY + 24)
            cover = CGRect(x: showsLyrics ? margin : (w - side) / 2,
                           y: showsLyrics ? headerTop : collapsedTop, width: side, height: side)
            immersiveVisibleCover = cover
            immersiveStageFrame = cover
            let labelX = showsLyrics ? cover.maxX + 16 : w * 0.1
            let labelY = showsLyrics ? cover.midY - metadataHeight / 2 : cover.maxY + 8
            metadata = CGRect(x: labelX, y: labelY, width: max(1, w - labelX - margin), height: metadataHeight)
            titleStack = metadata
            metadataButtons = []
            progress = CGRect(x: 0.1 * w, y: controlsTop, width: 0.8 * w, height: 23 * d)
            transportWidth = 0.8 * w
            transportSpacing = min(138 * d, max(48, (transportWidth - 44) * 0.34))
            let centerY = min(footer - 22, controlsTop + h * 0.15 - 4.65 * d)
            buttonSize = min(max(44, 60 * d), max(44, 2 * (footer - centerY)))
            transportCenter = CGPoint(x: w / 2, y: centerY)
            play = CGRect(x: transportCenter.x - buttonSize / 2, y: transportCenter.y - buttonSize / 2,
                          width: buttonSize, height: buttonSize)
            previous = play.offsetBy(dx: -transportSpacing, dy: 0)
            next = play.offsetBy(dx: transportSpacing, dy: 0)
            shuffle = nil
            repeatButton = nil
            let barY = max(0, h - bottomInset - 48)
            route = CGRect(x: margin, y: barY + 3, width: 38, height: 38)
            queueButton = CGRect(x: w - margin - 38, y: barY + 3, width: 38, height: 38)
            lyricsButton = CGRect(x: queueButton.minX - 46, y: barY + 3, width: 38, height: 38)
            glyphSize = 32 * d
            volume = nil
            let ly = headerTop + smallSide
            let bottom = showsControls ? controlsTop : footer
            lyricsGuide = CGRect(x: margin, y: ly, width: max(1, w - 2 * margin), height: max(1, bottom - ly))
            lyrics = lyricsGuide
            progressTrackThickness = 7.0
            floatingActionsTrailing = max(8, (w - lyrics.maxX - 44) / 2)
            floatingActionsTop = lyrics.minY + 12

            let height = max(1, lyrics.height)
            let featherSpec = TabletViewportFeatherSpec(
                topStart: 0,
                topEnd: Double(min(height * 0.2, 64 * d)),
                bottomFade: Double(96 * d),
                alternateBottomFade: Double(132 * d),
                bottomEnd: Double(height)
            )
            let resolvedFade = featherSpec.resolve(height: Double(height), alternate: false)
            typography = TabletLyricTypography(
                density: Double(d),
                mini: false,
                anchor: 0.12,
                centersFocus: false,
                fade: resolvedFade.normalizedStops(height: Double(height)),
                pageKind: kind,
                localArtworkMidY: nil,
                horizontalMargin: nil,
                nativePrimarySize: Double(max(28, 48 * d)),
                customFeather: featherSpec
            )
        }
    }
}

struct TabletViewportFeatherSpec: Codable, Equatable, Sendable {
    let topStart: Double
    let topEnd: Double
    let bottomFade: Double
    let alternateBottomFade: Double
    let bottomEnd: Double

    func resolve(height: Double, alternate: Bool) -> LyricsBlossomViewportFeather {
        let safeHeight = max(2, height.isFinite ? height : 2)
        let clampedBottomEnd = min(safeHeight, max(1, bottomEnd.isFinite ? bottomEnd : safeHeight))
        let clampedTopStart = min(max(0, clampedBottomEnd - 1.5), max(0, topStart.isFinite ? topStart : 0))
        let maxTopEnd = max(clampedTopStart + 0.5, min(clampedBottomEnd - 1.0, clampedTopStart + safeHeight * 0.35))
        let clampedTopEnd = min(maxTopEnd, max(clampedTopStart + 0.5, topEnd.isFinite ? topEnd : clampedTopStart + 48))
        let span = max(0.5, (alternate ? alternateBottomFade : bottomFade))
        let rawBottomStart = clampedBottomEnd - min(clampedBottomEnd * 0.45, span)
        let clampedBottomStart = min(clampedBottomEnd - 0.5, max(clampedTopEnd, rawBottomStart))
        return LyricsBlossomViewportFeather(
            top: clampedTopStart ... clampedTopEnd,
            bottom: clampedBottomStart ... clampedBottomEnd
        )
    }
}

struct TabletLyricTypography: Codable, Equatable, Sendable {
    let density: Double
    let mini: Bool
    let anchor: Double
    let centersFocus: Bool
    let fade: [Double]
    var pageKind: LyricsPageKind? = nil
    var localArtworkMidY: Double? = nil
    var horizontalMargin: Double? = nil
    var nativePrimarySize: Double? = nil
    var customFeather: TabletViewportFeatherSpec? = nil

    func blossomFeather(height: Double, alternate: Bool) -> LyricsBlossomViewportFeather {
        if let customFeather { return customFeather.resolve(height: height, alternate: alternate) }
        if !centersFocus { return .narrow(height: height, coverBottom: 0) }
        let miniTop = mini ? 23 * 1.7 * density + 32 : nil
        return .wide(height: height, scale: density, alternate: alternate,
                     miniTop: miniTop, miniScale: 1.7 * density)
    }

    var primarySize: Double { nativePrimarySize ?? (48 * density * (mini ? 1.25 : 1)) }
    var visualLineLeading: Double { 10 * density }
    var paragraphGap: Double { 40 * density }

    static func maximumBlur(level: Int?) -> Double {
        6 * LyricsAnimationBlur.maximum(LyricsAnimationBlur.level(level, isPad: true)) / LyricsAnimationBlur.maximum(3)
    }

    static func blur(distance: Int, maximum: Double) -> Double {
        guard distance != 0 else { return 0 }
        let effectiveDistance = abs(distance) + (distance < 0 ? 2 : 1)
        return min(6, 1.25 * (Double(effectiveDistance) - 0.25)) * maximum / 6
    }

    func focusOffset(contentHeight: Double) -> Double { centersFocus ? contentHeight / 2 : 0 }

    func configuration(_ current: LyricsRenderConfiguration, in viewport: CGSize) -> LyricsRenderConfiguration {
        var value = current
        value.immersiveLyrics = false
        value.tabletTypography = self
        value.anchor = min(0.92, max(0.08, anchor + current.anchor - LyricsRenderConfiguration().anchor))
        value.fontSize = max(10, primarySize + current.resolvedFontSize(width: viewport.width, height: viewport.height) - 32)
        value.sizePreset = nil
        value.auxiliaryScale = LyricsRenderConfiguration.fixedAuxiliaryScale
        return value
    }

    func inset(width: CGFloat, duet: Bool, background: Bool, custom: Double?) -> CGFloat {
        if let margin = horizontalMargin {
            let baseWidth = max(1, width - CGFloat(margin) * 2)
            let visibleWidth = baseWidth * (duet ? 0.85 : 1.0)
            let available = max(1, visibleWidth - 2 * (custom.map { $0 - 20 } ?? 0))
            let localWidth = background ? available / 0.7 : available
            return (width - localWidth) / 2
        }
        let ratio = duet ? 0.80 : 0.95
        let visibleWidth = width * ratio
        let available = max(1, visibleWidth - 2 * (custom.map { $0 - 20 } ?? 0))
        let localWidth = background ? available / 0.7 : available
        return (width - localWidth) / 2
    }
}

/// Coordinates are local to the clipped lyrics viewport. A narrow native
/// canvas begins below the cover and ends above its reserved controls.
struct LyricsBlossomViewportFeather: Equatable, Sendable {
    let top: ClosedRange<Double>
    let bottom: ClosedRange<Double>

    func normalizedStops(height: Double) -> [Double] {
        let safeHeight = max(1, height)
        return [
            min(1, max(0, top.lowerBound / safeHeight)),
            min(1, max(0, top.upperBound / safeHeight)),
            min(1, max(0, bottom.lowerBound / safeHeight)),
            min(1, max(0, bottom.upperBound / safeHeight)),
        ]
    }

    static func wide(height: Double, scale: Double, alternate: Bool,
                     miniTop: Double? = nil, miniScale: Double = 1) -> Self {
        let top = miniTop ?? 60 * scale
        return .init(top: top...(top + (miniTop == nil ? 50 * scale : 60 * miniScale)),
                     bottom: (height - (alternate ? 270 : 170) * scale)...(height - 70 * scale))
    }

    static func narrow(height: Double, coverBottom: Double, reserve: Double = 0, scale: Double = 1) -> Self {
        .init(top: coverBottom...(coverBottom + 100 * scale),
              bottom: (height - reserve - 150 * scale)...(height - reserve))
    }
}
