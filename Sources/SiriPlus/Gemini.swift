import Foundation

final class GeminiAPI {
    static let shared = GeminiAPI()

    private let lock = NSLock()
    var chat: [[String: Any]] = []
    private var activeModel: String = ""
    private var resetEpoch: Int = 0
    private var modelsWithoutThinkingConfig: Set<String> = []

    private init() {}

    func resetChat() {
        lock.lock()
        chat.removeAll()
        resetEpoch += 1
        lock.unlock()
    }

    func getCompletion(message: String, role: String = "user", allowFunctions: Bool = true, overrideTemperature: Double? = nil) throws -> AICompletionResult {
        return try sendTurn(
            parts: [["text": message]],
            historyText: message,
            role: role,
            allowFunctions: allowFunctions,
            overrideTemperature: overrideTemperature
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
            effectivePrompt = "Nghe thật kỹ câu nói tiếng Việt của người dùng trong tệp âm thanh. Nếu yêu cầu hỏi thời khóa biểu/tài liệu đã nạp trong Kho Dữ Liệu Cá Nhân, hãy trả lời chính xác từng chi tiết theo đúng tài liệu (tuyệt đối không bịa thêm). Nếu hỏi thời tiết/nhiệt độ hoặc mở ứng dụng, hãy gọi đúng công cụ tương ứng."
        } else {
            effectivePrompt = "Hãy phân tích và đọc toàn bộ nội dung chữ quan trọng trong hình ảnh này bằng tiếng Việt."
        }

        parts.append(["text": effectivePrompt])
        let summary = (labels + [effectivePrompt]).joined(separator: " ")

        return try sendTurn(
            parts: parts,
            historyText: summary,
            role: "user",
            allowFunctions: allowFunctions,
            overrideTemperature: imageData != nil ? 0.2 : nil
        )
    }

    private func sendTurn(
        parts requestParts: [[String: Any]],
        historyText: String,
        role: String,
        allowFunctions: Bool,
        overrideTemperature: Double? = nil
    ) throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        let activeKey = settings.apiKey(for: "Gemini")
        guard !activeKey.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Chưa có Gemini API key. Lấy key miễn phí tại aistudio.google.com và dán vào Cài đặt SiriPlus.")
        }

        let modelName = settings.geminiModel
        let encodedModel = modelName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? modelName
        let encodedKey = activeKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? activeKey
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: urlString) else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Invalid Gemini endpoint URL for model \(modelName)")
        }

        let normalizedRole = (role == "model" || role == "assistant") ? "model" : "user"

        // Snapshot history under lock; only commit after HTTP succeeds
        lock.lock()
        if activeModel != modelName {
            chat.removeAll()
            activeModel = modelName
            resetEpoch += 1
        }
        let epoch = resetEpoch
        var requestContents = chat
        var needsFiller = false
        if let lastRole = requestContents.last?["role"] as? String, lastRole == normalizedRole {
            needsFiller = true
            requestContents.append([
                "role": (normalizedRole == "user") ? "model" : "user",
                "parts": [["text": "OK"]]
            ])
        }
        requestContents.append([
            "role": normalizedRole,
            "parts": requestParts
        ])
        if !isValidChatSequence(requestContents) {
            requestContents = [[
                "role": normalizedRole,
                "parts": requestParts
            ]]
            needsFiller = false
        }
        lock.unlock()

        let systemPrompt = settings.systemPrompt(includeDeviceTools: true)
        var generationConfig: [String: Any] = [
            "temperature": overrideTemperature ?? settings.temperature,
            "maxOutputTokens": 1024
        ]

        // Disable / minimize hidden reasoning tokens so Gemini Flash replies in ~0.8-1.5s instead of 10-15s!
        lock.lock()
        let skipThinkingCfg = modelsWithoutThinkingConfig.contains(modelName)
        lock.unlock()
        if !skipThinkingCfg {
            let lowModel = modelName.lowercased()
            if lowModel.contains("2.5") {
                generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
            } else if lowModel.contains("gemini-3") || lowModel.contains("gemini-4") || lowModel.contains("helium") || lowModel.contains("hydrogen") {
                generationConfig["thinkingConfig"] = ["thinkingLevel": "MINIMAL"]
            }
        }

        var body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": requestContents,
            "generationConfig": generationConfig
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

        func executeGeminiRequest(_ reqBody: [String: Any]) throws -> (data: Data, httpStatus: Int, json: [String: Any]) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 35
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: reqBody, options: [])

            let (data, response, requestError) = SiriPlusHTTP.session.synchronousDataTask(with: request)
            if let requestError = requestError {
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Lỗi kết nối: \(requestError.localizedDescription)")
            }
            guard let data = data else {
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi trống từ Gemini")
            }
            let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi không hợp lệ (HTTP \(httpStatus))")
            }
            return (data, httpStatus, json)
        }

        var responseTuple = try executeGeminiRequest(body)
        // Auto-fallback if a specific Gemini model rejects thinkingConfig with HTTP 400
        if responseTuple.httpStatus == 400,
           generationConfig["thinkingConfig"] != nil,
           let errObj = responseTuple.json["error"] as? [String: Any],
           let errMsg = errObj["message"] as? String,
           errMsg.lowercased().contains("thinking") {
            lock.lock()
            modelsWithoutThinkingConfig.insert(modelName)
            lock.unlock()
            generationConfig.removeValue(forKey: "thinkingConfig")
            body["generationConfig"] = generationConfig
            responseTuple = try executeGeminiRequest(body)
        }

        let json = responseTuple.json

        if let errorObj = json["error"] as? [String: Any],
           let errorMsg = errorObj["message"] as? String {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: errorMsg)
        }

        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi bị chặn do \(blockReason). Vui lòng thử lại.")
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không nhận được câu trả lời từ Gemini")
        }

        if let finishReason = candidate["finishReason"] as? String {
            switch finishReason {
            case "STOP", "MAX_TOKENS":
                break
            case "RECITATION":
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Phản hồi bị chặn vì bản quyền trích dẫn.")
            case "SAFETY":
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Yêu cầu bị chặn vì bộ lọc an toàn.")
            case "OTHER":
                throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Yêu cầu không thể xử lý, hãy thử diễn đạt lại.")
            default:
                break
            }
        }

        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              !parts.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không thể đọc nội dung trả lời từ Gemini")
        }

        func commitTurn(modelReply: String) {
            lock.lock()
            defer { lock.unlock() }
            guard resetEpoch == epoch else { return }
            if needsFiller {
                chat.append([
                    "role": (normalizedRole == "user") ? "model" : "user",
                    "parts": [["text": "OK"]]
                ])
            }
            chat.append([
                "role": normalizedRole,
                "parts": [["text": historyText]]
            ])
            chat.append([
                "role": "model",
                "parts": [["text": modelReply]]
            ])
            if !isValidChatSequence(chat) {
                chat = Array(chat.suffix(2))
            }
            trimContext(maxTokens: settings.contextLength)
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
                commitTurn(modelReply: "Calling function \(name)")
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
            commitTurn(modelReply: finalText)
            return AICompletionResult(text: finalText, functionName: nil, functionArguments: nil)
        }

        throw LLMAPIError(file: "SiriPlus/Gemini.swift", description: "Không nhận được văn bản trả lời")
    }

    private func isValidChatSequence(_ messages: [[String: Any]]) -> Bool {
        var expectedRole = "user"
        for message in messages {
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
