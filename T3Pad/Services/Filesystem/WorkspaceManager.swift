import Foundation
import Observation
import UniformTypeIdentifiers

enum WorkspaceToolError: LocalizedError, Sendable {
    case invalidPath(String)
    case fileNotFound(String)
    case binaryFileBlocked(String)
    case fileTooLarge(String, Int)
    case patchTargetNotFound(String)
    case invalidDownloadURL(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath(let path):
            return "Niedozwolona ścieżka poza obszarem roboczym: \(path)"
        case .fileNotFound(let path):
            return "Nie znaleziono pliku: \(path)"
        case .binaryFileBlocked(let path):
            return "Plik binarny jest chroniony przed surowym odczytem przez agenta (limit RAM 6 GB): \(path)"
        case .fileTooLarge(let path, let bytes):
            return "Plik \(path) ma \(bytes) B i przekracza limit 500 KB dla odczytu bezpośredniego."
        case .patchTargetNotFound(let target):
            return "Nie odnaleziono dokładnego fragmentu docelowego do załatania: \(target.prefix(80))"
        case .invalidDownloadURL(let url):
            return "Nieprawidłowy adres URL zasobu: \(url)"
        }
    }
}

actor WorkspaceFileActor {
    private let fileManager = FileManager.default

    func resolveSafeURL(projectRoot: URL, relativePath: String) throws -> URL {
        let cleaned = relativePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let candidate = cleaned.isEmpty ? projectRoot : projectRoot.appendingPathComponent(cleaned)
        let canonicalRoot = projectRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalTarget = candidate.standardizedFileURL.resolvingSymlinksInPath().path

        guard canonicalTarget == canonicalRoot || canonicalTarget.hasPrefix(canonicalRoot + "/") else {
            throw WorkspaceToolError.invalidPath(relativePath)
        }
        return candidate
    }

    func listFiles(projectRoot: URL, subdirectory: String = "", includeHidden: Bool = false) throws -> [WorkspaceFileNode] {
        let baseURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: subdirectory)
        guard fileManager.fileExists(atPath: baseURL.path) else {
            throw WorkspaceToolError.fileNotFound(subdirectory)
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(
            at: baseURL,
            includingPropertiesForKeys: keys,
            options: includeHidden ? [] : [.skipsHiddenFiles]
        ) else {
            return []
        }

        var nodes: [WorkspaceFileNode] = []
        let rootPrefix = projectRoot.standardizedFileURL.resolvingSymlinksInPath().path + "/"

        while let itemURL = enumerator.nextObject() as? URL {
            let resolvedPath = itemURL.standardizedFileURL.resolvingSymlinksInPath().path
            let relPath = resolvedPath.hasPrefix(rootPrefix)
                ? String(resolvedPath.dropFirst(rootPrefix.count))
                : itemURL.lastPathComponent

            if relPath.hasPrefix(".t3pad_") || relPath.contains("/.t3pad_") || relPath == ".git" || relPath.hasPrefix(".git/") {
                enumerator.skipDescendants()
                continue
            }

            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? Date()

            nodes.append(WorkspaceFileNode(
                relativePath: relPath,
                name: itemURL.lastPathComponent,
                isDirectory: isDir,
                sizeBytes: size,
                isBinary: !isDir && MemoryGuard.isBinaryExtension(relPath),
                modifiedAt: modified
            ))
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
    }

    func readFileSlice(
        projectRoot: URL,
        relativePath: String,
        startLine: Int? = nil,
        endLine: Int? = nil
    ) throws -> (content: String, totalLines: Int, startLine: Int, endLine: Int, sizeBytes: Int) {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        guard fileManager.fileExists(atPath: targetURL.path) else {
            throw WorkspaceToolError.fileNotFound(relativePath)
        }
        if MemoryGuard.isBinaryExtension(relativePath) {
            throw WorkspaceToolError.binaryFileBlocked(relativePath)
        }

        let attrs = try fileManager.attributesOfItem(atPath: targetURL.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        if size > MemoryGuard.maxTextFileBytes {
            throw WorkspaceToolError.fileTooLarge(relativePath, size)
        }

        let data = try Data(contentsOf: targetURL, options: [.mappedIfSafe])
        if MemoryGuard.isLikelyBinaryData(data) {
            throw WorkspaceToolError.binaryFileBlocked(relativePath)
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let lines = text.components(separatedBy: "\n")
        let total = lines.count

        let safeStart = max(1, startLine ?? 1)
        let requestedEnd = endLine ?? min(total, safeStart + MemoryGuard.maxAgentReadLines - 1)
        let clampedEnd = min(total, max(safeStart, min(requestedEnd, safeStart + MemoryGuard.maxAgentReadLines - 1)))

        if total == 0 {
            return ("", 0, 1, 1, size)
        }

        let slice = lines[(safeStart - 1)..<clampedEnd]
        var numbered: [String] = []
        numbered.reserveCapacity(slice.count)
        for (offset, line) in slice.enumerated() {
            numbered.append("\(safeStart + offset): \(line)")
        }

        var joined = numbered.joined(separator: "\n")
        if joined.utf8.count > MemoryGuard.maxAgentReadSliceBytes {
            let prefixData = Data(joined.utf8.prefix(MemoryGuard.maxAgentReadSliceBytes))
            joined = String(decoding: prefixData, as: UTF8.self) + "\n...[obcięto powyżej 64 KB dla ochrony 6 GB RAM]..."
        }

        return (joined, total, safeStart, clampedEnd, size)
    }

    func readRawTextForEditor(projectRoot: URL, relativePath: String) throws -> String {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        guard fileManager.fileExists(atPath: targetURL.path) else {
            throw WorkspaceToolError.fileNotFound(relativePath)
        }
        if MemoryGuard.isBinaryExtension(relativePath) {
            throw WorkspaceToolError.binaryFileBlocked(relativePath)
        }
        let attrs = try fileManager.attributesOfItem(atPath: targetURL.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        if size > MemoryGuard.maxTextFileBytes {
            throw WorkspaceToolError.fileTooLarge(relativePath, size)
        }
        let data = try Data(contentsOf: targetURL, options: [.mappedIfSafe])
        if MemoryGuard.isLikelyBinaryData(data) {
            throw WorkspaceToolError.binaryFileBlocked(relativePath)
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    func writeFile(projectRoot: URL, relativePath: String, content: String) throws -> FileDiff {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        let parent = targetURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)

        let previous: String
        if fileManager.fileExists(atPath: targetURL.path),
           let data = try? Data(contentsOf: targetURL),
           !MemoryGuard.isLikelyBinaryData(data) {
            previous = String(data: data, encoding: .utf8) ?? ""
        } else {
            previous = ""
        }

        try Data(content.utf8).write(to: targetURL, options: .atomic)
        return UnifiedDiffGenerator.generate(path: relativePath, original: previous, updated: content)
    }

    func writeBinaryData(projectRoot: URL, relativePath: String, data: Data) throws {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        try fileManager.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: targetURL, options: .atomic)
    }

    func patchFile(
        projectRoot: URL,
        relativePath: String,
        target: String,
        replacement: String
    ) throws -> FileDiff {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        guard fileManager.fileExists(atPath: targetURL.path) else {
            throw WorkspaceToolError.fileNotFound(relativePath)
        }
        let original = try readRawTextForEditor(projectRoot: projectRoot, relativePath: relativePath)
        guard let range = original.range(of: target) else {
            throw WorkspaceToolError.patchTargetNotFound(target)
        }
        let updated = original.replacingCharacters(in: range, with: replacement)
        try Data(updated.utf8).write(to: targetURL, options: .atomic)
        return UnifiedDiffGenerator.generate(path: relativePath, original: original, updated: updated)
    }

    func deleteFile(projectRoot: URL, relativePath: String) throws -> FileDiff {
        let targetURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        guard fileManager.fileExists(atPath: targetURL.path) else {
            throw WorkspaceToolError.fileNotFound(relativePath)
        }

        let previous: String
        if !MemoryGuard.isBinaryExtension(relativePath),
           let attrs = try? fileManager.attributesOfItem(atPath: targetURL.path),
           ((attrs[.size] as? NSNumber)?.intValue ?? 0) <= MemoryGuard.maxTextFileBytes,
           let data = try? Data(contentsOf: targetURL),
           !MemoryGuard.isLikelyBinaryData(data) {
            previous = String(data: data, encoding: .utf8) ?? ""
        } else {
            previous = ""
        }

        try fileManager.removeItem(at: targetURL)
        return UnifiedDiffGenerator.generate(path: relativePath, original: previous, updated: "")
    }

    func searchText(
        projectRoot: URL,
        query: String,
        subdirectory: String = "",
        maxMatches: Int = 60
    ) throws -> [String] {
        let nodes = try listFiles(projectRoot: projectRoot, subdirectory: subdirectory)
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }

        var matches: [String] = []
        for node in nodes where !node.isDirectory && !node.isBinary && node.sizeBytes <= Int64(MemoryGuard.maxTextFileBytes) {
            if matches.count >= maxMatches { break }
            guard let url = try? resolveSafeURL(projectRoot: projectRoot, relativePath: node.relativePath),
                  let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                  !MemoryGuard.isLikelyBinaryData(data),
                  let text = String(data: data, encoding: .utf8) else {
                continue
            }
            let lines = text.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                if line.lowercased().contains(needle) {
                    matches.append("\(node.relativePath):\(idx + 1): \(line.trimmingCharacters(in: .whitespaces))")
                    if matches.count >= maxMatches { break }
                }
            }
        }
        return matches
    }

    func createDirectory(projectRoot: URL, relativePath: String) throws {
        let dirURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: relativePath)
        try fileManager.createDirectory(at: dirURL, withIntermediateDirectories: true)
    }

    func renameItem(projectRoot: URL, from oldRelativePath: String, to newRelativePath: String) throws {
        let srcURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: oldRelativePath)
        let dstURL = try resolveSafeURL(projectRoot: projectRoot, relativePath: newRelativePath)
        guard fileManager.fileExists(atPath: srcURL.path) else {
            throw WorkspaceToolError.fileNotFound(oldRelativePath)
        }
        try fileManager.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: dstURL.path) {
            try fileManager.removeItem(at: dstURL)
        }
        try fileManager.moveItem(at: srcURL, to: dstURL)
    }

    func fetchWebAsset(
        projectRoot: URL,
        urlString: String,
        savePath: String?
    ) async throws -> String {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw WorkspaceToolError.invalidDownloadURL(urlString)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("T3Pad/1.0 (iPadOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw NSError(domain: "T3PadFetch", code: statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Błąd HTTP \(statusCode) podczas pobierania \(urlString)"
            ])
        }

        if let savePath, !savePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try writeBinaryData(projectRoot: projectRoot, relativePath: savePath, data: data)
            return "Zapisano zasób (\(data.count) B) do \(savePath)."
        }

        if MemoryGuard.isLikelyBinaryData(data) {
            return "Pobrano dane binarne (\(data.count) B). Podaj save_path, aby zapisać je do pliku."
        }

        let limited = data.prefix(MemoryGuard.maxAgentReadSliceBytes)
        let text = String(decoding: limited, as: UTF8.self)
        if data.count > MemoryGuard.maxAgentReadSliceBytes {
            return text + "\n...[obcięto powyżej 64 KB]..."
        }
        return text
    }

    func saveBaselineSnapshot(projectRoot: URL, files: [String: Data]) throws {
        let baseDir = projectRoot.appendingPathComponent(".t3pad_git_base", isDirectory: true)
        if fileManager.fileExists(atPath: baseDir.path) {
            try fileManager.removeItem(at: baseDir)
        }
        try fileManager.createDirectory(at: baseDir, withIntermediateDirectories: true)
        for (relPath, data) in files {
            let dest = baseDir.appendingPathComponent(relPath)
            try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest, options: .atomic)
        }
    }

    func computeGitWorkingTreeChanges(projectRoot: URL) throws -> (
        diffs: [FileDiff],
        modifiedOrAdded: [(path: String, data: Data)],
        deletedPaths: [String]
    ) {
        let baseDir = projectRoot.appendingPathComponent(".t3pad_git_base", isDirectory: true)
        let currentNodes = try listFiles(projectRoot: projectRoot)
        var currentMap: [String: URL] = [:]
        for node in currentNodes where !node.isDirectory {
            if let url = try? resolveSafeURL(projectRoot: projectRoot, relativePath: node.relativePath) {
                currentMap[node.relativePath] = url
            }
        }

        var baselineMap: [String: URL] = [:]
        if fileManager.fileExists(atPath: baseDir.path),
           let enumerator = fileManager.enumerator(at: baseDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            let prefix = baseDir.standardizedFileURL.resolvingSymlinksInPath().path + "/"
            while let url = enumerator.nextObject() as? URL {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDir {
                    let full = url.standardizedFileURL.resolvingSymlinksInPath().path
                    let rel = full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : url.lastPathComponent
                    baselineMap[rel] = url
                }
            }
        }

        let allPaths = Set(currentMap.keys).union(baselineMap.keys).sorted()
        var diffs: [FileDiff] = []
        var modifiedOrAdded: [(String, Data)] = []
        var deletedPaths: [String] = []

        for path in allPaths {
            let curURL = currentMap[path]
            let baseURL = baselineMap[path]
            let curData = curURL.flatMap { try? Data(contentsOf: $0) }
            let baseData = baseURL.flatMap { try? Data(contentsOf: $0) }

            if curData == baseData { continue }

            if let curData {
                modifiedOrAdded.append((path, curData))
                let oldText = baseData.flatMap { MemoryGuard.isLikelyBinaryData($0) ? nil : String(data: $0, encoding: .utf8) } ?? ""
                let newText = MemoryGuard.isLikelyBinaryData(curData) ? "[Plik binarny \(curData.count) B]" : (String(data: curData, encoding: .utf8) ?? "")
                diffs.append(UnifiedDiffGenerator.generate(path: path, original: oldText, updated: newText))
            } else if let baseData {
                deletedPaths.append(path)
                let oldText = MemoryGuard.isLikelyBinaryData(baseData) ? "[Plik binarny]" : (String(data: baseData, encoding: .utf8) ?? "")
                diffs.append(UnifiedDiffGenerator.generate(path: path, original: oldText, updated: ""))
            }
        }

        return (diffs, modifiedOrAdded, deletedPaths)
    }

    func importSecurityScopedItems(urls: [URL], into projectRoot: URL) throws -> Int {
        var imported = 0
        for sourceURL in urls {
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { sourceURL.stopAccessingSecurityScopedResource() }
            }
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if let enumerator = fileManager.enumerator(at: sourceURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    let basePrefix = sourceURL.standardizedFileURL.resolvingSymlinksInPath().path + "/"
                    while let child = enumerator.nextObject() as? URL {
                        let childIsDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        if childIsDir { continue }
                        let full = child.standardizedFileURL.resolvingSymlinksInPath().path
                        let rel = full.hasPrefix(basePrefix) ? String(full.dropFirst(basePrefix.count)) : child.lastPathComponent
                        let dest = try resolveSafeURL(projectRoot: projectRoot, relativePath: rel)
                        try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if fileManager.fileExists(atPath: dest.path) {
                            try fileManager.removeItem(at: dest)
                        }
                        try fileManager.copyItem(at: child, to: dest)
                        imported += 1
                    }
                }
            } else {
                let dest = try resolveSafeURL(projectRoot: projectRoot, relativePath: sourceURL.lastPathComponent)
                try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: dest.path) {
                    try fileManager.removeItem(at: dest)
                }
                try fileManager.copyItem(at: sourceURL, to: dest)
                imported += 1
            }
        }
        return imported
    }
}

@Observable
@MainActor
final class WorkspaceManager {
    let fileActor = WorkspaceFileActor()

    var projects: [WorkspaceProject] = []
    var activeProject: WorkspaceProject?
    var files: [WorkspaceFileNode] = []
    var selectedFilePath: String?
    var editorText: String = ""
    var editorError: String?
    var isDirty: Bool = false
    var workspaceRevision: Int = 1
    var stagedDiffs: [FileDiff] = []
    var pinnedFilePaths: Set<String> = []

    private let metadataFileName = "projects.json"
    private let pinnedFilesKey = "t3pad.pinned_files"

    init() {
        if let savedPinned = UserDefaults.standard.array(forKey: pinnedFilesKey) as? [String] {
            self.pinnedFilePaths = Set(savedPinned)
        }
        ensureRootDirectories()
        loadOrCreateInitialProjects()
    }

    var documentsWorkspacesRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("Workspaces", isDirectory: true)
    }

    var documentsProjectsRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("Projects", isDirectory: true)
    }

    func projectRootURL(for project: WorkspaceProject) -> URL {
        if project.storageSubfolder == "Projects" {
            return documentsProjectsRoot.appendingPathComponent(project.folderName, isDirectory: true)
        }
        let projectsCandidate = documentsProjectsRoot.appendingPathComponent(project.folderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: projectsCandidate.path) {
            return projectsCandidate
        }
        return documentsWorkspacesRoot.appendingPathComponent(project.folderName, isDirectory: true)
    }

    private var metadataURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? documentsWorkspacesRoot
        return appSupport.appendingPathComponent("T3Pad", isDirectory: true).appendingPathComponent(metadataFileName)
    }

    var activeProjectRoot: URL? {
        guard let activeProject else { return nil }
        return projectRootURL(for: activeProject)
    }

    private func ensureRootDirectories() {
        try? FileManager.default.createDirectory(at: documentsWorkspacesRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: documentsProjectsRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: metadataURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    private func loadOrCreateInitialProjects() {
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode([WorkspaceProject].self, from: data),
           !decoded.isEmpty {
            projects = decoded
            activeProject = decoded.first
            Task {
                await refreshFiles()
                if let firstCode = files.first(where: { !$0.isDirectory && !$0.isBinary }) {
                    await openFile(relativePath: firstCode.relativePath)
                }
            }
            return
        }

        let starter = WorkspaceProject(
            id: UUID(),
            name: "Starter React + Tailwind",
            folderName: "starter-react-tailwind",
            githubOwner: nil,
            githubRepo: nil,
            githubBranch: "main",
            createdAt: Date(),
            lastOpenedAt: Date()
        )
        projects = [starter]
        activeProject = starter
        persistProjectsMetadata()

        Task {
            await seedStarterProject(project: starter)
            await refreshFiles()
            await openFile(relativePath: "src/App.tsx")
        }
    }

    func persistProjectsMetadata() {
        if let data = try? JSONEncoder().encode(projects) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }

    private func seedStarterProject(project: WorkspaceProject) async {
        let root = documentsWorkspacesRoot.appendingPathComponent(project.folderName, isDirectory: true)
        let indexHTML = """
        <!DOCTYPE html>
        <html lang="pl">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>T3Pad Starter</title>
        </head>
        <body>
          <div id="root"></div>
        </body>
        </html>
        """

        let indexTSX = """
        import React from 'react';
        import { createRoot } from 'react-dom/client';
        import App from './App';
        import './styles.css';

        const container = document.getElementById('app-root') || document.getElementById('root');
        if (container) {
          createRoot(container).render(<App />);
        }
        """

        let appTSX = """
        import React, { useState } from 'react';

        export default function App() {
          const [tasksDone, setTasksDone] = useState(2);

          return (
            <main className="min-h-screen bg-slate-950 text-slate-100 p-8 flex flex-col items-center justify-center">
              <div className="max-w-xl w-full rounded-3xl border border-slate-800 bg-slate-900/80 p-8 shadow-2xl">
                <span className="inline-flex items-center px-3 py-1 rounded-full text-xs font-semibold bg-sky-500/20 text-sky-300 border border-sky-400/30">
                  T3Pad · iPadOS 27 Live Preview (esbuild-wasm)
                </span>
                <h1 className="mt-4 text-3xl font-bold tracking-tight">
                  Lokalny workspace AI na iPadzie
                </h1>
                <p className="mt-2 text-slate-300 text-sm leading-relaxed">
                  Edytuj pliki TypeScript, React, HTML lub Python bezpośrednio w aplikacji Pliki (Files)
                  albo zleć zadanie agentowi AI T3.
                </p>
                <div className="mt-6 flex items-center justify-between rounded-2xl bg-slate-950/80 p-4 border border-slate-800">
                  <div>
                    <div className="text-xs text-slate-400">Ukończone zadania testowe</div>
                    <div className="text-2xl font-bold text-sky-400">{tasksDone}</div>
                  </div>
                  <button
                    onClick={() => setTasksDone((c) => c + 1)}
                    className="px-4 py-2 rounded-xl bg-sky-500 hover:bg-sky-400 text-slate-950 font-semibold text-sm transition"
                  >
                    + Dodaj krok
                  </button>
                </div>
              </div>
            </main>
          );
        }
        """

        let stylesCSS = """
        body {
          margin: 0;
          background: #020617;
        }
        """

        let readme = """
        # Starter React + Tailwind

        Projekt testowy wygenerowany przez **T3Pad**.
        Wszystkie pliki znajdują się w folderze `Pliki -> Na moim iPadzie -> T3Pad -> Workspaces`.
        """

        _ = try? await fileActor.writeFile(projectRoot: root, relativePath: "index.html", content: indexHTML)
        _ = try? await fileActor.writeFile(projectRoot: root, relativePath: "src/index.tsx", content: indexTSX)
        _ = try? await fileActor.writeFile(projectRoot: root, relativePath: "src/App.tsx", content: appTSX)
        _ = try? await fileActor.writeFile(projectRoot: root, relativePath: "src/styles.css", content: stylesCSS)
        _ = try? await fileActor.writeFile(projectRoot: root, relativePath: "README.md", content: readme)
        bumpRevision()
    }

    func createProject(
        name: String,
        template: ProjectTemplate = .empty,
        githubOwner: String? = nil,
        githubRepo: String? = nil,
        branch: String = "main"
    ) async -> WorkspaceProject {
        let slug = name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9-_]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let uniqueSlug = slug.isEmpty ? "projekt-\(Int(Date().timeIntervalSince1970))" : "\(slug)-\(Int(Date().timeIntervalSince1970) % 10000)"

        let project = WorkspaceProject(
            id: UUID(),
            name: name,
            folderName: uniqueSlug,
            storageSubfolder: "Projects",
            isPinned: false,
            githubOwner: githubOwner,
            githubRepo: githubRepo,
            githubBranch: branch,
            createdAt: Date(),
            lastOpenedAt: Date()
        )
        let root = documentsProjectsRoot.appendingPathComponent(uniqueSlug, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let starterFiles = Self.starterFiles(for: template, projectName: name)
        for (relPath, content) in starterFiles {
            _ = try? await fileActor.writeFile(projectRoot: root, relativePath: relPath, content: content)
        }

        projects.insert(project, at: 0)
        persistProjectsMetadata()
        selectProject(project)
        if let firstFile = starterFiles.first?.0 {
            await openFile(relativePath: firstFile)
        }
        return project
    }

    func togglePinProject(_ projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].pinned.toggle()
        if activeProject?.id == projectID {
            activeProject = projects[idx]
        }
        persistProjectsMetadata()
    }

    func togglePinFile(_ relativePath: String) {
        if pinnedFilePaths.contains(relativePath) {
            pinnedFilePaths.remove(relativePath)
        } else {
            pinnedFilePaths.insert(relativePath)
        }
        UserDefaults.standard.set(Array(pinnedFilePaths), forKey: pinnedFilesKey)
    }

    func createFolder(relativePath: String) async {
        guard let root = activeProjectRoot else { return }
        try? await fileActor.createDirectory(projectRoot: root, relativePath: relativePath)
        await refreshFiles()
        bumpRevision()
    }

    func renameWorkspaceItem(from oldPath: String, to newPath: String) async {
        guard let root = activeProjectRoot else { return }
        do {
            try await fileActor.renameItem(projectRoot: root, from: oldPath, to: newPath)
            if selectedFilePath == oldPath {
                selectedFilePath = newPath
            }
            if pinnedFilePaths.contains(oldPath) {
                pinnedFilePaths.remove(oldPath)
                pinnedFilePaths.insert(newPath)
                UserDefaults.standard.set(Array(pinnedFilePaths), forKey: pinnedFilesKey)
            }
            await refreshFiles()
            bumpRevision()
        } catch {
            editorError = error.localizedDescription
        }
    }

    private static func starterFiles(for template: ProjectTemplate, projectName: String) -> [(String, String)] {
        switch template {
        case .empty:
            return [("README.md", "# \(projectName)\n\nLokalny projekt utworzony w T3Pad (Documents/Projects).\n")]
        case .webHTML:
            return [
                ("index.html", "<!DOCTYPE html>\n<html lang=\"pl\">\n<head>\n  <meta charset=\"UTF-8\" />\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\" />\n  <title>\(projectName)</title>\n  <link rel=\"stylesheet\" href=\"styles.css\" />\n</head>\n<body>\n  <main class=\"card\">\n    <h1>\(projectName)</h1>\n    <p id=\"status\">Gotowe na iPadzie (Live Preview)</p>\n    <button id=\"btn\">Kliknij mnie</button>\n  </main>\n  <script src=\"app.js\"></script>\n</body>\n</html>\n"),
                ("styles.css", "body { font-family: -apple-system, sans-serif; background: #16141f; color: #f1eff7; display: grid; place-items: center; min-height: 100vh; margin: 0; }\n.card { background: #1e1b29; border: 1px solid #3e3855; border-radius: 16px; padding: 24px; max-width: 420px; }\nbutton { background: #7d6bf5; color: #fff; border: 0; border-radius: 10px; padding: 10px 16px; font-weight: 600; }\n"),
                ("app.js", "let count = 0;\ndocument.getElementById('btn')?.addEventListener('click', () => {\n  count += 1;\n  const el = document.getElementById('status');\n  if (el) el.textContent = `Kliknięć: ${count}`;\n});\n")
            ]
        case .swift:
            return [
                ("Sources/main.swift", "import Foundation\n\nstruct AppConfig {\n    let name = \"\(projectName)\"\n}\n\nprint(\"Start: \\(AppConfig().name)\")\n"),
                ("Package.swift", "// swift-tools-version: 6.0\nimport PackageDescription\n\nlet package = Package(\n    name: \"\(projectName.replacingOccurrences(of: " ", with: ""))\",\n    targets: [.executableTarget(name: \"App\", path: \"Sources\")]\n)\n")
            ]
        case .python:
            return [
                ("main.py", "def main() -> None:\n    print(\"Projekt \(projectName) gotowy!\")\n\nif __name__ == \"__main__\":\n    main()\n"),
                ("requirements.txt", "# Dodaj pakiety Pythona\n")
            ]
        case .markdown:
            return [
                ("README.md", "# \(projectName)\n\n## Notatki\n- Utworzono lokalnie na iPadzie w `Documents/Projects`.\n"),
                ("notes.md", "## Zadania\n- [ ] Pierwszy krok\n")
            ]
        }
    }

    func selectProject(_ project: WorkspaceProject) {
        activeProject = project
        selectedFilePath = nil
        editorText = ""
        editorError = nil
        isDirty = false
        stagedDiffs = []
        Task {
            await refreshFiles()
            if let first = files.first(where: { !$0.isDirectory && !$0.isBinary }) {
                await openFile(relativePath: first.relativePath)
            }
            bumpRevision()
        }
    }

    func updateActiveProjectGitHub(owner: String, repo: String, branch: String) {
        guard var current = activeProject else { return }
        current.githubOwner = owner
        current.githubRepo = repo
        current.githubBranch = branch
        activeProject = current
        if let idx = projects.firstIndex(where: { $0.id == current.id }) {
            projects[idx] = current
        }
        persistProjectsMetadata()
    }

    func refreshFiles() async {
        guard let root = activeProjectRoot else {
            files = []
            return
        }
        do {
            files = try await fileActor.listFiles(projectRoot: root)
            await recomputeGitDiffs()
        } catch {
            editorError = error.localizedDescription
        }
    }

    func openFile(relativePath: String) async {
        guard let root = activeProjectRoot else { return }
        selectedFilePath = relativePath
        editorError = nil
        do {
            let text = try await fileActor.readRawTextForEditor(projectRoot: root, relativePath: relativePath)
            editorText = text
            isDirty = false
        } catch {
            editorText = ""
            editorError = error.localizedDescription
            isDirty = false
        }
    }

    func saveCurrentFile() async {
        guard let root = activeProjectRoot, let path = selectedFilePath else { return }
        do {
            let diff = try await fileActor.writeFile(projectRoot: root, relativePath: path, content: editorText)
            if !diff.unifiedDiff.isEmpty {
                upsertDiff(diff)
            }
            isDirty = false
            editorError = nil
            bumpRevision()
            await refreshFiles()
        } catch {
            editorError = error.localizedDescription
        }
    }

    func createNewFile(relativePath: String, initialContent: String = "") async {
        guard let root = activeProjectRoot else { return }
        do {
            let diff = try await fileActor.writeFile(projectRoot: root, relativePath: relativePath, content: initialContent)
            upsertDiff(diff)
            bumpRevision()
            await refreshFiles()
            await openFile(relativePath: relativePath)
        } catch {
            editorError = error.localizedDescription
        }
    }

    func deleteWorkspaceFile(relativePath: String) async {
        guard let root = activeProjectRoot else { return }
        do {
            let diff = try await fileActor.deleteFile(projectRoot: root, relativePath: relativePath)
            upsertDiff(diff)
            if selectedFilePath == relativePath {
                selectedFilePath = nil
                editorText = ""
            }
            bumpRevision()
            await refreshFiles()
        } catch {
            editorError = error.localizedDescription
        }
    }

    func importPickedDocuments(_ urls: [URL]) async -> Int {
        guard let root = activeProjectRoot else { return 0 }
        do {
            let count = try await fileActor.importSecurityScopedItems(urls: urls, into: root)
            bumpRevision()
            await refreshFiles()
            return count
        } catch {
            editorError = error.localizedDescription
            return 0
        }
    }

    func upsertDiff(_ diff: FileDiff) {
        guard !diff.unifiedDiff.isEmpty else { return }
        if let idx = stagedDiffs.firstIndex(where: { $0.relativePath == diff.relativePath }) {
            stagedDiffs[idx] = diff
        } else {
            stagedDiffs.append(diff)
        }
    }

    func recomputeGitDiffs() async {
        guard let root = activeProjectRoot else { return }
        if let changes = try? await fileActor.computeGitWorkingTreeChanges(projectRoot: root), !changes.diffs.isEmpty {
            stagedDiffs = changes.diffs
        }
    }

    func bumpRevision() {
        workspaceRevision &+= 1
    }

    func detectPreviewManifest() -> (mode: String, entry: String?, sourceFiles: [String]) {
        let codeExts: Set<String> = ["tsx", "ts", "jsx", "js", "css", "json", "html", "htm"]
        let allPaths = files
            .filter { !$0.isDirectory && !$0.isBinary }
            .map(\.relativePath)
            .filter { path in
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                return codeExts.contains(ext)
            }

        let priorityEntries = [
            "src/index.tsx", "src/main.tsx", "index.tsx", "main.tsx",
            "src/index.ts", "src/App.tsx", "App.tsx", "src/index.jsx", "index.jsx"
        ]
        for candidate in priorityEntries {
            if allPaths.contains(candidate) {
                return ("esbuild", candidate, allPaths)
            }
        }

        if allPaths.contains("index.html") {
            return ("html", "index.html", allPaths)
        }

        return ("html", allPaths.first, allPaths)
    }
}
