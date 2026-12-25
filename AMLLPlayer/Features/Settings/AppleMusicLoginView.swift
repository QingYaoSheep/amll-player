import SwiftUI
import UIKit

struct AppleMusicLoginView: View {
    @Bindable var model: AppModel
    @State private var operation: Operation?
    @State private var showingWebLogin = false
    @State private var manualMediaToken = ""
    @State private var webFeedback: String?
    @State private var webError: String?
    @State private var isValidatingWebToken = false
    @State private var customStorefront = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Operation { case connect, refresh, switchMode, logoutWeb }
    private static let presetStorefronts = ["cn", "us", "jp", "hk", "tw", "gb"]

    var body: some View {
        SettingsPage {
            SettingsAccountHeader(service: .appleMusic, status: status, connected: state.connected)

            SettingsSection(
                "连接模式",
                footer: "免会员模式使用系统播放器与 Apple Music 网页接口，无需 Apple 开发者会员；官方 MusicKit 模式需使用已启用 MusicKit 的签名证书。"
            ) {
                SettingsGroup {
                    Picker("连接模式", selection: modeBinding) {
                        ForEach(AppleMusicConnectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(isBusy)
                    .accessibilityIdentifier("appleMusicModePicker")
                    .settingsPickerRow("连接模式", icon: "switch.2", iconColor: MusicProductStyle.accent)
                }
            }

            if state.connected {
                SettingsSection {
                    SettingsGroup {
                        SettingsInfoRow(title: "连接模式", value: state.mode.title)
                        SettingsDivider(inset: 16)
                        SettingsInfoRow(title: "系统歌曲同步", value: String(localized: "已启用"), valueColor: MusicProductStyle.accent)
                        SettingsDivider(inset: 16)
                        SettingsInfoRow(title: "歌单与搜索", value: catalogStatus)
                        if state.mode == .webAlternative {
                            SettingsDivider(inset: 16)
                            let webAccountStatus = state.webAccountAuthenticated
                                ? String(localized: "已登录（与歌词共用）")
                                : String(localized: "未登录（本地与公共目录可用）")
                            SettingsInfoRow(
                                title: "Apple 网页账号",
                                value: webAccountStatus,
                                valueColor: state.webAccountAuthenticated ? MusicProductStyle.accent : .secondary
                            )
                        }
                        if state.capabilities.canBrowse {
                            SettingsDivider(inset: 16)
                            SettingsInfoRow(
                                title: "订阅播放",
                                value: state.capabilities.canPlayCatalog ? String(localized: "可用") : String(localized: "当前订阅不可播放")
                            )
                            SettingsDivider(inset: 16)
                            SettingsInfoRow(
                                title: "云资料库",
                                value: state.capabilities.canModifyLibrary ? String(localized: "已启用") : String(localized: "未启用")
                            )
                        }
                        if let region = state.storefront {
                            SettingsDivider(inset: 16)
                            SettingsInfoRow(title: "地区", value: region.uppercased())
                        }
                    }
                }
                .transition(.opacity)
            }

            SettingsSection {
                if requiresSystemSettings {
                    systemSettingsButton(primary: true)
                } else if !state.connected {
                    Button { perform(.connect) } label: {
                        SettingsActionLabel(
                            title: operation == .connect || state.requesting ? "正在授权…" : "连接 Apple Music",
                            icon: "music.note", busy: operation == .connect || state.requesting, style: .primary
                        )
                    }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(isBusy)
                    .accessibilityIdentifier("appleMusicAuthorize")
                }

                SettingsGroup {
                    if let error = state.error {
                        SettingsDisclosureRow(title: "查看连接错误", icon: "exclamationmark.triangle", iconColor: MusicProductStyle.accent) {
                            Text(error.localizedDescription)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                        }
                        SettingsDivider()
                    }

                    Button { perform(.refresh) } label: {
                        SettingsRowLabel(
                            title: "重新检查状态",
                            icon: "arrow.clockwise",
                            iconColor: MusicProductStyle.accent,
                            busy: operation == .refresh
                        )
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .disabled(isBusy)

                    if !requiresSystemSettings {
                        SettingsDivider()
                        systemSettingsButton(primary: false)
                    }

                    if state.connected {
                        SettingsDivider()
                        Button(role: .destructive) { model.disconnectAppleMusic() } label: {
                            SettingsRowLabel(
                                title: "断开 Apple Music",
                                icon: "link.badge.minus",
                                role: .destructive
                            )
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                        .disabled(isBusy)
                    }
                }
            }

            if model.appleMusicMode == .webAlternative {
                webAccountSection
            }

            SettingsSection {
                SettingsGroup {
                    MusicSourcePicker(model: model)
                    if AppDiagnosticsVisibility.shared.isUnlocked {
                        SettingsDivider()
                        NavigationLink { AppleMusicDiagnosticsView(model: model) } label: {
                            SettingsRowLabel(
                                title: "Apple Music 连接诊断",
                                icon: "stethoscope",
                                iconColor: MusicServiceID.appleMusic.brandColor,
                                navigates: true
                            )
                        }
                        .buttonStyle(SettingsRowButtonStyle())
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : SettingsMotion.change, value: state.connected)
        .animation(reduceMotion ? nil : SettingsMotion.change, value: state.webAccountAuthenticated)
        .navigationTitle("登录到 Apple Music")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingWebLogin) {
            AppleMusicWebLoginSheet(model: model)
        }
        .onAppear {
            customStorefront = model.appleMusicWebStorefrontOverride
        }
        .task { await model.refreshAppleMusic() }
    }

    private var webAccountSection: some View {
        SettingsSection(
            "Apple 网页账号（可选）",
            footer: "与“Apple Music 歌词”共用同一份 media-user-token，登录一次同时解锁云端资料库、推荐、收藏与逐字歌词。"
        ) {
            Button {
                webError = nil
                webFeedback = nil
                showingWebLogin = true
            } label: {
                SettingsActionLabel(
                    title: state.webAccountAuthenticated ? "重新网页登录 Apple Music" : "网页登录 Apple Music",
                    icon: "safari",
                    style: state.connected && !state.webAccountAuthenticated ? .primary : .secondary
                )
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(isBusy)
            .accessibilityIdentifier("appleMusicWebLoginButton")

            SettingsGroup {
                if !state.webAccountAuthenticated {
                    Picker("目录地区", selection: storefrontBinding) {
                        Text("自动").tag("")
                        ForEach(Self.presetStorefronts, id: \.self) { code in
                            Text(code.uppercased()).tag(code)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(isBusy)
                    .settingsPickerRow("目录地区", icon: "globe", iconColor: MusicProductStyle.accent)
                    SettingsDivider(inset: 16)

                    HStack(spacing: 12) {
                        TextField("自定义两位地区码（如 de）", text: $customStorefront)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("应用") {
                            let value = customStorefront
                            Task {
                                await model.setAppleMusicWebStorefront(value)
                                customStorefront = model.appleMusicWebStorefrontOverride
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MusicProductStyle.accent)
                        .disabled(isBusy)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    SettingsDivider()
                }

                SettingsDisclosureRow(
                    title: "手动粘贴令牌（备用）",
                    icon: "key",
                    iconColor: MusicProductStyle.accent
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        SecureField("media-user-token", text: $manualMediaToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        HStack {
                            Button {
                                Task { await saveManualToken() }
                            } label: {
                                if isValidatingWebToken {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("验证并保存")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(MusicProductStyle.filledAccent)
                            .disabled(isBusy || isValidatingWebToken || manualMediaToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer()
                        }

                        if let webFeedback {
                            Text(webFeedback)
                                .font(.footnote)
                                .foregroundStyle(MusicProductStyle.accent)
                        }
                        if let webError {
                            Text(webError)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }

                if state.webAccountAuthenticated || model.hasAppleMusicWebToken {
                    SettingsDivider()
                    Button(role: .destructive) {
                        performLogoutWeb()
                    } label: {
                        SettingsRowLabel(
                            title: "退出网页账号",
                            icon: "rectangle.portrait.and.arrow.right",
                            busy: operation == .logoutWeb,
                            role: .destructive
                        )
                    }
                    .buttonStyle(SettingsRowButtonStyle())
                    .disabled(isBusy || isValidatingWebToken)
                }
            }
        }
    }

    private var modeBinding: Binding<AppleMusicConnectionMode> {
        Binding(
            get: { model.appleMusicMode },
            set: { nextMode in
                guard nextMode != model.appleMusicMode, !isBusy else { return }
                operation = .switchMode
                Task {
                    defer { operation = nil }
                    await model.setAppleMusicMode(nextMode)
                }
            }
        )
    }

    private var storefrontBinding: Binding<String> {
        Binding(
            get: { model.appleMusicWebStorefrontOverride },
            set: { value in
                customStorefront = value
                Task { await model.setAppleMusicWebStorefront(value.isEmpty ? nil : value) }
            }
        )
    }

    private func saveManualToken() async {
        isValidatingWebToken = true
        webFeedback = nil
        webError = nil
        defer { isValidatingWebToken = false }
        do {
            try await model.saveAndVerifyAppleMusicWebToken(manualMediaToken)
            manualMediaToken = ""
            webFeedback = String(localized: "已验证并保存，Apple Music 与逐字歌词已同步更新。")
            AppHaptics.shared.play(.success)
        } catch is CancellationError {
            return
        } catch {
            webError = error.localizedDescription
        }
    }

    private func performLogoutWeb() {
        guard !isBusy else { return }
        operation = .logoutWeb
        webFeedback = nil
        webError = nil
        Task {
            defer { operation = nil }
            do {
                try await model.clearAppleMusicWebToken()
                webFeedback = String(localized: "已退出网页账号。")
            } catch {
                webError = error.localizedDescription
            }
        }
    }

    private var state: MusicConnectionState { model.appleMusicState }
    private var isBusy: Bool { operation != nil || state.requesting }
    private var requiresSystemSettings: Bool {
        !state.connected && (state.authorization == .denied || state.authorization == .restricted)
    }

    private var status: String {
        if state.requesting || operation == .connect { return String(localized: "正在授权…") }
        if state.connected { return model.settingsConnectionStatus(.appleMusic) }
        switch state.authorization {
        case .denied: return String(localized: "系统权限被拒绝")
        case .restricted: return String(localized: "系统权限受限")
        default: return String(localized: "未连接")
        }
    }

    private var catalogStatus: String {
        if state.catalogChecking { return String(localized: "正在检查") }
        return state.capabilities.canBrowse ? String(localized: "可用") : String(localized: "暂不可用")
    }

    @ViewBuilder
    private func systemSettingsButton(primary: Bool) -> some View {
        if primary {
            Button(action: openSystemSettings) {
                SettingsActionLabel(title: "打开系统设置", icon: "gearshape", style: .primary)
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(isBusy)
            .accessibilityIdentifier("appleMusicSystemSettings")
        } else {
            Button(action: openSystemSettings) {
                SettingsRowLabel(title: "打开系统设置", icon: "gearshape", iconColor: MusicProductStyle.accent)
            }
            .buttonStyle(SettingsRowButtonStyle())
            .disabled(isBusy)
            .accessibilityIdentifier("appleMusicSystemSettings")
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func perform(_ next: Operation) {
        guard !isBusy else { return }
        operation = next
        Task {
            defer { operation = nil }
            switch next {
            case .connect: await model.connectAppleMusic()
            case .refresh: await model.refreshAppleMusic()
            case .switchMode, .logoutWeb: break
            }
        }
    }
}

struct MusicSourcePicker: View {
    @Bindable var model: AppModel

    var body: some View {
        Picker("当前音乐来源", selection: Binding(get: { model.selectedMusicService }, set: { model.selectMusicService($0) })) {
            ForEach(MusicServiceID.allCases) { service in Text(LocalizedStringKey(service.title)).tag(service) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("musicSourcePicker")
        .settingsPickerRow("当前音乐来源", icon: "music.note.list", iconColor: MusicProductStyle.accent)
    }
}
