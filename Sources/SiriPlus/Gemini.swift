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
        return try sendTurn(
            parts: [["text": message]],
            historyText: message,
            role: role,
            allowFunctions: allowFunctions
        )
    }

    func getMultimodalCompletion(
        prompt: String,
        imageData: Data? = nil,
        imageMimeType: String = "image/jpeg",
        audioData: Data? = nil,
        audioMimeType: String = "audio/wav",
        allowFunctions: Bool = true
    ) throws -> AICompletionResult {
        var parts: [[String: Any]] = []
        var labels: [String] = []

        if let imageData = imageData {
            parts.append([
                "inlineData": [
                    "mimeType": imageMimeType,
                    "data": imageData.base64EncodedString()
                ]
            ])
            labels.append("[Ảnh]")
        }

        if let audioData = audioData {
            parts.append([
                "inlineData": [
                    "mimeType": audioMimeType,
                    "data": audioData.base64EncodedString()
                ]
            ])
            labels.append("[Giọng nói tiếng Việt]")
        }

        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrompt: String
        if !trimmedPrompt.isEmpty {
            effectivePrompt = trimmedPrompt
        } else if audioData != nil && imageData != nil {
            effectivePrompt = "Nghe thật kỹ giọng nói tiếng Việt trong tệp âm thanh và trả lời chính xác dựa trên hình ảnh đính kèm."
        } else if audioData != nil {
            effectivePrompt = "Nghe thật kỹ câu nói tiếng Việt của người dùng trong tệp âm thanh (bỏ qua từ gọi 'Hey Jarvis' hoặc 'Jarvis'). Nếu yêu cầu hỏi thời tiết/nhiệt độ, mở ứng dụng, tra thời khóa biểu/tệp trong Trí não hoặc ghi nhớ thông tin, hãy gọi đúng công cụ tương ứng ngay lập tức."
        } else {
            effectivePrompt = "Hãy phân tích và đọc toàn bộ nội dung chữ quan trọng trong hình ảnh này bằng tiếng Việt."
        }

        parts.append(["text": effectivePrompt])
        let summary = (labels + [effectivePrompt]).joined(separator: " ")

        return try sendTurn(
            parts: parts,
            historyText: summary,
            role: "user",
            allowFunctions: allowFunctions
        )
    }

    private func sendTurn(
        parts requestParts: [[String: Any]],
        historyText: String,
        role: String,
        allowFunctions: Bool
    ) throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        let activeKey = settings.apiKey(for: "Gemini")
        guard !activeKey.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Chưa có Gemini API key. Lấy key miễn phí tại aistudio.google.com và dán vào Cài đặt SiriPlus.")
        }

        let modelName = settings.geminiModel
        if activeModel != modelName {
            resetChat()
            activeModel = modelName
        }

        let encodedModel = modelName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelName
        let encodedKey = activeKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? activeKey
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: urlString) else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid Gemini endpoint URL for model \(modelName)")
        }

        let normalizedRole = (role == "model" || role == "assistant") ? "model" : "user"
        let previousChatCount = chat.count

        // Build request contents: lightweight history + full multimodal current turn
        var requestContents = chat
        if let lastRole = requestContents.last?["role"] as? String, lastRole == normalizedRole {
            let filler: [String: Any] = [
                "role": (normalizedRole == "user") ? "model" : "user",
                "parts": [["text": "OK"]]
            ]
            requestContents.append(filler)
            chat.append(filler)
        }
        requestContents.append([
            "role": normalizedRole,
            "parts": requestParts
        ])
        chat.append([
            "role": normalizedRole,
            "parts": [["text": historyText]]
        ])

        if !isValidChat() {
            chat = Array(chat.suffix(1))
            requestContents = [[
                "role": normalizedRole,
                "parts": requestParts
            ]]
        }

        let systemPrompt = settings.systemPrompt(includeDeviceTools: true)
        var body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": requestContents,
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
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Lỗi kết nối: \(requestError.localizedDescription)")
        }

        guard let data = data else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi trống từ Gemini")
        }

        let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi không hợp lệ (HTTP \(httpStatus))")
        }

        if let errorObj = json["error"] as? [String: Any],
           let errorMsg = errorObj["message"] as? String {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: errorMsg)
        }

        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi bị chặn do \(blockReason). Vui lòng thử lại.")
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không nhận được câu trả lời từ Gemini")
        }

        if let finishReason = candidate["finishReason"] as? String {
            switch finishReason {
            case "STOP", "MAX_TOKENS":
                break
            case "RECITATION":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi bị chặn vì bản quyền trích dẫn.")
            case "SAFETY":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Yêu cầu bị chặn vì bộ lọc an toàn.")
            case "OTHER":
                rollbackChat(to: previousChatCount)
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Yêu cầu không thể xử lý, hãy thử diễn đạt lại.")
            default:
                break
            }
        }

        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              !parts.isEmpty else {
            rollbackChat(to: previousChatCount)
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không thể đọc nội dung trả lời từ Gemini")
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
        throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không nhận được văn bản trả lời")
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
        while totalChars() > maxChars && chat.count >= 4 {
            chat.removeFirst(2)
        }
    }
}
