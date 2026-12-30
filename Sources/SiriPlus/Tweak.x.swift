import Foundation
import UIKit
import Orion
import SiriPlusC

final class SiriPlus: Tweak {
    private static var activeInstance: SiriPlus?
    private let center: CFNotificationCenter?

    required init() {
        self.center = CFNotificationCenterGetDarwinNotifyCenter()
        PreferenceManager.shared.updatePreferences()

        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                ChatGPTAPI.shared.resetChat()
                GeminiAPI.shared.resetChat()
                ManagedAPI.shared.resetChat()
                NSLog("[SiriPlus] chat reset")
            },
            "com.uckermark.siriplus/reset" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    PreferenceManager.shared.updatePreferences()
                }
            },
            "com.uckermark.siriplus" as CFString,
            nil,
            .deliverImmediately
        )

        // Retain observer target for SpringBoard's lifetime so Darwin callbacks stay registered
        SiriPlus.activeInstance = self
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque()
        )
    }
}

private func requestAICompletion(message: String, role: String, allowFunctions: Bool) throws -> AICompletionResult {
    let activeBackend = PreferenceManager.shared.preferences.getModel()
    switch activeBackend {
    case "Managed":
        return try ManagedAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
    case "Gemini":
        return try GeminiAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
    default:
        // Unified OpenAI-compatible path: Groq, OpenRouter, ChatGPT (OpenAI), Custom
        return try ChatGPTAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
    }
}

private func extractSpeechText(from speechRecognized: SASSpeechRecognized) -> String {
    guard let phrases = speechRecognized.recognition?.phrases else {
        return ""
    }
    var combined = ""
    for phrase in phrases {
        guard let interpretations = phrase.interpretations,
              let best = interpretations.first,
              let tokens = best.tokens else { continue }
        for token in tokens {
            if let tokenText = token.text {
                combined += tokenText + " "
            }
        }
    }
    return combined.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func stripWakeWord(from text: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: "(?i)hey\\s+siri", options: []) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let range = NSRange(location: 0, length: text.utf16.count)
    let stripped = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
}

class AFConnectionHook: ClassHook<AFConnection> {
    private static var completion: AICompletionResult?
    private static var toolDepth: Int = 0

    func _tellSpeechDelegateSpeechRecognized(_ recognition: SASSpeechRecognized) {
        guard PreferenceManager.shared.preferences.tweakEnabled else {
            orig._tellSpeechDelegateSpeechRecognized(recognition)
            return
        }

        VietnameseSpeaker.shared.stop()
        let extractedText = extractSpeechText(from: recognition)
        DispatchQueue.global(qos: .userInitiated).async {
            self.processPrompt(extractedText)
        }
    }

    func _handleCommand(_ command: AnyObject, reply: Any) {
        guard PreferenceManager.shared.preferences.tweakEnabled else {
            orig._handleCommand(command, reply: reply)
            return
        }
        NSLog("[SiriPlus] Command of type %@ stopped (%@)", String(describing: type(of: command)), String(describing: command))
    }

    func _invokeRequestTimeout(forReason reason: Any) {
        guard PreferenceManager.shared.preferences.tweakEnabled else {
            orig._invokeRequestTimeout(forReason: reason)
            return
        }
        NSLog("[SiriPlus] Request Timeout stopped")
    }

    func startRequest(withText text: String) {
        guard PreferenceManager.shared.preferences.tweakEnabled else {
            orig.startRequest(withText: text)
            return
        }

        VietnameseSpeaker.shared.stop()
        DispatchQueue.global(qos: .userInitiated).async {
            self.processPrompt(text)
        }
    }

    // MARK: - Added Methods

    // orion:new
    func processPrompt(_ rawText: String) {
        let cleaned = stripWakeWord(from: rawText)
        guard !cleaned.isEmpty else {
            pushResponse(text: "Empty completion received")
            return
        }

        AFConnectionHook.toolDepth = 0
        do {
            AFConnectionHook.completion = try requestAICompletion(message: cleaned, role: "user", allowFunctions: true)
            handleSiriPlusCommand()
        } catch {
            let model = PreferenceManager.shared.preferences.getModel()
            pushResponse(text: "\(model): \(error.localizedDescription)")
        }
    }

    // orion:new
    func handleSiriPlusCommand() {
        guard let result = AFConnectionHook.completion else {
            pushResponse(text: "Empty completion received")
            return
        }
        if result.functionName != nil {
            handleSiriPlusFunction()
        } else if let text = result.text, !text.isEmpty {
            pushResponse(text: text)
        } else {
            pushResponse(text: "Empty completion received")
        }
    }

    // orion:new
    func handleSiriPlusFunction() {
        guard let result = AFConnectionHook.completion,
              let functionName = result.functionName else {
            pushResponse(text: "Empty completion received")
            return
        }
        let args = result.functionArguments ?? [:]

        switch functionName {
        case "send_mail":
            handleSendMailFunction(with: args)
        case "sys_info":
            handleSystemInfoFunction()
        case "add_calendar":
            handleAddCalendarFunction(with: args)
        case "get_contacts":
            handleGetContactsFunction(with: args)
        case "call":
            handleCallFunction(with: args)
        case "open_maps":
            handleOpenMapsFunction(with: args)
        default:
            pushResponse(text: "Unknown function called")
        }
    }

    // orion:new
    func handleSendMailFunction(with arguments: [String: Any]) {
        guard let mail = arguments["mail"] as? String,
              let subject = arguments["subject"] as? String,
              let content = arguments["content"] as? String else {
            pushResponse(text: "Failed to extract mail object")
            return
        }
        SiriPlusFunctions.sendMail(mail: mail, subject: subject, content: content)
        pushResponse(text: "Opening mail to \(mail)")
    }

    // orion:new
    func handleSystemInfoFunction() {
        let info = SiriPlusFunctions.getSystemInfo()
        do {
            let followUp = try requestAICompletion(message: info, role: "user", allowFunctions: false)
            if let text = followUp.text, !text.isEmpty {
                pushResponse(text: text)
            } else {
                pushResponse(text: "Unexpected function call")
            }
        } catch {
            let model = PreferenceManager.shared.preferences.getModel()
            pushResponse(text: "\(model): \(error.localizedDescription)")
        }
    }

    // orion:new
    func handleAddCalendarFunction(with arguments: [String: Any]) {
        guard let title = arguments["title"] as? String,
              let startStr = arguments["start"] as? String,
              let endStr = arguments["end"] as? String else {
            pushResponse(text: "Failed to extract event object")
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd/yy HH:mm"
        guard let startDate = formatter.date(from: startStr),
              let endDate = formatter.date(from: endStr) else {
            pushResponse(text: "Got invalid date format (\(startStr)-\(endStr))")
            return
        }

        do {
            try SiriPlusFunctions.addCalendarEntry(title: title, startDate: startDate, endDate: endDate)
            pushResponse(text: "Event added to calendar")
        } catch {
            pushResponse(text: error.localizedDescription)
        }
    }

    // orion:new
    func handleGetContactsFunction(with arguments: [String: Any]) {
        guard let name = arguments["name"] as? String else {
            pushResponse(text: "Failed to extract contact name")
            return
        }
        let contactsInfo = SiriPlusFunctions.getContacts(name: name)
        AFConnectionHook.toolDepth += 1
        let allowMoreTools = AFConnectionHook.toolDepth < 3
        do {
            AFConnectionHook.completion = try requestAICompletion(message: contactsInfo, role: "user", allowFunctions: allowMoreTools)
            handleSiriPlusCommand()
        } catch {
            let model = PreferenceManager.shared.preferences.getModel()
            pushResponse(text: "\(model): \(error.localizedDescription)")
        }
    }

    // orion:new
    func handleCallFunction(with arguments: [String: Any]) {
        guard let phone = arguments["phone"] as? String else {
            pushResponse(text: "Failed to extract phone number")
            return
        }
        SiriPlusFunctions.call(phone: phone)
        pushResponse(text: "Calling \(phone)")
    }

    // orion:new
    func handleOpenMapsFunction(with arguments: [String: Any]) {
        guard let destination = arguments["destination"] as? String else {
            pushResponse(text: "Failed to extract destination")
            return
        }
        SiriPlusFunctions.openMaps(destination: destination)
        pushResponse(text: "Opening Maps for \(destination)")
    }

    // orion:new
    func pushResponse(text: String) {
        let useVietnameseVoice = PreferenceManager.shared.preferences.vietnameseVoice

        let utterance = SAUIAssistantUtteranceView()
        utterance.text = text
        // Silence Apple's English Siri TTS when Vietnamese AVSpeechSynthesizer is enabled
        utterance.speakableText = useVietnameseVoice ? "" : text

        let addViews = SAUIAddViews()
        addViews.aceId = UUID().uuidString.lowercased()
        addViews.refId = UUID().uuidString.lowercased()
        addViews.dialogPhase = "Completion"
        addViews.displayTarget = "PrimaryDisplay"
        addViews.views = [utterance]

        let emptyReply: @convention(block) () -> Void = {}
        DispatchQueue.main.async {
            self.orig._handleCommand(addViews, reply: emptyReply)
            if useVietnameseVoice {
                // Brief delay so Siri finishes releasing its recording audio session before Vietnamese TTS plays
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    VietnameseSpeaker.shared.speak(text)
                }
            }
        }
    }
}
