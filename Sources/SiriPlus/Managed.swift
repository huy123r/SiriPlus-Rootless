import Foundation
import SiriPlusC

final class ManagedAPI {
    static let shared = ManagedAPI()

    private let baseURL = "https://siriplus.uckermark.dev/completion"
    var chat: [[String: Any]] = []

    private init() {}

    func resetChat() {
        chat.removeAll()
    }

    private func deviceModelIdentifier() -> String? {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(value)))
        }
        return identifier.isEmpty ? nil : identifier
    }

    func getCompletion(message: String, role: String = "user", allowFunctions: Bool = true) throws -> AICompletionResult {
        guard let udid = ObjCBridge.getUDID(), !udid.isEmpty else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Could not get UDID")
        }
        guard let modelID = deviceModelIdentifier() else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Could not get ModelID")
        }
        guard let url = URL(string: baseURL) else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        let settings = PreferenceManager.shared.preferences
        let previousCount = chat.count

        if chat.isEmpty {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM/dd/yy HH:mm"
            let dateString = formatter.string(from: Date())
            chat.append([
                "role": "user",
                "parts": [["text": "Please always respond to me in a few sentences. Time (MM/dd/yy HH:mm): \(dateString). \(settings.customInstructions)"]]
            ])
            chat.append([
                "role": "model",
                "parts": [["text": "Okay, I will try my best!"]]
            ])
        }

        chat.append([
            "role": (role == "model" || role == "assistant") ? "model" : "user",
            "parts": [["text": message]]
        ])

        var body: [String: Any] = [
            "contents": chat,
            "generation_config": [
                "temperature": settings.temperature
            ]
        ]

        let functions = settings.getFunctions()
        if allowFunctions && !functions.isEmpty {
            let declarations = functions.compactMap { $0["function"] as? [String: Any] }
            if !declarations.isEmpty {
                body["tools"] = ["function_declarations": declarations]
            }
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(udid, forHTTPHeaderField: "UDID")
        request.setValue(modelID, forHTTPHeaderField: "Device-Model")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let (data, _, requestError) = URLSession.shared.synchronousDataTask(with: request)
        if let requestError = requestError {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Unexpected error: \(requestError.localizedDescription)")
        }

        guard let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        if let errorObj = json["error"] as? [String: Any],
           let errorMsg = errorObj["message"] as? String {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: errorMsg)
        }

        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model blocked this response for \(blockReason). Please try another request")
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        if let finishReason = candidate["finishReason"] as? String {
            switch finishReason {
            case "STOP":
                break
            case "MAX_TOKENS":
                if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model hit its response length limit. Please try again or rephrase your request")
            case "RECITATION":
                if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged the response for unauthorized citations. Please try again or rephrase your request")
            case "SAFETY":
                if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged this request for safety reasons. Please try again or rephrase your request")
            case "OTHER":
                if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged this request for unknown reasons. Please try again or rephrase your request")
            default:
                break
            }
        }

        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let firstPart = parts.first else {
            if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        if let functionCall = firstPart["functionCall"] as? [String: Any],
           let name = functionCall["name"] as? String {
            let args = functionCall["args"] as? [String: Any] ?? [:]
            chat.append([
                "role": "model",
                "parts": [["text": "Calling function \(name)"]]
            ])
            return AICompletionResult(text: nil, functionName: name, functionArguments: args)
        }

        if let text = firstPart["text"] as? String {
            let cleaned = text.replacingOccurrences(of: "**", with: "")
            chat.append([
                "role": "model",
                "parts": [["text": cleaned]]
            ])
            return AICompletionResult(text: cleaned, functionName: nil, functionArguments: nil)
        }

        if chat.count > previousCount { chat.removeLast(chat.count - previousCount) }
        throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
    }
}
