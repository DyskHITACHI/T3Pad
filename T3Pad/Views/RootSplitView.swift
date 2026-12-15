import SwiftUI

struct RootSplitView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var bridge: T3BridgeSyncService
    @Bindable var localServer: LocalHTTPServer
    @Bindable var mediaComposer: MediaComposerService
    @Bindable var downloadManager: BackgroundDownloadManager
    @Binding var consoleLogs: [PreviewConsoleEntry]

    @State private var selectedTab: WorkspaceTab = .codeAndAI
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showInspector: Bool = true
    @State private var showSettings: Bool = false
    @State private var showGitHubSync: Bool = false
    @State private var showGitDiffDrawer: Bool = false
    @State private var previewReloadToken: Int = 1

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebarView(
                workspace: workspace,
                bridge: bridge,
                selectedTab: $selectedTab,
                showGitHubSync: $showGitHubSync,
                showSettings: $showSettings
            )
            .navigationSplitViewColumnWidth(min: 250, ideal: 295, max: 355)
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
                    .frame(maxWidth: 720)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showGitDiffDrawer = true
                    } label: {
                        Label("Git Diff", systemImage: "doc.text.magnifyingglass")
                    }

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
                        Label("Ustawienia", systemImage: bridge.isConnected ? "link.circle.fill" : "gearshape")
                    }
                }
            }
        }
        .background(T3Theme.background)
        .preferredColorScheme(.dark)
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $showGitHubSync) {
            GitHubSyncSheet(workspace: workspace)
        }
        .sheet(isPresented: $showGitDiffDrawer) {
            GitDiffDrawerView(workspace: workspace, bridge: bridge)
        }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsSheet(agent: agent, modelCatalog: modelCatalog, bridge: bridge)
        }
        .onChange(of: workspace.workspaceRevision) { _, _ in
            previewReloadToken &+= 1
        }
    }

    @ViewBuilder
    private var mainWorkspacePane: some View {
        switch selectedTab {
        case .codeAndAI:
            CodeAndAgentView(workspace: workspace, modelCatalog: modelCatalog, agent: agent, bridge: bridge)
        case .diff:
            DiffReviewView(workspace: workspace, onOpenGitHubPush: { showGitHubSync = true })
        case .usage:
            UsageDashboardView(bridge: bridge)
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
