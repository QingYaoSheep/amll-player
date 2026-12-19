import SwiftUI

/// Content metrics belong to browsing, never to the lyric renderer.
enum MusicCatalogLayout {
    static let maximumWidth: CGFloat = 1120
    static func cardWidth(in width: CGFloat, largeText: Bool) -> CGFloat {
        let available = max(1, min(maximumWidth, width) - MusicProductStyle.pageInset * 2)
        return min(largeText ? 280 : 224, max(largeText ? 200 : 145, available * (largeText ? 0.72 : 0.45)))
    }
    static func columns(in width: CGFloat, largeText: Bool) -> Int {
        max(1, Int((max(1, width) + 12) / ((largeText ? 240 : 160) + 12)))
    }
}

enum MusicArtworkColorSampler {
    static func averageColor(of image: CGImage) -> Color? {
        var bytes = [UInt8](repeating: 0, count: 4)
        return bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: buffer.baseAddress,
                    width: 1,
                    height: 1,
                    bitsPerComponent: 8,
                    bytesPerRow: 4,
                    space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            guard buffer[3] > 0 else { return nil }
            return Color(red: Double(buffer[0]) / 255, green: Double(buffer[1]) / 255, blue: Double(buffer[2]) / 255)
        }
    }
}

struct MusicLiquidGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay { border }
        } else if #available(iOS 26.0, *) {
            Group {
                if let tint {
                    content.glassEffect(.regular.tint(tint).interactive(interactive && !reduceMotion), in: shape)
                } else {
                    content.glassEffect(.regular.interactive(interactive && !reduceMotion), in: shape)
                }
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(0.38), lineWidth: 1)
                } else {
                    specularRim
                }
            }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint {
                            shape.fill(tint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        }
                    }
                }
                .overlay { specularRim }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.08), radius: 10, y: 4)
        }
    }

    private var specularRim: some View {
        shape.strokeBorder(
            LinearGradient(
                colors: colorScheme == .dark
                    ? [.white.opacity(0.22), .white.opacity(0.06)]
                    : [.white.opacity(0.75), .black.opacity(0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            lineWidth: 0.5
        )
    }

    private var border: some View {
        shape.strokeBorder(
            contrast == .increased ? Color.primary.opacity(0.35) : Color.primary.opacity(0.09),
            lineWidth: contrast == .increased ? 1 : 0.5
        )
    }
}

extension View {
    func musicLiquidGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(MusicLiquidGlassSurface(shape: shape, interactive: interactive, tint: tint))
    }
}

enum MusicProductMotion {
    static let feedback = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
    static let change = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
}

enum MusicCatalogText {
    /// Service descriptions are text, never rendered HTML or executable content.
    static func description(_ source: String?) -> String? {
        guard var text = source else { return nil }
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>|</p\s*>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        for (entity, value) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// Touch-down feedback is local to the pressed item; lists never animate in a loop.
struct MusicContentButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(MusicProductMotion.feedback, value: configuration.isPressed)
    }
}

struct MusicFilterPill: View {
    let title: String
    var symbol: String? = nil
    let selected: Bool
    var selectionNamespace: Namespace.ID? = nil
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            AppHaptics.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(selected ? .white : .primary)
            .background {
                if selected {
                    if let selectionNamespace, !reduceMotion {
                        Capsule().fill(MusicProductStyle.filledAccent)
                            .matchedGeometryEffect(id: "selectedCategory", in: selectionNamespace)
                    } else {
                        Capsule().fill(MusicProductStyle.filledAccent)
                    }
                } else {
                    Color.clear.musicLiquidGlass(in: Capsule(), interactive: true)
                }
            }
            .shadow(color: selected ? MusicProductStyle.filledAccent.opacity(0.28) : .clear, radius: 8, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(MusicContentButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MusicArtworkPlaySurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(uiColor: .secondarySystemBackground), in: Circle())
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(.regularMaterial, in: Circle())
        }
    }
}

struct MusicDetailDescription: View {
    let text: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : 3).fixedSize(horizontal: false, vertical: true)
            // Character counts cannot predict wrapping with Dynamic Type.
            Button(expanded ? "收起介绍" : "显示完整介绍") {
                withAnimation(reduceMotion ? nil : SettingsMotion.disclosure) {
                    expanded.toggle()
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(MusicProductStyle.accent)
            .frame(minHeight: 44)
            .buttonStyle(MusicContentButtonStyle())
            .accessibilityIdentifier("catalogExpandDescription")
        }
    }
}

struct MusicCatalogGrid: View {
    @Bindable var model: AppModel
    let rows: [MusicCatalogRow]
    var onSelect: (() -> Void)? = nil
    var libraryShelf = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 320
    var body: some View {
        let adaptiveCount = MusicCatalogLayout.columns(in: width, largeText: typeSize.isAccessibilitySize)
        let count = libraryShelf && !typeSize.isAccessibilitySize ? max(2, adaptiveCount) : adaptiveCount
        let edge = max(1, (width - CGFloat(count - 1) * 12) / CGFloat(count))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count),
                  alignment: .leading, spacing: 24) {
            ForEach(rows) { row in
                MusicCatalogCard(model: model, row: row, width: edge, onSelect: onSelect, libraryShelf: libraryShelf)
            }
        }
        .scrollTargetLayout()
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { measured in
            if measured > 0, abs(width - measured) > 0.5 { width = measured }
        }
    }
}
