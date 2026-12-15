import SwiftUI

struct CloudRunnerView: View {
    enum PinnedCloudTab: String, CaseIterable, Identifiable {
        case codespaces = "Codespaces"
        case geminiWeb = "Gemini Web"
        case chatGPTWeb = "ChatGPT Web"

        var id: String { rawValue }
    }

    @Bindable var workspace: WorkspaceManager

    @State private var activePinnedTab: PinnedCloudTab = .codespaces
    @State private var browserURL: URL = URL(string: "https://github.com/codespaces")!
    @State private var reloadToken: Int = 1
    @State private var workflows: [WorkflowDispatchInfo] = []
    @State private var runs: [WorkflowRunInfo] = []
    @State private var selectedRunLog: String = "Wybierz uruchomienie workflow, aby pobrać logi."
    @State private var statusMessage: String?
    @State private var isLoadingActions: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    activePinnedTab = .codespaces
                    openCodespacesForActiveRepo()
                } label: {
                    Label("GitHub Codespaces", systemImage: "cloud.bolt.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(activePinnedTab == .codespaces ? Color.accentColor : Color.secondary.opacity(0.35))
                .controlSize(.small)

                Button {
                    activePinnedTab = .geminiWeb
                    browserURL = URL(string: "https://gemini.google.com")!
                    reloadToken &+= 1
                } label: {
                    Label("Gemini Web (4/Neon)", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .tint(activePinnedTab == .geminiWeb ? Color.accentColor : Color.secondary.opacity(0.35))
                .controlSize(.small)

                Button {
                    activePinnedTab = .chatGPTWeb
                    browserURL = URL(string: "https://chatgpt.com")!
                    reloadToken &+= 1
                } label: {
                    Label("ChatGPT Web", systemImage: "bubble.left.and.bubble.right")
                }
                .buttonStyle(.borderedProminent)
                .tint(activePinnedTab == .chatGPTWeb ? Color.accentColor : Color.secondary.opacity(0.35))
                .controlSize(.small)

                Button {
                    Task { await refreshActions() }
                } label: {
                    Label("Actions", systemImage: "play.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if isLoadingActions {
                    ProgressView().controlSize(.small)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(.bar)

            Divider()

            HStack(spacing: 0) {
                T3PadWebView(url: browserURL, reloadToken: reloadToken)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Text("GitHub Actions — Ciężkie zadania (Python / npm build / Playwright)")
                        .font(.subheadline.weight(.semibold))

                    if workflows.isEmpty {
                        Text("Połącz projekt z repozytorium GitHub i dodaj PAT w Ustawieniach, aby uruchamiać workflow jednym stuknięciem.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Workflowy:")
                            .font(.caption.weight(.semibold))
                        ForEach(workflows) { wf in
                            HStack {
                                Text(wf.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Button("Uruchom") {
                                    Task { await trigger(workflow: wf) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }

                    Divider()

                    Text("Ostatnie uruchomienia:")
                        .font(.caption.weight(.semibold))
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(runs) { run in
                                Button {
                                    Task { await loadLogs(for: run) }
                                } label: {
                                    HStack {
                                        Circle()
                                            .fill(runColor(run))
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading) {
                                            Text(run.name)
                                                .font(.caption.weight(.medium))
                                            Text("\(run.status) · \(run.conclusion ?? "w toku")")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemBackground)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 160)

                    Divider()

                    Text("Strumień logów:")
                        .font(.caption.weight(.semibold))
                    ScrollView {
                        Text(selectedRunLog)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
                }
                .padding(12)
                .frame(width: 340)
            }
        }
        .task {
            openCodespacesForActiveRepo()
            await refreshActions()
        }
    }

    private func openCodespacesForActiveRepo() {
        if let full = workspace.activeProject?.githubFullName,
           let branch = workspace.activeProject?.githubBranch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "https://github.com/codespaces/new?repo=\(full)&ref=\(branch)") {
            browserURL = url
            reloadToken &+= 1
        } else {
            browserURL = URL(string: "https://github.com/codespaces")!
            reloadToken &+= 1
        }
    }

    private func refreshActions() async {
        guard let owner = workspace.activeProject?.githubOwner,
              let repo = workspace.activeProject?.githubRepo,
              let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            return
        }
        isLoadingActions = true
        defer { isLoadingActions = false }

        do {
            async let wfs = GitHubClient.shared.listWorkflows(owner: owner, repo: repo, token: token)
            async let recentRuns = GitHubClient.shared.listWorkflowRuns(owner: owner, repo: repo, token: token)
            workflows = try await wfs
            runs = try await recentRuns
            statusMessage = "Załadowano \(workflows.count) workflowów."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func trigger(workflow: WorkflowDispatchInfo) async {
        guard let owner = workspace.activeProject?.githubOwner,
              let repo = workspace.activeProject?.githubRepo,
              let branch = workspace.activeProject?.githubBranch,
              let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            return
        }
        do {
            try await GitHubClient.shared.triggerWorkflowDispatch(
                owner: owner,
                repo: repo,
                workflowID: workflow.id,
                ref: branch,
                token: token
            )
            statusMessage = "Uruchomiono \(workflow.name) na gałęzi \(branch)."
            try? await Task.sleep(for: .seconds(2))
            await refreshActions()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func loadLogs(for run: WorkflowRunInfo) async {
        guard let owner = workspace.activeProject?.githubOwner,
              let repo = workspace.activeProject?.githubRepo,
              let token = await KeychainStore.shared.loadSecret(for: KeychainStore.githubTokenKey) else {
            return
        }
        do {
            selectedRunLog = try await GitHubClient.shared.fetchRunLogsSummary(
                owner: owner,
                repo: repo,
                runID: run.id,
                token: token
            )
            if let url = URL(string: run.htmlURL) {
                browserURL = url
                reloadToken &+= 1
            }
        } catch {
            selectedRunLog = error.localizedDescription
        }
    }

    private func runColor(_ run: WorkflowRunInfo) -> Color {
        if run.conclusion == "success" { return .green }
        if run.conclusion == "failure" { return .red }
        return .orange
    }
}
