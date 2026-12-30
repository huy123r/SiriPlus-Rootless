import Foundation

final class GeminiAPI {
    static let shared = GeminiAPI()

    var chat: [[String: Any]] = []
    private var activeModel: String = ""

    private init() {}

    func resetChat() {
        chat.removeAll()
    }

    func getCompletion(message: String, role: String = "user", allowFunctions: Bool = true) throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        guard !settings.apiKey.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "No Gemini API key provided. Get a free key at aistudio.google.com and paste it in SiriPlus Preferences.")
        }

        let modelName = settings.geminiModel
        if activeModel != modelName {
            resetChat()
            activeModel = modelName
        }

        let encodedModel = modelName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelName
        let encodedKey = settings.apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? settings.apiKey
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: urlString) else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid Gemini endpoint URL for model \(modelName)")
        }

        let normalizedRole = (role == "model" || role == "assistant") ? "model" : "user"
        let previousChatCount = chat.count

        // Gemini requires strictly alternating user/model turns
        if let lastRole = chat.last?["role"] as? String, lastRole == normalizedRole {
            chat.append([
                "role": (normalizedRole == "user") ? "model" : "user",
                "parts": [["text": "OK"]]
            ])
        }
        chat.append([
            "role": normalizedRole,
            "parts": [["text": message]]
        ])

        if !isValidChat() {
            chat = Array(chat.suffix(1))
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd/yy HH:mm"
        let dateString = formatter.string(from: Date())
        let systemPrompt = "Please always respond to me in a few sentences. You can directly interact with my device. Time (MM/dd/yy HH:mm): \(dateString). \(settings.customInstructions)"

        var body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": chat,
            "generationConfig": [
                "temperature": settings.temperature
            ]
        ]

        let functions = settings.getFunctions()
        if allowFunctions && !functions.isEmpty {
            let declarations: [[String: Any]] = functions.compactMap { entry in
                guard var fn = entry["function"] as? [String: Any] else { return nil }
                // Gemini v1beta rejects OBJECT schemas with empty properties
                if let params = fn["parameters"] as? [String: Any],
                   let props = params["properties"] as? [String: Any],
                   props.isEmpty {
                    fn.removeValue(forKey: "parameters")
                }
                return fn
            }
            if !declarations.isEmpty {
                body["tools"] = [["functionDeclarations": declarations]]
            }
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, requestError) = URLSession.shared.synchronousDataTask(with: request)
        if let requestError = requestError {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Unexpected error: \(requestError.localizedDescription)")
        }

        guard let data = data else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid response format")
        }

        let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid response format (HTTP \(httpStatus))")
        }

        if let errorObj = json["error"] as? [String: Any],
           let errorMsg = errorObj["message"] as? String {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: errorMsg)
        }

        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "The AI model blocked this response for \(blockReason). Please try another request")
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid response format (no candidates)")
        }

        if let finishReason = candidate["finishReason"] as? String {
            switch finishReason {
            case "STOP", "MAX_TOKENS":
                break
            case "RECITATION":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "The AI model flagged the response for unauthorized citations. Please try again or rephrase your request")
            case "SAFETY":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "The AI model flagged this request for safety reasons. Please try again or rephrase your request")
            case "OTHER":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "The AI model flagged this request for unknown reasons. Please try again or rephrase your request")
            default:
                break
            }
        }

        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              !parts.isEmpty else {
            if (candidate["finishReason"] as? String) == "MAX_TOKENS" {
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "The AI model hit its response length limit. Please try again or rephrase your request")
            }
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid response format")
        }

        var collectedText: [String] = []
        for part in parts {
            // Skip internal reasoning parts produced by Gemini 2.5/3.x thinking models
            if let isThought = part["thought"] as? Bool, isThought {
                continue
            }
            if let functionCall = part["functionCall"] as? [String: Any],
               let name = functionCall["name"] as? String {
                let args = functionCall["args"] as? [String: Any] ?? [:]
                chat.append([
                    "role": "model",
                    "parts": [["text": "Calling function \(name)"]]
                ])
                trimContext(maxTokens: settings.contextLength)
                return AICompletionResult(text: nil, functionName: name, functionArguments: args)
            }
            if let text = part["text"] as? String {
                collectedText.append(text)
            }
        }

        let finalText = collectedText
            .joined(separator: "\n")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !finalText.isEmpty {
            chat.append([
                "role": "model",
                "parts": [["text": finalText]]
            ])
            trimContext(maxTokens: settings.contextLength)
            return AICompletionResult(text: finalText, functionName: nil, functionArguments: nil)
        }

        rollbackChat(to: previousChatCount)
        throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid response format")
    }

    private func rollbackChat(to count: Int) {
        if chat.count > count {
            chat.removeLast(chat.count - count)
        }
    }

    private func isValidChat() -> Bool {
        var expectedRole = "user"
        for message in chat {
            guard let role = message["role"] as? String, role == expectedRole else {
                return false
            }
            expectedRole = (expectedRole == "user") ? "model" : "user"
        }
        return true
    }

    private func trimContext(maxTokens: Int) {
        let maxChars = max(1024, maxTokens * 4)
        func totalChars() -> Int {
            return chat.reduce(0) { acc, entry in
                guard let parts = entry["parts"] as? [[String: Any]] else { return acc }
                return acc + parts.reduce(0) { $0 + (($1["text"] as? String)?.count ?? 0) }
            }
        }
        // Drop oldest user+model pair together so alternating roles stay valid
        while totalChars() > maxChars && chat.count >= 4 {
            chat.removeFirst(2)
        }
    }
}
