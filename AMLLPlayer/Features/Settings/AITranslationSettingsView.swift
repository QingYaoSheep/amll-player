import SwiftUI

struct AITranslationSettingsView: View {
    @Bindable var coordinator: LyricsCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lyricsQuickSettingsNavigation) private var quickSettingsNavigation

    @State private var draft = AITranslationSettings()
    @State private var apiKeyDraft = ""
    @State private var revealAPIKey = false
    @State private var hasSavedKey = false
    @State private var keyStatusMessage: String?

    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    @State private var isFetchingModels = false
    @State private var fetchedModels: [String] = []
    @State private var showingModelsSheet = false
    @State private var modelTargetMode: AITranslationMode = .direct

    @State private var cacheBytes: Int64 = 0
    @State private var confirmingClearCache = false

    private let client = AITranslationClient()

    private var activeInputFill: Color {
        if quickSettingsNavigation != nil || colorScheme == .dark {
            return .white.opacity(0.08)
        }
        return Color.primary.opacity(0.05)
    }

    var body: some View {
        SettingsPage {
            strategySection
            providerSection
            promptsSection
            cacheSection
        }
        .navigationTitle("aiTranslation.title")
        .navigationBarTitleDisplayMode(.inline)
        .lyricsQuickSettingsDestination("aiTranslation.title")
        .onAppear {
            draft = coordinator.aiTranslationSettings
            refreshSavedKeyState()
        }
        .task {
            cacheBytes = await coordinator.aiTranslationCacheByteCount()
        }
        .onChange(of: draft) { _, updated in
            coordinator.updateAITranslationSettings(updated)
        }
        .onChange(of: draft.provider) { _, _ in
            apiKeyDraft = ""
            keyStatusMessage = nil
            testStatusMessage = nil
            fetchedModels = []
            refreshSavedKeyState()
        }
        .sheet(isPresented: $showingModelsSheet) {
            modelPickerSheet
        }
        .confirmationDialog(
            "aiTranslation.cache.clearConfirmTitle",
            isPresented: $confirmingClearCache,
            titleVisibility: .visible
        ) {
            Button("aiTranslation.cache.clear", role: .destructive) {
                Task {
                    try? await coordinator.clearAITranslationCache()
                    cacheBytes = await coordinator.aiTranslationCacheByteCount()
                }
            }
        } message: {
            Text("aiTranslation.cache.clearConfirmMessage")
        }
    }

    // MARK: - Sections

    private var strategySection: some View {
        SettingsSection(
            "aiTranslation.section.strategy",
            footer: "aiTranslation.section.strategyFooter"
        ) {
            SettingsGroup {
                Picker("aiTranslation.policy", selection: $draft.policy.hapticSelection()) {
                    ForEach(AITranslationPolicy.allCases) { policy in
                        Text(policy.titleKey).tag(policy)
                    }
                }
                .settingsPickerRow("aiTranslation.policy", icon: "sparkles", iconColor: MusicProductStyle.accent)
                .accessibilityIdentifier("aiTranslationPolicyPicker")

                SettingsDivider()

                Picker("aiTranslation.defaultMode", selection: $draft.defaultMode.hapticSelection()) {
                    ForEach(AITranslationMode.allCases) { mode in
                        Text(mode.titleKey).tag(mode)
                    }
                }
                .settingsPickerRow("aiTranslation.defaultMode", icon: "wand.and.stars", iconColor: MusicProductStyle.accent)
                .accessibilityIdentifier("aiTranslationModePicker")

                SettingsDivider()

                Picker("aiTranslation.targetLanguage", selection: $draft.targetLanguage.hapticSelection()) {
                    ForEach(AITranslationTargetLanguage.allCases) { language in
                        Text(language.titleKey).tag(language)
                    }
                }
                .settingsPickerRow("aiTranslation.targetLanguage", icon: "globe", iconColor: MusicProductStyle.accent)
                .accessibilityIdentifier("aiTranslationTargetLanguagePicker")
            }
        }
    }

    private var providerSection: some View {
        SettingsSection(
            "aiTranslation.section.provider",
            footer: "aiTranslation.section.providerFooter"
        ) {
            SettingsGroup {
                Picker("aiTranslation.provider", selection: $draft.provider.hapticSelection()) {
                    ForEach(AITranslationProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .settingsPickerRow("aiTranslation.provider", icon: "cpu", iconColor: MusicProductStyle.accent)
                .accessibilityIdentifier("aiTranslationProviderPicker")

                SettingsDivider()

                if draft.provider == .custom {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("aiTranslation.baseURL")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("https://api.example.com/v1", text: $draft.customBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.callout.monospaced())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(activeInputFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("aiTranslationBaseURLField")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)

                    SettingsDivider()

                    Toggle(isOn: $draft.customEnablesWebSearch.hapticSelection()) {
                        SettingsIconToggleLabel(
                            title: "aiTranslation.customWebSearch",
                            icon: "magnifyingglass.circle",
                            color: MusicProductStyle.accent
                        )
                    }
                } else {
                    SettingsInfoRow(
                        title: "aiTranslation.baseURL",
                        value: draft.provider.defaultBaseURL,
                        icon: "link",
                        monospacedValue: true
                    )
                }

                SettingsDivider()

                apiKeyEditor

                SettingsDivider()

                modelEditor(
                    title: "aiTranslation.primaryModel",
                    placeholder: draft.provider.defaultModel.isEmpty ? "model-id" : draft.provider.defaultModel,
                    text: Binding(
                        get: { draft.modelsByProvider[draft.provider.rawValue] ?? "" },
                        set: { draft.setPrimaryModel($0, for: draft.provider) }
                    ),
                    targetMode: .direct,
                    identifier: "aiTranslationPrimaryModelField"
                )

                SettingsDivider()

                modelEditor(
                    title: "aiTranslation.deepModelOptional",
                    placeholder: draft.provider.suggestedDeepModel.isEmpty
                        ? String(localized: "aiTranslation.deepModelPlaceholder")
                        : draft.provider.suggestedDeepModel,
                    text: Binding(
                        get: { draft.deepModelsByProvider[draft.provider.rawValue] ?? "" },
                        set: { draft.setDeepModel($0, for: draft.provider) }
                    ),
                    targetMode: .deep,
                    identifier: "aiTranslationDeepModelField"
                )

                SettingsDivider()

                connectionTestRow
            }
        }
    }

    private var apiKeyEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SettingsIconBadge(systemImage: "key.fill", color: MusicProductStyle.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("aiTranslation.apiKey")
                        .font(.body)
                    Text(LocalizedStringKey(hasSavedKey ? "aiTranslation.apiKey.saved" : "aiTranslation.apiKey.missing"))
                        .font(.caption)
                        .foregroundStyle(hasSavedKey ? .green : .secondary)
                }
                Spacer(minLength: 8)
                Button {
                    AppHaptics.shared.play(.controlTap)
                    revealAPIKey.toggle()
                } label: {
                    Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(revealAPIKey ? "aiTranslation.apiKey.hide" : "aiTranslation.apiKey.show"))
            }

            HStack(spacing: 8) {
                Group {
                    if revealAPIKey {
                        TextField(
                            hasSavedKey
                                ? String(localized: "aiTranslation.apiKey.replacePlaceholder")
                                : String(localized: "aiTranslation.apiKey.placeholder"),
                            text: $apiKeyDraft
                        )
                    } else {
                        SecureField(
                            hasSavedKey
                                ? String(localized: "aiTranslation.apiKey.replacePlaceholder")
                                : String(localized: "aiTranslation.apiKey.placeholder"),
                            text: $apiKeyDraft
                        )
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(activeInputFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("aiTranslationAPIKeyField")
            }

            HStack(spacing: 8) {
                Button {
                    saveDraftAPIKey()
                } label: {
                    Text("aiTranslation.apiKey.save")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(MusicProductStyle.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("aiTranslationSaveKey")

                if hasSavedKey {
                    Button(role: .destructive) {
                        clearSavedAPIKey()
                    } label: {
                        Text("aiTranslation.apiKey.clear")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiTranslationClearKey")
                }

                Spacer(minLength: 0)
            }

            if let keyStatusMessage, !keyStatusMessage.isEmpty {
                Text(keyStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func modelEditor(
        title: LocalizedStringKey,
        placeholder: String,
        text: Binding<String>,
        targetMode: AITranslationMode,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button {
                    modelTargetMode = targetMode
                    Task { await fetchAvailableModels() }
                } label: {
                    HStack(spacing: 4) {
                        if isFetchingModels && modelTargetMode == targetMode {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "list.bullet")
                                .font(.caption.weight(.semibold))
                        }
                        Text("aiTranslation.fetchModels")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(MusicProductStyle.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(MusicProductStyle.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isFetchingModels || resolvedEffectiveKey() == nil)
            }

            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(activeInputFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var connectionTestRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await runConnectionTest() }
            } label: {
                SettingsRowLabel(
                    title: "aiTranslation.testConnection",
                    icon: "network",
                    iconColor: MusicProductStyle.accent,
                    busy: isTesting
                )
            }
            .buttonStyle(SettingsRowButtonStyle())
            .disabled(isTesting || resolvedEffectiveKey() == nil)
            .accessibilityIdentifier("aiTranslationTestConnection")

            if let testStatusMessage, !testStatusMessage.isEmpty {
                Text(testStatusMessage)
                    .font(.footnote)
                    .foregroundStyle(testSucceeded ? .green : .red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
            }
        }
    }

    private var promptsSection: some View {
        SettingsSection(
            "aiTranslation.section.prompts",
            footer: "aiTranslation.section.promptsFooter"
        ) {
            SettingsGroup {
                SettingsDisclosureRow(
                    title: "aiTranslation.prompts.disclosure",
                    icon: "text.alignleft",
                    iconColor: MusicProductStyle.accent
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        promptEditorBlock(
                            title: "aiTranslation.prompts.directTitle",
                            text: Binding(
                                get: { draft.promptTemplate(for: .direct) },
                                set: { draft.customDirectPrompt = $0 }
                            ),
                            isCustomized: draft.customDirectPrompt != nil,
                            resetAction: { draft.customDirectPrompt = nil }
                        )

                        SettingsDivider(inset: 18)

                        promptEditorBlock(
                            title: "aiTranslation.prompts.deepTitle",
                            text: Binding(
                                get: { draft.promptTemplate(for: .deep) },
                                set: { draft.customDeepPrompt = $0 }
                            ),
                            isCustomized: draft.customDeepPrompt != nil,
                            resetAction: { draft.customDeepPrompt = nil }
                        )
                    }
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func promptEditorBlock(
        title: LocalizedStringKey,
        text: Binding<String>,
        isCustomized: Bool,
        resetAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                if isCustomized {
                    Button {
                        AppHaptics.shared.play(.controlTap)
                        resetAction()
                    } label: {
                        Text("aiTranslation.prompts.resetDefault")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MusicProductStyle.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(MusicProductStyle.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            TextEditor(text: text)
                .font(.footnote)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 136)
                .background(activeInputFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 18)
    }

    private var cacheSection: some View {
        SettingsSection("aiTranslation.section.cache") {
            SettingsGroup {
                HStack(spacing: 14) {
                    SettingsIconBadge(systemImage: "sparkles", color: MusicProductStyle.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("aiTranslation.cache.size")
                            .font(.body)
                        Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button(role: .destructive) {
                        confirmingClearCache = true
                    } label: {
                        Text("settings.storage.clear")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .disabled(cacheBytes <= 0)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
    }

    private var modelPickerSheet: some View {
        NavigationStack {
            List {
                if fetchedModels.isEmpty {
                    Text("aiTranslation.models.empty")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(fetchedModels, id: \.self) { modelID in
                        Button {
                            AppHaptics.shared.play(.controlTap)
                            if modelTargetMode == .deep {
                                draft.setDeepModel(modelID, for: draft.provider)
                            } else {
                                draft.setPrimaryModel(modelID, for: draft.provider)
                            }
                            showingModelsSheet = false
                        } label: {
                            HStack {
                                Text(modelID)
                                    .font(.callout.monospaced())
                                    .foregroundStyle(.primary)
                                Spacer()
                                if draft.model(for: modelTargetMode) == modelID {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(MusicProductStyle.accent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("aiTranslation.models.sheetTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.done") { showingModelsSheet = false }
                }
            }
        }
    }

    // MARK: - Actions

    private func refreshSavedKeyState() {
        hasSavedKey = coordinator.aiCredentials.hasKey(for: draft.provider)
    }

    private func resolvedEffectiveKey() -> String? {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return coordinator.aiCredentials.apiKey(for: draft.provider)
    }

    private func saveDraftAPIKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try coordinator.aiCredentials.save(trimmed, for: draft.provider)
            apiKeyDraft = ""
            refreshSavedKeyState()
            AppHaptics.shared.play(.controlTap)
            keyStatusMessage = String(localized: "aiTranslation.apiKey.savedNotice")
            coordinator.aiCredentialsChanged()
        } catch {
            keyStatusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func clearSavedAPIKey() {
        do {
            try coordinator.aiCredentials.clear(for: draft.provider)
            apiKeyDraft = ""
            refreshSavedKeyState()
            AppHaptics.shared.play(.controlTap)
            keyStatusMessage = String(localized: "aiTranslation.apiKey.clearedNotice")
            coordinator.aiCredentialsChanged()
        } catch {
            keyStatusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func runConnectionTest() async {
        guard let key = resolvedEffectiveKey() else {
            testSucceeded = false
            testStatusMessage = AITranslationError.missingAPIKey.localizedDescription
            return
        }
        isTesting = true
        testStatusMessage = nil
        defer { isTesting = false }
        do {
            let result = try await client.testConnection(settings: draft, apiKey: key)
            if !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? coordinator.aiCredentials.save(key, for: draft.provider)
                apiKeyDraft = ""
                refreshSavedKeyState()
                coordinator.aiCredentialsChanged()
            }
            testSucceeded = true
            testStatusMessage = String(
                format: String(localized: "aiTranslation.testSuccess"),
                result.model,
                result.latencyMs
            )
        } catch {
            testSucceeded = false
            testStatusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func fetchAvailableModels() async {
        guard let key = resolvedEffectiveKey() else {
            testSucceeded = false
            testStatusMessage = AITranslationError.missingAPIKey.localizedDescription
            return
        }
        isFetchingModels = true
        defer { isFetchingModels = false }
        do {
            let models = try await client.fetchModels(settings: draft, apiKey: key)
            fetchedModels = models
            showingModelsSheet = true
        } catch {
            testSucceeded = false
            testStatusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
