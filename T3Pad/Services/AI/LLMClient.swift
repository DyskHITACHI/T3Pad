import Foundation

enum LLMClientError: LocalizedError, Sendable {
    case missingAPIKey(AIProvider)
    case httpError(Int, String)
    case malformedResponse(String)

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

struct LLMToolCall: Codable, Sendable {
    let id: String
    let name: String
    let argumentsJSON: String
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
}

struct LLMStepResponse: Sendable {
    let assistantText: String
    let toolCalls: [LLMToolCall]
}

actor LLMClient {
    static let shared = LLMClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    func runAgentStep(
        provider: AIProvider,
        model: String,
        apiKey: String,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        switch provider {
        case .gemini:
            return try await callGemini(model: model, apiKey: apiKey, systemPrompt: systemPrompt, turns: turns)
        case .openai:
            return try await callOpenAI(model: model, apiKey: apiKey, systemPrompt: systemPrompt, turns: turns)
        case .anthropic:
            return try await callAnthropic(model: model, apiKey: apiKey, systemPrompt: systemPrompt, turns: turns)
        }
    }

    func generateStoryboard(
        provider: AIProvider,
        model: String,
        apiKey: String,
        prompt: String,
        assetNames: [String],
        jpegThumbnails: [Data]
    ) async throws -> MediaStoryboardPlan {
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
        switch provider {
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
            let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)")!
            let json = try await postJSON(url: url, headers: [:], body: payload)
            rawText = extractGeminiText(json)

        case .openai:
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
            let url = URL(string: "https://api.openai.com/v1/chat/completions")!
            let json = try await postJSON(url: url, headers: ["Authorization": "Bearer \(apiKey)"], body: payload)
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
            let url = URL(string: "https://api.anthropic.com/v1/messages")!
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

    private static let toolDefinitions: [(name: String, description: String, properties: [String: [String: Any]], required: [String])] = [
        (
            "list_files",
            "List files and directories inside the active iPad workspace.",
            ["subdirectory": ["type": "string", "description": "Optional relative folder path"]],
            []
        ),
        (
            "read_file",
            "Read a line-range chunk of a text file (max 250 lines / 500 KB guard).",
            [
                "path": ["type": "string", "description": "Relative file path"],
                "start_line": ["type": "integer", "description": "1-based start line"],
                "end_line": ["type": "integer", "description": "1-based end line"]
            ],
            ["path"]
        ),
        (
            "write_file",
            "Create or overwrite a text file in the workspace.",
            [
                "path": ["type": "string", "description": "Relative file path"],
                "content": ["type": "string", "description": "Complete file contents"]
            ],
            ["path", "content"]
        ),
        (
            "patch_file",
            "Replace an exact existing snippet inside a file.",
            [
                "path": ["type": "string", "description": "Relative file path"],
                "target": ["type": "string", "description": "Exact existing text to replace"],
                "replacement": ["type": "string", "description": "Replacement text"]
            ],
            ["path", "target", "replacement"]
        ),
        (
            "delete_file",
            "Delete a file from the workspace.",
            ["path": ["type": "string", "description": "Relative file path"]],
            ["path"]
        ),
        (
            "search_text",
            "Search for text across workspace text files.",
            [
                "query": ["type": "string", "description": "Search text"],
                "subdirectory": ["type": "string", "description": "Optional folder filter"]
            ],
            ["query"]
        ),
        (
            "fetch_web_asset",
            "Fetch an HTTP/HTTPS asset or API response and optionally save it into the workspace.",
            [
                "url": ["type": "string", "description": "HTTP/HTTPS URL"],
                "save_path": ["type": "string", "description": "Optional relative destination path"]
            ],
            ["url"]
        )
    ]

    // MARK: - Provider Calls

    private func callGemini(
        model: String,
        apiKey: String,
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
                if !turn.text.isEmpty {
                    parts.append(["text": turn.text])
                }
                for call in turn.toolCalls {
                    let argsObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
                    parts.append(["functionCall": ["name": call.name, "args": argsObj]])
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
                    "properties": tool.properties.mapValues { prop -> [String: Any] in
                        var copy = prop
                        if let t = copy["type"] as? String {
                            copy["type"] = t.uppercased()
                        }
                        return copy
                    },
                    "required": tool.required
                ]
            ]
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "tools": [["functionDeclarations": declarations]]
        ]

        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)")!
        let json = try await postJSON(url: url, headers: [:], body: body)

        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let firstParts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []

        var texts: [String] = []
        var calls: [LLMToolCall] = []

        for part in firstParts {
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
                    argumentsJSON: String(decoding: argsData, as: UTF8.self)
                ))
            }
        }

        return LLMStepResponse(assistantText: texts.joined(separator: "\n"), toolCalls: calls)
    }

    private func callOpenAI(
        model: String,
        apiKey: String,
        systemPrompt: String,
        turns: [LLMConversationTurn]
    ) async throws -> LLMStepResponse {
        var messages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for turn in turns {
            if !turn.toolOutputs.isEmpty {
                for out in turn.toolOutputs {
                    messages.append([
                        "role": "tool",
                        "tool_call_id": out.callID,
                        "content": out.outputText
                    ])
                }
            } else if !turn.toolCalls.isEmpty {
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
            } else {
                messages.append([
                    "role": turn.role == .user ? "user" : "assistant",
                    "content": turn.text
                ])
            }
        }

        let tools = Self.toolDefinitions.map { tool -> [String: Any] in
            [
                "type": "function",
                "function": [
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": [
                        "type": "object",
                        "properties": tool.properties,
                        "required": tool.required
                    ]
                ]
            ]
        }

        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "tools": tools
        ]

        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        let json = try await postJSON(url: url, headers: ["Authorization": "Bearer \(apiKey)"], body: body)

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

        return LLMStepResponse(assistantText: text, toolCalls: calls)
    }

    private func callAnthropic(
        model: String,
        apiKey: String,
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
                    "properties": tool.properties,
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

        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        let json = try await postJSON(
            url: url,
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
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

        return LLMStepResponse(assistantText: texts.joined(separator: "\n"), toolCalls: calls)
    }

    // MARK: - HTTP Helpers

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
