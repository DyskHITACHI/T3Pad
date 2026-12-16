import Foundation

extension Notification.Name {
    static let t3padBackgroundURLSessionDidFinish = Notification.Name("t3padBackgroundURLSessionDidFinish")
}

enum BackgroundTransferError: LocalizedError, Sendable {
    case httpStatus(Int, String)
    case encodingError
    case missingDownloadedFile

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code, let body):
            return "Błąd HTTP \(code): \(body.prefix(240))"
        case .encodingError:
            return "Błąd kodowania żądania JSON."
        case .missingDownloadedFile:
            return "Brak pobranego pliku tymczasowego z sesji tła."
        }
    }
}

/// Out-of-process background URLSession bridge (`nsurlsessiond`) for large AI requests,
/// GitHub multi-file pushes, and background asset downloads.
final class BackgroundTransferSession: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = BackgroundTransferSession()
    static let sessionIdentifier = (Bundle.main.bundleIdentifier ?? "com.t3pad.app") + ".bgtransfer"

    private let lock = NSLock()
    private var dataBuffers: [Int: Data] = [:]
    private var dataContinuations: [Int: CheckedContinuation<(Data, HTTPURLResponse?), Error>] = [:]
    private var tempRequestFiles: [Int: URL] = [:]

    private var downloadContinuations: [Int: CheckedContinuation<URL, Error>] = [:]
    private var downloadDestinations: [Int: URL] = [:]
    private var downloadProgressHandlers: [Int: @Sendable (Int64, Int64) -> Void] = [:]

    private var session: URLSession!

    private let stagingDir: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = caches.appendingPathComponent("T3PadBGRequests", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 60 * 30
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func ensureInitialized() {
        _ = session
    }

    func cancelAllActiveDataTasks() {
        let activeIDs = lock.withLock { Set(dataContinuations.keys) }
        guard !activeIDs.isEmpty else { return }
        session.getAllTasks { tasks in
            for task in tasks where activeIDs.contains(task.taskIdentifier) {
                task.cancel()
            }
        }
    }

    /// Executes an HTTP request (optionally with body) via the out-of-process background `URLSession` daemon.
    func performBackgroundDataRequest(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        bodyData: Data? = nil
    ) async throws -> (Data, HTTPURLResponse?) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        return try await withCheckedThrowingContinuation { continuation in
            enqueueDataTask(
                request: request,
                method: method,
                bodyData: bodyData,
                continuation: continuation
            )
        }
    }

    private func enqueueDataTask(
        request: URLRequest,
        method: String,
        bodyData: Data?,
        continuation: CheckedContinuation<(Data, HTTPURLResponse?), Error>
    ) {
        let task: URLSessionTask
        var fileToCleanup: URL?

        if let bodyData, method != "GET", method != "HEAD" {
            let fileURL = stagingDir.appendingPathComponent("req-\(UUID().uuidString).json")
            do {
                try bodyData.write(to: fileURL, options: .atomic)
            } catch {
                continuation.resume(throwing: error)
                return
            }
            fileToCleanup = fileURL
            // Background URLSession requires uploadTask(with:fromFile:) instead of in-memory data tasks.
            task = session.uploadTask(with: request, fromFile: fileURL)
        } else {
            task = session.dataTask(with: request)
        }

        lock.withLock {
            dataBuffers[task.taskIdentifier] = Data()
            dataContinuations[task.taskIdentifier] = continuation
            if let fileToCleanup {
                tempRequestFiles[task.taskIdentifier] = fileToCleanup
            }
        }

        task.resume()
    }

    func downloadFileInBackground(
        from sourceURL: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var request = URLRequest(url: sourceURL)
        request.setValue("T3Pad/1.0 (iPadOS)", forHTTPHeaderField: "User-Agent")

        return try await withCheckedThrowingContinuation { continuation in
            enqueueDownloadTask(
                request: request,
                destinationURL: destinationURL,
                onProgress: onProgress,
                continuation: continuation
            )
        }
    }

    private func enqueueDownloadTask(
        request: URLRequest,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        continuation: CheckedContinuation<URL, Error>
    ) {
        let task = session.downloadTask(with: request)
        lock.withLock {
            downloadContinuations[task.taskIdentifier] = continuation
            downloadDestinations[task.taskIdentifier] = destinationURL
            downloadProgressHandlers[task.taskIdentifier] = onProgress
        }
        task.resume()
    }

    // MARK: - URLSessionDataDelegate

    nonisolated func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        lock.withLock {
            dataBuffers[dataTask.taskIdentifier, default: Data()].append(data)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let state = lock.withLock { () -> (
            CheckedContinuation<(Data, HTTPURLResponse?), Error>?,
            Data,
            URL?,
            CheckedContinuation<URL, Error>?
        ) in
            let dataCont = dataContinuations.removeValue(forKey: task.taskIdentifier)
            let buffer = dataBuffers.removeValue(forKey: task.taskIdentifier) ?? Data()
            let tempFile = tempRequestFiles.removeValue(forKey: task.taskIdentifier)

            let dlCont = downloadContinuations.removeValue(forKey: task.taskIdentifier)
            downloadDestinations.removeValue(forKey: task.taskIdentifier)
            downloadProgressHandlers.removeValue(forKey: task.taskIdentifier)
            return (dataCont, buffer, tempFile, dlCont)
        }

        if let tempFile = state.2 {
            try? FileManager.default.removeItem(at: tempFile)
        }

        if let error {
            state.0?.resume(throwing: error)
            state.3?.resume(throwing: error)
            return
        }

        if let dataCont = state.0 {
            dataCont.resume(returning: (state.1, task.response as? HTTPURLResponse))
        }
        if let dlCont = state.3 {
            dlCont.resume(throwing: BackgroundTransferError.missingDownloadedFile)
        }
    }

    // MARK: - URLSessionDownloadDelegate

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let handler = lock.withLock {
            downloadProgressHandlers[downloadTask.taskIdentifier]
        }
        handler?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let state = lock.withLock { () -> (URL?, CheckedContinuation<URL, Error>?) in
            let destURL = downloadDestinations.removeValue(forKey: downloadTask.taskIdentifier)
            let cont = downloadContinuations.removeValue(forKey: downloadTask.taskIdentifier)
            downloadProgressHandlers.removeValue(forKey: downloadTask.taskIdentifier)
            return (destURL, cont)
        }

        guard let destURL = state.0 else {
            state.1?.resume(throwing: BackgroundTransferError.missingDownloadedFile)
            return
        }

        do {
            // Must move/copy synchronously before `didFinishDownloadingTo` returns.
            try FileManager.default.createDirectory(
                at: destURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.moveItem(at: location, to: destURL)
            state.1?.resume(returning: destURL)
        } catch {
            state.1?.resume(throwing: error)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier
        Task { @MainActor in
            NotificationCenter.default.post(
                name: .t3padBackgroundURLSessionDidFinish,
                object: identifier
            )
        }
    }
}
