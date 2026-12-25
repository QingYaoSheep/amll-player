import SwiftUI
import WebKit

struct AppleMusicWebLoginSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var statusText = String(localized: "请在下方登录你的 Apple Music 网页账号，完成后将自动保存并解锁云资料库与逐字歌词。")
    @State private var errorText: String?
    @State private var isValidating = false
    @State private var reloadTrigger = 0
    @State private var extractTrigger = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if isValidating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "person.badge.key.fill")
                                .foregroundStyle(MusicProductStyle.accent)
                                .accessibilityHidden(true)
                        }
                        Text(statusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let errorText, !errorText.isEmpty {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(uiColor: .secondarySystemGroupedBackground))

                Divider()

                AppleMusicLoginWebView(
                    reloadTrigger: reloadTrigger,
                    extractTrigger: extractTrigger,
                    onTokenDetected: { token in
                        guard !isValidating else { return }
                        await handleToken(token)
                    },
                    onManualExtractMissing: {
                        if !isValidating {
                            errorText = String(localized: "暂未检测到登录令牌，请先完成 Apple Music 登录。")
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("网页登录 Apple Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isValidating)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        errorText = nil
                        reloadTrigger &+= 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新网页")
                    .disabled(isValidating)

                    Button("提取登录") {
                        errorText = nil
                        extractTrigger &+= 1
                    }
                    .disabled(isValidating)
                }
            }
        }
        .tint(MusicProductStyle.accent)
    }

    private func handleToken(_ token: String) async {
        isValidating = true
        errorText = nil
        statusText = String(localized: "检测到登录状态，正在验证 Apple Music 网页账号…")
        defer { isValidating = false }
        do {
            try await model.saveAndVerifyAppleMusicWebToken(token)
            AppHaptics.shared.play(.success)
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            errorText = error.localizedDescription
            statusText = String(localized: "验证未通过，请确认已成功登录并订阅 Apple Music 后重试。")
        }
    }
}

private struct AppleMusicLoginWebView: UIViewRepresentable {
    let reloadTrigger: Int
    let extractTrigger: Int
    let onTokenDetected: @MainActor (String) async -> Void
    let onManualExtractMissing: @MainActor () -> Void

    static let loginURL = URL(string: "https://music.apple.com/login")!

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onTokenDetected: onTokenDetected,
            onManualExtractMissing: onManualExtractMissing
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: Self.loginURL))

        context.coordinator.startPolling(webView: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onTokenDetected = onTokenDetected
        context.coordinator.onManualExtractMissing = onManualExtractMissing
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            uiView.reload()
        }
        if context.coordinator.lastExtractTrigger != extractTrigger {
            context.coordinator.lastExtractTrigger = extractTrigger
            context.coordinator.checkCookies(in: uiView, manual: true)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onTokenDetected: @MainActor (String) async -> Void
        var onManualExtractMissing: @MainActor () -> Void
        var lastReloadTrigger = 0
        var lastExtractTrigger = 0
        private var pollTask: Task<Void, Never>?
        private var activePopup: WKWebView?
        private var submittedTokens = Set<String>()
        private var validating = false

        init(
            onTokenDetected: @escaping @MainActor (String) async -> Void,
            onManualExtractMissing: @escaping @MainActor () -> Void
        ) {
            self.onTokenDetected = onTokenDetected
            self.onManualExtractMissing = onManualExtractMissing
        }

        func startPolling(webView: WKWebView) {
            pollTask?.cancel()
            pollTask = Task { @MainActor [weak self, weak webView] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(1200))
                    } catch {
                        return
                    }
                    guard let self, let webView, !Task.isCancelled else { return }
                    self.checkCookies(in: webView, manual: false)
                }
            }
        }

        func stopPolling() {
            pollTask?.cancel()
            pollTask = nil
            activePopup?.removeFromSuperview()
            activePopup = nil
        }

        func checkCookies(in webView: WKWebView, manual: Bool) {
            guard !validating else { return }
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            Task { @MainActor [weak self] in
                let cookies = await cookieStore.allCookies()
                guard let self, !self.validating else { return }
                let token = Self.extractMediaUserToken(from: cookies)
                guard let token else {
                    if manual {
                        self.onManualExtractMissing()
                    }
                    return
                }
                if !manual, self.submittedTokens.contains(token) {
                    return
                }
                self.validating = true
                self.submittedTokens.insert(token)
                await self.onTokenDetected(token)
                self.validating = false
                if manual {
                    self.submittedTokens.remove(token)
                }
            }
        }

        nonisolated static func extractMediaUserToken(from cookies: [HTTPCookie]) -> String? {
            for cookie in cookies {
                let domain = cookie.domain.lowercased()
                guard domain.contains("apple.com") else { continue }
                guard cookie.name.lowercased() == "media-user-token" else { continue }
                let raw = cookie.value.trimmingCharacters(in: .whitespacesAndNewlines)
                let decoded = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !decoded.isEmpty, !decoded.contains(";") else { continue }
                return decoded
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            checkCookies(in: webView, manual: false)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures _: WKWindowFeatures
        ) -> WKWebView? {
            guard navigationAction.targetFrame == nil else { return nil }
            let popup = WKWebView(frame: webView.bounds, configuration: configuration)
            popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            popup.navigationDelegate = self
            popup.uiDelegate = self
            webView.addSubview(popup)
            activePopup?.removeFromSuperview()
            activePopup = popup
            if let url = navigationAction.request.url {
                popup.load(URLRequest(url: url))
            }
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            if webView === activePopup {
                activePopup?.removeFromSuperview()
                activePopup = nil
            }
        }
    }
}

/// Dismissible Liquid Glass card nudging users in `.webAlternative` mode to
/// sign into their Apple Music web account to unlock cloud library,
/// recommendations, favorites, and word-by-word lyrics.
struct AppleMusicWebUpgradeBanner: View {
    @Bindable var model: AppModel
    @AppStorage("appleMusic.webBannerDismissed.v1") private var dismissed = false
    @State private var showingLogin = false

    private var shouldShow: Bool {
        model.selectedMusicService == .appleMusic
            && model.appleMusicState.connected
            && model.appleMusicState.mode == .webAlternative
            && !model.appleMusicState.webAccountAuthenticated
            && !dismissed
    }

    var body: some View {
        if shouldShow {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MusicProductStyle.accent)
                    .frame(width: 32, height: 32)
                    .background(MusicProductStyle.accent.opacity(0.16), in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Text("登录 Apple 网页账号，解锁完整体验")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("一次登录即可同步云端资料库、推荐、收藏，并同时启用 Apple Music 逐字歌词。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        AppHaptics.shared.play(.controlTap)
                        showingLogin = true
                    } label: {
                        Text("网页登录")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(MusicProductStyle.filledAccent, in: Capsule())
                    }
                    .buttonStyle(MusicTactilePressStyle(pressedScale: 0.96))
                    .padding(.top, 2)
                }

                Spacer(minLength: 4)

                Button {
                    AppHaptics.shared.play(.selection)
                    dismissed = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
            .padding(14)
            .musicLiquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .sheet(isPresented: $showingLogin) {
                AppleMusicWebLoginSheet(model: model)
            }
            .accessibilityIdentifier("appleMusicWebUpgradeBanner")
        }
    }
}
