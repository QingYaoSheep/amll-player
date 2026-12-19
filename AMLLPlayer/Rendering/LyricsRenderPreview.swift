import SwiftUI

struct AlbumArtworkBackground: View {
    let url: URL?
    let blur: Double
    var previewImage: Image?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(white: 0.08)
                if !reduceTransparency {
                    if let previewImage {
                        filled(previewImage, size: geometry.size)
                    } else {
                        PlaybackArtworkImage(url: url) { image in filled(image, size: geometry.size) }
                            placeholder: { Color(white: 0.08) }
                            .id(url)
                    }
                    Color.black.opacity(0.48)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func filled(_ image: Image, size: CGSize) -> some View {
        image.resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped().blur(radius: blur, opaque: true)
    }
}

#if DEBUG
    import Darwin
    import Foundation

    struct LyricsRenderPreview: View {
        @State private var configuration = LyricsRenderConfiguration()
        @State private var position = 0.0
        @State private var playing = false
        @State private var anchor = ProcessInfo.processInfo.systemUptime
        @State private var resume = 0
        @State private var browsing = false
        @State private var renderer: LyricsRenderView?
        @State private var nativeRenderer: AMLLNativeCanvas?
        @State private var lineTiming = false
        @State private var targetFPS = 60
        @State private var exportURL: URL?
        @State private var performanceURL: URL?
        @State private var recordPerformance = false
        @State private var visible = false
        @State private var sourcePort = false
        @State private var sharedReference: AMLLSharedReference?
        @State private var referenceError: String?
        @State private var seekRevision = 0
        @State private var showHDRProbe = false
        @State private var hdrProbeTime = 0.0
        @State private var hdrProbeEnabled = false
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.scenePhase) private var scenePhase
        var body: some View {
            VStack {
                NavigationLink("确定性场景回放（独立时钟）") { AMLLReplayPreview() }
                DisclosureGroup("HDR 浮点字形验证（非生产渲染器）", isExpanded: $showHDRProbe) {
                    if showHDRProbe {
                        LyricsHDRProbe(time: hdrProbeTime, enabled: hdrProbeEnabled && !reduceTransparency)
                            .frame(height: 100)
                            .blendMode(reduceTransparency ? .normal : .plusLighter)
                        Slider(value: $hdrProbeTime, in: 0 ... 5).accessibilityLabel("HDR 字形验证时间")
                        Toggle("请求扩展亮度（目标 2 倍）", isOn: $hdrProbeEnabled)
                        Text("使用当前屏幕 EDR 余量；静态验证不会替代完整歌词动画与真机签收。")
                            .font(.caption)
                    }
                }
                Toggle("AMLL source port · validation", isOn: $sourcePort)
                Button(sharedReference == nil ? "载入浏览器共享歌词" : "恢复复杂文字夹具") {
                    if sharedReference != nil {
                        sharedReference = nil; referenceError = nil
                    } else {
                        do {
                            let reference = try AMLLSharedReference.load()
                            sharedReference = reference
                            configuration.fontSize = reference.fontSize
                            configuration.sizePreset = nil
                            configuration.anchor = reference.anchor
                            position = 1; playing = false; seekRevision += 1
                            referenceError = nil
                        } catch { referenceError = "共享夹具读取失败：\(error.localizedDescription)" }
                    }
                }
                if let referenceError {
                    Text(referenceError).foregroundStyle(.red)
                }
                if sourcePort {
                    AMLLNativeLyricsView(document: previewDocument,
                                         configuration: configuration,
                                         input: .init(position: currentPosition(), playing: playing, seekRevision: seekRevision),
                                         position: currentPosition, interaction: { event in
                                             if case let .seek(lineID) = event,
                                                let line = previewDocument.lines.first(where: { $0.id == lineID })
                                             {
                                                 position = line.start; anchor = ProcessInfo.processInfo.systemUptime; seekRevision += 1
                                             }
                                         }, active: visible && scenePhase == .active, targetFPS: targetFPS,
                                         resumeToken: resume, created: {
                                             nativeRenderer = $0
                                             $0.performanceRecordingEnabled = recordPerformance
                                         }, browsing: { browsing = $0 })
                } else {
                    PreviewRenderer(configuration: configuration, document: previewDocument,
                                    position: currentPosition, playing: playing, active: visible && scenePhase == .active,
                                    targetFPS: targetFPS,
                                    resume: resume, browsing: { browsing = $0 }, seek: { position = $0; anchor = ProcessInfo.processInfo.systemUptime },
                                    created: { renderer = $0 })
                }
                Button("render.returnCurrent") { resume += 1 }
                    .frame(height: 44).opacity(browsing ? 1 : 0).disabled(!browsing).accessibilityHidden(!browsing)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(String(format: "%.0f FPS · %.2f ms · %d rows · %d layouts · %.1f MB",
                                sourcePort ? nativeRenderer?.measuredFPS ?? 0 : renderer?.measuredFPS ?? 0,
                                sourcePort ? nativeRenderer?.frameMilliseconds ?? 0 : renderer?.frameMilliseconds ?? 0,
                                sourcePort ? nativeRenderer?.visibleRowCount ?? 0 : renderer?.visibleRowCount ?? 0,
                                sourcePort ? nativeRenderer?.cachedLayoutCount ?? 0 : renderer?.cachedLayoutCount ?? 0, memoryMB()))
                        .font(.caption.monospaced()).accessibilityIdentifier("renderMetrics")
                }
                Slider(value: Binding(get: { currentPosition() }, set: { position = $0; anchor = ProcessInfo.processInfo.systemUptime; seekRevision += 1 }), in: 0 ... 1800)
                    .accessibilityLabel(Text("render.progress"))
                HStack {
                    Button(playing ? "player.pause" : "player.play") { position = currentPosition(); anchor = ProcessInfo.processInfo.systemUptime; playing.toggle() }
                    Button("render.restart") { position = 0; anchor = ProcessInfo.processInfo.systemUptime; resume += 1; seekRevision += 1 }
                    Toggle("render.translation", isOn: $configuration.translation)
                }
                HStack {
                    Button("render.stepBackward", systemImage: "backward.frame") { step(by: -1) }.labelStyle(.iconOnly)
                    Picker("render.frameRate", selection: $targetFPS) {
                        Text("60 Hz").tag(60)
                        Text("120 Hz").tag(120)
                    }
                    .pickerStyle(.segmented)
                    Button("render.stepForward", systemImage: "forward.frame") { step(by: 1) }.labelStyle(.iconOnly)
                }
                HStack {
                    Button("render.exportMotion") { exportURL = exportMotionTrack() }.disabled(!sourcePort)
                    if let exportURL {
                        ShareLink(item: exportURL) { Label("render.shareMotion", systemImage: "square.and.arrow.up") }
                    }
                }
                if sourcePort {
                    Toggle("记录原生帧耗时", isOn: $recordPerformance)
                        .onChange(of: recordPerformance) { _, enabled in
                            nativeRenderer?.performanceRecordingEnabled = enabled
                            performanceURL = nil
                        }
                    let performance = nativeRenderer?.performanceSummary
                    Text(String(format: "CPU P50 %.2f · P95 %.2f · P99 %.2f ms · 长帧 %d · 缓存 %.1f MiB",
                                performance?.cpu.p50 ?? 0, performance?.cpu.p95 ?? 0,
                                performance?.cpu.p99 ?? 0, performance?.longFrames ?? 0,
                                Double(performance?.peakCacheBytes ?? 0) / 1_048_576))
                        .font(.caption.monospaced())
                    Button("导出分段性能轨迹") {
                        guard let data = nativeRenderer?.exportPerformanceSamples() else { return }
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("amll-frame-performance.json")
                        try? data.write(to: url, options: .atomic)
                        performanceURL = url
                    }
                    if let performanceURL { ShareLink("分享性能轨迹", item: performanceURL) }
                }
                Slider(value: $configuration.fontSize, in: 24 ... 52).accessibilityLabel(Text("render.fontSize"))
                Toggle("render.preview.line", isOn: $lineTiming)
                Slider(value: $configuration.backgroundBlur, in: 0 ... 80).accessibilityLabel(Text("render.backgroundBlur"))
            }
            .padding().background {
                AlbumArtworkBackground(url: nil, blur: configuration.backgroundBlur, previewImage: Image(uiImage: LyricsRenderFixture.cover))
            }.foregroundStyle(.white)
            .navigationTitle("render.debug")
            .onAppear { visible = true }
            .onDisappear { position = currentPosition(); playing = false; visible = false; renderer?.stop(); nativeRenderer?.stop() }
            .onChange(of: sourcePort) { _, _ in exportURL = nil; browsing = false }
            .onChange(of: scenePhase) {
                _, phase in if phase != .active {
                    position = currentPosition(); playing = false
                }
            }
        }

        private func currentPosition() -> Double {
            min(1800, position + (playing ? ProcessInfo.processInfo.systemUptime - anchor : 0))
        }

        private var previewDocument: LyricsDocument {
            var document = sharedReference?.document ?? LyricsRenderFixture.document
            if lineTiming {
                document.lines = document.lines.map { line in
                    var line = line; line.words = []; line.precision = .line; return line
                }
            }
            return document
        }

        private func step(by frames: Int) {
            position = min(1800, max(0, currentPosition() + Double(frames) / Double(targetFPS)))
            anchor = ProcessInfo.processInfo.systemUptime
            playing = false
            seekRevision += 1
        }

        private func exportMotionTrack() -> URL? {
            guard sourcePort, let data = nativeRenderer?.exportMotionTrace(fps: targetFPS) else { return nil }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("amll-motion-track.json")
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }

        private func memoryMB() -> Double {
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
            }
            return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
        }
    }

    private struct PreviewRenderer: UIViewRepresentable {
        let configuration: LyricsRenderConfiguration
        let document: LyricsDocument
        let position: () -> Double
        let playing: Bool
        let active: Bool
        let targetFPS: Int
        let resume: Int
        let browsing: (Bool) -> Void
        let seek: (Double) -> Void
        let created: (LyricsRenderView) -> Void
        func makeUIView(context _: Context) -> LyricsRenderView {
            let view = LyricsRenderView()
            DispatchQueue.main.async { created(view) }
            return view
        }

        func updateUIView(_ view: LyricsRenderView, context _: Context) {
            view.position = position; view.browsing = browsing; view.seek = seek
            view.maximumFrameRateOverride = targetFPS
            view.update(document: document, configuration: configuration, offset: 0, duration: 1800,
                        playing: playing, active: active, canSeek: true, reduceMotion: UIAccessibility.isReduceMotionEnabled, resumeToken: resume)
        }

        static func dismantleUIView(_ uiView: LyricsRenderView, coordinator _: ()) {
            uiView.stop()
        }
    }

    enum LyricsRenderFixture {
        static let cover = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { context in
            UIColor(red: 0.12, green: 0.24, blue: 0.54, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            UIColor(red: 0.87, green: 0.42, blue: 0.23, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 90, y: -50, width: 220, height: 240))
            UIColor(red: 0.52, green: 0.17, blue: 0.4, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: -70, y: 130, width: 290, height: 180))
        }

        static var lineDocument: LyricsDocument {
            var result = document
            result.lines = result.lines.map { line in
                var line = line; line.words = []; line.precision = .line; return line
            }
            return result
        }

        static let document: LyricsDocument = {
            var lines: [LyricLine] = []
            let samples = ["原生歌词，跟随每一个字。", "A long note held across the light", "こんにちは 世界", "مرحبا بالعالم", "e\u{301} 👩🏽‍🚀 family 👨‍👩‍👧‍👦"]
            for index in 0 ..< 300 {
                let text = samples[index % samples.count]
                let start = Double(index * 6 + 5)
                let characters = Array(text)
                let words = characters.enumerated().map { offset, value in
                    LyricWord(text: String(value), start: start + Double(offset) * 4 / Double(characters.count),
                              end: start + Double(offset + 1) * 4 / Double(characters.count))
                }
                lines.append(LyricLine(id: "preview-\(index)", text: text, start: start, end: start + 4, words: words,
                                       translation: "Synthetic translation \(index)", romanization: "rōmaji / transliteration", isDuet: index % 3 == 1,
                                       isRTL: index % 5 == 3, precision: .word))
                if index % 6 == 2 {
                    lines.append(LyricLine(id: "back-\(index)", text: "(Background)", start: start + 1, end: start + 3, isBackground: true))
                }
            }
            return LyricsDocument(candidate: .init(source: .apple, sourceID: "render-fixture", title: "Native render fixture", artists: ["AMLL"]),
                                  lines: lines, language: "mul", selectionReason: "Synthetic Debug fixture")
        }()
    }
#endif
