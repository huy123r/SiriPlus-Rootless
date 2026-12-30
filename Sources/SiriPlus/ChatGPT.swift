import Foundation

struct AICompletionResult {
    let text: String?
    let functionName: String?
    let functionArguments: [String: Any]?
}

final class ChatGPTAPI {
    static let shared = ChatGPTAPI()

    private let lock = NSLock()
    var chat: [[String: String]] = []
    var tokens: [Int] = []
    private var activeProviderKey: String = ""
    private var resetEpoch: Int = 0

    private init() {}

    func resetChat() {
        lock.lock()
        chat.removeAll()
        tokens.removeAll()
        resetEpoch += 1
        lock.unlock()
    }

    func getCompletion(message: String, role: String = "user", allowFunctions: Bool = true, overrideTemperature: Double? = nil) throws -> AICompletionResult {
        return try sendMessage(
            apiUserContent: message,
            historyText: message,
            role: role,
            allowFunctions: allowFunctions,
            overrideModel: nil,
            overrideTemperature: overrideTemperature
        )
    }

    func getVisionCompletion(prompt: String, imageData: Data, mimeType: String = "image/jpeg") throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrompt = trimmedPrompt.isEmpty
            ? "Hãy mô tả chi tiết và đọc toàn bộ chữ quan trọng trong hình ảnh này bằng tiếng Việt."
            : trimmedPrompt

        let dataURI = "data:\(mimeType);base64,\(imageData.base64EncodedString())"
        let contentArray: [[String: Any]] = [
            ["type": "text", "text": effectivePrompt],
            ["type": "image_url", "image_url": ["url": dataURI]]
        ]

        // Groq text models like llama-3.3-70b-versatile don't accept images; auto-use Groq's free vision model
        let visionModelOverride: String?
        if settings.selectedAI == "Groq" && !settings.groqModel.lowercased().contains("scout") && !settings.groqModel.lowercased().contains("maverick") && !settings.groqModel.lowercased().contains("vision") {
            visionModelOverride = "meta-llama/llama-4-scout-17b-16e-instruct"
        } else {
            visionModelOverride = nil
        }

        return try sendMessage(
            apiUserContent: contentArray,
            historyText: "[Ảnh] \(effectivePrompt)",
            role: "user",
            allowFunctions: false,
            overrideModel: visionModelOverride,
            overrideTemperature: 0.2
        )
    }

    // Full Vietnamese Whisper v3 STT on Groq (whisper-large-v3, 32-layer decoder) or OpenAI (whisper-1)
    func transcribeAudio(audioData: Data, filename: String = "voice.wav", mimeType: String = "audio/wav") throws -> String {
        let settings = PreferenceManager.shared.preferences
        let endpoint: String
        let model: String
        let activeKey: String

        if settings.selectedAI == "Groq" || (settings.selectedAI != "ChatGPT" && !settings.apiKey(for: "Groq").isEmpty) {
            endpoint = "https://api.groq.com/openai/v1/audio/transcriptions"
            model = "whisper-large-v3"
            activeKey = settings.apiKey(for: "Groq")
        } else if settings.selectedAI == "ChatGPT" || !settings.apiKey(for: "ChatGPT").isEmpty {
            endpoint = "https://api.openai.com/v1/audio/transcriptions"
            model = "whisper-1"
            activeKey = settings.apiKey(for: "ChatGPT")
        } else {
            throw LLMAPIError(
                file: "SiriPlus/ChatGPT.swift",
                description: "Nhà cung cấp \(settings.selectedAI) chưa hỗ trợ nhận diện giọng nói trực tiếp. Hãy chọn Groq (Free) hoặc Gemini (Free) trong Cài đặt SiriPlus."
            )
        }

        guard !activeKey.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Chưa nhập API key cho nhận diện giọng nói.")
        }
        guard let url = URL(string: endpoint) else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Endpoint nhận diện giọng nói không hợp lệ.")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()

        func appendField(name: String, value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField(name: "model", value: model)
        appendField(name: "language", value: "vi")
        appendField(name: "temperature", value: "0")
        // Natural Vietnamese vocabulary hint covering timetable, weather, files & popular apps
        appendField(name: "prompt", value: "Tiếng Việt có dấu: thời khóa biểu, lịch học, ngày mai, hôm nay, nhiệt độ, thời tiết, tóm tắt tệp, phân tích ảnh, YouTube, Zalo, Facebook, TikTok, Safari.")
        appendField(name: "response_format", value: "verbose_json")

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(activeKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response, error) = SiriPlusHTTP.session.synchronousDataTask(with: request)
        if let error = error {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Lỗi gửi âm thanh: \(error.localizedDescription)")
        }
        guard let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Không thể đọc kết quả nhận diện giọng nói (HTTP \(status)).")
        }
        if let errObj = json["error"] as? [String: Any], let msg = errObj["message"] as? String {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Lỗi Whisper: \(msg)")
        }

        // Reject pure background-noise hallucinations reported by Whisper verbose_json
        if let segments = json["segments"] as? [[String: Any]], !segments.isEmpty {
            let allNoSpeech = segments.allSatisfy { ($0["no_speech_prob"] as? Double ?? 0.0) > 0.82 }
            if allNoSpeech {
                return ""
            }
        }

        guard let rawText = json["text"] as? String else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Không nhận diện được lời nói.")
        }
        let cleaned = SiriPlusFunctions.correctVietnameseSTTQuirks(rawText)
        if isWhisperHallucination(cleaned) {
            return ""
        }
        return cleaned
    }

    private func isWhisperHallucination(_ text: String) -> Bool {
        let norm = SiriPlusFunctions.normalizeSearchText(text)
        guard !norm.isEmpty else { return true }
        let junkPhrases = [
            "cam on cac ban da theo doi",
            "cam on cac ban da xem",
            "hay subscribe cho kenh",
            "dang ky kenh",
            "subtitles by",
            "tieng viet co dau: thoi khoa bieu"
        ]
        for junk in junkPhrases where norm.contains(junk) {
            return true
        }
        return false
    }

    private func sendMessage(
        apiUserContent: Any,
        historyText: String,
        role: String,
        allowFunctions: Bool,
        overrideModel: String?,
        overrideTemperature: Double? = nil
    ) throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        let config = try settings.resolvedOpenAIConfig()
        let activeKey = settings.apiKey(for: settings.selectedAI)

        if config.requiresAPIKey && activeKey.isEmpty {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Chưa có API key cho \(config.providerLabel). Vui lòng nhập API key trong Cài đặt SiriPlus.")
        }

        let providerKey = "\(config.endpoint)|\(config.model)"
        guard let url = URL(string: config.endpoint) else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Invalid API endpoint URL: \(config.endpoint)")
        }

        let normalizedRole = (role == "assistant") ? "assistant" : "user"
        let systemPrompt = settings.systemPrompt(includeDeviceTools: true)

        lock.lock()
        if activeProviderKey != providerKey {
            chat.removeAll()
            tokens.removeAll()
            activeProviderKey = providerKey
            resetEpoch += 1
        }
        let epoch = resetEpoch
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for entry in chat {
            messages.append(entry)
        }
        messages.append(["role": normalizedRole, "content": apiUserContent])
        lock.unlock()

        var body: [String: Any] = [
            "model": overrideModel ?? config.model,
            "messages": messages,
            "temperature": overrideTemperature ?? settings.temperature
        ]

        let functions = settings.getFunctions()
        if allowFunctions && !functions.isEmpty {
            body["tools"] = functions
            body["tool_choice"] = "auto"
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !activeKey.isEmpty {
            request.setValue("Bearer \(activeKey)", forHTTPHeaderField: "Authorization")
        }
        for (header, value) in config.extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, requestError) = SiriPlusHTTP.session.synchronousDataTask(with: request)
        if let requestError = requestError {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Lỗi kết nối: \(requestError.localizedDescription)")
        }

        guard let data = data else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Phản hồi trống từ \(config.providerLabel)")
        }

        let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Phản hồi không hợp lệ (HTTP \(httpStatus)): \(preview)")
        }

        if let errorObj = json["error"] as? [String: Any] {
            if let code = errorObj["code"] as? String {
                switch code {
                case "insufficient_quota":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Tài khoản OpenAI API đã hết hạn mức quota.")
                case "invalid_api_key":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "API key không hợp lệ. Vui lòng kiểm tra lại \(config.providerLabel) API key.")
                case "billing_not_active":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Tài khoản OpenAI API chưa kích hoạt thanh toán.")
                default:
                    break
                }
            }
            let messageText = (errorObj["message"] as? String) ?? "HTTP \(httpStatus) error from \(config.providerLabel)"
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: messageText)
        }

        guard let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let responseMessage = firstChoice["message"] as? [String: Any] else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Phản hồi không đúng định dạng (HTTP \(httpStatus))")
        }

        let usage = json["usage"] as? [String: Any]
        let promptTokens = usage?["prompt_tokens"] as? Int ?? max(1, historyText.count / 4)
        let completionTokens = usage?["completion_tokens"] as? Int ?? 32

        if let toolCalls = responseMessage["tool_calls"] as? [[String: Any]],
           let firstCall = toolCalls.first,
           let functionObj = firstCall["function"] as? [String: Any],
           let functionName = functionObj["name"] as? String {
            let parsedArgs = parseToolArguments(functionObj["arguments"])
            lock.lock()
            if resetEpoch == epoch {
                chat.append(["role": normalizedRole, "content": historyText])
                tokens.append(promptTokens)
                chat.append(["role": "assistant", "content": "Calling function \(functionName)"])
                tokens.append(completionTokens)
                trimContext(maxTokens: settings.contextLength)
            }
            lock.unlock()
            return AICompletionResult(text: nil, functionName: functionName, functionArguments: parsedArgs)
        }

        if let rawContent = responseMessage["content"] as? String {
            let cleaned = rawContent
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            if resetEpoch == epoch {
                chat.append(["role": normalizedRole, "content": historyText])
                tokens.append(promptTokens)
                chat.append(["role": "assistant", "content": cleaned])
                tokens.append(completionTokens)
                trimContext(maxTokens: settings.contextLength)
            }
            lock.unlock()
            return AICompletionResult(text: cleaned, functionName: nil, functionArguments: nil)
        }

        throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Không trích xuất được câu trả lời")
    }

    private func parseToolArguments(_ rawArguments: Any?) -> [String: Any] {
        if let dict = rawArguments as? [String: Any] {
            return dict
        }
        if let argString = rawArguments as? String,
           let argData = argString.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: argData, options: []) as? [String: Any] {
            return parsed
        }
        return [:]
    }

    private func trimContext(maxTokens: Int) {
        let limit = max(256, maxTokens)
        while tokens.reduce(0, +) >= limit && chat.count > 2 && tokens.count > 2 {
            chat.removeFirst()
            tokens.removeFirst()
        }
    }
}
