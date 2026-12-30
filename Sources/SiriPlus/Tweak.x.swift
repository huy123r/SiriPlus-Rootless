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
                VietnameseSpeaker.shared.stop()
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
                    SiriPlusOverlayManager.shared.refreshVisibility()
                }
            },
            "com.uckermark.siriplus" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    SiriPlusOverlayManager.shared.openAssistantPanel()
                }
            },
            "com.uckermark.siriplus/open_panel" as CFString,
            nil,
            .deliverImmediately
        )

        // Install the floating Vietnamese Assistant overlay inside SpringBoard only
        if Bundle.main.bundleIdentifier == "com.apple.springboard" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                SiriPlusOverlayManager.shared.installIfNeeded()
            }
        }

        // Retain observer target for process lifetime so Darwin callbacks stay registered
        SiriPlus.activeInstance = self
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque()
        )
    }
}

// MARK: - Shared AI + Tool Execution Engine (Used by both Siri Hook & Vietnamese Assistant Panel)

enum SiriPlusEngine {

    static func runTextPrompt(_ prompt: String, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> String {
        var finalPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let file = fileAttachment {
            let fileHeader = "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\n"
            if finalPrompt.isEmpty {
                finalPrompt = fileHeader + "Hãy tóm tắt ngắn gọn nội dung chính của tệp trên bằng tiếng Việt."
            } else {
                finalPrompt = fileHeader + "Yêu cầu của người dùng: \(finalPrompt)"
            }
        }

        do {
            let result: AICompletionResult
            if let imageData = imageData {
                result = try requestVisionCompletion(prompt: finalPrompt, imageData: imageData)
            } else {
                guard !finalPrompt.isEmpty else { return "Chưa có nội dung câu hỏi." }
                result = try requestTextCompletion(message: finalPrompt, role: "user", allowFunctions: true)
            }
            return resolveCompletion(result, depth: 0)
        } catch {
            let model = PreferenceManager.shared.preferences.getModel()
            return "\(model): \(error.localizedDescription)"
        }
    }

    static func runVietnameseVoice(audioData: Data, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> (transcript: String?, reply: String) {
        let activeBackend = PreferenceManager.shared.preferences.getModel()

        do {
            if activeBackend == "Gemini" {
                var promptHint = ""
                if let file = fileAttachment {
                    promptHint = "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\nNghe yêu cầu bằng giọng nói tiếng Việt trong tệp âm thanh và trả lời dựa trên tệp đính kèm."
                }
                let result = try GeminiAPI.shared.getMultimodalCompletion(
                    prompt: promptHint,
                    imageData: imageData,
                    audioData: audioData,
                    allowFunctions: true
                )
                return (nil, resolveCompletion(result, depth: 0))
            } else {
                // Groq (whisper-large-v3-turbo) or OpenAI (whisper-1) transcribes Vietnamese accurately first
                let transcript = try ChatGPTAPI.shared.transcribeAudio(audioData: audioData)
                guard !transcript.isEmpty else {
                    return (nil, "Không nghe rõ giọng nói, bạn vui lòng thử lại nhé.")
                }
                let reply = runTextPrompt(transcript, imageData: imageData, fileAttachment: fileAttachment)
                return (transcript, reply)
            }
        } catch {
            return (nil, "\(activeBackend): \(error.localizedDescription)")
        }
    }

    static func requestTextCompletion(message: String, role: String, allowFunctions: Bool) throws -> AICompletionResult {
        let activeBackend = PreferenceManager.shared.preferences.getModel()
        switch activeBackend {
        case "Managed":
            return try ManagedAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
        case "Gemini":
            return try GeminiAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
        default:
            return try ChatGPTAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
        }
    }

    static func requestVisionCompletion(prompt: String, imageData: Data) throws -> AICompletionResult {
        let activeBackend = PreferenceManager.shared.preferences.getModel()
        switch activeBackend {
        case "Gemini":
            return try GeminiAPI.shared.getMultimodalCompletion(prompt: prompt, imageData: imageData, allowFunctions: false)
        case "Managed":
            throw LLMAPIError(file: "SiriPlus/Tweak.x.swift", description: "Chế độ Managed không hỗ trợ đọc ảnh. Hãy chọn Gemini (Free), Groq (Free) hoặc OpenRouter.")
        default:
            return try ChatGPTAPI.shared.getVisionCompletion(prompt: prompt, imageData: imageData)
        }
    }

    static func resolveCompletion(_ result: AICompletionResult, depth: Int) -> String {
        guard let functionName = result.functionName else {
            if let text = result.text, !text.isEmpty {
                return text
            }
            return "Không nhận được phản hồi từ AI."
        }

        let args = result.functionArguments ?? [:]
        switch functionName {
        case "send_mail":
            guard let mail = args["mail"] as? String,
                  let subject = args["subject"] as? String,
                  let content = args["content"] as? String else {
                return "Không trích xuất được thông tin email."
            }
            SiriPlusFunctions.sendMail(mail: mail, subject: subject, content: content)
            return "Đang mở soạn thư tới \(mail)."

        case "sys_info":
            let info = SiriPlusFunctions.getSystemInfo()
            do {
                let followUp = try requestTextCompletion(message: info, role: "user", allowFunctions: false)
                return followUp.text ?? info
            } catch {
                return info
            }

        case "add_calendar":
            guard let title = args["title"] as? String,
                  let startStr = args["start"] as? String,
                  let endStr = args["end"] as? String else {
                return "Không trích xuất được thông tin sự kiện lịch."
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "MM/dd/yy HH:mm"
            guard let startDate = formatter.date(from: startStr),
                  let endDate = formatter.date(from: endStr) else {
                return "Định dạng ngày giờ không hợp lệ (\(startStr) - \(endStr))."
            }
            do {
                try SiriPlusFunctions.addCalendarEntry(title: title, startDate: startDate, endDate: endDate)
                return "Đã thêm sự kiện '\(title)' vào lịch."
            } catch {
                return error.localizedDescription
            }

        case "get_contacts":
            guard let name = args["name"] as? String else {
                return "Không trích xuất được tên liên hệ."
            }
            let contactsInfo = SiriPlusFunctions.getContacts(name: name)
            do {
                let next = try requestTextCompletion(message: contactsInfo, role: "user", allowFunctions: depth < 2)
                return resolveCompletion(next, depth: depth + 1)
            } catch {
                return contactsInfo
            }

        case "call":
            guard let phone = args["phone"] as? String else {
                return "Không trích xuất được số điện thoại."
            }
            SiriPlusFunctions.call(phone: phone)
            return "Đang gọi tới \(phone)."

        case "open_maps":
            guard let destination = args["destination"] as? String else {
                return "Không trích xuất được địa điểm."
            }
            SiriPlusFunctions.openMaps(destination: destination)
            return "Đang mở Bản đồ tới \(destination)."

        case "open_app":
            guard let appName = args["app_name"] as? String else {
                return "Không xác định được tên ứng dụng cần mở."
            }
            return SiriPlusFunctions.openApp(named: appName).message

        case "read_latest_photo":
            let question = (args["question"] as? String) ?? "Mô tả và đọc toàn bộ chữ trong bức ảnh mới nhất này bằng tiếng Việt."
            guard let latest = SiriPlusFunctions.latestPhotoJPEGData() else {
                return "Không tìm thấy ảnh nào trong thư viện ảnh của máy."
            }
            do {
                let vision = try requestVisionCompletion(prompt: "Ảnh mới nhất (\(latest.filename)). \(question)", imageData: latest.data)
                return vision.text ?? "Đã đọc ảnh nhưng AI không trả về văn bản."
            } catch {
                return "Lỗi đọc ảnh: \(error.localizedDescription)"
            }

        case "list_files":
            let query = args["query"] as? String
            let listing = SiriPlusFunctions.listUserFiles(query: query)
            do {
                let followUp = try requestTextCompletion(message: "Danh sách tệp trên iPhone:\n\(listing)", role: "user", allowFunctions: false)
                return followUp.text ?? listing
            } catch {
                return listing
            }

        case "read_file":
            guard let filename = args["filename"] as? String else {
                return "Chưa xác định tên tệp cần đọc."
            }
            let content = SiriPlusFunctions.findAndReadFile(named: filename)
            do {
                let followUp = try requestTextCompletion(message: content, role: "user", allowFunctions: false)
                return followUp.text ?? content
            } catch {
                return content
            }

        default:
            return "Yêu cầu gọi công cụ không được hỗ trợ: \(functionName)"
        }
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

// MARK: - Classic Apple Siri Hook

class AFConnectionHook: ClassHook<AFConnection> {

    func _tellSpeechDelegateSpeechRecognized(_ recognition: SASSpeechRecognized) {
        guard PreferenceManager.shared.preferences.tweakEnabled else {
            orig._tellSpeechDelegateSpeechRecognized(recognition)
            return
        }

        VietnameseSpeaker.shared.stop()
        let extractedText = extractSpeechText(from: recognition)
        DispatchQueue.global(qos: .userInitiated).async {
            let cleaned = stripWakeWord(from: extractedText)
            guard !cleaned.isEmpty else {
                self.pushResponse(text: "Empty completion received")
                return
            }
            let reply = SiriPlusEngine.runTextPrompt(cleaned)
            self.pushResponse(text: reply)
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
            let cleaned = stripWakeWord(from: text)
            let reply = SiriPlusEngine.runTextPrompt(cleaned)
            self.pushResponse(text: reply)
        }
    }

    // orion:new
    func pushResponse(text: String) {
        let useVietnameseVoice = PreferenceManager.shared.preferences.vietnameseVoice

        let utterance = SAUIAssistantUtteranceView()
        utterance.text = text
        // Single space prevents iOS 15 Siri from falling back to reading utterance.text in English!
        utterance.speakableText = useVietnameseVoice ? " " : text
        if useVietnameseVoice && utterance.responds(to: Selector(("setCanUseServerTTS:"))) {
            utterance.setValue(false, forKey: "canUseServerTTS")
        }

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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    VietnameseSpeaker.shared.speak(text)
                }
            }
        }
    }
}
