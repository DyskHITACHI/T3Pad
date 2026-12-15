import SwiftUI

struct WorkspaceSidebarView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var bridge: T3BridgeSyncService
    @Binding var selectedTab: WorkspaceTab
    @Binding var showGitHubSync: Bool
    @Binding var showSettings: Bool
    var onOpenNewProject: () -> Void
    var onRevealCodePane: () -> Void

    @State private var searchText: String = ""
    @State private var showNewFileAlert: Bool = false
    @State private var newFilePath: String = "NowyPlik.swift"
    @State private var showNewFolderAlert: Bool = false
    @State private var newFolderPath: String = "Sources"
    @State private var renameTargetPath: String?
    @State private var renameNewPath: String = ""

    private var filteredFiles: [WorkspaceFileNode] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return workspace.files }
        return workspace.files.filter { $0.relativePath.localizedCaseInsensitiveContains(trimmed) }
    }

    private var pinnedProjects: [WorkspaceProject] {
        workspace.projects.filter(\.pinned)
    }

    private var pinnedThreads: [T3SyncedThread] {
        bridge.threads.filter(\.isPinned)
    }

    private var pinnedFiles: [WorkspaceFileNode] {
        workspace.files.filter { !$0.isDirectory && workspace.pinnedFilePaths.contains($0.relativePath) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sticky top "+ Nowy projekt" button above all sections
            Button {
                onOpenNewProject()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                    Text("+ Nowy projekt")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(T3Theme.accentPurple)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(T3Theme.background)

            List {
                // Sekcja 1: Przypięte
                Section("Przypięte") {
                    if pinnedProjects.isEmpty && pinnedThreads.isEmpty && pinnedFiles.isEmpty {
                        Text("Brak przypiętych elementów (przesuń palcem, aby przypiąć).")
                            .font(.caption2)
                            .foregroundStyle(T3Theme.textSecondary)
                    } else {
                        ForEach(pinnedProjects) { proj in
                            Button {
                                bridge.selectedThreadId = nil
                                workspace.selectProject(proj)
                                selectedTab = .codeAndAI
                            } label: {
                                Label(proj.name, systemImage: "pin.fill")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(T3Theme.accentAmber)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button("Odepnij") { workspace.togglePinProject(proj.id) }.tint(.orange)
                            }
                        }

                        ForEach(pinnedThreads) { thread in
                            threadRow(thread)
                        }

                        ForEach(pinnedFiles) { node in
                            fileRow(node)
                        }
                    }
                }

                // Sekcja 2: iPad (wszystkie lokalne projekty na iPadzie, 100% offline)
                Section("iPad") {
                    ForEach(workspace.projects) { project in
                        Button {
                            bridge.selectedThreadId = nil
                            workspace.selectProject(project)
                            selectedTab = .codeAndAI
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: workspace.activeProject?.id == project.id ? "ipad.landscape" : "folder.fill")
                                    .foregroundStyle(workspace.activeProject?.id == project.id ? T3Theme.accentTeal : T3Theme.accentPurple)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.name)
                                        .font(.subheadline.weight(workspace.activeProject?.id == project.id ? .semibold : .regular))
                                        .foregroundStyle(T3Theme.textPrimary)
                                    Text(project.storageSubfolder == "Projects" ? "Documents/Projects" : "Documents/Workspaces")
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(T3Theme.textSecondary)
                                }
                                Spacer()
                                if workspace.activeProject?.id == project.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(T3Theme.accentTeal)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button {
                                workspace.togglePinProject(project.id)
                            } label: {
                                Label(project.pinned ? "Odepnij" : "Przypnij", systemImage: "pin")
                            }
                            .tint(T3Theme.accentAmber)
                        }
                    }
                }

                // Sekcja 3: z t3code (projekty i wątki zsynchronizowane z PC)
                Section {
                    if !bridge.isPaired {
                        Button {
                            showSettings = true
                        } label: {
                            Label("Sparuj z komputerem PC (w Ustawieniach)", systemImage: "link.badge.plus")
                                .font(.caption)
                                .foregroundStyle(T3Theme.accentPurple)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ForEach(bridge.projects) { proj in
                            Button {
                                Task {
                                    await bridge.loadRemoteFiles(projectId: proj.id, subPath: "")
                                    await bridge.loadRemoteDiff(projectId: proj.id)
                                    onRevealCodePane()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "desktopcomputer")
                                        .foregroundStyle(bridge.isConnected ? T3Theme.accentTeal : T3Theme.textSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(proj.title)
                                            .font(.subheadline.weight(.semibold))
                                        Text(proj.workspaceRoot)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(T3Theme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if !bridge.remoteCurrentPath.isEmpty, let pid = bridge.selectedProjectId {
                            Button {
                                let parent = (bridge.remoteCurrentPath as NSString).deletingLastPathComponent
                                Task { await bridge.loadRemoteFiles(projectId: pid, subPath: parent) }
                            } label: {
                                Label(".. (\(bridge.remoteCurrentPath))", systemImage: "arrow.up.left.square")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(T3Theme.accentAmber)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(bridge.remoteFiles.prefix(25)) { entry in
                            Button {
                                if let pid = bridge.selectedProjectId {
                                    Task {
                                        workspace.selectedFilePath = nil
                                        await bridge.openRemoteFile(projectId: pid, entry: entry)
                                        if !entry.isDirectory {
                                            selectedTab = .codeAndAI
                                            onRevealCodePane()
                                        }
                                    }
                                }
                            } label: {
                                HStack {
                                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text")
                                        .foregroundStyle(entry.isDirectory ? T3Theme.accentPurple : T3Theme.accentTeal)
                                    Text(entry.name)
                                        .font(.system(.caption, design: .monospaced))
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(bridge.threads.prefix(8)) { thread in
                            threadRow(thread)
                        }
                    }
                } header: {
                    HStack {
                        Text("z t3code")
                        Spacer()
                        Circle()
                            .fill(bridge.isConnected ? T3Theme.accentTeal : T3Theme.accentAmber)
                            .frame(width: 7, height: 7)
                        Text(bridge.isConnected ? "PC Host" : "Offline")
                            .font(.caption2)
                            .foregroundStyle(T3Theme.textSecondary)
                    }
                }

                // Sekcja 4: Pliki i projekty z iPada
                Section {
                    ForEach(filteredFiles) { node in
                        if node.isDirectory {
                            HStack {
                                Label(node.relativePath, systemImage: "folder.fill")
                                    .foregroundStyle(T3Theme.accentPurple)
                                    .font(.subheadline)
                                Spacer()
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Zmień nazwę") {
                                    renameTargetPath = node.relativePath
                                    renameNewPath = node.relativePath
                                }
                                .tint(T3Theme.accentBlue)
                            }
                        } else {
                            fileRow(node)
                        }
                    }
                } header: {
                    HStack {
                        Text("Pliki i projekty z iPada (\(filteredFiles.count))")
                        Spacer()
                        Button {
                            showNewFolderAlert = true
                        } label: {
                            Image(systemName: "folder.badge.plus")
                        }
                        .buttonStyle(.plain)
                        Button {
                            showNewFileAlert = true
                        } label: {
                            Image(systemName: "doc.badge.plus")
                        }
                        .buttonStyle(.plain)
                        Button {
                            Task { await workspace.refreshFiles() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Szukaj pliku lub projektu...")
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(T3Theme.background)
        }
        .background(T3Theme.background)
        .alert("Nowy plik na iPadzie", isPresented: $showNewFileAlert) {
            TextField("Ścieżka względna, np. src/Hero.tsx", text: $newFilePath)
            Button("Anuluj", role: .cancel) {}
            Button("Utwórz") {
                let path = newFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { return }
                Task {
                    await workspace.createNewFile(relativePath: path)
                    selectedTab = .codeAndAI
                    onRevealCodePane()
                }
            }
        }
        .alert("Nowy folder na iPadzie", isPresented: $showNewFolderAlert) {
            TextField("Nazwa folderu, np. Sources/Utils", text: $newFolderPath)
            Button("Anuluj", role: .cancel) {}
            Button("Utwórz") {
                let path = newFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { return }
                Task { await workspace.createFolder(relativePath: path) }
            }
        }
        .alert("Zmień nazwę", isPresented: Binding(
            get: { renameTargetPath != nil },
            set: { if !$0 { renameTargetPath = nil } }
        )) {
            TextField("Nowa nazwa / ścieżka", text: $renameNewPath)
            Button("Anuluj", role: .cancel) { renameTargetPath = nil }
            Button("Zapisz") {
                if let old = renameTargetPath {
                    let next = renameNewPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    renameTargetPath = nil
                    guard !next.isEmpty, next != old else { return }
                    Task { await workspace.renameWorkspaceItem(from: old, to: next) }
                }
            }
        }
    }

    @ViewBuilder
    private func fileRow(_ node: WorkspaceFileNode) -> some View {
        Button {
            Task {
                await workspace.openFile(relativePath: node.relativePath)
                selectedTab = .codeAndAI
                onRevealCodePane()
            }
        } label: {
            HStack {
                Image(systemName: iconForFile(node))
                    .foregroundStyle(node.isBinary ? .orange : T3Theme.accentTeal)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.relativePath)
                        .font(.system(.subheadline, design: .monospaced))
                        .lineLimit(1)
                    Text(ByteCountFormatter.string(fromByteCount: node.sizeBytes, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(T3Theme.textSecondary)
                }
                Spacer()
                if workspace.selectedFilePath == node.relativePath {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(T3Theme.accentPurple)
                }
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await workspace.deleteWorkspaceFile(relativePath: node.relativePath) }
            } label: {
                Label("Usuń", systemImage: "trash")
            }

            Button {
                renameTargetPath = node.relativePath
                renameNewPath = node.relativePath
            } label: {
                Label("Zmień nazwę", systemImage: "pencil")
            }
            .tint(T3Theme.accentBlue)

            Button {
                workspace.togglePinFile(node.relativePath)
            } label: {
                Label(workspace.pinnedFilePaths.contains(node.relativePath) ? "Odepnij" : "Przypnij", systemImage: "pin")
            }
            .tint(T3Theme.accentAmber)
        }
    }

    @ViewBuilder
    private func threadRow(_ thread: T3SyncedThread) -> some View {
        Button {
            Task {
                await bridge.selectThread(thread)
                selectedTab = .codeAndAI
            }
        } label: {
            HStack(spacing: 8) {
                if thread.isRunning {
                    ProgressView().controlSize(.mini)
                } else if thread.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(T3Theme.accentAmber)
                } else {
                    Image(systemName: thread.isSettled ? "checkmark.seal.fill" : "bubble.left.and.bubble.right")
                        .font(.caption2)
                        .foregroundStyle(thread.isSettled ? T3Theme.accentTeal : T3Theme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(thread.title)
                        .font(.caption.weight(bridge.selectedThreadId == thread.id ? .bold : .medium))
                        .foregroundStyle(T3Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(thread.accountBadge)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(T3Theme.accentPurple.opacity(0.25))
                            .clipShape(Capsule())
                        Text(thread.modelId)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(T3Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(thread.relativeTimeLabel)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(T3Theme.textSecondary)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button {
                Task { await bridge.organizeThread(thread.id, action: thread.isSettled ? "unsettle" : "settle") }
            } label: {
                Label(thread.isSettled ? "Unsettle" : "Settle", systemImage: "checkmark.seal")
            }
            .tint(T3Theme.accentTeal)

            Button {
                Task { await bridge.organizeThread(thread.id, action: thread.isPinned ? "unpin" : "pin") }
            } label: {
                Label(thread.isPinned ? "Odepnij" : "Przypnij", systemImage: "pin")
            }
            .tint(T3Theme.accentAmber)
        }
    }

    private func iconForFile(_ node: WorkspaceFileNode) -> String {
        if node.isBinary { return "photo.on.rectangle" }
        let ext = URL(fileURLWithPath: node.relativePath).pathExtension.lowercased()
        switch ext {
        case "tsx", "ts", "jsx", "js": return "curlybraces"
        case "swift": return "swift"
        case "html", "css": return "safari"
        case "py": return "terminal"
        case "json", "yml", "yaml": return "doc.badge.gearshape"
        case "md": return "doc.richtext"
        default: return "doc.text"
        }
    }
}
