import CoreGraphics
import Foundation

/// Semantic reconstruction of iOS 27.0 (24A437) `PageKind` (`69e938`–`69ea0c`, `289448`).
enum LyricsPageKind: Int, Codable, Equatable, Sendable {
    case compact = 0
    case compactExtended = 1
    case regular = 2
    case regularExtended = 3

    static func resolve(_ size: CGSize) -> Self {
        let w = max(1, size.width)
        let h = max(1, size.height)
        let r = w / h
        if w >= 852 && h <= 600 && r >= 2 { return .compactExtended }
        if r >= 1.25 { return h >= 669 ? .regularExtended : .compactExtended }
        return h >= w && w > 600 && h >= 1000 ? .regular : .compact
    }

    func alignsToArtwork(container: CGSize) -> Bool {
        self == .regularExtended ||
            (self == .compactExtended && (container.width > 800 ||
                (container.width / max(1, container.height) >= 2 && container.height <= 600)))
    }

    /// Baseline selected row top relative to the clipped lyrics viewport.
    /// Excludes scroll clamping, transient animation offsets, and alternate/static modes.
    func rowTop(container: CGSize, viewportHeight: CGFloat, ascent: CGFloat,
                localArtwork: CGRect, rowHeight: CGFloat) -> CGFloat {
        if alignsToArtwork(container: container) {
            return max(0, localArtwork.midY - rowHeight / 2)
        }
        return viewportHeight * (self == .compact ? 0.12 : 0.20) - ascent
    }

    func rowXAndWidth(viewWidth: CGFloat, left: CGFloat, right: CGFloat,
                      reducedWidth: Bool, alignment: Int) -> (CGFloat, CGFloat) {
        let available = viewWidth - left - right
        let w = reducedWidth ? available * 0.85 : available
        let shift: CGFloat = alignment == 2 ? 1 : (alignment == 1 ? 0.5 : 0)
        return (left + (available - w) * shift, w)
    }
}

/// Non-immersive selected-line anchor mode for `AMLLFrameEngine`.
enum LyricsPageAnchorMode: Codable, Equatable, Sendable {
    case compact(viewportTopInset: Double)
    case regular
    case artworkCenter(localMidY: Double)
}

/// Semantic reconstruction of iOS 27.0 (24A437) `PadLyricsLayout` (`5c4cb4`, `1a27a8`–`1a805c`).
struct AppleMusicPadLyricsLayout: Equatable, Sendable {
    enum Correction: String, Equatable, Sendable {
        case short, normal, tall
    }

    /// Insets and edge coordinates are independent. `edgeTop`/`edgeBottom`/`edgeStartY`
    /// correspond to host `d04b98.minY`, `d04ba8.maxY`, and `d04ba0.minY` respectively.
    struct Inputs: Equatable, Sendable {
        let size: CGSize
        let safeLeft: CGFloat
        let safeRight: CGFloat
        let edgeTop: CGFloat
        let edgeBottom: CGFloat
        let edgeStartY: CGFloat
        let titleHeight: CGFloat
        let timeHeight: CGFloat
        let volumeHeight: CGFloat
        let volumeLocalTrackY: CGFloat
        /// Local track/guide extent for the tall-space branch.
        let timeGuideMaxY: CGFloat
        let routeSize: CGSize
        var metadataButtonCount = 0
        var controlsHidden = false
        var accessibilitySize = false
        var collapsedExtended = false
        var splitView = true
        var showsLyrics = true
        var rtl = false
        var attributionExtra: CGFloat = 0
    }

    struct Output: Equatable, Sendable {
        let type: LyricsPageKind
        let correction: Correction
        let content: CGRect
        let grabber: CGRect
        let artwork: CGRect
        let titleRegion: CGRect
        let timeControl: CGRect
        let volume: CGRect
        let titleStack: CGRect
        let metadataButtons: [CGRect]
        let previous: CGRect
        let play: CGRect
        let next: CGRect
        let shuffle: CGRect
        let repeatButton: CGRect
        let lyricsButton: CGRect
        let queueButton: CGRect
        let route: CGRect
        let guide: CGRect
        let lyrics: CGRect
    }

    static func resolve(_ p: Inputs) -> Output {
        let type = LyricsPageKind.resolve(p.size)
        precondition(type == .regular || type == .regularExtended)
        let dual = type == .regularExtended
        let W = p.size.width
        let H = p.size.height
        let side: CGFloat = dual ? 52 : 78
        let left = max(side, p.safeLeft)
        let right = max(side, p.safeRight)
        let top = max(8, p.edgeTop)
        let bottom = max(8, H - p.edgeBottom)
        let grab = CGRect(x: (W - 60) / 2, y: top + 12, width: 60, height: 4)
        let y = max(p.edgeStartY, grab.maxY + (dual ? 16 : 36))
        let area = CGRect(x: left, y: y, width: max(1, W - left - right), height: max(1, H - bottom - y))
        let laneWidth = dual ? max(1, area.width - (W - grab.minX)) : area.width
        let effectiveSplitView = p.splitView && p.showsLyrics
        let laneX = dual && effectiveSplitView ? area.minX : (W - laneWidth) / 2
        let mid = laneX + laneWidth / 2
        let bottomY = area.maxY - 14 - 38
        let buttonX = dual ? area.maxX - 38 : mid + 133 - 38
        let lyricsX = dual ? buttonX - 16 - 38 : mid - 133
        func square(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: size, height: size)
        }
        let routeX = dual ? area.minX : mid - p.routeSize.width / 2
        let route = CGRect(x: routeX, y: bottomY + 19 - p.routeSize.height / 2,
                           width: p.routeSize.width, height: p.routeSize.height)
        let vol = CGRect(x: laneX, y: bottomY - (dual ? 32 : 50) - p.volumeLocalTrackY,
                         width: laneWidth, height: p.volumeHeight)
        let volumeTop = vol.midY - 3.5
        let minH: CGFloat = dual ? 110 : 130
        let maxH: CGFloat = dual ? 140 : 200
        let gap: CGFloat = dual ? 25 : 32
        var art = square(laneX, y, laneWidth)
        var timeTrack = art.maxY + 44 + p.titleHeight + gap
        let space = volumeTop - timeTrack - 7
        let correction: Correction
        if space < minH {
            correction = .short
            timeTrack -= minH - space
            let shrink = max(0, art.maxY + p.titleHeight + 35 - timeTrack)
            let shrunkSide = max(1, laneWidth - shrink)
            art = square(laneX + shrink / 2, y, shrunkSide)
        } else if space > maxH {
            correction = .tall
            timeTrack = volumeTop - maxH - p.timeGuideMaxY + 10
            art.origin.y = y + (timeTrack - gap - p.titleHeight - y - art.height) / 2
        } else {
            correction = .normal
        }
        let time = CGRect(x: laneX, y: timeTrack - 10, width: laneWidth, height: p.timeHeight)
        let playY = (timeTrack + 7 + volumeTop) / 2
        let s: CGFloat = p.accessibilitySize ? 50 : 40
        let play = square(mid - s / 2, playY - s / 2, s)
        let prev = square(play.minX - 66 - s, play.minY, s)
        let next = square(play.maxX + 66, play.minY, s)
        let shuffle = square(prev.minX - 41 - 32, playY - 16, 32)
        let repeatButton = square(next.maxX + 41, playY - 16, 32)
        let titleY: CGFloat
        if p.attributionExtra > 0 || space < minH {
            titleY = (art.maxY + timeTrack - p.titleHeight + p.attributionExtra) / 2
        } else if space > maxH {
            titleY = timeTrack - gap - p.titleHeight
        } else {
            titleY = art.maxY + 44
        }
        var title = CGRect(x: laneX, y: titleY, width: laneWidth, height: p.titleHeight)
        var guide: CGRect
        if dual {
            guide = CGRect(x: grab.minX, y: y + 17, width: max(1, W - grab.minX - right),
                           height: max(1, bottomY + 38 - y - 17))
        } else {
            let guideTop = y + (p.collapsedExtended ? 0 : 72)
            guide = CGRect(x: 0, y: guideTop, width: W,
                           height: max(1, (p.controlsHidden ? H : timeTrack) - guideTop))
            if p.showsLyrics {
                art = square(left, y, 72)
                title = CGRect(x: art.maxX, y: art.midY + (p.attributionExtra - p.titleHeight) / 2,
                               width: max(1, area.width - 72), height: p.titleHeight)
            }
        }
        func reflect(_ r: CGRect) -> CGRect {
            p.rtl ? CGRect(x: W - r.maxX, y: r.minY, width: r.width, height: r.height) : r
        }
        let n = p.metadataButtonCount
        precondition((0 ... 3).contains(n))
        let fade: CGFloat = dual ? 24 : 0
        let occupied = n > 0 ? CGFloat(48 * n - 16 + 4) : 0
        let stack = CGRect(x: title.minX - fade, y: title.minY,
                           width: max(1, title.width - occupied + fade), height: title.height)
        let buttons = (0 ..< n).map { i in
            reflect(square(title.maxX - 32 - CGFloat(48 * i), title.midY - 16, 32))
        }
        let g = reflect(guide)
        return Output(
            type: type,
            correction: correction,
            content: area,
            grabber: grab,
            artwork: reflect(art),
            titleRegion: reflect(title),
            timeControl: reflect(time),
            volume: reflect(vol),
            titleStack: reflect(stack),
            metadataButtons: buttons,
            previous: prev,
            play: play,
            next: next,
            shuffle: shuffle,
            repeatButton: repeatButton,
            lyricsButton: square(lyricsX, bottomY, 38),
            queueButton: square(buttonX, bottomY, 38),
            route: route,
            guide: g,
            lyrics: g.insetBy(dx: dual ? -8 : 0, dy: 0)
        )
    }
}
