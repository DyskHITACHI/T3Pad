import SwiftUI

@main
struct T3PadApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    @State private var workspace = WorkspaceManager()
    @State private var agent = AgentOrchestrator()
    @State private var localServer = LocalHTTPServer()
    @State private var mediaComposer = MediaComposerService()
    @State private var downloadManager = BackgroundDownloadManager()
    @State private var consoleLogs: [PreviewConsoleEntry] = []

    var body: some Scene {
        WindowGroup {
            RootSplitView(
                workspace: workspace,
                agent: agent,
                localServer: localServer,
                mediaComposer: mediaComposer,
                downloadManager: downloadManager,
                consoleLogs: $consoleLogs
            )
            .task {
                localServer.start(preferredPort: 8080)
                localServer.updateSnapshot(from: workspace)
                await agent.restoreCheckpointIfNeeded(workspace: workspace)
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
                        await agent.restoreCheckpointIfNeeded(workspace: workspace)
                    }
                }
            }
        }
    }
}
