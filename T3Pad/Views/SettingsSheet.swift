import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var agent: AgentOrchestrator

    @State private var geminiKey: String = ""
    @State private var openAIKey: String = ""
    @State private var anthropicKey: String = ""
    @State private var githubToken: String = ""
    @State private var savedBanner: String?

    var body: some View {
        NavigationStack {
            ZStack {
                // Explicit opaque background for iPadOS 27 Liquid Glass fullScreenCover compliance
                Color(.systemBackground)
                    .ignoresSafeArea()

                Form {
                    Section("Klucze API BYOK (przechowywane w Keychain)") {
                        SecureField("Gemini API Key (AIza...)", text: $geminiKey)
                        SecureField("OpenAI API Key (sk-...)", text: $openAIKey)
                        SecureField("Anthropic API Key (sk-ant-...)", text: $anthropicKey)
                        SecureField("GitHub Personal Access Token (ghp_... / github_pat_...)", text: $githubToken)
                    }

                    Section("Domyślny model agenta AI") {
                        Picker("Dostawca", selection: Binding(
                            get: { agent.selectedProvider },
                            set: { agent.selectProvider($0) }
                        )) {
                            ForEach(AIProvider.allCases) { provider in
                                Text(provider.displayName).tag(provider)
                            }
                        }

                        Picker("Model", selection: $agent.selectedModel) {
                            ForEach(agent.selectedProvider.suggestedModels, id: \.self) { model in
                                Text(model).tag(model)
                            }
                        }
                    }

                    Section("Architektura sprzętowa (iPad 11 · A16 · 6 GB RAM)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Inteligentny routing chmurowy BYOK")
                                .font(.subheadline.weight(.semibold))
                            Text("T3Pad celowo nie używa lokalnego frameworka FoundationModels (wymagającego układu M4+ oraz ≥12 GB RAM). Zamiast tego używa kluczy BYOK w Keychain, ogranicza odczyt pojedynczych plików do 500 KB i przechowuje punkty kontrolne na dysku.")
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
                        Task { await saveKeys() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                geminiKey = await KeychainStore.shared.loadSecret(for: AIProvider.gemini.keychainKey) ?? ""
                openAIKey = await KeychainStore.shared.loadSecret(for: AIProvider.openai.keychainKey) ?? ""
                anthropicKey = await KeychainStore.shared.loadSecret(for: AIProvider.anthropic.keychainKey) ?? ""
                githubToken = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) ?? ""
            }
        }
    }

    private func saveKeys() async {
        do {
            try await KeychainStore.shared.saveSecret(geminiKey, for: AIProvider.gemini.keychainKey)
            try await KeychainStore.shared.saveSecret(openAIKey, for: AIProvider.openai.keychainKey)
            try await KeychainStore.shared.saveSecret(anthropicKey, for: AIProvider.anthropic.keychainKey)
            try await KeychainStore.shared.saveSecret(githubToken, for: KeychainStore.githubTokenKey)
            savedBanner = "Wszystkie klucze zostały bezpiecznie zapisane w Apple Keychain."
        } catch {
            savedBanner = "Błąd zapisu: \(error.localizedDescription)"
        }
    }
}
