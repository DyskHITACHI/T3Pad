import SwiftUI
import UniformTypeIdentifiers

struct NewProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var workspace: WorkspaceManager
    var onOpenGitHubClone: () -> Void
    var onProjectCreated: () -> Void

    @State private var projectName: String = ""
    @State private var selectedTemplate: ProjectTemplate = .webHTML
    @State private var showDocumentImporter: Bool = false
    @State private var statusBanner: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("a) Nowy projekt lokalny na iPadzie (Documents/Projects)") {
                    TextField("Nazwa projektu (np. Łapacz Terminów)", text: $projectName)
                        .autocorrectionDisabled()

                    Picker("Szablon startowy", selection: $selectedTemplate) {
                        ForEach(ProjectTemplate.allCases) { tpl in
                            Label(tpl.rawValue, systemImage: tpl.systemImage).tag(tpl)
                        }
                    }

                    Button {
                        let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = name.isEmpty ? "Nowy projekt" : name
                        Task {
                            _ = await workspace.createProject(name: finalName, template: selectedTemplate)
                            onProjectCreated()
                            dismiss()
                        }
                    } label: {
                        Label("Utwórz i otwórz w edytorze", systemImage: "plus.rectangle.fill.on.folder.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(T3Theme.accentPurple)
                }

                Section("b) Import z aplikacji Pliki (Files)") {
                    Button {
                        showDocumentImporter = true
                    } label: {
                        Label("Wybierz folder lub pliki z iPada / iCloud", systemImage: "folder.badge.plus")
                    }
                    if let statusBanner {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(T3Theme.accentTeal)
                    }
                }

                Section("c) Repozytorium GitHub") {
                    Button {
                        dismiss()
                        onOpenGitHubClone()
                    } label: {
                        Label("Podłącz lub sklonuj repozytorium z GitHuba", systemImage: "arrow.triangle.branch")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(T3Theme.background)
            .navigationTitle("+ Nowy projekt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zamknij") { dismiss() }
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
                        statusBanner = "Zaimportowano \(count) plików."
                        onProjectCreated()
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
