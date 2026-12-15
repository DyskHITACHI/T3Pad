import AVKit
import PhotosUI
import SwiftUI

struct MediaStudioView: View {
    @Bindable var workspace: WorkspaceManager
    @Bindable var modelCatalog: ModelCatalogService
    @Bindable var agent: AgentOrchestrator
    @Bindable var mediaComposer: MediaComposerService

    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var storyboardPrompt: String = "Stwórz dynamiczny montaż 16:9 z płynnymi przejściami na bazie wybranych ujęć."
    @State private var saveToPhotoLibrary: Bool = true
    @State private var player: AVPlayer?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Studio Mediów & Wideo MP4 (AVFoundation)")
                            .font(.title3.weight(.semibold))
                        Text(mediaComposer.statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PhotosPicker(
                        selection: $pickedItems,
                        maxSelectionCount: 10,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Label("Wybierz z galerii", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if mediaComposer.isProcessing {
                    ProgressView(value: mediaComposer.exportProgress) {
                        Text("Przetwarzanie sprzętowe (BGContinuedProcessingTask)...")
                            .font(.caption)
                    }
                }

                if !mediaComposer.importedAssets.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Zaimportowane zasoby (\(mediaComposer.importedAssets.count))")
                            .font(.headline)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(mediaComposer.importedAssets) { asset in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Image(systemName: asset.kind == .video ? "video.fill" : "photo.fill")
                                            .font(.title2)
                                            .foregroundStyle(Color.accentColor)
                                        Text(asset.displayName)
                                            .font(.caption.monospaced())
                                            .lineLimit(1)
                                        Text(asset.relativePath)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(12)
                                    .frame(width: 170, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scenorys AI (BYOK Cloud Vision)")
                            .font(.headline)
                        TextField("Opisz styl i tempo montażu...", text: $storyboardPrompt, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)

                        HStack {
                            Button {
                                Task {
                                    await mediaComposer.generateAIStoryboard(
                                        prompt: storyboardPrompt,
                                        provider: agent.selectedProvider,
                                        baseURL: modelCatalog.baseURL(for: agent.selectedProvider),
                                        model: agent.selectedModel
                                    )
                                }
                            } label: {
                                Label("Generuj scenorys AI", systemImage: "sparkles")
                            }
                            .buttonStyle(.bordered)
                            .disabled(mediaComposer.isProcessing)

                            Toggle("Zapisz też w Zdjęciach", isOn: $saveToPhotoLibrary)
                                .toggleStyle(.switch)
                                .frame(maxWidth: 230)

                            Spacer()

                            Button {
                                Task {
                                    await mediaComposer.exportMP4(
                                        workspace: workspace,
                                        saveToPhotoLibrary: saveToPhotoLibrary
                                    )
                                    if let url = mediaComposer.lastExportedVideoURL {
                                        player = AVPlayer(url: url)
                                    }
                                }
                            } label: {
                                Label("Renderuj MP4", systemImage: "film")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(mediaComposer.isProcessing)
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
                }

                if let plan = mediaComposer.storyboard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scenorys: \(plan.title) (\(plan.aspectRatio))")
                            .font(.headline)
                        Text(plan.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ForEach(plan.steps) { step in
                            HStack {
                                Text(step.assetName)
                                    .font(.caption.monospaced())
                                Spacer()
                                Text(step.caption)
                                    .font(.caption)
                                Text("\(String(format: "%.1f", step.durationSeconds))s · \(step.transition)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemBackground)))
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
                }

                if let player {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Wyrenderowany plik MP4")
                            .font(.headline)
                        VideoPlayer(player: player)
                            .frame(height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(20)
        }
        .onChange(of: pickedItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let copy = newItems
            pickedItems = []
            Task {
                await mediaComposer.importPickedMedia(items: copy, workspace: workspace)
            }
        }
    }
}
