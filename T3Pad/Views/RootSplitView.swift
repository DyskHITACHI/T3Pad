import SwiftUI
import UIKit

struct RootSplitView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var bridge: T3BridgeSyncService
    @Bindable var localServer: LocalHTTPServer
    @Bindable var mediaComposer: MediaComposerService
    @Bindable var downloadManager: BackgroundDownloadManager
    @Binding var consoleLogs: [PreviewConsoleEntry]

    private static let layoutModeKey = "t3pad.layout.mode"
    private static let twoPanelRatioKey = "t3pad.layout.twoPanelRatio"
    private static let threePanelCodeRatioKey = "t3pad.layout.threePanelCodeRatio"
    private static let inspectorWidthKey = "t3pad.layout.inspectorWidth"

    @State private var selectedTab: WorkspaceTab = .codeAndAI
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var layoutMode: WorkspaceLayoutMode = .fullThree
    @State private var twoPanelCodeRatio: CGFloat = 0.50
    @State private var threePanelCodeRatio: CGFloat = 0.45
    @State private var inspectorWidth: CGFloat = 300
    @State private var inspectorDragStartWidth: CGFloat?
    @State private var inspectorMidHaptic: Bool = false

    @State private var showSettings: Bool = false
    @State private var showGitHubSync: Bool = false
    @State private var showGitDiffDrawer: Bool = false
    @State private var showNewProjectSheet: Bool = false
    @State private var previewReloadToken: Int = 1

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebarView(
                workspace: workspace,
                bridge: bridge,
                selectedTab: $selectedTab,
                showGitHubSync: $showGitHubSync,
                showSettings: $showSettings,
                onOpenNewProject: { showNewProjectSheet = true },
                onRevealCodePane: {
                    if layoutMode == .chatOnly {
                        withAnimation(.snappy) {
                            setLayoutMode(.splitTwo)
                        }
                    }
                }
            )
            .navigationSplitViewColumnWidth(min: 255, ideal: 295, max: 355)
        } detail: {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    mainWorkspacePane(totalDetailWidth: geo.size.width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if layoutMode == .fullThree {
                        inspectorBottomSplitHandle(totalDetailWidth: geo.size.width)
                        TaskQueueInspectorView(
                            agent: agent,
                            workspace: workspace,
                            onOpenDiff: {
                                selectedTab = .diff
                            },
                            onCollapse: {
                                withAnimation(.snappy) {
                                    setLayoutMode(.splitTwo)
                                }
                            }
                        )
                        .frame(width: min(max(220, inspectorWidth), max(240, geo.size.width * 0.45)))
                    }
                }
            }
            .navigationTitle(workspace.activeProject?.name ?? "T3Pad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .principal) {
                    Picker("Tryb obszaru roboczego", selection: $selectedTab) {
                        ForEach(WorkspaceTab.segmentedTabs) { tab in
                            Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 700)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.snappy) { selectedTab = .remoteDesktop }
                    } label: {
                        Label("Pulpit PC", systemImage: "desktopcomputer")
                    }
                    .tint(selectedTab == .remoteDesktop ? T3Theme.accentPurple : nil)

                    Button {
                        withAnimation(.snappy) { selectedTab = .windowsSandbox }
                    } label: {
                        Label("Windows", systemImage: "macwindow")
                    }
                    .tint(selectedTab == .windowsSandbox ? T3Theme.accentBlue : nil)

                    // Restore edge pills for collapsed panels
                    if selectedTab == .codeAndAI && layoutMode == .chatOnly {
                        Button {
                            withAnimation(.snappy) { setLayoutMode(.splitTwo) }
                        } label: {
                            Label("Kod", systemImage: "sidebar.left")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(T3Theme.accentPurple)
                    }

                    if layoutMode != .fullThree {
                        Button {
                            withAnimation(.snappy) { setLayoutMode(.fullThree) }
                        } label: {
                            Label("Kolejka", systemImage: "checklist")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(T3Theme.accentTeal)
                    }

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

                    // 3-Mode Layout Switcher: tap cycles 1 -> 2 -> 3 panels; long-press shows menu
                    Button {
                        withAnimation(.snappy) {
                            setLayoutMode(layoutMode.nextMode)
                        }
                    } label: {
                        Label(layoutMode.rawValue, systemImage: layoutMode.systemImage)
                    }
                    .contextMenu {
                        ForEach(WorkspaceLayoutMode.allCases) { mode in
                            Button {
                                withAnimation(.snappy) { setLayoutMode(mode) }
                            } label: {
                                Label(
                                    mode.rawValue,
                                    systemImage: layoutMode == mode ? "checkmark.circle.fill" : mode.systemImage
                                )
                            }
                        }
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
        .onAppear {
            loadPersistedLayout()
        }
        .sheet(isPresented: $showNewProjectSheet) {
            NewProjectSheet(
                workspace: workspace,
                onOpenGitHubClone: { showGitHubSync = true },
                onProjectCreated: {
                    bridge.selectedThreadId = nil
                    selectedTab = .codeAndAI
                    if layoutMode == .chatOnly {
                        setLayoutMode(.splitTwo)
                    }
                }
            )
        }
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
    private func mainWorkspacePane(totalDetailWidth: CGFloat) -> some View {
        switch selectedTab {
        case .codeAndAI:
            let ratioBinding = Binding<CGFloat>(
                get: { layoutMode == .fullThree ? threePanelCodeRatio : twoPanelCodeRatio },
                set: { newValue in
                    if layoutMode == .fullThree {
                        threePanelCodeRatio = newValue
                        UserDefaults.standard.set(Double(newValue), forKey: Self.threePanelCodeRatioKey)
                    } else {
                        twoPanelCodeRatio = newValue
                        UserDefaults.standard.set(Double(newValue), forKey: Self.twoPanelRatioKey)
                    }
                }
            )
            CodeAndAgentView(
                workspace: workspace,
                modelCatalog: modelCatalog,
                agent: agent,
                bridge: bridge,
                showCodePane: layoutMode != .chatOnly,
                codePaneRatio: ratioBinding,
                onCollapseCodePane: {
                    withAnimation(.snappy) { setLayoutMode(.chatOnly) }
                },
                onDoubleTapResetRatio: {
                    withAnimation(.snappy) {
                        ratioBinding.wrappedValue = 0.50
                    }
                }
            )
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
        case .remoteDesktop:
            RemoteDesktopView()
        case .windowsSandbox:
            WindowsSandboxView()
        }
    }

    private func inspectorBottomSplitHandle(totalDetailWidth: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(T3Theme.border)
                .frame(width: 1)

            Capsule()
                .fill(T3Theme.textSecondary.opacity(0.75))
                .frame(width: 6, height: 42)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .padding(.bottom, 108)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if inspectorDragStartWidth == nil {
                                inspectorDragStartWidth = inspectorWidth
                                inspectorMidHaptic = false
                            }
                            let start = inspectorDragStartWidth ?? inspectorWidth
                            let proposed = start - value.translation.width
                            if proposed < 155 {
                                inspectorDragStartWidth = nil
                                withAnimation(.snappy) { setLayoutMode(.splitTwo) }
                                return
                            }
                            let maxW = max(260, totalDetailWidth * 0.45)
                            let clamped = max(220, min(maxW, proposed))
                            let targetThird = totalDetailWidth / 3.0
                            if abs(clamped - targetThird) < 12 && !inspectorMidHaptic {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                inspectorMidHaptic = true
                            } else if abs(clamped - targetThird) >= 24 {
                                inspectorMidHaptic = false
                            }
                            inspectorWidth = clamped
                            UserDefaults.standard.set(Double(clamped), forKey: Self.inspectorWidthKey)
                        }
                        .onEnded { _ in
                            inspectorDragStartWidth = nil
                            inspectorMidHaptic = false
                        }
                )
                .onTapGesture(count: 2) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.snappy) {
                        inspectorWidth = max(240, min(totalDetailWidth * 0.33, 360))
                        threePanelCodeRatio = 0.50
                        UserDefaults.standard.set(Double(inspectorWidth), forKey: Self.inspectorWidthKey)
                        UserDefaults.standard.set(0.50, forKey: Self.threePanelCodeRatioKey)
                    }
                }
        }
        .frame(width: 14)
    }

    private func setLayoutMode(_ mode: WorkspaceLayoutMode) {
        layoutMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.layoutModeKey)
    }

    private func loadPersistedLayout() {
        if let raw = UserDefaults.standard.string(forKey: Self.layoutModeKey),
           let saved = WorkspaceLayoutMode(rawValue: raw) {
            layoutMode = saved
        }
        let savedTwo = UserDefaults.standard.double(forKey: Self.twoPanelRatioKey)
        if savedTwo >= 0.22 && savedTwo <= 0.72 {
            twoPanelCodeRatio = CGFloat(savedTwo)
        }
        let savedThree = UserDefaults.standard.double(forKey: Self.threePanelCodeRatioKey)
        if savedThree >= 0.22 && savedThree <= 0.72 {
            threePanelCodeRatio = CGFloat(savedThree)
        }
        let savedInsp = UserDefaults.standard.double(forKey: Self.inspectorWidthKey)
        if savedInsp >= 220 && savedInsp <= 500 {
            inspectorWidth = CGFloat(savedInsp)
        }
    }
}
