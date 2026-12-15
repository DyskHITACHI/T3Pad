import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceSidebarView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var bridge: T3BridgeSyncService
    @Binding var selectedTab: WorkspaceTab
    @Binding var showGitHubSync: Bool
    @Binding var showSettings: Bool

    @State private var searchText: String = ""
    @State private var showNewProjectAlert: Bool = false
    @State private var newProjectName: String = ""
    @State private var showNewFileAlert: Bool = false
    @State private var newFilePath: String = "src/NowyKomponent.tsx"
    @State private var showDocumentImporter: Bool = false
    @State private var importStatusMessage: String?

    private var filteredFiles: [WorkspaceFileNode] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return workspace.files
        }
        return workspace.files.filter {
            $0.relativePath.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            if bridge.isPaired {
                Section("Wątki PC T3 Code (\(bridge.threads.count))") {
                    ForEach(bridge.threads.prefix(12)) { thread in
                        Button {
                            Task {
                                await bridge.selectThread(thread)
                                selectedTab = .codeAndAI
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if thread.isRunning {
                                    ProgressView()
                                        .controlSize(.mini)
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
                }

                if !bridge.projects.isEmpty {
                    Section("Projekty PC (\(bridge.hostName))") {
                        ForEach(bridge.projects) { proj in
                            Button {
                                Task {
                                    await bridge.loadRemoteFiles(projectId: proj.id, subPath: "")
                                    await bridge.loadRemoteDiff(projectId: proj.id)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "externaldrive.connected.to.line.below")
                                        .foregroundStyle(T3Theme.accentTeal)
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

                        ForEach(bridge.remoteFiles.prefix(40)) { entry in
                            Button {
                                if let pid = bridge.selectedProjectId {
                                    Task {
                                        workspace.selectedFilePath = nil
                                        await bridge.openRemoteFile(projectId: pid, entry: entry)
                                        if !entry.isDirectory {
                                            selectedTab = .codeAndAI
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
                    }
                }
            }

            Section("Projekty (Pliki / Files)") {
                Picker("Aktywny projekt", selection: Binding(
                    get: { workspace.activeProject?.id ?? UUID() },
                    set: { id in
                        if let proj = workspace.projects.first(where: { $0.id == id }) {
                            workspace.selectProject(proj)
                        }
                    }
                )) {
                    ForEach(workspace.projects) { project in
                        Text(project.name).tag(project.id)
                    }
                }

                HStack {
                    Button {
                        showNewProjectAlert = true
                    } label: {
                        Label("Nowy projekt", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        showDocumentImporter = true
                    } label: {
                        Label("Importuj z Files", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if let importStatusMessage {
                    Text(importStatusMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(filteredFiles) { node in
                    if node.isDirectory {
                        Label(node.relativePath, systemImage: "folder.fill")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    } else {
                        Button {
                            Task {
                                await workspace.openFile(relativePath: node.relativePath)
                                selectedTab = .codeAndAI
                            }
                        } label: {
                            HStack {
                                Image(systemName: iconForFile(node))
                                    .foregroundStyle(node.isBinary ? .orange : .accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(node.relativePath)
                                        .font(.system(.subheadline, design: .monospaced))
                                        .lineLimit(1)
                                    Text(ByteCountFormatter.string(fromByteCount: node.sizeBytes, countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if workspace.selectedFilePath == node.relativePath {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task {
                                    await workspace.deleteWorkspaceFile(relativePath: node.relativePath)
                                }
                            } label: {
                                Label("Usuń", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Pliki (\(filteredFiles.count))")
                    Spacer()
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

            Section("Środowisko sprzętowe") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("iPad (A16 · 6 GB RAM)", systemImage: "cpu")
                        .font(.caption.weight(.semibold))
                    Text("AI routing: BYOK Cloud API (limit odczytu plików: 500 KB). Foldery widoczne bezpośrednio w aplikacji Pliki (Files).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let fullName = workspace.activeProject?.githubFullName {
                        Button {
                            showGitHubSync = true
                        } label: {
                            Label(fullName, systemImage: "arrow.triangle.branch")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .searchable(text: $searchText, prompt: "Szukaj pliku w projekcie...")
        .listStyle(.sidebar)
        .alert("Nowy projekt lokalny", isPresented: $showNewProjectAlert) {
            TextField("Nazwa projektu", text: $newProjectName)
            Button("Anuluj", role: .cancel) { newProjectName = "" }
            Button("Utwórz") {
                let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                newProjectName = ""
                guard !name.isEmpty else { return }
                Task {
                    _ = await workspace.createProject(name: name)
                }
            }
        } message: {
            Text("Folder zostanie utworzony w Documents/Workspaces i udostępniony w aplikacji Pliki.")
        }
        .alert("Nowy plik w workspace", isPresented: $showNewFileAlert) {
            TextField("Ścieżka względna, np. src/Hero.tsx", text: $newFilePath)
            Button("Anuluj", role: .cancel) {}
            Button("Utwórz") {
                let path = newFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { return }
                Task {
                    await workspace.createNewFile(relativePath: path)
                    selectedTab = .codeAndAI
                }
            }
        }
        .sheet(isPresented: $showDocumentImporter) {
            DocumentImportPicker(
                contentTypes: [.folder, .item, .sourceCode, .plainText],
                allowsMultiple: true
            ) { urls in
                showDocumentImporter = false
                guard !urls.isEmpty else { return }
                Task {
                    let count = await workspace.importPickedDocuments(urls)
                    importStatusMessage = "Zaimportowano \(count) plików do projektu."
                }
            }
        }
    }

    private func iconForFile(_ node: WorkspaceFileNode) -> String {
        if node.isBinary { return "photo.on.rectangle" }
        let ext = URL(fileURLWithPath: node.relativePath).pathExtension.lowercased()
        switch ext {
        case "tsx", "ts", "jsx", "js": return "curlybraces"
        case "html", "css": return "safari"
        case "py": return "terminal"
        case "json", "yml", "yaml": return "doc.badge.gearshape"
        case "md": return "doc.richtext"
        default: return "doc.text"
        }
    }
}
