import Foundation

struct AICompletionResult {
    let text: String?
    let functionName: String?
    let functionArguments: [String: Any]?
}

final class ChatGPTAPI {
    static let shared = ChatGPTAPI()

    var chat: [[String: String]] = []
    var tokens: [Int] = []
    private var activeProviderKey: String = ""

    private init() {}

    func resetChat() {
        chat.removeAll()
        tokens.removeAll()
    }

    func getCompletion(message: String, role: String = "user", allowFunctions: Bool = true) throws -> AICompletionResult {
        let settings = PreferenceManager.shared.preferences
        let config = try settings.resolvedOpenAIConfig()

        if config.requiresAPIKey && settings.apiKey.isEmpty {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "No API key provided for \(config.providerLabel). Please enter your API key in SiriPlus Preferences.")
        }

        let providerKey = "\(config.endpoint)|\(config.model)"
        if activeProviderKey != providerKey {
            resetChat()
            activeProviderKey = providerKey
        }

        guard let url = URL(string: config.endpoint) else {
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Invalid API endpoint URL: \(config.endpoint)")
        }

        let normalizedRole = (role == "assistant") ? "assistant" : "user"
        chat.append(["role": normalizedRole, "content": message])

        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd/yy HH:mm"
        let dateString = formatter.string(from: Date())

        let systemPrompt = "You provide concise, brief, clear but short answers. You can directly interact with the users device. Time (MM/dd/yy HH:mm): \(dateString). \(settings.customInstructions)"
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for entry in chat {
            messages.append(entry)
        }

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "temperature": settings.temperature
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
        if !settings.apiKey.isEmpty {
            request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        }
        for (header, value) in config.extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let (data, response, requestError) = URLSession.shared.synchronousDataTask(with: request)
        if let requestError = requestError {
            chat.removeLast()
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Something went wrong: \(requestError.localizedDescription)")
        }

        guard let data = data else {
            chat.removeLast()
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Invalid response format (empty body)")
        }

        let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            chat.removeLast()
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Invalid response format (HTTP \(httpStatus)): \(preview)")
        }

        if let errorObj = json["error"] as? [String: Any] {
            chat.removeLast()
            if let code = errorObj["code"] as? String {
                switch code {
                case "insufficient_quota":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "It looks like your OpenAI API account has run out of quota. To continue using it, please ensure that you've added your payment information at platform.openai.com.")
                case "invalid_api_key":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "The provided API key is invalid. Please check your \(config.providerLabel) API key.")
                case "billing_not_active":
                    throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Your OpenAI API account is not active, please check your billing details at platform.openai.com")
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
            chat.removeLast()
            throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Invalid response format (HTTP \(httpStatus))")
        }

        // Estimate token count when OpenAI-compatible providers omit usage metadata
        let usage = json["usage"] as? [String: Any]
        let promptTokens = usage?["prompt_tokens"] as? Int ?? max(1, message.count / 4)
        let completionTokens = usage?["completion_tokens"] as? Int ?? 32
        tokens.append(promptTokens)

        if let toolCalls = responseMessage["tool_calls"] as? [[String: Any]],
           let firstCall = toolCalls.first,
           let functionObj = firstCall["function"] as? [String: Any],
           let functionName = functionObj["name"] as? String {
            let parsedArgs = parseToolArguments(functionObj["arguments"])
            chat.append(["role": "assistant", "content": "Calling function \(functionName)"])
            tokens.append(completionTokens)
            trimContext(maxTokens: settings.contextLength)
            return AICompletionResult(text: nil, functionName: functionName, functionArguments: parsedArgs)
        }

        if let rawContent = responseMessage["content"] as? String {
            let cleaned = rawContent
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            chat.append(["role": "assistant", "content": cleaned])
            tokens.append(completionTokens)
            trimContext(maxTokens: settings.contextLength)
            return AICompletionResult(text: cleaned, functionName: nil, functionArguments: nil)
        }

        chat.removeLast()
        throw LLMAPIError(file: "SiriPlus/ChatGPT.swift", description: "Could not extract response content or function information")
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
