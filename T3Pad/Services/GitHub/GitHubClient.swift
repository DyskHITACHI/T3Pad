import Foundation

enum GitHubClientError: LocalizedError, Sendable {
    case missingToken
    case apiError(Int, String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Brak GitHub Personal Access Token (PAT). Dodaj token w Ustawieniach."
        case .apiError(let code, let message):
            return "Błąd GitHub API (\(code)): \(message.prefix(260))"
        case .invalidResponse(let detail):
            return "Nieprawidłowa odpowiedź GitHub API: \(detail)"
        }
    }
}

actor GitHubClient {
    static let shared = GitHubClient()

    private let baseURL = "https://api.github.com"

    func listRepositories(token: String) async throws -> [GitHubRepository] {
        let url = URL(string: "\(baseURL)/user/repos?sort=updated&per_page=50&affiliation=owner,collaborator")!
        let (data, _) = try await request(url: url, token: token)
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw GitHubClientError.invalidResponse("Oczekiwano listy repozytoriów.")
        }

        return array.compactMap { item in
            guard let id = item["id"] as? Int,
                  let name = item["name"] as? String,
                  let fullName = item["full_name"] as? String,
                  let defaultBranch = item["default_branch"] as? String,
                  let htmlURL = item["html_url"] as? String,
                  let owner = (item["owner"] as? [String: Any])?["login"] as? String else {
                return nil
            }
            return GitHubRepository(
                id: id,
                name: name,
                fullName: fullName,
                defaultBranch: defaultBranch,
                isPrivate: (item["private"] as? Bool) ?? false,
                htmlURL: htmlURL,
                description: item["description"] as? String,
                ownerLogin: owner
            )
        }
    }

    func fetchRepositoryGraphQLSummary(owner: String, repo: String, token: String) async throws -> String {
        let query = """
        query($owner: String!, $name: String!) {
          repository(owner: $owner, name: $name) {
            nameWithOwner
            stargazerCount
            diskUsage
            defaultBranchRef { name }
            issues(states: OPEN) { totalCount }
            pullRequests(states: OPEN) { totalCount }
          }
        }
        """
        let body: [String: Any] = [
            "query": query,
            "variables": ["owner": owner, "name": repo]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let url = URL(string: "\(baseURL)/graphql")!
        let (data, _) = try await request(url: url, method: "POST", token: token, body: bodyData)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let repoObj = (root["data"] as? [String: Any])?["repository"] as? [String: Any] else {
            return "GraphQL: brak dodatkowych metadanych."
        }
        let issues = (repoObj["issues"] as? [String: Any])?["totalCount"] as? Int ?? 0
        let prs = (repoObj["pullRequests"] as? [String: Any])?["totalCount"] as? Int ?? 0
        let stars = repoObj["stargazerCount"] as? Int ?? 0
        return "GraphQL: ★\(stars) · Otwarte Issues: \(issues) · Otwarte PR: \(prs)"
    }

    func pullRepositoryTree(
        owner: String,
        repo: String,
        branch: String,
        token: String,
        destinationRoot: URL,
        fileActor: WorkspaceFileActor
    ) async throws -> Int {
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
        let treeURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/trees/\(encodedBranch)?recursive=1")!
        let (treeData, _) = try await request(url: treeURL, token: token)
        guard let treeJSON = try? JSONSerialization.jsonObject(with: treeData) as? [String: Any],
              let entries = treeJSON["tree"] as? [[String: Any]] else {
            throw GitHubClientError.invalidResponse("Nie udało się odczytać drzewa Git.")
        }

        struct GitBlobDescriptor: Sendable {
            let path: String
            let sha: String
        }

        let blobs: [GitBlobDescriptor] = entries.compactMap { entry in
            guard (entry["type"] as? String) == "blob",
                  let path = entry["path"] as? String,
                  let sha = entry["sha"] as? String else { return nil }
            let size = (entry["size"] as? Int) ?? 0
            if size > 15 * 1024 * 1024 { return nil } // skip >15 MB single blob
            return GitBlobDescriptor(path: path, sha: sha)
        }
        var downloadedFiles: [String: Data] = [:]

        // Bounded concurrency (max 6 concurrent downloads for 6 GB RAM safety)
        let batchSize = 6
        var index = 0
        while index < blobs.count {
            let end = min(index + batchSize, blobs.count)
            let chunk = Array(blobs[index..<end])
            let results = try await withThrowingTaskGroup(of: (String, Data)?.self) { group in
                for entry in chunk {
                    let path = entry.path
                    let sha = entry.sha
                    group.addTask {
                        let blobURL = URL(string: "\(self.baseURL)/repos/\(owner)/\(repo)/git/blobs/\(sha)")!
                        let (blobData, _) = try await self.request(url: blobURL, token: token)
                        guard let obj = try? JSONSerialization.jsonObject(with: blobData) as? [String: Any],
                              let contentBase64 = obj["content"] as? String else {
                            return nil
                        }
                        let cleaned = contentBase64.replacingOccurrences(of: "\n", with: "")
                        guard let raw = Data(base64Encoded: cleaned) else { return nil }
                        return (path, raw)
                    }
                }

                var collected: [(String, Data)] = []
                for try await item in group {
                    if let item { collected.append(item) }
                }
                return collected
            }

            for (path, raw) in results {
                try await fileActor.writeBinaryData(projectRoot: destinationRoot, relativePath: path, data: raw)
                downloadedFiles[path] = raw
            }
            index = end
        }

        try await fileActor.saveBaselineSnapshot(projectRoot: destinationRoot, files: downloadedFiles)
        return downloadedFiles.count
    }

    func commitAndPushChanges(
        owner: String,
        repo: String,
        branch: String,
        commitMessage: String,
        token: String,
        projectRoot: URL,
        fileActor: WorkspaceFileActor
    ) async throws -> String {
        let changes = try await fileActor.computeGitWorkingTreeChanges(projectRoot: projectRoot)
        guard !changes.modifiedOrAdded.isEmpty || !changes.deletedPaths.isEmpty else {
            throw GitHubClientError.invalidResponse("Brak lokalnych zmian do wypchnięcia.")
        }

        // 1. Get branch ref
        let refURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/ref/heads/\(branch)")!
        let (refData, _) = try await request(url: refURL, token: token, useBackgroundSession: true)
        guard let refJSON = try? JSONSerialization.jsonObject(with: refData) as? [String: Any],
              let objectDict = refJSON["object"] as? [String: Any],
              let baseCommitSHA = objectDict["sha"] as? String else {
            throw GitHubClientError.invalidResponse("Nie znaleziono gałęzi \(branch).")
        }

        // 2. Get base commit -> base tree
        let commitURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/commits/\(baseCommitSHA)")!
        let (commitData, _) = try await request(url: commitURL, token: token, useBackgroundSession: true)
        guard let commitJSON = try? JSONSerialization.jsonObject(with: commitData) as? [String: Any],
              let treeDict = commitJSON["tree"] as? [String: Any],
              let baseTreeSHA = treeDict["sha"] as? String else {
            throw GitHubClientError.invalidResponse("Nie odczytano bazowego drzewa commit.")
        }

        // 3. Create blobs via out-of-process background URLSession
        var treeEntries: [[String: Any]] = []
        for item in changes.modifiedOrAdded {
            let blobPayload: [String: Any] = [
                "content": item.data.base64EncodedString(),
                "encoding": "base64"
            ]
            let payloadData = try JSONSerialization.data(withJSONObject: blobPayload)
            let blobURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/blobs")!
            let (respData, _) = try await request(
                url: blobURL,
                method: "POST",
                token: token,
                body: payloadData,
                useBackgroundSession: true
            )
            guard let blobResp = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
                  let blobSHA = blobResp["sha"] as? String else {
                throw GitHubClientError.invalidResponse("Nie utworzono bloba dla \(item.path).")
            }
            treeEntries.append([
                "path": item.path,
                "mode": "100644",
                "type": "blob",
                "sha": blobSHA
            ])
        }

        for deletedPath in changes.deletedPaths {
            treeEntries.append([
                "path": deletedPath,
                "mode": "100644",
                "type": "blob",
                "sha": NSNull()
            ])
        }

        // 4. Create new Git tree
        let treePayload: [String: Any] = [
            "base_tree": baseTreeSHA,
            "tree": treeEntries
        ]
        let treeData = try JSONSerialization.data(withJSONObject: treePayload)
        let newTreeURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/trees")!
        let (newTreeRespData, _) = try await request(
            url: newTreeURL,
            method: "POST",
            token: token,
            body: treeData,
            useBackgroundSession: true
        )
        guard let newTreeJSON = try? JSONSerialization.jsonObject(with: newTreeRespData) as? [String: Any],
              let newTreeSHA = newTreeJSON["sha"] as? String else {
            throw GitHubClientError.invalidResponse("Nie utworzono nowego drzewa Git.")
        }

        // 5. Create commit
        let newCommitPayload: [String: Any] = [
            "message": commitMessage,
            "tree": newTreeSHA,
            "parents": [baseCommitSHA]
        ]
        let newCommitData = try JSONSerialization.data(withJSONObject: newCommitPayload)
        let newCommitURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/commits")!
        let (newCommitRespData, _) = try await request(
            url: newCommitURL,
            method: "POST",
            token: token,
            body: newCommitData,
            useBackgroundSession: true
        )
        guard let newCommitJSON = try? JSONSerialization.jsonObject(with: newCommitRespData) as? [String: Any],
              let newCommitSHA = newCommitJSON["sha"] as? String else {
            throw GitHubClientError.invalidResponse("Nie utworzono commita.")
        }

        // 6. Update ref
        let patchPayload = try JSONSerialization.data(withJSONObject: ["sha": newCommitSHA])
        let patchURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/git/refs/heads/\(branch)")!
        _ = try await request(
            url: patchURL,
            method: "PATCH",
            token: token,
            body: patchPayload,
            useBackgroundSession: true
        )

        // Update baseline snapshot locally
        let currentNodes = try await fileActor.listFiles(projectRoot: projectRoot)
        var newBaseline: [String: Data] = [:]
        for node in currentNodes where !node.isDirectory {
            if let fileURL = try? await fileActor.resolveSafeURL(projectRoot: projectRoot, relativePath: node.relativePath),
               let fileData = try? Data(contentsOf: fileURL) {
                newBaseline[node.relativePath] = fileData
            }
        }
        try await fileActor.saveBaselineSnapshot(projectRoot: projectRoot, files: newBaseline)
        return newCommitSHA
    }

    // MARK: - Actions & Codespaces

    func listWorkflows(owner: String, repo: String, token: String) async throws -> [WorkflowDispatchInfo] {
        let url = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/actions/workflows")!
        let (data, _) = try await request(url: url, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["workflows"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { item in
            guard let id = item["id"] as? Int,
                  let name = item["name"] as? String,
                  let path = item["path"] as? String,
                  let state = item["state"] as? String else { return nil }
            return WorkflowDispatchInfo(id: id, name: name, path: path, state: state)
        }
    }

    func triggerWorkflowDispatch(
        owner: String,
        repo: String,
        workflowID: Int,
        ref: String,
        token: String
    ) async throws {
        let url = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/actions/workflows/\(workflowID)/dispatches")!
        let body = try JSONSerialization.data(withJSONObject: ["ref": ref])
        _ = try await request(url: url, method: "POST", token: token, body: body)
    }

    func listWorkflowRuns(owner: String, repo: String, token: String) async throws -> [WorkflowRunInfo] {
        let url = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/actions/runs?per_page=10")!
        let (data, _) = try await request(url: url, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runs = json["workflow_runs"] as? [[String: Any]] else {
            return []
        }
        return runs.compactMap { item in
            guard let id = item["id"] as? Int,
                  let name = item["name"] as? String,
                  let status = item["status"] as? String,
                  let htmlURL = item["html_url"] as? String,
                  let createdAt = item["created_at"] as? String else { return nil }
            return WorkflowRunInfo(
                id: id,
                name: name,
                status: status,
                conclusion: item["conclusion"] as? String,
                htmlURL: htmlURL,
                createdAt: createdAt
            )
        }
    }

    func fetchRunLogsSummary(owner: String, repo: String, runID: Int, token: String) async throws -> String {
        let jobsURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/actions/runs/\(runID)/jobs")!
        let (jobsData, _) = try await request(url: jobsURL, token: token)
        guard let json = try? JSONSerialization.jsonObject(with: jobsData) as? [String: Any],
              let jobs = json["jobs"] as? [[String: Any]] else {
            return "Brak zadań dla tego uruchomienia."
        }

        var lines: [String] = []
        for job in jobs {
            let name = job["name"] as? String ?? "Job"
            let status = job["status"] as? String ?? "?"
            let conclusion = job["conclusion"] as? String ?? "-"
            lines.append("• \(name) [\(status) / \(conclusion)]")
            if let steps = job["steps"] as? [[String: Any]] {
                for step in steps {
                    let sName = step["name"] as? String ?? "Krok"
                    let sConclusion = step["conclusion"] as? String ?? (step["status"] as? String ?? "")
                    lines.append("   - \(sName): \(sConclusion)")
                }
            }
        }

        if let firstJobID = jobs.first?["id"] as? Int {
            let logURL = URL(string: "\(baseURL)/repos/\(owner)/\(repo)/actions/jobs/\(firstJobID)/logs")!
            if let (logData, _) = try? await request(url: logURL, token: token) {
                let text = String(decoding: logData.suffix(12_000), as: UTF8.self)
                lines.append("\n--- Ostatnie linie logu ---\n" + text)
            }
        }
        return lines.joined(separator: "\n")
    }

    func updateRepositoryAbout(owner: String, repo: String, description: String, token: String) async throws {
        let url = URL(string: "\(baseURL)/repos/\(owner)/\(repo)")!
        let body = try JSONSerialization.data(withJSONObject: ["description": description])
        _ = try await request(url: url, method: "PATCH", token: token, body: body)
    }

    // MARK: - Private Gist Cloud Sync (PC + iPad Usage Snapshot)

    func fetchPrivateGistContent(
        filename: String,
        token: String,
        knownGistID: String?
    ) async throws -> (gistID: String, content: String)? {
        if let known = knownGistID?.trimmingCharacters(in: .whitespacesAndNewlines), !known.isEmpty {
            let url = URL(string: "\(baseURL)/gists/\(known)")!
            if let (data, _) = try? await request(url: url, token: token),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let files = obj["files"] as? [String: Any],
               let fileObj = files[filename] as? [String: Any],
               let content = fileObj["content"] as? String {
                return (known, content)
            }
        }

        let listURL = URL(string: "\(baseURL)/gists?per_page=50")!
        let (listData, _) = try await request(url: listURL, token: token)
        guard let list = try? JSONSerialization.jsonObject(with: listData) as? [[String: Any]] else {
            return nil
        }
        for item in list {
            guard let gid = item["id"] as? String,
                  let files = item["files"] as? [String: Any],
                  files[filename] != nil else { continue }
            let detailURL = URL(string: "\(baseURL)/gists/\(gid)")!
            let (detailData, _) = try await request(url: detailURL, token: token)
            if let obj = try? JSONSerialization.jsonObject(with: detailData) as? [String: Any],
               let fullFiles = obj["files"] as? [String: Any],
               let fileObj = fullFiles[filename] as? [String: Any],
               let content = fileObj["content"] as? String {
                return (gid, content)
            }
        }
        return nil
    }

    func upsertPrivateGist(
        filename: String,
        content: String,
        description: String,
        token: String,
        existingGistID: String?
    ) async throws -> String {
        let payload: [String: Any] = [
            "description": description,
            "files": [
                filename: ["content": content]
            ]
        ]
        if let gid = existingGistID?.trimmingCharacters(in: .whitespacesAndNewlines), !gid.isEmpty {
            let url = URL(string: "\(baseURL)/gists/\(gid)")!
            let body = try JSONSerialization.data(withJSONObject: payload)
            if let (data, _) = try? await request(url: url, method: "PATCH", token: token, body: body),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let updatedID = obj["id"] as? String {
                return updatedID
            }
        }

        if let found = try? await fetchPrivateGistContent(filename: filename, token: token, knownGistID: nil) {
            let url = URL(string: "\(baseURL)/gists/\(found.gistID)")!
            let body = try JSONSerialization.data(withJSONObject: payload)
            let (data, _) = try await request(url: url, method: "PATCH", token: token, body: body)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let updatedID = obj["id"] as? String {
                return updatedID
            }
            return found.gistID
        }

        let createPayload: [String: Any] = [
            "description": description,
            "public": false,
            "files": [
                filename: ["content": content]
            ]
        ]
        let createURL = URL(string: "\(baseURL)/gists")!
        let createBody = try JSONSerialization.data(withJSONObject: createPayload)
        let (data, _) = try await request(url: createURL, method: "POST", token: token, body: createBody)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let createdID = obj["id"] as? String else {
            throw GitHubClientError.invalidResponse("Nie udało się utworzyć prywatnego Gist dla synchronizacji Usage.")
        }
        return createdID
    }

    // MARK: - HTTP Helper

    private func request(
        url: URL,
        method: String = "GET",
        token: String,
        body: Data? = nil,
        useBackgroundSession: Bool = false
    ) async throws -> (Data, HTTPURLResponse?) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitHubClientError.missingToken
        }

        let headers = [
            "Authorization": "Bearer \(trimmed)",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "T3Pad/1.0",
            "Content-Type": "application/json"
        ]

        let data: Data
        let response: URLResponse?

        if useBackgroundSession {
            let result = try await BackgroundTransferSession.shared.performBackgroundDataRequest(
                url: url,
                method: method,
                headers: headers,
                bodyData: body
            )
            data = result.0
            response = result.1
        } else {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = 45
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            req.httpBody = body
            (data, response) = try await URLSession.shared.data(for: req)
        }

        let httpResp = response as? HTTPURLResponse
        let statusCode = httpResp?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            let msg = String(decoding: data, as: UTF8.self)
            throw GitHubClientError.apiError(statusCode, msg)
        }
        return (data, httpResp)
    }
}
