import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceSidebarView: View {
    @Bindable var workspace: WorkspaceManager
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
