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
                JarvisBrain.shared.clearHistory()
                VietnameseSpeaker.shared.stop()
                NSLog("[SiriPlus] Jarvis chat reset")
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
                guard Bundle.main.bundleIdentifier == "com.apple.springboard" else { return }
                DispatchQueue.main.async {
                    SiriPlusOverlayManager.shared.openAssistantPanel()
                }
            },
            "com.uckermark.siriplus/open_panel" as CFString,
            nil,
            .deliverImmediately
        )

        if Bundle.main.bundleIdentifier == "com.apple.springboard" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                SiriPlusOverlayManager.shared.installIfNeeded()
            }
        }

        SiriPlus.activeInstance = self
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque()
        )
    }
}

// MARK: - Shared J.A.R.V.I.S. AI + Memory + Tool Execution Engine

enum SiriPlusEngine {

    static func runTextPrompt(_ prompt: String, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> String {
        let stripped = stripWakeWord(from: prompt)
        var finalPrompt = stripped
        if let file = fileAttachment {
            let fileHeader = "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\n"
            if finalPrompt.isEmpty {
                finalPrompt = fileHeader + "Hãy phân tích và tóm tắt ngắn gọn các ý chính của tệp trên bằng tiếng Việt."
            } else {
                finalPrompt = fileHeader + "Yêu cầu của ngài: \(finalPrompt)"
            }
        }

        let settings = PreferenceManager.shared.preferences

        // Fast deterministic Vietnamese intent router for direct app launch & live weather
        // (zero latency, handles STT phonetic quirks, and guarantees weather NEVER misfires open_maps!)
        if imageData == nil && fileAttachment == nil && !stripped.isEmpty {
            if let direct = SiriPlusFunctions.detectDirectIntent(from: stripped, settings: settings) {
                switch direct {
                case .openApp(let bundleID, let displayName):
                    var opened = false
                    let launch = { opened = ObjCBridge.openApplication(withBundleID: bundleID) }
                    if Thread.isMainThread { launch() } else { DispatchQueue.main.sync(execute: launch) }
                    let reply: String
                    if opened {
                        SiriPlusOverlayManager.shared.dismissPanelIfOpen()
                        reply = settings.jarvisPersona ? "Thưa ngài, tôi đang mở \(displayName)." : "Đã mở \(displayName) cho bạn."
                    } else {
                        reply = "Không thể mở \(displayName) (\(bundleID))."
                    }
                    if settings.brainMemoryAllowed {
                        JarvisBrain.shared.appendHistory(role: "user", text: stripped)
                        JarvisBrain.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply

                case .weather(let city):
                    let weatherData = SiriPlusFunctions.getWeather(city: city)
                    let reply: String
                    if let followUp = try? requestTextCompletion(
                        message: "Câu hỏi của người dùng: \(stripped)\n[Dữ liệu thời tiết thực tế]\n\(weatherData)\nHãy trả lời ngắn gọn, tự nhiên, dễ nghe bằng tiếng Việt (không gọi công cụ nào khác).",
                        role: "user",
                        allowFunctions: false
                    ), let text = followUp.text, !text.isEmpty {
                        reply = text
                    } else {
                        reply = weatherData
                    }
                    if settings.brainMemoryAllowed {
                        JarvisBrain.shared.appendHistory(role: "user", text: stripped)
                        JarvisBrain.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply
                }
            }
        }

        do {
            let result: AICompletionResult
            if let imageData = imageData {
                result = try requestVisionCompletion(prompt: finalPrompt, imageData: imageData)
            } else {
                guard !finalPrompt.isEmpty else { return "Tôi chưa nhận được nội dung câu hỏi." }
                result = try requestTextCompletion(message: finalPrompt, role: "user", allowFunctions: true)
            }
            let reply = resolveCompletion(result, depth: 0)
            if settings.brainMemoryAllowed {
                let userLabel = stripped.isEmpty ? (fileAttachment?.name ?? "[Ảnh]") : stripped
                JarvisBrain.shared.appendHistory(role: "user", text: userLabel)
                JarvisBrain.shared.appendHistory(role: "assistant", text: reply)
            }
            return reply
        } catch {
            let model = settings.getModel()
            return "\(model): \(error.localizedDescription)"
        }
    }

    static func runVietnameseVoice(audioData: Data, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> (transcript: String?, reply: String) {
        let settings = PreferenceManager.shared.preferences
        let activeBackend = settings.getModel()

        do {
            // Prefer Groq Whisper-large-v3 when available for deterministic transcript visibility + direct intent routing
            let useGeminiAudioDirectly = (activeBackend == "Gemini") || (settings.apiKey(for: "Groq").isEmpty && settings.apiKey(for: "ChatGPT").isEmpty && !settings.apiKey(for: "Gemini").isEmpty)
            if useGeminiAudioDirectly {
                var promptHint = ""
                if let file = fileAttachment {
                    promptHint = "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\nNghe yêu cầu bằng giọng nói tiếng Việt trong tệp âm thanh và trả lời dựa trên tệp đính kèm."
                }
                let result = try GeminiAPI.shared.getMultimodalCompletion(
                    prompt: promptHint,
                    imageData: imageData,
                    audioData: audioData,
                    audioMimeType: "audio/wav",
                    allowFunctions: true
                )
                let reply = resolveCompletion(result, depth: 0)
                if settings.brainMemoryAllowed {
                    JarvisBrain.shared.appendHistory(role: "user", text: "[Lệnh thoại Tiếng Việt]")
                    JarvisBrain.shared.appendHistory(role: "assistant", text: reply)
                }
                return (nil, reply)
            } else {
                let rawTranscript = try ChatGPTAPI.shared.transcribeAudio(audioData: audioData, filename: "voice.wav", mimeType: "audio/wav")
                let transcript = stripWakeWord(from: rawTranscript)
                guard !transcript.isEmpty else {
                    return (nil, "Tôi chưa nghe rõ lời nói. Bạn vui lòng nói rõ và gần micro hơn một chút nhé.")
                }
                let reply = runTextPrompt(transcript, imageData: imageData, fileAttachment: fileAttachment)
                return (transcript, reply)
            }
        } catch {
            return (nil, "\(activeBackend): \(error.localizedDescription)")
        }
    }

    // Extract structured Vietnamese text from an image (e.g., timetable/schedule) and save permanently into Jarvis Brain
    static func ingestImageToBrain(title: String, imageData: Data) -> (item: JarvisBrainItem?, message: String) {
        let extractPrompt = """
        Hãy trích xuất TOÀN BỘ văn bản, bảng biểu, lịch học / thời khóa biểu (ghi rõ từng thứ trong tuần: Thứ Hai, Thứ Ba, Thứ Tư, Thứ Năm, Thứ Sáu, Thứ Bảy, Chủ Nhật, từng tiết/giờ và môn học nếu có) từ hình ảnh này thật chính xác và đầy đủ bằng tiếng Việt. Không bỏ sót thông tin.
        """
        do {
            let vision = try requestVisionCompletion(prompt: extractPrompt, imageData: imageData)
            let extracted = (vision.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extracted.isEmpty else {
                return (nil, "Không trích xuất được nội dung từ ảnh.")
            }
            let summary = String(extracted.replacingOccurrences(of: "\n", with: " ").prefix(140))
            let saved = JarvisBrain.shared.saveKnowledgeItem(
                title: title,
                kind: "image",
                summary: summary,
                extractedContent: extracted,
                rawImageData: imageData
            )
            return (saved, "Thưa ngài, tôi đã phân tích và lưu '\(saved.title)' vào Trí não Jarvis thành công.")
        } catch {
            return (nil, "Lỗi phân tích ảnh để lưu vào Trí não: \(error.localizedDescription)")
        }
    }

    static func ingestFileToBrain(title: String, content: String) -> (item: JarvisBrainItem, message: String) {
        let summary = String(content.replacingOccurrences(of: "\n", with: " ").prefix(140))
        let saved = JarvisBrain.shared.saveKnowledgeItem(
            title: title,
            kind: "file",
            summary: summary,
            extractedContent: content,
            rawImageData: nil
        )
        return (saved, "Thưa ngài, tôi đã lưu tài liệu '\(saved.title)' (\(content.count) ký tự) vào Trí não Jarvis.")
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
        let settings = PreferenceManager.shared.preferences
        let activeBackend = settings.getModel()
        switch activeBackend {
        case "Gemini":
            return try GeminiAPI.shared.getMultimodalCompletion(prompt: prompt, imageData: imageData, allowFunctions: false)
        case "Managed":
            throw LLMAPIError(file: "SiriPlus/Tweak.x.swift", description: "Chế độ Managed không hỗ trợ đọc ảnh. Hãy chọn Gemini (Free), Groq (Free) hoặc OpenRouter.")
        default:
            do {
                return try ChatGPTAPI.shared.getVisionCompletion(prompt: prompt, imageData: imageData)
            } catch {
                // If Groq/OpenRouter vision fails and user also saved a Gemini key, fall back seamlessly to Gemini Vision
                if !settings.apiKey(for: "Gemini").isEmpty {
                    return try GeminiAPI.shared.getMultimodalCompletion(prompt: prompt, imageData: imageData, allowFunctions: false)
                }
                throw error
            }
        }
    }

    static func resolveCompletion(_ result: AICompletionResult, depth: Int) -> String {
        guard let functionName = result.functionName else {
            if let text = result.text, !text.isEmpty {
                return text
            }
            return "Thưa ngài, tôi chưa nhận được phản hồi từ hệ thống."
        }

        let args = result.functionArguments ?? [:]
        switch functionName {
        case "get_weather":
            let city = args["city"] as? String
            let weatherData = SiriPlusFunctions.getWeather(city: city)
            do {
                let followUp = try requestTextCompletion(message: "[Dữ liệu thời tiết thực tế]\n\(weatherData)\nHãy báo cáo lại ngắn gọn, tự nhiên cho ngài.", role: "user", allowFunctions: false)
                return followUp.text ?? weatherData
            } catch {
                return weatherData
            }

        case "web_search":
            guard let query = args["query"] as? String else {
                return "Chưa xác định nội dung cần tìm kiếm."
            }
            let searchData = SiriPlusFunctions.webSearch(query: query)
            do {
                let followUp = try requestTextCompletion(message: "[Kết quả tra cứu]\n\(searchData)\nHãy tổng hợp câu trả lời ngắn gọn, chính xác bằng tiếng Việt.", role: "user", allowFunctions: false)
                return followUp.text ?? searchData
            } catch {
                return searchData
            }

        case "remember_fact":
            guard let fact = args["fact"] as? String else {
                return "Không trích xuất được thông tin cần ghi nhớ."
            }
            return JarvisBrain.shared.addFact(fact)

        case "forget_fact":
            guard let keyword = args["keyword"] as? String else {
                return "Chưa xác định thông tin cần xóa."
            }
            return JarvisBrain.shared.forgetFact(matching: keyword)

        case "list_brain_items":
            let list = JarvisBrain.shared.listItemsSummary()
            do {
                let followUp = try requestTextCompletion(message: "[Kho dữ liệu Trí não Jarvis]\n\(list)\nHãy báo cáo ngắn gọn cho ngài.", role: "user", allowFunctions: false)
                return followUp.text ?? list
            } catch {
                return list
            }

        case "read_brain_item":
            let query = (args["query"] as? String) ?? ""
            guard let item = JarvisBrain.shared.findItem(matching: query) else {
                return "Thưa ngài, tôi không tìm thấy dữ liệu nào khớp với '\(query)' trong Trí não Jarvis. Ngài có thể mở mục Trí não để lưu ảnh hoặc tệp vào."
            }
            let payload = "[Dữ liệu đã lưu trong Trí não Jarvis — \(item.title) (lưu lúc \(item.createdAt))]\n\(item.extractedContent)\nHãy trả lời chính xác yêu cầu của ngài dựa trên dữ liệu này."
            do {
                let followUp = try requestTextCompletion(message: payload, role: "user", allowFunctions: false)
                return followUp.text ?? item.extractedContent
            } catch {
                return item.extractedContent
            }

        case "open_app":
            guard let appName = args["app_name"] as? String else {
                return "Không xác định được tên ứng dụng cần mở."
            }
            let outcome = SiriPlusFunctions.openApp(named: appName)
            if outcome.opened {
                // Smoothly collapse HUD card so the launched app is immediately unobstructed
                SiriPlusOverlayManager.shared.dismissPanelIfOpen()
            }
            return outcome.message

        case "read_latest_photo":
            let question = (args["question"] as? String) ?? "Mô tả và đọc toàn bộ chữ trong bức ảnh mới nhất này bằng tiếng Việt."
            guard let latest = SiriPlusFunctions.latestPhotoJPEGData() else {
                return "Không tìm thấy ảnh nào trong thư viện ảnh của máy."
            }
            do {
                let vision = try requestVisionCompletion(prompt: "Ảnh mới nhất (\(latest.filename)). \(question)", imageData: latest.data)
                return vision.text ?? "Đã đọc ảnh nhưng không có văn bản trả về."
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

        case "send_mail":
            guard let mail = args["mail"] as? String,
                  let subject = args["subject"] as? String,
                  let content = args["content"] as? String else {
                return "Không trích xuất được thông tin email."
            }
            SiriPlusFunctions.sendMail(mail: mail, subject: subject, content: content)
            return "Thưa ngài, đang mở soạn thư tới \(mail)."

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
                return "Thưa ngài, tôi đã thêm sự kiện '\(title)' vào lịch."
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
            return "Thưa ngài, đang thực hiện cuộc gọi tới \(phone)."

        case "open_maps":
            guard let destination = args["destination"] as? String else {
                return "Không trích xuất được địa điểm."
            }
            SiriPlusFunctions.openMaps(destination: destination)
            return "Thưa ngài, đang mở Bản đồ tới \(destination)."

        default:
            return "Công cụ '\(functionName)' chưa được hỗ trợ."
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

func stripWakeWord(from text: String) -> String {
    // Strip "Hey Siri", "Hey Jarvis", "Jarvis", "Ê Jarvis" cleanly from start of utterances
    guard let regex = try? NSRegularExpression(pattern: "(?i)^\\s*(?:(?:hey|ê|này|ok)\\s+)?(?:siri|jarvis)[\\s,.:!?-]*", options: []) else {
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
                self.pushResponse(text: "Thưa ngài, tôi đang lắng nghe.")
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
            guard !cleaned.isEmpty else {
                self.pushResponse(text: "Thưa ngài, tôi đang lắng nghe.")
                return
            }
            let reply = SiriPlusEngine.runTextPrompt(cleaned)
            self.pushResponse(text: reply)
        }
    }

    // orion:new
    func pushResponse(text: String) {
        let useVietnameseVoice = PreferenceManager.shared.preferences.vietnameseVoice

        let utterance = SAUIAssistantUtteranceView()
        utterance.text = text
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
