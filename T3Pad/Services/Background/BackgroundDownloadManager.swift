import Foundation
import Observation

@Observable
@MainActor
final class BackgroundDownloadManager {
    var downloads: [BackgroundDownloadItem] = []

    func enqueueDownload(
        urlString: String,
        destinationRelativePath: String,
        workspace: WorkspaceManager
    ) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let root = workspace.activeProjectRoot else {
            return
        }

        let cleanRel = destinationRelativePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetRel = cleanRel.isEmpty ? "downloads/\(url.lastPathComponent)" : cleanRel

        let item = BackgroundDownloadItem(
            id: UUID(),
            sourceURL: url,
            destinationRelativePath: targetRel,
            progress: 0,
            bytesWritten: 0,
            totalBytes: 0,
            state: .queued,
            errorMessage: nil
        )
        downloads.insert(item, at: 0)

        Task {
            await startDownload(itemID: item.id, projectRoot: root, workspace: workspace)
        }
    }

    private func startDownload(
        itemID: UUID,
        projectRoot: URL,
        workspace: WorkspaceManager
    ) async {
        guard let idx = downloads.firstIndex(where: { $0.id == itemID }) else { return }
        let sourceURL = downloads[idx].sourceURL
        let relPath = downloads[idx].destinationRelativePath
        downloads[idx].state = .downloading

        await BackgroundExecutionCoordinator.shared.beginContinuedTask(
            kind: .agentTask,
            title: "Pobieranie zasobu T3Pad",
            subtitle: relPath,
            totalUnits: 100
        ) { }

        do {
            let destURL = try await workspace.fileActor.resolveSafeURL(projectRoot: projectRoot, relativePath: relPath)
            _ = try await BackgroundTransferSession.shared.downloadFileInBackground(
                from: sourceURL,
                to: destURL
            ) { written, expected in
                Task { @MainActor [weak self] in
                    guard let self, let i = self.downloads.firstIndex(where: { $0.id == itemID }) else { return }
                    self.downloads[i].bytesWritten = written
                    self.downloads[i].totalBytes = expected
                    if expected > 0 {
                        self.downloads[i].progress = Double(written) / Double(expected)
                    }
                }
            }

            if let finishIdx = downloads.firstIndex(where: { $0.id == itemID }) {
                downloads[finishIdx].progress = 1.0
                downloads[finishIdx].state = .completed
            }
            workspace.bumpRevision()
            await workspace.refreshFiles()
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: true)
        } catch {
            if let failIdx = downloads.firstIndex(where: { $0.id == itemID }) {
                downloads[failIdx].state = .failed
                downloads[failIdx].errorMessage = error.localizedDescription
            }
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .agentTask, success: false)
        }
    }
}
