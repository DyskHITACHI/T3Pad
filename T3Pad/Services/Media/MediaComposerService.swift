import AVFoundation
import CoreImage
import Foundation
import Observation
import Photos
import PhotosUI
import SwiftUI
import UIKit

@Observable
@MainActor
final class MediaComposerService {
    var importedAssets: [MediaAssetItem] = []
    var storyboard: MediaStoryboardPlan?
    var isProcessing: Bool = false
    var exportProgress: Double = 0
    var statusMessage: String = "Wybierz zdjęcia lub klipy z galerii iPada."
    var lastExportedVideoURL: URL?

    func importPickedMedia(items: [PhotosPickerItem], workspace: WorkspaceManager) async {
        guard let root = workspace.activeProjectRoot else { return }
        isProcessing = true
        statusMessage = "Importowanie mediów z galerii..."
        defer { isProcessing = false }

        let mediaDir = root.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        var added = 0
        for (idx, item) in items.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .mpeg4Movie) }
                let ext = isVideo ? "mp4" : "jpg"
                let fileName = "clip_\(Int(Date().timeIntervalSince1970))_\(idx).\(ext)"
                let relPath = "media/\(fileName)"
                let destURL = mediaDir.appendingPathComponent(fileName)
                do {
                    try data.write(to: destURL, options: .atomic)
                    importedAssets.append(MediaAssetItem(
                        id: UUID(),
                        relativePath: relPath,
                        fileURL: destURL,
                        kind: isVideo ? .video : .image,
                        displayName: fileName
                    ))
                    added += 1
                } catch {
                    statusMessage = "Błąd zapisu \(fileName): \(error.localizedDescription)"
                }
            }
        }

        if added > 0 {
            workspace.bumpRevision()
            await workspace.refreshFiles()
            statusMessage = "Zaimportowano \(added) plików do folderu media/."
        }
    }

    func generateAIStoryboard(
        prompt: String,
        provider: AIProvider,
        baseURL: String? = nil,
        model: String
    ) async {
        guard !importedAssets.isEmpty else {
            statusMessage = "Najpierw zaimportuj zdjęcia lub wideo."
            return
        }
        guard let apiKey = await KeychainStore.shared.loadSecret(for: provider.keychainKey), !apiKey.isEmpty else {
            statusMessage = LLMClientError.missingAPIKey(provider).localizedDescription
            return
        }

        isProcessing = true
        statusMessage = "Generowanie scenorysu AI (\(provider.displayName))..."
        defer { isProcessing = false }

        var thumbnails: [Data] = []
        for asset in importedAssets.prefix(4) where asset.kind == .image {
            if let img = UIImage(contentsOfFile: asset.fileURL.path),
               let resized = downscaleImage(img, maxDimension: 640),
               let jpeg = resized.jpegData(compressionQuality: 0.72) {
                thumbnails.append(jpeg)
            }
        }

        do {
            let plan = try await LLMClient.shared.generateStoryboard(
                provider: provider,
                baseURL: baseURL,
                model: model,
                apiKey: apiKey,
                prompt: prompt,
                assetNames: importedAssets.map(\.displayName),
                jpegThumbnails: thumbnails
            )
            storyboard = plan
            statusMessage = "Gotowy scenorys AI: \(plan.title) (\(plan.steps.count) ujęć)."
        } catch {
            statusMessage = "Błąd scenorysu: \(error.localizedDescription)"
        }
    }

    func exportMP4(
        workspace: WorkspaceManager,
        saveToPhotoLibrary: Bool
    ) async {
        guard let root = workspace.activeProjectRoot else { return }
        guard !importedAssets.isEmpty else {
            statusMessage = "Brak mediów do wyrenderowania."
            return
        }

        isProcessing = true
        exportProgress = 0.05
        statusMessage = "Renderowanie MP4 (AVFoundation + BGContinuedProcessingTask)..."

        await BackgroundExecutionCoordinator.shared.beginContinuedTask(
            kind: .mediaExport,
            title: "Eksport wideo T3Pad MP4",
            subtitle: "Sprzętowe renderowanie AVFoundation",
            totalUnits: 100
        ) { }

        defer { isProcessing = false }

        do {
            let exportsDir = root.appendingPathComponent("exports", isDirectory: true)
            try FileManager.default.createDirectory(at: exportsDir, withIntermediateDirectories: true)
            let outputURL = exportsDir.appendingPathComponent("t3pad_render_\(Int(Date().timeIntervalSince1970)).mp4")

            let renderedURL = try await Self.renderCompositionOffMain(
                assets: importedAssets,
                storyboard: storyboard,
                outputURL: outputURL
            ) { progress in
                Task { @MainActor [weak self] in
                    self?.exportProgress = progress
                }
                Task {
                    await BackgroundExecutionCoordinator.shared.updateProgress(
                        kind: .mediaExport,
                        completed: Int64(progress * 100),
                        total: 100,
                        description: "Kodowanie H.264/MP4"
                    )
                }
            }

            lastExportedVideoURL = renderedURL
            exportProgress = 1.0
            workspace.bumpRevision()
            await workspace.refreshFiles()

            if saveToPhotoLibrary {
                try await saveVideoToPhotos(url: renderedURL)
                statusMessage = "Zapisano MP4 w Plikach (exports/) oraz w Bibliotece Zdjęć."
            } else {
                statusMessage = "Zapisano MP4 w folderze projektu: exports/\(renderedURL.lastPathComponent)"
            }
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .mediaExport, success: true)
        } catch {
            statusMessage = "Błąd eksportu AVFoundation: \(error.localizedDescription)"
            await BackgroundExecutionCoordinator.shared.completeContinuedTask(kind: .mediaExport, success: false)
        }
    }

    private func saveVideoToPhotos(url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    private func downscaleImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(maxDimension / max(size.width, size.height), 1.0)
        let targetSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private nonisolated static func renderCompositionOffMain(
        assets: [MediaAssetItem],
        storyboard: MediaStoryboardPlan?,
        outputURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        var clipURLs: [URL] = []
        var tempGeneratedClips: [URL] = []

        defer {
            for url in tempGeneratedClips {
                try? FileManager.default.removeItem(at: url)
            }
        }

        let targetSize = (storyboard?.aspectRatio == "9:16")
            ? CGSize(width: 1080, height: 1920)
            : CGSize(width: 1920, height: 1080)

        let total = max(1, assets.count)
        for (idx, asset) in assets.enumerated() {
            if asset.kind == .video {
                clipURLs.append(asset.fileURL)
            } else if let image = UIImage(contentsOfFile: asset.fileURL.path) {
                let duration = storyboard?.steps.first(where: { $0.assetName == asset.displayName })?.durationSeconds ?? 2.5
                let clipURL = tempDir.appendingPathComponent("imgclip_\(UUID().uuidString).mp4")
                try writeStillImageToMP4(
                    image: image,
                    size: targetSize,
                    durationSeconds: max(1.0, min(duration, 10.0)),
                    outputURL: clipURL
                )
                clipURLs.append(clipURL)
                tempGeneratedClips.append(clipURL)
            }
            onProgress(0.1 + 0.4 * (Double(idx + 1) / Double(total)))
        }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw NSError(domain: "T3PadMedia", code: -1, userInfo: [NSLocalizedDescriptionKey: "Nie utworzono ścieżki wideo."])
        }

        var cursor = CMTime.zero
        for clipURL in clipURLs {
            let avAsset = AVURLAsset(url: clipURL)
            let tracks = try await avAsset.loadTracks(withMediaType: .video)
            let duration = try await avAsset.load(.duration)
            if let sourceVideoTrack = tracks.first {
                let range = CMTimeRange(start: .zero, duration: duration)
                try videoTrack.insertTimeRange(range, of: sourceVideoTrack, at: cursor)
                cursor = CMTimeAdd(cursor, duration)
            }
        }

        onProgress(0.65)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw NSError(domain: "T3PadMedia", code: -2, userInfo: [NSLocalizedDescriptionKey: "Nie zainicjalizowano AVAssetExportSession."])
        }

        // Modern iOS 18+ / 26+ Swift 6 async export API (replaces deprecated exportAsynchronously)
        try await exporter.export(to: outputURL, as: .mp4)
        onProgress(1.0)
        return outputURL
    }

    private nonisolated static func writeStillImageToMP4(
        image: UIImage,
        size: CGSize,
        durationSeconds: Double,
        outputURL: URL
    ) throws {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )

        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        guard let pixelBuffer = makePixelBuffer(from: image, size: size) else {
            throw NSError(domain: "T3PadMedia", code: -3, userInfo: [NSLocalizedDescriptionKey: "Błąd konwersji obrazu do CVPixelBuffer."])
        }

        let fps: Int32 = 30
        let totalFrames = Int(durationSeconds * Double(fps))
        for frame in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.005)
            }
            let pts = CMTime(value: CMTimeValue(frame), timescale: fps)
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        if let err = writer.error {
            throw err
        }
    }

    private nonisolated static func makePixelBuffer(from image: UIImage, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32ARGB,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ), let cgImage = image.cgImage else {
            return nil
        }

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let scale = min(size.width / imgW, size.height / imgH)
        let drawW = imgW * scale
        let drawH = imgH * scale
        let rect = CGRect(
            x: (size.width - drawW) / 2.0,
            y: (size.height - drawH) / 2.0,
            width: drawW,
            height: drawH
        )
        context.draw(cgImage, in: rect)
        return pixelBuffer
    }
}
