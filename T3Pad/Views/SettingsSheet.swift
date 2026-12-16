import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var agent: AgentOrchestrator
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var bridge: T3BridgeSyncService

    @State private var presetProvider: AIProvider = .gemini
    @State private var apiKeys: [AIProvider: String] = [:]
    @State private var baseURLInputs: [AIProvider: String] = [:]
    @State private var customModelInputs: [AIProvider: String] = [:]
    @State private var githubToken: String = ""
    @State private var bridgeURLInput: String = ""
    @State private var bridgePINInput: String = ""
    @State private var rdpHostInput: String = ""
    @State private var rdpPortInput: String = "8790"
    @State private var rdpTokenInput: String = ""
    @State private var savedBanner: String?

    var body: some View {
        NavigationStack {
            ZStack {
                // Explicit opaque background for iPadOS 27 Liquid Glass fullScreenCover compliance
                Color(.systemBackground)
                    .ignoresSafeArea()

                Form {
                    Section("PC T3 Code Bridge (Zero-Reauth LAN / Tailscale)") {
                        HStack {
                            Image(systemName: bridge.isConnected ? "checkmark.shield.fill" : "desktopcomputer")
                                .foregroundStyle(bridge.isConnected ? T3Theme.accentTeal : T3Theme.accentAmber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bridge.statusMessage)
                                    .font(.subheadline.weight(.semibold))
                                if let err = bridge.lastError {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                        }

                        TextField("Adres mostka PC (np. http://192.168.0.131:8787)", text: $bridgeURLInput)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.caption, design: .monospaced))

                        if !bridge.isPaired {
                            HStack {
                                TextField("6-cyfrowy PIN z PC", text: $bridgePINInput)
                                    .textFieldStyle(.roundedBorder)
                                    .keyboardType(.numberPad)
                                    .font(.system(.subheadline, design: .monospaced))

                                Button("Paruj 1 kliknięciem") {
                                    Task {
                                        await bridge.pairWithHost(url: bridgeURLInput, pin: bridgePINInput)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(T3Theme.accentPurple)
                                .disabled(bridgePINInput.trimmingCharacters(in: .whitespacesAndNewlines).count < 6 || bridge.isSyncing)
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(bridge.accounts) { acc in
                                        let hasOAuth = bridge.syncedOAuthBadges.contains(acc.badge)
                                        Text("\(acc.badge) • \(hasOAuth ? "OAuth Keychain" : (acc.isActive ? "PC" : "Off"))")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(acc.accentColor.opacity(0.22))
                                            .foregroundStyle(acc.accentColor)
                                            .clipShape(Capsule())
                                    }
                                }
                            }

                            HStack {
                                Button("Odśwież sesje PC") {
                                    bridge.hostURLString = bridgeURLInput
                                    Task { await bridge.syncAll() }
                                }
                                .buttonStyle(.bordered)

                                Spacer()

                                Button("Rozłącz PC", role: .destructive) {
                                    Task { await bridge.disconnect() }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    Section("Pulpit PC (Natywny Screen Bridge + Sterowanie)") {
                        TextField("IP / Tailscale hosta PC", text: $rdpHostInput)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.caption, design: .monospaced))
                        TextField("Port (domyślnie 8790)", text: $rdpPortInput)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numberPad)
                            .font(.system(.caption, design: .monospaced))
                        SecureField("Token serwera Pulpit PC", text: $rdpTokenInput)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    Section("Zapasowe klucze API BYOK (opcjonalne, gdy brak OAuth)") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(AIProvider.allCases) { provider in
                                    Button {
                                        presetProvider = provider
                                        agent.selectProvider(provider, catalog: modelCatalog)
                                    } label: {
                                        Label(
                                            provider.shortName,
                                            systemImage: hasKey(for: provider) ? "checkmark.circle.fill" : "key"
                                        )
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(presetProvider == provider ? Color.accentColor : Color.secondary.opacity(0.35))
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(presetProvider.displayName)
                                .font(.subheadline.weight(.semibold))

                            TextField("Base URL", text: bindingBaseURL(for: presetProvider))
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .font(.system(.caption, design: .monospaced))

                            SecureField("Klucz API (\(presetProvider.keyPlaceholder))", text: bindingAPIKey(for: presetProvider))
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)

                            TextField("Własny Model ID (np. gemini-4-neon, gemini-neon, neon)", text: bindingCustomModel(for: presetProvider))
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .font(.system(.caption, design: .monospaced))
                        }
                        .padding(.vertical, 4)
                    }

                    Section("Automatyczna synchronizacja modeli i Failover") {
                        Picker("Aktywny dostawca agenta", selection: Binding(
                            get: { agent.selectedProvider },
                            set: {
                                agent.selectProvider($0, catalog: modelCatalog)
                                presetProvider = $0
                            }
                        )) {
                            ForEach(AIProvider.allCases) { provider in
                                Text(provider.displayName).tag(provider)
                            }
                        }

                        Picker("Model (Live + Fallback + Custom)", selection: $agent.selectedModel) {
                            ForEach(modelCatalog.availableModels(for: agent.selectedProvider), id: \.self) { model in
                                Text(model).tag(model)
                            }
                        }

                        Toggle("Auto-Failover przy limicie (HTTP 429 / 503)", isOn: Binding(
                            get: { modelCatalog.autoFailoverEnabled },
                            set: {
                                modelCatalog.autoFailoverEnabled = $0
                                modelCatalog.saveCacheToDisk()
                            }
                        ))

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Automatyczna synchronizacja katalogu modeli")
                                    .font(.caption.weight(.medium))
                                if let synced = modelCatalog.lastSyncedDate(for: agent.selectedProvider) ?? modelCatalog.lastGlobalSyncAt {
                                    Text("Ostatnia synchronizacja: \(synced.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Synchronizuje się automatycznie przy starcie, zapisie klucza i co 6 godz.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                Task {
                                    await saveSettings(syncNow: true)
                                }
                            } label: {
                                if modelCatalog.isSyncing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("Odśwież teraz", systemImage: "arrow.clockwise")
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(modelCatalog.isSyncing)
                        }
                    }

                    Section("GitHub Personal Access Token") {
                        SecureField("GitHub PAT (ghp_... / github_pat_...)", text: $githubToken)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    Section("Architektura sprzętowa (iPad 11 · A16 · 6 GB RAM)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Routing chmurowy BYOK + Zapis offline")
                                .font(.subheadline.weight(.semibold))
                            Text("T3Pad celowo nie używa lokalnego frameworka FoundationModels (wymagającego układu M4+ oraz ≥12 GB RAM). Klucze API są szyfrowane w Apple Keychain, zsynchronizowane katalogi modeli trafiają do Application Support/model_catalog_cache.json do wyboru offline, a odczyt plików jest ograniczony do 500 KB.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    if let savedBanner {
                        Section {
                            Label(savedBanner, systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Ustawienia T3Pad")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zamknij") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        Task { await saveSettings(syncNow: true) }
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                bridgeURLInput = bridge.hostURLString
                rdpHostInput = UserDefaults.standard.string(forKey: RemoteDesktopClient.hostDefaultsKey) ?? "192.168.0.131"
                let savedRDPPort = UserDefaults.standard.integer(forKey: RemoteDesktopClient.portDefaultsKey)
                rdpPortInput = String(savedRDPPort > 0 ? savedRDPPort : 8790)
                rdpTokenInput = await KeychainStore.shared.loadSecret(for: RemoteDesktopClient.tokenKeychainKey) ?? ""
                presetProvider = agent.selectedProvider
                for provider in AIProvider.allCases {
                    apiKeys[provider] = await KeychainStore.shared.loadSecret(for: provider.keychainKey) ?? ""
                    baseURLInputs[provider] = modelCatalog.baseURL(for: provider)
                    customModelInputs[provider] = modelCatalog.customModelID(for: provider)
                }
                githubToken = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) ?? ""
            }
        }
    }

    private func hasKey(for provider: AIProvider) -> Bool {
        !(apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func bindingAPIKey(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { apiKeys[provider] ?? "" },
            set: { apiKeys[provider] = $0 }
        )
    }

    private func bindingBaseURL(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { baseURLInputs[provider] ?? provider.defaultBaseURL },
            set: { baseURLInputs[provider] = $0 }
        )
    }

    private func bindingCustomModel(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { customModelInputs[provider] ?? "" },
            set: { customModelInputs[provider] = $0 }
        )
    }

    private func saveSettings(syncNow: Bool) async {
        do {
            for provider in AIProvider.allCases {
                let key = apiKeys[provider] ?? ""
                try await KeychainStore.shared.saveSecret(key, for: provider.keychainKey)
                let baseURL = baseURLInputs[provider] ?? provider.defaultBaseURL
                let customModel = customModelInputs[provider] ?? ""
                modelCatalog.setCustomConfig(for: provider, baseURL: baseURL, customModelID: customModel)
            }
            try await KeychainStore.shared.saveSecret(githubToken, for: KeychainStore.githubTokenKey)
            UserDefaults.standard.set(rdpHostInput.trimmingCharacters(in: .whitespacesAndNewlines), forKey: RemoteDesktopClient.hostDefaultsKey)
            if let portInt = Int(rdpPortInput.trimmingCharacters(in: .whitespacesAndNewlines)), portInt > 0 {
                UserDefaults.standard.set(portInt, forKey: RemoteDesktopClient.portDefaultsKey)
            }
            try await KeychainStore.shared.saveSecret(rdpTokenInput, for: RemoteDesktopClient.tokenKeychainKey)

            let customForSelected = (customModelInputs[agent.selectedProvider] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !customForSelected.isEmpty {
                agent.selectedModel = customForSelected
            }

            if syncNow {
                await modelCatalog.syncAllConfiguredProviders(force: true)
            }
            let count = modelCatalog.availableModels(for: agent.selectedProvider).count
            savedBanner = "Zapisano klucze w Keychain i zsynchronizowano modele (\(count) dostępnych dla \(agent.selectedProvider.shortName))."
        } catch {
            savedBanner = "Błąd zapisu: \(error.localizedDescription)"
        }
    }
}
