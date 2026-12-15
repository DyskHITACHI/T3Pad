import SwiftUI

struct RootSplitView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var localServer: LocalHTTPServer
    @Bindable var mediaComposer: MediaComposerService
    @Bindable var downloadManager: BackgroundDownloadManager
    @Binding var consoleLogs: [PreviewConsoleEntry]

    @State private var selectedTab: WorkspaceTab = .codeAndAI
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showInspector: Bool = true
    @State private var showSettings: Bool = false
    @State private var showGitHubSync: Bool = false
    @State private var previewReloadToken: Int = 1

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebarView(
                workspace: workspace,
                selectedTab: $selectedTab,
                showGitHubSync: $showGitHubSync,
                showSettings: $showSettings
            )
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
        } detail: {
            HStack(spacing: 0) {
                mainWorkspacePane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showInspector {
                    Divider()
                    TaskQueueInspectorView(
                        agent: agent,
                        workspace: workspace,
                        onOpenDiff: {
                            selectedTab = .diff
                        }
                    )
                    .frame(width: 310)
                }
            }
            .navigationTitle(workspace.activeProject?.name ?? "T3Pad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .principal) {
                    Picker("Tryb obszaru roboczego", selection: $selectedTab) {
                        ForEach(WorkspaceTab.allCases) { tab in
                            Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 640)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showGitHubSync = true
                    } label: {
                        Label("GitHub", systemImage: "arrow.triangle.branch")
                    }

                    Button {
                        withAnimation(.snappy) {
                            showInspector.toggle()
                        }
                    } label: {
                        Label("Kolejka T3", systemImage: showInspector ? "sidebar.right" : "checklist")
                    }

                    Button {
                        showSettings = true
                    } label: {
                        Label("Ustawienia", systemImage: "gearshape")
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showGitHubSync) {
            GitHubSyncSheet(workspace: workspace)
        }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsSheet(agent: agent, modelCatalog: modelCatalog)
        }
        .onChange(of: workspace.workspaceRevision) { _, _ in
            previewReloadToken &+= 1
        }
    }

    @ViewBuilder
    private var mainWorkspacePane: some View {
        switch selectedTab {
        case .codeAndAI:
            CodeAndAgentView(workspace: workspace, modelCatalog: modelCatalog, agent: agent)
        case .diff:
            DiffReviewView(workspace: workspace, onOpenGitHubPush: { showGitHubSync = true })
        case .livePreview:
            LivePreviewView(
                workspace: workspace,
                localServer: localServer,
                consoleLogs: $consoleLogs,
                reloadToken: $previewReloadToken
            )
        case .cloudBrowser:
            CloudRunnerView(workspace: workspace)
        case .mediaStudio:
            MediaStudioView(
                workspace: workspace,
                modelCatalog: modelCatalog,
                agent: agent,
                mediaComposer: mediaComposer
            )
        case .downloads:
            BackgroundDownloadsView(
                workspace: workspace,
                downloadManager: downloadManager
            )
        }
    }
}
