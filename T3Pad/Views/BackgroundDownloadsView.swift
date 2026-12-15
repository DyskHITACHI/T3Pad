import SwiftUI

struct BackgroundDownloadsView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var downloadManager: BackgroundDownloadManager

    @State private var urlInput: String = "https://raw.githubusercontent.com/evanw/esbuild/main/README.md"
    @State private var destPathInput: String = "downloads/esbuild-readme.md"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pobieranie w tle (URLSession + BGContinuedProcessingTask)")
                    .font(.title3.weight(.semibold))
                Text("Zasoby trafiają bezpośrednio do folderu aktywnego projektu w aplikacji Pliki, nawet po zablokowaniu ekranu lub przełączeniu na wideo PiP.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                TextField("Adres URL zasobu (HTTPS)", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                HStack {
                    TextField("Ścieżka docelowa w projekcie", text: $destPathInput)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Button {
                        downloadManager.enqueueDownload(
                            urlString: urlInput,
                            destinationRelativePath: destPathInput,
                            workspace: workspace
                        )
                    } label: {
                        Label("Pobierz w tle", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))

            if downloadManager.downloads.isEmpty {
                ContentUnavailableView(
                    "Brak aktywnych pobierań",
                    systemImage: "tray.and.arrow.down",
                    description: Text("Dodaj adres pliku lub paczki danych powyżej, aby pobrać ją poza procesem UI.")
                )
            } else {
                List(downloadManager.downloads) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.destinationRelativePath)
                                .font(.system(.subheadline, design: .monospaced))
                            Spacer()
                            Text(item.state.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(statusColor(item.state))
                        }

                        Text(item.sourceURL.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        ProgressView(value: item.progress)

                        if let err = item.errorMessage {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.insetGrouped)
            }
        }
        .padding(20)
    }

    private func statusColor(_ state: BackgroundDownloadItem.State) -> Color {
        switch state {
        case .queued: return .secondary
        case .downloading: return .accentColor
        case .completed: return .green
        case .failed: return .red
        }
    }
}
