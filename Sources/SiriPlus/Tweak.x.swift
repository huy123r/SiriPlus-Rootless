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
                PersonalDataStore.shared.clearHistory()
                VietnameseSpeaker.shared.stop()
                NSLog("[SiriPlus] Chat history reset")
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
                    SiriPlusOverlayManager.shared.openAssistantPanel(initialTab: 0)
                }
            },
            "com.uckermark.siriplus/open_panel" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                guard Bundle.main.bundleIdentifier == "com.apple.springboard" else { return }
                DispatchQueue.main.async {
                    SiriPlusOverlayManager.shared.openAssistantPanel(initialTab: 1)
                }
            },
            "com.uckermark.siriplus/open_data_hub" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                guard Bundle.main.bundleIdentifier == "com.apple.springboard" else { return }
                DispatchQueue.main.async {
                    PreferenceManager.shared.updatePreferences()
                    VietnameseSpeaker.shared.speak("Xin chào, đây là giọng đọc kiểm tra của SiriPlus. Rất vui được đồng hành cùng bạn!")
                }
            },
            "com.uckermark.siriplus/test_voice" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, _, _, _, _ in
                guard Bundle.main.bundleIdentifier == "com.apple.springboard" else { return }
                DispatchQueue.main.async {
                    PreferenceManager.shared.updatePreferences()
                    let prefs = PreferenceManager.shared.preferences
                    guard prefs.tweakEnabled && prefs.heySiriVietnameseBridge else { return }
                    ObjCBridge.dismissAppleSiriIfPresented()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        SiriPlusOverlayManager.shared.startHandsFreeVietnameseListening(
                            autoStopOnSilence: true,
                            sourceLabel: "Hey Siri"
                        )
                    }
                }
            },
            "com.uckermark.siriplus/hey_siri_listen" as CFString,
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

// MARK: - Shared SiriPlus AI + Personal Data + Tool Execution Engine

enum SiriPlusEngine {

    static func runTextPrompt(_ prompt: String, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> String {
        let stripped = SiriPlusFunctions.correctVietnameseSTTQuirks(stripWakeWord(from: prompt))
        var finalPrompt = stripped
        if let file = fileAttachment {
            let fileHeader = "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\n"
            if finalPrompt.isEmpty {
                finalPrompt = fileHeader + "Hãy phân tích và tóm tắt ngắn gọn, rõ ràng các ý chính của tệp trên bằng tiếng Việt để đọc thành tiếng."
            } else {
                finalPrompt = fileHeader + "Yêu cầu của người dùng: \(finalPrompt)"
            }
        }

        PreferenceManager.shared.updatePreferences()
        let settings = PreferenceManager.shared.preferences

        // Deterministic Vietnamese Intent Guard for App Launch, Grounded Timetable/Document Q&A, and Live Weather
        if imageData == nil && fileAttachment == nil && !stripped.isEmpty {
            if let direct = SiriPlusFunctions.detectDirectIntent(from: stripped, settings: settings) {
                switch direct {
                case .openApp(let bundleID, let displayName):
                    SiriPlusOverlayManager.shared.dismissPanelIfOpen()
                    var opened = false
                    let launch = { opened = ObjCBridge.openApplication(withBundleID: bundleID) }
                    if Thread.isMainThread { launch() } else { DispatchQueue.main.sync(execute: launch) }
                    let reply: String
                    if opened {
                        reply = "Đã mở \(displayName) cho bạn."
                    } else {
                        reply = "Không thể mở \(displayName) (\(bundleID))."
                    }
                    if settings.brainMemoryAllowed {
                        PersonalDataStore.shared.appendHistory(role: "user", text: stripped)
                        PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply

                case .personalDocument(let doc):
                    let dateGuide = Settings.vietnameseDateContext()
                    let groundedPrompt = """
                    \(dateGuide)
                    [TÀI LIỆU GỐC TRONG KHO DỮ LIỆU CÁ NHÂN: \(doc.title)]
                    \(doc.extractedContent)

                    Câu hỏi của người dùng: \(stripped)
                    Yêu cầu BẮT BUỘC:
                    - CHỈ trả lời đúng theo dữ liệu trong tài liệu gốc ở trên, tuyệt đối KHÔNG bịa thêm hoặc thay đổi bất kỳ môn học, tiết học, ngày tháng hay tên giáo viên nào.
                    - Nếu câu hỏi về "hôm nay" hoặc "ngày mai", hãy đối chiếu chính xác với thứ/ngày đã cho ở dòng đầu.
                    - Nếu tài liệu có mục chú thích viết tắt (như GDQP, GDTC, T.Anh, SHCD, CD...), hãy đọc đầy đủ tên môn cho dễ nghe.
                    - Trình bày ngắn gọn, rõ ràng, tự nhiên bằng tiếng Việt (không dùng ký tự **, *, #, `).
                    """
                    let reply: String
                    do {
                        let ans = try requestTextCompletion(
                            message: groundedPrompt,
                            role: "user",
                            allowFunctions: false,
                            overrideTemperature: 0.15
                        )
                        reply = ans.text ?? doc.extractedContent
                    } catch {
                        reply = "\(settings.getModel()): \(error.localizedDescription)"
                    }
                    if settings.brainMemoryAllowed {
                        PersonalDataStore.shared.appendHistory(role: "user", text: stripped)
                        PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply

                case .weather(let city, let detailed):
                    let weatherData = SiriPlusFunctions.getWeather(city: city, detailed: detailed)
                    let styleGuide = detailed
                        ? "Người dùng yêu cầu THÔNG TIN CHI TIẾT. Hãy trình bày ĐẦY ĐỦ, mạch lạc tất cả các chi tiết trong dữ liệu: hiện tại (nhiệt độ, cảm giác, độ ẩm, gió, mây/áp suất), nhiệt độ & khả năng mưa từng buổi (sáng, trưa, chiều, tối), chỉ số UV, lượng mưa, giờ bình minh/hoàng hôn và dự báo các ngày tới. KHÔNG tóm tắt rút gọn, không dùng ký tự markdown."
                        : "Hãy trả lời ngắn gọn, tự nhiên, dễ nghe bằng tiếng Việt (1-2 câu, không dùng ký tự markdown, không gọi công cụ nào khác)."
                    let reply: String
                    if let followUp = try? requestTextCompletion(
                        message: "Câu hỏi của người dùng: \(stripped)\n[Dữ liệu thời tiết thực tế]\n\(weatherData)\n\(styleGuide)",
                        role: "user",
                        allowFunctions: false,
                        overrideTemperature: 0.25
                    ), let text = followUp.text, !text.isEmpty {
                        reply = text
                    } else {
                        reply = weatherData
                    }
                    if settings.brainMemoryAllowed {
                        PersonalDataStore.shared.appendHistory(role: "user", text: stripped)
                        PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply

                case .webSearch(let searchQuery):
                    let searchData = SiriPlusFunctions.webSearch(query: searchQuery)
                    let reply: String
                    if searchData.hasPrefix("[Kết quả tìm kiếm trực tiếp trên Google]\n") {
                        reply = searchData
                            .replacingOccurrences(of: "[Kết quả tìm kiếm trực tiếp trên Google]\n", with: "")
                            .replacingOccurrences(of: "**", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if let followUp = try? requestTextCompletion(
                        message: "Câu hỏi của người dùng: \(stripped)\n[Kết quả tra cứu trực tuyến]\n\(searchData)\nHãy tổng hợp câu trả lời chính xác, dễ hiểu bằng tiếng Việt (không dùng markdown).",
                        role: "user",
                        allowFunctions: false,
                        overrideTemperature: 0.25
                    ), let text = followUp.text, !text.isEmpty {
                        reply = text
                    } else {
                        reply = searchData
                    }
                    if settings.brainMemoryAllowed {
                        PersonalDataStore.shared.appendHistory(role: "user", text: stripped)
                        PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
                    }
                    return reply

                case .readLatestPhoto(let question):
                    guard let latest = SiriPlusFunctions.latestPhotoJPEGData() else {
                        return "Không tìm thấy ảnh nào trong thư viện ảnh của máy."
                    }
                    let reply: String
                    do {
                        let vision = try requestVisionCompletion(prompt: "Ảnh mới nhất (\(latest.filename)). \(question)", imageData: latest.data)
                        reply = vision.text ?? "Đã đọc ảnh nhưng không có văn bản trả về."
                    } catch {
                        reply = "Lỗi đọc ảnh: \(error.localizedDescription)"
                    }
                    if settings.brainMemoryAllowed {
                        PersonalDataStore.shared.appendHistory(role: "user", text: stripped)
                        PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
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
                guard !finalPrompt.isEmpty else { return "Mình chưa nhận được nội dung câu hỏi của bạn." }
                result = try requestTextCompletion(message: finalPrompt, role: "user", allowFunctions: true)
            }
            let reply = resolveCompletion(result, depth: 0)
            if settings.brainMemoryAllowed {
                let userLabel = stripped.isEmpty ? (fileAttachment?.name ?? "[Ảnh]") : stripped
                PersonalDataStore.shared.appendHistory(role: "user", text: userLabel)
                PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
            }
            return reply
        } catch {
            let model = settings.getModel()
            return "\(model): \(error.localizedDescription)"
        }
    }

    static func runVietnameseVoice(audioData: Data, imageData: Data? = nil, fileAttachment: (name: String, content: String)? = nil) -> (transcript: String?, reply: String) {
        PreferenceManager.shared.updatePreferences()
        let settings = PreferenceManager.shared.preferences
        let activeBackend = settings.getModel()

        do {
            // Prefer Groq Whisper-large-v3 when available for visible transcript + deterministic intent/timetable grounding
            let useGeminiAudioDirectly = (activeBackend == "Gemini") && settings.apiKey(for: "Groq").isEmpty
                || (settings.apiKey(for: "Groq").isEmpty && settings.apiKey(for: "ChatGPT").isEmpty && !settings.apiKey(for: "Gemini").isEmpty)
            if useGeminiAudioDirectly {
                var promptHint = Settings.vietnameseDateContext() + "\n"
                if let file = fileAttachment {
                    promptHint += "[Nội dung tệp đính kèm: \(file.name)]\n\(file.content)\n\nNghe yêu cầu bằng giọng nói tiếng Việt trong tệp âm thanh và trả lời dựa trên tệp đính kèm."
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
                    PersonalDataStore.shared.appendHistory(role: "user", text: "[Lệnh thoại Tiếng Việt]")
                    PersonalDataStore.shared.appendHistory(role: "assistant", text: reply)
                }
                return (nil, reply)
            } else {
                let rawTranscript = try ChatGPTAPI.shared.transcribeAudio(audioData: audioData, filename: "voice.wav", mimeType: "audio/wav")
                let transcript = stripWakeWord(from: rawTranscript)
                guard !transcript.isEmpty else {
                    return (nil, "Mình chưa nghe rõ lời nói. Bạn vui lòng nói rõ và gần micro hơn một chút nhé.")
                }
                let reply = runTextPrompt(transcript, imageData: imageData, fileAttachment: fileAttachment)
                return (transcript, reply)
            }
        } catch {
            return (nil, "\(activeBackend): \(error.localizedDescription)")
        }
    }

    // Extract full structured Vietnamese text from an image and save permanently into Kho Dữ Liệu Cá Nhân
    static func ingestImageToPersonalData(title: String, imageData: Data) -> (item: SavedDocumentItem?, message: String) {
        let extractPrompt = """
        Hãy trích xuất TOÀN BỘ văn bản, bảng biểu, lịch học / thời khóa biểu (ghi rõ từng thứ trong tuần: Thứ Hai, Thứ Ba, Thứ Tư, Thứ Năm, Thứ Sáu, Thứ Bảy, Chủ Nhật, từng tiết/giờ, môn học và giáo viên nếu có) từ hình ảnh này thật chính xác và đầy đủ bằng tiếng Việt. Không bỏ sót thông tin.
        """
        do {
            let vision = try requestVisionCompletion(prompt: extractPrompt, imageData: imageData)
            let extracted = (vision.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extracted.isEmpty else {
                return (nil, "Không trích xuất được nội dung từ ảnh.")
            }
            let summary = String(extracted.replacingOccurrences(of: "\n", with: " ").prefix(140))
            let saved = PersonalDataStore.shared.saveDocument(
                title: title,
                kind: "image",
                summary: summary,
                extractedContent: extracted,
                rawImageData: imageData
            )
            return (saved, "Đã trích xuất và nạp ảnh '\(saved.title)' vào Kho Dữ Liệu Cá Nhân thành công.")
        } catch {
            return (nil, "Lỗi phân tích ảnh để nạp dữ liệu: \(error.localizedDescription)")
        }
    }

    static func ingestFileToPersonalData(title: String, content: String) -> (item: SavedDocumentItem, message: String) {
        let summary = String(content.replacingOccurrences(of: "\n", with: " ").prefix(140))
        let saved = PersonalDataStore.shared.saveDocument(
            title: title,
            kind: "file",
            summary: summary,
            extractedContent: content,
            rawImageData: nil
        )
        return (saved, "Đã nạp tệp '\(saved.title)' (\(content.count) ký tự) vào Kho Dữ Liệu Cá Nhân.")
    }

    static func requestTextCompletion(message: String, role: String, allowFunctions: Bool, overrideTemperature: Double? = nil) throws -> AICompletionResult {
        let activeBackend = PreferenceManager.shared.preferences.getModel()
        switch activeBackend {
        case "Managed":
            return try ManagedAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions)
        case "Gemini":
            return try GeminiAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions, overrideTemperature: overrideTemperature)
        default:
            return try ChatGPTAPI.shared.getCompletion(message: message, role: role, allowFunctions: allowFunctions, overrideTemperature: overrideTemperature)
        }
    }

    static func requestVisionCompletion(prompt: String, imageData: Data) throws -> AICompletionResult {
        PreferenceManager.shared.updatePreferences()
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
            return "Mình chưa nhận được phản hồi từ hệ thống AI."
        }

        let args = result.functionArguments ?? [:]
        switch functionName {
        case "get_weather":
            let city = args["city"] as? String
            let detailed = (args["detailed"] as? Bool) ?? false
            let weatherData = SiriPlusFunctions.getWeather(city: city, detailed: detailed)
            let instr = detailed
                ? "Hãy trình bày ĐẦY ĐỦ, chi tiết từng khung giờ (sáng/trưa/chiều/tối), UV, độ ẩm, gió và dự báo các ngày tới bằng tiếng Việt tự nhiên (không dùng markdown)."
                : "Hãy báo cáo lại ngắn gọn, tự nhiên bằng tiếng Việt."
            do {
                let followUp = try requestTextCompletion(message: "[Dữ liệu thời tiết thực tế]\n\(weatherData)\n\(instr)", role: "user", allowFunctions: false, overrideTemperature: 0.25)
                return followUp.text ?? weatherData
            } catch {
                return weatherData
            }

        case "web_search":
            guard let query = args["query"] as? String else {
                return "Chưa xác định nội dung cần tìm kiếm."
            }
            let searchData = SiriPlusFunctions.webSearch(query: query)
            if searchData.hasPrefix("[Kết quả tìm kiếm trực tiếp trên Google]\n") {
                return searchData
                    .replacingOccurrences(of: "[Kết quả tìm kiếm trực tiếp trên Google]\n", with: "")
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            do {
                let followUp = try requestTextCompletion(message: "[Kết quả tra cứu]\n\(searchData)\nHãy tổng hợp câu trả lời ngắn gọn, chính xác bằng tiếng Việt.", role: "user", allowFunctions: false, overrideTemperature: 0.25)
                return followUp.text ?? searchData
            } catch {
                return searchData
            }

        case "save_personal_note", "remember_fact":
            guard let fact = (args["note"] as? String) ?? (args["fact"] as? String) else {
                return "Không trích xuất được thông tin cần ghi nhớ."
            }
            return PersonalDataStore.shared.addNote(fact)

        case "forget_personal_note", "forget_fact":
            guard let keyword = args["keyword"] as? String else {
                return "Chưa xác định thông tin cần xóa."
            }
            return PersonalDataStore.shared.forgetNote(matching: keyword)

        case "list_personal_documents", "list_brain_items":
            let list = PersonalDataStore.shared.listDocumentsSummary()
            do {
                let followUp = try requestTextCompletion(message: "[Kho Dữ Liệu Cá Nhân]\n\(list)\nHãy liệt kê ngắn gọn cho người dùng.", role: "user", allowFunctions: false, overrideTemperature: 0.2)
                return followUp.text ?? list
            } catch {
                return list
            }

        case "read_personal_document", "read_brain_item":
            let query = (args["query"] as? String) ?? ""
            guard let item = PersonalDataStore.shared.findDocument(matching: query) else {
                return "Mình không tìm thấy tài liệu nào khớp với '\(query)' trong Kho Dữ Liệu Cá Nhân. Bạn có thể mở mục Kho Dữ Liệu để nạp ảnh hoặc tệp TXT, PDF vào."
            }
            let payload = "\(Settings.vietnameseDateContext())\n[Tài liệu đã nạp — \(item.title) (nạp lúc \(item.createdAt))]\n\(item.extractedContent)\nHãy trả lời chính xác theo nội dung gốc của tài liệu này, tuyệt đối không bịa thêm."
            do {
                let followUp = try requestTextCompletion(message: payload, role: "user", allowFunctions: false, overrideTemperature: 0.15)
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
                let followUp = try requestTextCompletion(message: "Danh sách tệp trên iPhone:\n\(listing)", role: "user", allowFunctions: false, overrideTemperature: 0.2)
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
                let followUp = try requestTextCompletion(message: content, role: "user", allowFunctions: false, overrideTemperature: 0.2)
                return followUp.text ?? content
            } catch {
                return content
            }

        case "send_mail":
            guard let mail = args["mail"] as? String,
                  let subject = args["subject"] as? String,
                  let content = args["content"] as? String else {
                return "Không trích xuất được thông tin thư điện tử."
            }
            SiriPlusFunctions.sendMail(mail: mail, subject: subject, content: content)
            return "Đang mở soạn thư tới \(mail)."

        case "sys_info":
            let info = SiriPlusFunctions.getSystemInfo()
            do {
                let followUp = try requestTextCompletion(message: info, role: "user", allowFunctions: false, overrideTemperature: 0.2)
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
                return "Đã thêm sự kiện '\(title)' vào lịch cho bạn."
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
            return "Đang thực hiện cuộc gọi tới \(phone)."

        case "open_maps":
            guard let destination = args["destination"] as? String else {
                return "Không trích xuất được địa điểm."
            }
            SiriPlusFunctions.openMaps(destination: destination)
            return "Đang mở Bản đồ chỉ đường tới \(destination)."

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
    guard let regex = try? NSRegularExpression(pattern: "(?i)^\\s*(?:(?:hey|ê|này|ok)\\s+)?siri(?:\\s+plus)?[\\s,.:!?-]*", options: []) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let range = NSRange(location: 0, length: text.utf16.count)
    let stripped = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: - Hey Siri -> Vietnamese Bridge Debouncer

private final class HeySiriBridgeCoordinator {
    static let shared = HeySiriBridgeCoordinator()
    private let lock = NSLock()
    private var lastTriggerTime: TimeInterval = 0

    func tryClaimHandoff() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        if now - lastTriggerTime < 2.8 {
            return false
        }
        lastTriggerTime = now
        return true
    }

    func postSpringBoardListenNotification(delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.uckermark.siriplus/hey_siri_listen" as CFString),
                nil,
                nil,
                true
            )
        }
    }
}

// MARK: - Classic Apple Siri Hook + iOS 15 "Hey Siri" Vietnamese Bridge

class AFConnectionHook: ClassHook<AFConnection> {

    func startSpeechRequest(withOptions options: Any?) {
        PreferenceManager.shared.updatePreferences()
        let prefs = PreferenceManager.shared.preferences
        guard prefs.tweakEnabled && prefs.heySiriVietnameseBridge && prefs.vietnameseMode else {
            orig.startSpeechRequest(withOptions: options)
            return
        }
        handoffHeySiriToVietnamese(delay: 0.30)
    }

    func startRequest(withInfo info: Any?) {
        PreferenceManager.shared.updatePreferences()
        let prefs = PreferenceManager.shared.preferences
        guard prefs.tweakEnabled && prefs.heySiriVietnameseBridge && prefs.vietnameseMode,
              !ObjCBridge.isTextRequestInfo(info) else {
            orig.startRequest(withInfo: info)
            return
        }
        handoffHeySiriToVietnamese(delay: 0.30)
    }

    func startRequest(withInfo info: Any?, activationEvent event: Int64) {
        PreferenceManager.shared.updatePreferences()
        let prefs = PreferenceManager.shared.preferences
        guard prefs.tweakEnabled && prefs.heySiriVietnameseBridge && prefs.vietnameseMode,
              !ObjCBridge.isTextRequestInfo(info) else {
            orig.startRequest(withInfo: info, activationEvent: event)
            return
        }
        handoffHeySiriToVietnamese(delay: 0.30)
    }

    func _tellSpeechDelegateRecordingDidBegin(onAVRecordRoute route: Any?, audioSessionID sessionID: UInt32) {
        PreferenceManager.shared.updatePreferences()
        let prefs = PreferenceManager.shared.preferences
        guard prefs.tweakEnabled && prefs.heySiriVietnameseBridge && prefs.vietnameseMode else {
            orig._tellSpeechDelegateRecordingDidBegin(onAVRecordRoute: route, audioSessionID: sessionID)
            return
        }
        handoffHeySiriToVietnamese(delay: 0.36)
    }

    // orion:new
    func handoffHeySiriToVietnamese(delay: TimeInterval) {
        // Release Apple's English Siri audio session cleanly before handing off the mic to SiriPlus Vietnamese ASR
        try? ObjCBridge.runSafely {
            let conn = self.target
            if conn.responds(to: Selector(("stopSpeech"))) {
                conn.stopSpeech()
            }
            if conn.responds(to: Selector(("cancelRequest"))) {
                conn.cancelRequest()
            }
            if conn.responds(to: Selector(("endSession"))) {
                conn.endSession()
            }
        }
        guard HeySiriBridgeCoordinator.shared.tryClaimHandoff() else { return }
        NSLog("[SiriPlus] Intercepted Hey Siri voice activation — handing off to Vietnamese Whisper/Gemini orb")
        if Bundle.main.bundleIdentifier == "com.apple.springboard" {
            VietnameseSpeaker.shared.stop()
        }
        HeySiriBridgeCoordinator.shared.postSpringBoardListenNotification(delay: delay)
    }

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
                self.pushResponse(text: "Mình đang lắng nghe bạn đây.")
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
        NSLog("[SiriPlus] Command of type %@ stopped", String(describing: type(of: command)))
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
                self.pushResponse(text: "Mình đang lắng nghe bạn đây.")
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
