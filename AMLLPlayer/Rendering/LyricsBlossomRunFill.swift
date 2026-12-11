import Foundation

/// Family-2 captures draw a uniform base and one transparent-ended highlight.
/// Row opacity is applied by the parent; glyph coverage participates in each pass.
struct LyricsBlossomRunFill {
    struct Ink: Equatable {
        let gray: Float
        let alpha: Float
    }

    /// A paint is either uniform or the two stops of one shader. Float math
    /// keeps the comparison at the source's two-alpha-step boundary.
    struct Paint: Equatable {
        let front: Ink
        let back: Ink
        let gradient: Bool

        init(front: Double, back: Double, brightness: Double, forced: Bool = false) {
            let rawFront = Float(front), rawBack = Float(back), gain = Float(brightness)
            let a = min(1, max(0, rawFront)), b = min(1, max(0, rawBack))
            gradient = forced || abs(rawFront - rawBack) >= Float(0.007843138)
            if !gradient {
                self.back = gain > Float(1.001) ? .init(gray: gain * b, alpha: 1) : .init(gray: 1, alpha: b)
                self.front = self.back
            } else if gain <= Float(1.001) {
                self.front = .init(gray: 1, alpha: a)
                self.back = .init(gray: 1, alpha: b)
            } else if forced {
                self.front = .init(gray: gain, alpha: a)
                self.back = .init(gray: gain, alpha: 0)
            } else {
                self.front = .init(gray: gain * a, alpha: 1)
                self.back = .init(gray: b, alpha: 1)
            }
        }
    }

    let base: Double
    let overlay: Double

    init(base: Double, front: Double, cutsOverlay: Bool = false) {
        self.base = min(1, max(0, base))
        overlay = cutsOverlay ? 0 : min(1, max(0, front))
    }

    init(bright: Double, dark: Double, cutsOverlay: Bool = false) {
        // Resolve the existing normalized focus channels into the two passes.
        // At rest bright == dark, so there is only the uniform native text.
        let focus = min(1, max(0, (bright - dark) / (1 - 0.3 / 0.85)))
        base = min(1, max(0, dark * (1 - 0.15 * focus)))
        overlay = cutsOverlay ? 0 : 0.85 * focus
    }

}

extension AMLLFrameState.Row {
    func blossomFill(dark: Double? = nil, cutsOverlay: Bool = false) -> LyricsBlossomRunFill {
        if let blossomInk {
            return .init(base: blossomInk.base, front: blossomInk.front, cutsOverlay: cutsOverlay)
        }
        return .init(bright: brightAlpha, dark: dark ?? darkAlpha, cutsOverlay: cutsOverlay)
    }
}
