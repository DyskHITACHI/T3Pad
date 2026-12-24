import Foundation

enum LLMClientError: LocalizedError, Sendable {
    case missingAPIKey(AIProvider)
    case httpError(Int, String)
    case malformedResponse(String)

    var httpStatusCode: Int? {
        if case .httpError(let code, _) = self { return code }
        return nil
    }

    var isRateLimitOrUnavailable: Bool {
        guard let code = httpStatusCode else { return false }
        return code == 429 || code == 503
    }

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "Brak klucza API dla \(provider.displayName). Dodaj klucz w Ustawieniach (Keychain)."
        case .httpError(let code, let body):
            return "Błąd API (\(code)): \(body.prefix(300))"
        case .malformedResponse(let reason):
            return "Nieprawidłowa odpowiedź modelu AI: \(reason)"
        }
    }
}

struct LLMThoughtPart: Codable, Sendable {
    let text: String
    let thoughtSignature: String?
}

struct LLMToolCall: Codable, Sendable {
    let id: String
    let name: String
    let argumentsJSON: String
    let thoughtSignature: String?

    init(id: String, name: String, argumentsJSON: String, thoughtSignature: String? = nil) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
        self.thoughtSignature = thoughtSignature
    }
}

struct LLMToolOutput: Codable, Sendable {
    let callID: String
    let name: String
    let outputText: String
}

struct LLMConversationTurn: Codable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    let role: Role
    let text: String
    let toolCalls: [LLMToolCall]
    let toolOutputs: [LLMToolOutput]
    let thoughtParts: [LLMThoughtPart]?

    init(
        role: Role,
        text: String,
        toolCalls: [LLMToolCall],
        toolOutputs: [LLMToolOutput],
        thoughtParts: [LLMThoughtPart]? = nil
    ) {
        self.role = role
        self.text = text
        self.toolCalls = toolCalls
        self.toolOutputs = toolOutputs
        self.thoughtParts = thoughtParts
    }
}

struct LLMTokenUsage: Codable, Hashable, Sendable {
    let uncachedInputTokens: Int
    let cachedInputTokens: Int
    let outputTokens: Int
}

struct LLMStepResponse: Sendable {
    let assistantText: String
    let toolCalls: [LLMToolCall]
    let thoughtParts: [LLMThoughtPart]
    let tokenUsage: LLMTokenUsage?

    init(
        assistantText: String,
        toolCalls: [LLMToolCall],
        thoughtParts: [LLMThoughtPart] = [],
        tokenUsage: LLMTokenUsage? = nil
    ) {
        self.assistantText = assistantText
        self.toolCalls = toolCalls
        self.thoughtParts = thoughtParts
        self.tokenUsage = tokenUsage
    }
}

actor LLMClient {
    static let shared = LLMClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    func cancelAllActiveRequests() {
        session.getAllTasks { tasks in
            for task in tasks {
                task.cancel()
            }
        }
        BackgroundTransferSession.shared.cancelAllActiveDataTasks()
    }

    func runAgentStep(
        provider: AIProvider,
        baseURL: String? = nil,
        model: String,
        apiKey: String,
        useOAuthBearer: Bool = false,
        accountID: String? = nil,
        projectID: String? = nil,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        let effectiveBase = normalizedBaseURL(baseURL, for: provider)
        switch provider.apiFormat {
        case .gemini:
            return try await callGemini(
                baseURL: effectiveBase,
                model: model,
                apiKey: apiKey,
                useOAuthBearer: useOAuthBearer,
                projectID: projectID,
                systemPrompt: systemPrompt,
                turns: turns
            )
        case .openAICompatible:
            return try await callOpenAICompatible(
                provider: provider,
                baseURL: effectiveBase,
                model: model,
                apiKey: apiKey,
                useOAuthBearer: useOAuthBearer,
                accountID: accountID,
                systemPrompt: systemPrompt,
                turns: turns
            )
        case .anthropic:
            return try await callAnthropic(
                baseURL: effectiveBase,
                model: model,
                apiKey: apiKey,
                useOAuthBearer: useOAuthBearer,
                systemPrompt: systemPrompt,
                turns: turns
            )
        }
    }

    func generateStoryboard(
        provider: AIProvider,
        baseURL: String? = nil,
        model: String,
        apiKey: String,
        prompt: String,
        assetNames: [String],
        jpegThumbnails: [Data]
    ) async throws -> MediaStoryboardPlan {
        let effectiveBase = normalizedBaseURL(baseURL, for: provider)
        let system = """
        Jesteś reżyserem wideo AI w T3Pad na iPadOS. Zwróć WYŁĄCZNIE poprawny obiekt JSON zgodny ze schematem:
        {
          "title": "krótki tytuł",
          "aspectRatio": "16:9" lub "9:16",
          "summary": "podsumowanie po polsku",
          "steps": [
            {"assetName": "dokładna nazwa z listy", "durationSeconds": 3.0, "caption": "napis", "transition": "fade"}
          ]
        }
        Dostępne pliki mediów: \(assetNames.joined(separator: ", "))
        """

        let rawText: String
        switch provider.apiFormat {
        case .gemini:
            var parts: [[String: Any]] = [["text": prompt]]
            for imgData in jpegThumbnails.prefix(4) {
                parts.append([
                    "inlineData": [
                        "mimeType": "image/jpeg",
                        "data": imgData.base64EncodedString()
                    ]
                ])
            }
            let payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": ["responseMimeType": "application/json"]
            ]
            let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            let url = URL(string: "\(effectiveBase)/models/\(encodedModel):generateContent?key=\(apiKey)")!
            let json = try await postJSON(url: url, headers: [:], body: payload)
            rawText = extractGeminiText(json)

        case .openAICompatible:
            var contentBlocks: [[String: Any]] = [["type": "text", "text": prompt]]
            for imgData in jpegThumbnails.prefix(4) {
                contentBlocks.append([
                    "type": "image_url",
                    "image_url": ["url": "data:image/jpeg;base64,\(imgData.base64EncodedString())"]
                ])
            }
            let payload: [String: Any] = [
                "model": model,
                "response_format": ["type": "json_object"],
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": contentBlocks]
                ]
            ]
            var headers = ["Authorization": "Bearer \(apiKey)"]
            for (k, v) in provider.extraHeaders { headers[k] = v }
            let url = URL(string: "\(effectiveBase)/chat/completions")!
            let json = try await postJSON(url: url, headers: headers, body: payload)
            rawText = extractOpenAIText(json)

        case .anthropic:
            var contentBlocks: [[String: Any]] = []
            for imgData in jpegThumbnails.prefix(4) {
                contentBlocks.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": imgData.base64EncodedString()
                    ]
                ])
            }
            contentBlocks.append(["type": "text", "text": prompt])
            let payload: [String: Any] = [
                "model": model,
                "max_tokens": 1400,
                "system": system,
                "messages": [["role": "user", "content": contentBlocks]]
            ]
            let url = URL(string: "\(effectiveBase)/messages")!
            let json = try await postJSON(
                url: url,
                headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
                body: payload
            )
            rawText = extractAnthropicText(json)
        }

        let cleaned = stripCodeFences(rawText)
        guard let data = cleaned.data(using: .utf8),
              let plan = try? JSONDecoder().decode(MediaStoryboardPlan.self, from: data) else {
            throw LLMClientError.malformedResponse("Nie udało się zdekodować JSON scenorysu.")
        }
        return plan
    }

    // MARK: - Tool Schemas

    private struct ToolPropertySchema: Sendable {
        let type: String
        let description: String

        func jsonObject(uppercaseType: Bool) -> [String: String] {
            [
                "type": uppercaseType ? type.uppercased() : type,
                "description": description
            ]
        }
    }

    private struct ToolSchemaDefinition: Sendable {
        let name: String
        let description: String
        let properties: [String: ToolPropertySchema]
        let required: [String]
    }

    private static let toolDefinitions: [ToolSchemaDefinition] = [
        ToolSchemaDefinition(
            name: "list_files",
            description: "List files and directories inside the active iPad workspace.",
            properties: ["subdirectory": ToolPropertySchema(type: "string", description: "Optional relative folder path")],
            required: []
        ),
        ToolSchemaDefinition(
            name: "read_file",
            description: "Read a line-range chunk of a text file (max 250 lines / 500 KB guard).",
            properties: [
                "path": ToolPropertySchema(type: "string", description: "Relative file path"),
                "start_line": ToolPropertySchema(type: "integer", description: "1-based start line"),
                "end_line": ToolPropertySchema(type: "integer", description: "1-based end line")
            ],
            required: ["path"]
        ),
        ToolSchemaDefinition(
            name: "write_file",
            description: "Create or overwrite a text file in the workspace.",
            properties: [
                "path": ToolPropertySchema(type: "string", description: "Relative file path"),
                "content": ToolPropertySchema(type: "string", description: "Complete file contents")
            ],
            required: ["path", "content"]
        ),
        ToolSchemaDefinition(
            name: "patch_file",
            description: "Replace an exact existing snippet inside a file.",
            properties: [
                "path": ToolPropertySchema(type: "string", description: "Relative file path"),
                "target": ToolPropertySchema(type: "string", description: "Exact existing text to replace"),
                "replacement": ToolPropertySchema(type: "string", description: "Replacement text")
            ],
            required: ["path", "target", "replacement"]
        ),
        ToolSchemaDefinition(
            name: "delete_file",
            description: "Delete a file from the workspace.",
            properties: ["path": ToolPropertySchema(type: "string", description: "Relative file path")],
            required: ["path"]
        ),
        ToolSchemaDefinition(
            name: "search_text",
            description: "Search for text across workspace text files.",
            properties: [
                "query": ToolPropertySchema(type: "string", description: "Search text"),
                "subdirectory": ToolPropertySchema(type: "string", description: "Optional folder filter")
            ],
            required: ["query"]
        ),
        ToolSchemaDefinition(
            name: "fetch_web_asset",
            description: "Fetch an HTTP/HTTPS asset or API response and optionally save it into the workspace.",
            properties: [
                "url": ToolPropertySchema(type: "string", description: "HTTP/HTTPS URL"),
                "save_path": ToolPropertySchema(type: "string", description: "Optional relative destination path")
            ],
            required: ["url"]
        ),
        ToolSchemaDefinition(
            name: "github_commit_and_push",
            description: "Commit all modified/added/deleted workspace files and push directly to GitHub (and optionally update repository About description) using Keychain PAT.",
            properties: [
                "commit_message": ToolPropertySchema(type: "string", description: "Conventional commit message"),
                "repo_description": ToolPropertySchema(type: "string", description: "Optional updated GitHub About description")
            ],
            required: ["commit_message"]
        )
    ]

    // MARK: - Provider Calls

    private func callGemini(
        baseURL: String,
        model: String,
        apiKey: String,
        useOAuthBearer: Bool,
        projectID: String?,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        var contents: [[String: Any]] = []
        for turn in turns {
            if !turn.toolOutputs.isEmpty {
                let parts = turn.toolOutputs.map { out -> [String: Any] in
                    [
                        "functionResponse": [
                            "name": out.name,
                            "response": ["result": out.outputText]
                        ]
                    ]
                }
                contents.append(["role": "user", "parts": parts])
            } else if !turn.toolCalls.isEmpty {
                var parts: [[String: Any]] = []
                if let thoughts = turn.thoughtParts {
                    for tp in thoughts {
                        var tPart: [String: Any] = ["thought": true, "text": tp.text]
                        if let sig = tp.thoughtSignature, !sig.isEmpty {
                            tPart["thoughtSignature"] = sig
                        }
                        parts.append(tPart)
                    }
                }
                if !turn.text.isEmpty {
                    parts.append(["text": turn.text])
                }
                for call in turn.toolCalls {
                    let argsObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                    let sig = (call.thoughtSignature?.isEmpty == false)
                        ? call.thoughtSignature!
                        : "skip_thought_signature_validator"
                    parts.append([
                        "functionCall": ["name": call.name, "args": argsObj],
                        "thoughtSignature": sig
                    ])
                }
                contents.append(["role": "model", "parts": parts])
            } else {
                contents.append([
                    "role": turn.role == .user ? "user" : "model",
                    "parts": [["text": turn.text]]
                ])
            }
        }

        let declarations = Self.toolDefinitions.map { tool -> [String: Any] in
            [
                "name": tool.name,
                "description": tool.description,
                "parameters": [
                    "type": "OBJECT",
                    "properties": tool.properties.mapValues { $0.jsonObject(uppercaseType: true) },
                    "required": tool.required
                ]
            ]
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "tools": [["functionDeclarations": declarations]]
        ]

        let cleanModel = model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
        let candidateModels: [String] = [cleanModel, "gemini-3.8-flash", "gemini-2.5-flash"].reduce(into: []) { acc, m in
            if !acc.contains(m) { acc.append(m) }
        }

        var lastError: Error?
        var json: [String: Any] = [:]

        if useOAuthBearer {
            let effectiveProject = (projectID ?? "").isEmpty ? "aicode-consumers" : projectID!
            let cloudBases = ["https://cloudcode-pa.googleapis.com", "https://daily-cloudcode-pa.googleapis.com"]
            outerLoop: for cloudBase in cloudBases {
                for candidate in candidateModels {
                    let url = URL(string: "\(cloudBase)/v1internal:generateContent")!
                    let envelope: [String: Any] = [
                        "project": effectiveProject,
                        "model": candidate,
                        "request": body
                    ]
                    let headers = [
                        "Authorization": "Bearer \(apiKey)",
                        "User-Agent": "antigravity/1.15.8 darwin/arm64"
                    ]
                    do {
                        let rawJSON = try await postJSON(url: url, headers: headers, body: envelope, useBackgroundSession: false)
                        json = (rawJSON["response"] as? [String: Any]) ?? rawJSON
                        lastError = nil
                        break outerLoop
                    } catch let err as LLMClientError {
                        lastError = err
                        if case .httpError(let code, _) = err {
                            if code == 401 || code == 403 { throw err }
                            if code == 404 || code == 400 || code == 429 || code == 503 { continue }
                        }
                        throw err
                    }
                }
            }
            if let lastError { throw lastError }
        } else {
            for candidate in candidateModels {
                let encodedModel = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
                let url = URL(string: "\(baseURL)/models/\(encodedModel):generateContent?key=\(apiKey)")!
                do {
                    json = try await postJSON(url: url, headers: [:], body: body)
                    lastError = nil
                    break
                } catch let err as LLMClientError {
                    if case .httpError(let code, _) = err, (code == 404 || code == 400), candidate != "gemini-2.5-flash" {
                        lastError = err
                        continue
                    }
                    throw err
                }
            }
            if let lastError { throw lastError }
        }

        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let firstParts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []

        var texts: [String] = []
        var calls: [LLMToolCall] = []
        var capturedThoughts: [LLMThoughtPart] = []

        for part in firstParts {
            let isThought = (part["thought"] as? Bool) ?? false
            let partSig = (part["thoughtSignature"] as? String) ?? (part["thought_signature"] as? String)

            if isThought {
                let tText = part["text"] as? String ?? ""
                capturedThoughts.append(LLMThoughtPart(text: tText, thoughtSignature: partSig))
                continue
            }

            if let text = part["text"] as? String {
                texts.append(text)
            }
            if let fn = part["functionCall"] as? [String: Any],
               let name = fn["name"] as? String {
                let args = fn["args"] as? [String: Any] ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: args)) ?? Data("{}".utf8)
                calls.append(LLMToolCall(
                    id: UUID().uuidString,
                    name: name,
                    argumentsJSON: String(decoding: argsData, as: UTF8.self),
                    thoughtSignature: partSig
                ))
            }
        }

        return LLMStepResponse(
            assistantText: texts.joined(separator: "\n"),
            toolCalls: calls,
            thoughtParts: capturedThoughts,
            tokenUsage: Self.parseGeminiTokenUsage(json)
        )
    }

    private func callOpenAICompatible(
        provider: AIProvider,
        baseURL: String,
        model: String,
        apiKey: String,
        useOAuthBearer: Bool = false,
        accountID: String? = nil,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        if useOAuthBearer && provider == .openai {
            return try await callCodexResponses(
                model: model,
                accessToken: apiKey,
                accountID: accountID,
                systemPrompt: systemPrompt,
                turns: turns
            )
        }
        var headers = ["Authorization": "Bearer \(apiKey)"]
        if let accountID, !accountID.isEmpty {
            headers["ChatGPT-Account-Id"] = accountID
        }
        for (k, v) in provider.extraHeaders {
            headers[k] = v
        }
        let url = URL(string: "\(baseURL)/chat/completions")!

        let nativeMessages = buildOpenAIMessages(systemPrompt: systemPrompt, turns: turns, flattenToolsAsText: false)
        let tools = Self.toolDefinitions.map { tool -> [String: Any] in
            [
                "type": "function",
                "function": [
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": [
                        "type": "object",
                        "properties": tool.properties.mapValues { $0.jsonObject(uppercaseType: false) },
                        "required": tool.required
                    ]
                ]
            ]
        }

        let effectiveModel = (provider == .openai && (model.hasPrefix("gpt-6") || model == "neon" || model == "chatgpt-neon"))
            ? model : model
        let fallbackDirectModels: [String] = provider == .openai
            ? [effectiveModel, "gpt-4.1", "o4-mini"].reduce(into: []) { acc, m in if !acc.contains(m) { acc.append(m) } }
            : [effectiveModel]

        var lastError: Error?
        for candidateModel in fallbackDirectModels {
            let nativeBody: [String: Any] = [
                "model": candidateModel,
                "messages": nativeMessages,
                "tools": tools,
                "tool_choice": "auto"
            ]

            do {
                let json = try await postJSON(url: url, headers: headers, body: nativeBody)
                return parseOpenAIStep(json: json, allowPromptJSONFallback: true)
            } catch let err as LLMClientError {
                if case .httpError(let code, let body) = err,
                   isUnsupportedToolsError(statusCode: code, body: body) {
                    let fallbackSystem = systemPrompt + "\n\n" + structuredToolPromptAppendix()
                    let fallbackMessages = buildOpenAIMessages(systemPrompt: fallbackSystem, turns: turns, flattenToolsAsText: true)
                    let fallbackBody: [String: Any] = [
                        "model": candidateModel,
                        "messages": fallbackMessages
                    ]
                    let json = try await postJSON(url: url, headers: headers, body: fallbackBody)
                    return parseOpenAIStep(json: json, allowPromptJSONFallback: true)
                }
                if case .httpError(let code, _) = err, (code == 404 || code == 400), candidateModel != fallbackDirectModels.last {
                    lastError = err
                    continue
                }
                throw err
            }
        }
        throw lastError ?? LLMClientError.malformedResponse("Brak odpowiedzi OpenAI")
    }

    private func callCodexResponses(
        model: String,
        accessToken: String,
        accountID: String?,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        let url = URL(string: "https://chatgpt.com/backend-api/codex/responses")!

        var codexInputs: [[String: Any]] = []
        for turn in turns {
            if !turn.toolOutputs.isEmpty {
                for out in turn.toolOutputs {
                    codexInputs.append([
                        "type": "function_call_output",
                        "call_id": out.callID,
                        "output": out.outputText
                    ])
                }
            } else if !turn.toolCalls.isEmpty {
                if !turn.text.isEmpty {
                    codexInputs.append(["role": "assistant", "content": [["type": "output_text", "text": turn.text]]])
                }
                for call in turn.toolCalls {
                    codexInputs.append([
                        "type": "function_call",
                        "call_id": call.id,
                        "name": call.name,
                        "arguments": call.argumentsJSON
                    ])
                }
            } else {
                let textType = turn.role == .user ? "input_text" : "output_text"
                codexInputs.append([
                    "role": turn.role == .user ? "user" : "assistant",
                    "content": [["type": textType, "text": turn.text]]
                ])
            }
        }

        let codexTools = Self.toolDefinitions.map { tool -> [String: Any] in
            [
                "type": "function",
                "name": tool.name,
                "description": tool.description,
                "parameters": [
                    "type": "object",
                    "properties": tool.properties.mapValues { $0.jsonObject(uppercaseType: false) },
                    "required": tool.required
                ]
            ]
        }

        var candidateModels = [model, "gpt-6-luna", "gpt-5.6-luna", "codex-auto-review"].reduce(into: [String]()) { acc, m in
            if !m.isEmpty && !acc.contains(m) { acc.append(m) }
        }
        if let fetchedSlugs = await fetchCodexLiveSlugs(accessToken: accessToken, accountID: accountID) {
            for s in fetchedSlugs where !candidateModels.contains(s) {
                candidateModels.append(s)
            }
        }

        var lastError: Error?
        for candidate in candidateModels {
            let body: [String: Any] = [
                "model": candidate,
                "instructions": systemPrompt,
                "input": codexInputs,
                "tools": codexTools,
                "tool_choice": "auto",
                "store": false,
                "stream": true
            ]

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            if let accountID, !accountID.isEmpty {
                req.setValue(accountID, forHTTPHeaderField: "Chatgpt-Account-Id")
            }
            req.setValue("responses=experimental", forHTTPHeaderField: "OpenAI-Beta")
            req.setValue("Codex Desktop", forHTTPHeaderField: "Originator")
            req.setValue("Codex Desktop", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await session.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if !(200..<300).contains(statusCode) {
                let errText = String(decoding: data, as: UTF8.self)
                let err = LLMClientError.httpError(statusCode, errText)
                if statusCode == 400 || statusCode == 404 {
                    lastError = err
                    continue
                }
                throw err
            }
            return parseCodexSSE(data: data)
        }
        throw lastError ?? LLMClientError.malformedResponse("Brak dostępnego modelu Codex ChatGPT.")
    }

    private func fetchCodexLiveSlugs(accessToken: String, accountID: String?) async -> [String]? {
        guard let url = URL(string: "https://chatgpt.com/backend-api/codex/models?client_version=1.0.0") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let accountID, !accountID.isEmpty {
            req.setValue(accountID, forHTTPHeaderField: "Chatgpt-Account-Id")
        }
        req.setValue("responses=experimental", forHTTPHeaderField: "OpenAI-Beta")
        req.setValue("Codex Desktop", forHTTPHeaderField: "Originator")
        req.setValue("Codex Desktop", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else {
            return nil
        }
        return models.compactMap { $0["slug"] as? String }
    }

    private func parseCodexSSE(data: Data) -> LLMStepResponse {
        let raw = String(decoding: data, as: UTF8.self)
        var deltaText = ""
        var finalText = ""
        var toolCalls: [LLMToolCall] = []
        var capturedUsage: LLMTokenUsage?

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonPart = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard jsonPart != "[DONE]",
                  let jData = jsonPart.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: jData) as? [String: Any],
                  let type = event["type"] as? String else {
                continue
            }

            if type == "response.output_text.delta", let delta = event["delta"] as? String {
                deltaText += delta
            } else if type == "response.completed", let respObj = event["response"] as? [String: Any] {
                if let usageObj = respObj["usage"] as? [String: Any] {
                    capturedUsage = Self.parseOpenAIUsageDict(usageObj)
                }
                if let output = respObj["output"] as? [[String: Any]] {
                    for item in output {
                        let itemType = item["type"] as? String ?? ""
                        if itemType == "message", let contents = item["content"] as? [[String: Any]] {
                            for c in contents where (c["type"] as? String) == "output_text" {
                                if let txt = c["text"] as? String {
                                    finalText += txt
                                }
                            }
                        } else if itemType == "function_call",
                                  let name = item["name"] as? String {
                            let callID = item["call_id"] as? String ?? UUID().uuidString
                            let args = item["arguments"] as? String ?? "{}"
                            toolCalls.append(LLMToolCall(id: callID, name: name, argumentsJSON: args))
                        }
                    }
                }
            }
        }
        let chosenText = finalText.isEmpty ? deltaText : finalText
        return LLMStepResponse(assistantText: chosenText, toolCalls: toolCalls, tokenUsage: capturedUsage)
    }

    private func buildOpenAIMessages(
        systemPrompt: String,
        turns: [LLMConversationTurn],
        flattenToolsAsText: Bool
    ) -> [[String: Any]] {
        var messages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for turn in turns {
            if !turn.toolOutputs.isEmpty {
                if flattenToolsAsText {
                    let summary = turn.toolOutputs.map { "[\($0.name)]: \($0.outputText)" }.joined(separator: "\n\n")
                    messages.append(["role": "user", "content": "Wyniki narzędzi:\n\(summary)"])
                } else {
                    for out in turn.toolOutputs {
                        messages.append([
                            "role": "tool",
                            "tool_call_id": out.callID,
                            "content": out.outputText
                        ])
                    }
                }
            } else if !turn.toolCalls.isEmpty {
                if flattenToolsAsText {
                    let callsDesc = turn.toolCalls.map { "\($0.name)(\($0.argumentsJSON))" }.joined(separator: ", ")
                    messages.append(["role": "assistant", "content": "\(turn.text)\nWywołane narzędzia: \(callsDesc)"])
                } else {
                    let serializedCalls = turn.toolCalls.map { call -> [String: Any] in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.argumentsJSON
                            ]
                        ]
                    }
                    messages.append([
                        "role": "assistant",
                        "content": turn.text.isEmpty ? NSNull() : turn.text,
                        "tool_calls": serializedCalls
                    ])
                }
            } else {
                messages.append([
                    "role": turn.role == .user ? "user" : "assistant",
                    "content": turn.text
                ])
            }
        }
        return messages
    }

    private func parseOpenAIStep(json: [String: Any], allowPromptJSONFallback: Bool) -> LLMStepResponse {
        let choices = json["choices"] as? [[String: Any]] ?? []
        let message = choices.first?["message"] as? [String: Any] ?? [:]
        let text = message["content"] as? String ?? ""
        let rawCalls = message["tool_calls"] as? [[String: Any]] ?? []

        let calls = rawCalls.compactMap { entry -> LLMToolCall? in
            guard let id = entry["id"] as? String,
                  let fn = entry["function"] as? [String: Any],
                  let name = fn["name"] as? String else {
                return nil
            }
            let args = fn["arguments"] as? String ?? "{}"
            return LLMToolCall(id: id, name: name, argumentsJSON: args)
        }

        let usage = (json["usage"] as? [String: Any]).flatMap(Self.parseOpenAIUsageDict)

        if calls.isEmpty && allowPromptJSONFallback,
           let parsedFallback = parseStructuredPromptToolCalls(from: text) {
            return LLMStepResponse(
                assistantText: parsedFallback.assistantText,
                toolCalls: parsedFallback.toolCalls,
                thoughtParts: parsedFallback.thoughtParts,
                tokenUsage: usage
            )
        }

        return LLMStepResponse(assistantText: text, toolCalls: calls, tokenUsage: usage)
    }

    private func isUnsupportedToolsError(statusCode: Int, body: String) -> Bool {
        guard statusCode == 400 || statusCode == 404 || statusCode == 422 || statusCode == 501 else {
            return false
        }
        let lower = body.lowercased()
        return lower.contains("tool") || lower.contains("function") || lower.contains("unsupported") || lower.contains("not support")
    }

    private func structuredToolPromptAppendix() -> String {
        let names = Self.toolDefinitions.map(\.name).joined(separator: ", ")
        return """
        Jeśli ten endpoint nie wspiera natywnych function calls, odpowiedz WYŁĄCZNIE obiektem JSON:
        - Aby wywołać narzędzie (\(names)): {"tool_calls":[{"name":"nazwa_narzedzia","arguments":{...}}]}
        - Aby zakończyć odpowiedź: {"final_answer":"Twoja odpowiedź po polsku"}
        """
    }

    private func parseStructuredPromptToolCalls(from rawText: String) -> LLMStepResponse? {
        let cleaned = stripCodeFences(rawText)
        guard cleaned.hasPrefix("{"),
              let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let rawCalls = obj["tool_calls"] as? [[String: Any]], !rawCalls.isEmpty {
            let calls = rawCalls.compactMap { entry -> LLMToolCall? in
                guard let name = entry["name"] as? String else { return nil }
                let argsObj = entry["arguments"] as? [String: Any] ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: argsObj)) ?? Data("{}".utf8)
                return LLMToolCall(
                    id: UUID().uuidString,
                    name: name,
                    argumentsJSON: String(decoding: argsData, as: UTF8.self)
                )
            }
            if !calls.isEmpty {
                return LLMStepResponse(assistantText: "", toolCalls: calls)
            }
        }

        if let answer = obj["final_answer"] as? String {
            return LLMStepResponse(assistantText: answer, toolCalls: [])
        }
        return nil
    }

    private func callAnthropic(
        baseURL: String,
        model: String,
        apiKey: String,
        useOAuthBearer: Bool,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        var messages: [[String: Any]] = []
        for turn in turns {
            if !turn.toolOutputs.isEmpty {
                let blocks = turn.toolOutputs.map { out -> [String: Any] in
                    [
                        "type": "tool_result",
                        "tool_use_id": out.callID,
                        "content": out.outputText
                    ]
                }
                messages.append(["role": "user", "content": blocks])
            } else if !turn.toolCalls.isEmpty {
                var blocks: [[String: Any]] = []
                if !turn.text.isEmpty {
                    blocks.append(["type": "text", "text": turn.text])
                }
                for call in turn.toolCalls {
                    let inputObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": inputObj
                    ])
                }
                messages.append(["role": "assistant", "content": blocks])
            } else {
                messages.append([
                    "role": turn.role == .user ? "user" : "assistant",
                    "content": turn.text
                ])
            }
        }

        let tools = Self.toolDefinitions.map { tool -> [String: Any] in
            [
                "name": tool.name,
                "description": tool.description,
                "input_schema": [
                    "type": "object",
                    "properties": tool.properties.mapValues { $0.jsonObject(uppercaseType: false) },
                    "required": tool.required
                ]
            ]
        }

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": systemPrompt,
            "messages": messages,
            "tools": tools
        ]

        let url = URL(string: "\(baseURL)/messages")!
        var headers = ["anthropic-version": "2023-06-01"]
        if useOAuthBearer {
            headers["Authorization"] = "Bearer \(apiKey)"
            headers["anthropic-beta"] = "oauth-2025-04-20"
        } else {
            headers["x-api-key"] = apiKey
        }
        let json = try await postJSON(
            url: url,
            headers: headers,
            body: body
        )

        let contentBlocks = json["content"] as? [[String: Any]] ?? []
        var texts: [String] = []
        var calls: [LLMToolCall] = []

        for block in contentBlocks {
            let type = block["type"] as? String
            if type == "text", let text = block["text"] as? String {
                texts.append(text)
            } else if type == "tool_use",
                      let id = block["id"] as? String,
                      let name = block["name"] as? String {
                let input = block["input"] as? [String: Any] ?? [:]
                let inputData = (try? JSONSerialization.data(withJSONObject: input)) ?? Data("{}".utf8)
                calls.append(LLMToolCall(
                    id: id,
                    name: name,
                    argumentsJSON: String(decoding: inputData, as: UTF8.self)
                ))
            }
        }

        return LLMStepResponse(
            assistantText: texts.joined(separator: "\n"),
            toolCalls: calls,
            tokenUsage: Self.parseAnthropicUsage(json)
        )
    }

    // MARK: - Token Usage Extraction

    private static func parseGeminiTokenUsage(_ json: [String: Any]) -> LLMTokenUsage? {
        guard let meta = json["usageMetadata"] as? [String: Any] else { return nil }
        let prompt = meta["promptTokenCount"] as? Int ?? 0
        let cached = meta["cachedContentTokenCount"] as? Int ?? 0
        let candidates = meta["candidatesTokenCount"] as? Int ?? 0
        let thoughts = meta["thoughtsTokenCount"] as? Int ?? 0
        let uncached = max(0, prompt - cached)
        let output = max(0, candidates + thoughts)
        guard (uncached + cached + output) > 0 else { return nil }
        return LLMTokenUsage(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
    }

    private static func parseOpenAIUsageDict(_ usage: [String: Any]) -> LLMTokenUsage? {
        let inputTotal = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int) ?? 0
        let cached = ((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int)
            ?? ((usage["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int)
            ?? 0
        let output = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int) ?? 0
        let uncached = max(0, inputTotal - cached)
        guard (uncached + cached + output) > 0 else { return nil }
        return LLMTokenUsage(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
    }

    private static func parseAnthropicUsage(_ json: [String: Any]) -> LLMTokenUsage? {
        guard let usage = json["usage"] as? [String: Any] else { return nil }
        let uncached = max(0, usage["input_tokens"] as? Int ?? 0)
        let cached = max(0, usage["cache_read_input_tokens"] as? Int ?? 0)
        let output = max(0, usage["output_tokens"] as? Int ?? 0)
        guard (uncached + cached + output) > 0 else { return nil }
        return LLMTokenUsage(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
    }

    // MARK: - HTTP Helpers

    private func normalizedBaseURL(_ raw: String?, for provider: AIProvider) -> String {
        let trimmed = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
    }

    private func postJSON(
        url: URL,
        headers: [String: String],
        body: [String: Any],
        useBackgroundSession: Bool = true
    ) async throws -> [String: Any] {
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        var allHeaders = headers
        allHeaders["Content-Type"] = "application/json"

        let data: Data
        let response: URLResponse?

        if useBackgroundSession {
            let result = try await BackgroundTransferSession.shared.performBackgroundDataRequest(
                url: url,
                method: "POST",
                headers: allHeaders,
                bodyData: bodyData
            )
            data = result.0
            response = result.1
        } else {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            for (key, value) in allHeaders {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.httpBody = bodyData
            (data, response) = try await session.data(for: request)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            let bodyText = String(decoding: data, as: UTF8.self)
            throw LLMClientError.httpError(statusCode, bodyText)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMClientError.malformedResponse("Oczekiwano obiektu JSON.")
        }
        return obj
    }

    private func extractGeminiText(_ json: [String: Any]) -> String {
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    private func extractOpenAIText(_ json: [String: Any]) -> String {
        let choices = json["choices"] as? [[String: Any]] ?? []
        let msg = choices.first?["message"] as? [String: Any] ?? [:]
        return msg["content"] as? String ?? ""
    }

    private func extractAnthropicText(_ json: [String: Any]) -> String {
        let blocks = json["content"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["type"] as? String == "text" ? ($0["text"] as? String) : nil }.joined(separator: "\n")
    }

    private func stripCodeFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: "\n")
            let droppedFirst = lines.dropFirst()
            let droppedLast = droppedFirst.last?.trimmingCharacters(in: .whitespaces) == "```"
                ? droppedFirst.dropLast()
                : droppedFirst
            text = droppedLast.joined(separator: "\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
