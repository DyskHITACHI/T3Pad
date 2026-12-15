import SwiftUI

struct GitHubSyncSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var workspace: WorkspaceManager

    @State private var repos: [GitHubRepository] = []
    @State private var ownerInput: String = ""
    @State private var repoInput: String = ""
    @State private var branchInput: String = "main"
    @State private var commitMessage: String = "Zmiany z T3Pad na iPadOS"
    @State private var graphqlSummary: String?
    @State private var statusMessage: String?
    @State private var isBusy: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Połączone repozytorium") {
                    TextField("Właściciel (owner)", text: $ownerInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Nazwa repozytorium", text: $repoInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Gałąź (branch)", text: $branchInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    if let graphqlSummary {
                        Text(graphqlSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button("Pobierz drzewo (Pull)") {
                            Task { await pullRepo() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy || ownerInput.isEmpty || repoInput.isEmpty)

                        Spacer()

                        Button("Zapisz powiązanie") {
                            workspace.updateActiveProjectGitHub(
                                owner: ownerInput,
                                repo: repoInput,
                                branch: branchInput
                            )
                            statusMessage = "Zapisano ustawienia GitHub dla projektu."
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Section("Commit & Push (REST Git Data API)") {
                    TextField("Wiadomość commita", text: $commitMessage)
                    Button {
                        Task { await pushChanges() }
                    } label: {
                        Label("Wypchnij zmiany (\(workspace.stagedDiffs.count) plików)", systemImage: "arrow.up.circle.fill")
                    }
                    .disabled(isBusy || ownerInput.isEmpty || repoInput.isEmpty || workspace.stagedDiffs.isEmpty)
                }

                if let statusMessage {
                    Section("Status") {
                        Text(statusMessage)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }

                Section {
                    if repos.isEmpty {
                        Button("Wczytaj moje repozytoria GitHub") {
                            Task { await loadRepos() }
                        }
                        .disabled(isBusy)
                    } else {
                        ForEach(repos) { repo in
                            Button {
                                ownerInput = repo.ownerLogin
                                repoInput = repo.name
                                branchInput = repo.defaultBranch
                                workspace.updateActiveProjectGitHub(
                                    owner: repo.ownerLogin,
                                    repo: repo.name,
                                    branch: repo.defaultBranch
                                )
                                Task { await loadGraphQL() }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(repo.fullName)
                                        .font(.subheadline.weight(.medium))
                                    Text("Gałąź: \(repo.defaultBranch) · \(repo.isPrivate ? "Prywatne" : "Publiczne")")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Twoje repozytoria GitHub")
                }
            }
            .navigationTitle("Synchronizacja GitHub")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zamknij") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isBusy { ProgressView() }
                }
            }
            .onAppear {
                ownerInput = workspace.activeProject?.githubOwner ?? ""
                repoInput = workspace.activeProject?.githubRepo ?? ""
                branchInput = workspace.activeProject?.githubBranch ?? "main"
            }
        }
    }

    private func loadRepos() async {
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            statusMessage = GitHubClientError.missingToken.localizedDescription
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            repos = try await GitHubClient.shared.listRepositories(token: token)
            statusMessage = "Załadowano \(repos.count) repozytoriów."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func loadGraphQL() async {
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else { return }
        graphqlSummary = try? await GitHubClient.shared.fetchRepositoryGraphQLSummary(
            owner: ownerInput,
            repo: repoInput,
            token: token
        )
    }

    private func pullRepo() async {
        guard let root = workspace.activeProjectRoot else { return }
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            statusMessage = GitHubClientError.missingToken.localizedDescription
            return
        }
        isBusy = true
        defer { isBusy = false }
        workspace.updateActiveProjectGitHub(owner: ownerInput, repo: repoInput, branch: branchInput)
        do {
            let count = try await GitHubClient.shared.pullRepositoryTree(
                owner: ownerInput,
                repo: repoInput,
                branch: branchInput,
                token: token,
                destinationRoot: root,
                fileActor: workspace.fileActor
            )
            workspace.bumpRevision()
            await workspace.refreshFiles()
            await loadGraphQL()
            statusMessage = "Pobrano \(count) plików z \(ownerInput)/\(repoInput) (\(branchInput))."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func pushChanges() async {
        guard let root = workspace.activeProjectRoot else { return }
        guard let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            statusMessage = GitHubClientError.missingToken.localizedDescription
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let sha = try await GitHubClient.shared.commitAndPushChanges(
                owner: ownerInput,
                repo: repoInput,
                branch: branchInput,
                commitMessage: commitMessage,
                token: token,
                projectRoot: root,
                fileActor: workspace.fileActor
            )
            workspace.stagedDiffs = []
            await workspace.refreshFiles()
            statusMessage = "Wypchnięto commit \(sha.prefix(8)) na gałąź \(branchInput)."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
