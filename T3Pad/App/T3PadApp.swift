import SwiftUI

@main
struct T3PadApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    @State private var workspace = WorkspaceManager()
    @State private var modelCatalog = ModelCatalogService()
    @State private var agent = AgentOrchestrator()
    @State private var bridge = T3BridgeSyncService()
    @State private var localServer = LocalHTTPServer()
    @State private var mediaComposer = MediaComposerService()
    @State private var downloadManager = BackgroundDownloadManager()
    @State private var consoleLogs: [PreviewConsoleEntry] = []

    var body: some Scene {
        WindowGroup {
            RootSplitView(
                workspace: workspace,
                modelCatalog: modelCatalog,
                agent: agent,
                bridge: bridge,
                localServer: localServer,
                mediaComposer: mediaComposer,
                downloadManager: downloadManager,
                consoleLogs: $consoleLogs
            )
            .preferredColorScheme(.dark)
            .task {
                localServer.start(preferredPort: 8080)
                localServer.updateSnapshot(from: workspace)
                await CompletionNotificationService.shared.configureAndRequestPermission()
                await bridge.restoreAndStartPolling()
                await modelCatalog.syncAllConfiguredProvidersIfStale()
                await agent.restoreCheckpointIfNeeded(workspace: workspace, catalog: modelCatalog)
            }
            .onChange(of: workspace.workspaceRevision) { _, _ in
                localServer.updateSnapshot(from: workspace)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await workspace.refreshFiles()
                        localServer.start(preferredPort: 8080)
                        localServer.updateSnapshot(from: workspace)
                        await bridge.syncAll()
                        await modelCatalog.syncAllConfiguredProvidersIfStale()
                        await agent.restoreCheckpointIfNeeded(workspace: workspace, catalog: modelCatalog)
                    }
                } else if newPhase == .background, agent.isRunning {
                    CompletionNotificationService.shared.beginBackgroundGraceTask(reason: "T3Pad-Background-Agent")
                }
            }
        }
    }
}
