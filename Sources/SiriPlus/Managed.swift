import Foundation
import SiriPlusC

final class ManagedAPI {
    static let shared = ManagedAPI()

    private let lock = NSLock()
    private let baseURL = "https://siriplus.uckermark.dev/completion"
    var chat: [[String: Any]] = []
    private var resetEpoch: Int = 0

    private init() {}

    func resetChat() {
        lock.lock()
        chat.removeAll()
        resetEpoch += 1
        lock.unlock()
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
        let normalizedRole = (role == "model" || role == "assistant") ? "model" : "user"

        lock.lock()
        let epoch = resetEpoch
        var requestContents = chat
        let wasEmpty = requestContents.isEmpty
        if wasEmpty {
            requestContents.append([
                "role": "user",
                "parts": [["text": settings.systemPrompt(includeDeviceTools: false)]]
            ])
            requestContents.append([
                "role": "model",
                "parts": [["text": "Okay, I will try my best!"]]
            ])
        }
        requestContents.append([
            "role": normalizedRole,
            "parts": [["text": message]]
        ])
        lock.unlock()

        var body: [String: Any] = [
            "contents": requestContents,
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
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Unexpected error: \(requestError.localizedDescription)")
        }

        guard let data = data,
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        if let errorObj = json["error"] as? [String: Any],
           let errorMsg = errorObj["message"] as? String {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: errorMsg)
        }

        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model blocked this response for \(blockReason). Please try another request")
        }

        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        if let finishReason = candidate["finishReason"] as? String {
            switch finishReason {
            case "STOP":
                break
            case "MAX_TOKENS":
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model hit its response length limit. Please try again or rephrase your request")
            case "RECITATION":
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged the response for unauthorized citations. Please try again or rephrase your request")
            case "SAFETY":
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged this request for safety reasons. Please try again or rephrase your request")
            case "OTHER":
                throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "The AI model flagged this request for unknown reasons. Please try again or rephrase your request")
            default:
                break
            }
        }

        guard let content = candidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let firstPart = parts.first else {
            throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
        }

        func commitManaged(replyText: String) {
            lock.lock()
            defer { lock.unlock() }
            guard resetEpoch == epoch else { return }
            if chat.isEmpty {
                chat.append([
                    "role": "user",
                    "parts": [["text": settings.systemPrompt(includeDeviceTools: false)]]
                ])
                chat.append([
                    "role": "model",
                    "parts": [["text": "Okay, I will try my best!"]]
                ])
            }
            chat.append(["role": normalizedRole, "parts": [["text": message]]])
            chat.append(["role": "model", "parts": [["text": replyText]]])
            if chat.count > 24 {
                chat.removeSubrange(2..<(chat.count - 20))
            }
        }

        if let functionCall = firstPart["functionCall"] as? [String: Any],
           let name = functionCall["name"] as? String {
            let args = functionCall["args"] as? [String: Any] ?? [:]
            commitManaged(replyText: "Calling function \(name)")
            return AICompletionResult(text: nil, functionName: name, functionArguments: args)
        }

        if let text = firstPart["text"] as? String {
            let cleaned = text.replacingOccurrences(of: "**", with: "")
            commitManaged(replyText: cleaned)
            return AICompletionResult(text: cleaned, functionName: nil, functionArguments: nil)
        }

        throw LLMAPIError(file: "SiriPlus/Managed.swift", description: "Invalid response format")
    }
}
