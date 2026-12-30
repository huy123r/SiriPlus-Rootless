import Foundation
import UIKit
import Contacts
import EventKit
import PDFKit
import SiriPlusC

enum CalendarError: LocalizedError {
    case accessDenied(String)
    case failedToSaveEvent(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied(let msg):
            return "Không có quyền truy cập Lịch (\(msg))"
        case .failedToSaveEvent(let msg):
            return "Không thể lưu sự kiện vào Lịch (\(msg))"
        }
    }
}

struct SiriPlusContact {
    let name: String
    let phone: String?
    let mail: String?
}

enum SiriPlusFunctions {

    // MARK: - Original 6 Device Tools

    static func openMaps(destination: String) {
        guard let encoded = destination.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "http://maps.apple.com/?q=\(encoded)") else {
            NSLog("[SiriPlus] Invalid URL")
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    static func getSystemInfo() -> String {
        var result = ""
        let work = {
            let device = UIDevice.current
            device.isBatteryMonitoringEnabled = true
            let batteryPercent = Int(max(0, device.batteryLevel) * 100)
            let stateText: String
            switch device.batteryState {
            case .unplugged:
                stateText = "Đang dùng pin"
            case .charging:
                stateText = "Đang sạc"
            case .full:
                stateText = "Pin đầy"
            default:
                stateText = "Không xác định"
            }
            result = "Mức pin: \(batteryPercent)%\nTrạng thái pin: \(stateText)\nThiết bị: \(device.model)\nHệ điều hành: \(device.systemName) \(device.systemVersion)"
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
        return result
    }

    static func sendMail(mail: String, subject: String, content: String) {
        guard let encodedMail = mail.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedContent = content.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "mailto:\(encodedMail)?subject=\(encodedSubject)&body=\(encodedContent)") else {
            NSLog("[SiriPlus] Invalid URL")
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    static func call(phone: String) {
        let digits = phone.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        guard !digits.isEmpty, let url = URL(string: "tel://\(digits)") else {
            NSLog("[SiriPlus] Invalid URL")
            return
        }
        DispatchQueue.main.async {
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
    }

    static func getContacts(name: String) -> String {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var matched: [SiriPlusContact] = []
        let query = normalizeSearchText(name)

        do {
            try store.enumerateContacts(with: request) { contact, _ in
                let fullName = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fullName.isEmpty else { return }

                let normFull = normalizeSearchText(fullName)
                let parts = normFull.split(separator: " ").map(String.init)
                let firstWord = parts.first ?? normFull
                let lastWord = parts.last ?? normFull

                let scoreFull = jaroWinkler(query, normFull)
                let scoreFirst = jaroWinkler(query, firstWord)
                let scoreLast = jaroWinkler(query, lastWord)

                if scoreFull > 0.85 || scoreFirst > 0.85 || scoreLast > 0.85 || normFull.contains(query) {
                    let phone = contact.phoneNumbers.first?.value.stringValue
                    let mail = contact.emailAddresses.first?.value as String?
                    matched.append(SiriPlusContact(name: fullName, phone: phone, mail: mail))
                }
            }
        } catch {
            NSLog("[SiriPlus] Unable to fetch contacts")
            return "Không thể truy cập Danh bạ."
        }

        if matched.isEmpty {
            return "Không tìm thấy liên hệ nào khớp với '\(name)'."
        }

        var output = ""
        for contact in matched {
            output += "\(contact.name): \(contact.phone ?? "không có SĐT") | \(contact.mail ?? "không có email")\n"
        }
        return output
    }

    static func addCalendarEntry(title: String, startDate: Date, endDate: Date) throws {
        let store = EKEventStore()
        var grantedAccess = false
        var accessError: Error?

        let semaphore = DispatchSemaphore(value: 0)
        store.requestAccess(to: .event) { granted, error in
            grantedAccess = granted
            accessError = error
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 30.0)

        guard grantedAccess else {
            throw CalendarError.accessDenied(accessError?.localizedDescription ?? "permission not granted")
        }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = startDate
        event.endDate = endDate
        event.notes = "added by SiriPlus"
        event.calendar = store.defaultCalendarForNewEvents

        do {
            try store.save(event, span: .thisEvent)
        } catch {
            throw CalendarError.failedToSaveEvent(error.localizedDescription)
        }
    }

    // MARK: - v4.6 Vietnamese System & Third-Party App Aliases + Reliable Launcher

    private static let vietnameseAppAliases: [String: (bundleID: String, displayName: String)] = [
        "cai dat": ("com.apple.Preferences", "Cài đặt"),
        "thiet lap": ("com.apple.Preferences", "Cài đặt"),
        "settings": ("com.apple.Preferences", "Cài đặt"),
        "anh": ("com.apple.mobileslideshow", "Ảnh"),
        "hinh anh": ("com.apple.mobileslideshow", "Ảnh"),
        "thu vien anh": ("com.apple.mobileslideshow", "Ảnh"),
        "thu vien": ("com.apple.mobileslideshow", "Ảnh"),
        "album anh": ("com.apple.mobileslideshow", "Ảnh"),
        "album": ("com.apple.mobileslideshow", "Ảnh"),
        "bo suu tap": ("com.apple.mobileslideshow", "Ảnh"),
        "photos": ("com.apple.mobileslideshow", "Ảnh"),
        "photo": ("com.apple.mobileslideshow", "Ảnh"),
        "gallery": ("com.apple.mobileslideshow", "Ảnh"),
        "ghi chu": ("com.apple.mobilenotes", "Ghi chú"),
        "notes": ("com.apple.mobilenotes", "Ghi chú"),
        "loi nhac": ("com.apple.reminders", "Lời nhắc"),
        "nhac nho": ("com.apple.reminders", "Lời nhắc"),
        "reminders": ("com.apple.reminders", "Lời nhắc"),
        "ghi am": ("com.apple.VoiceMemos", "Ghi âm"),
        "voice memos": ("com.apple.VoiceMemos", "Ghi âm"),
        "tin nhan": ("com.apple.MobileSMS", "Tin nhắn"),
        "sms": ("com.apple.MobileSMS", "Tin nhắn"),
        "imessage": ("com.apple.MobileSMS", "Tin nhắn"),
        "messages": ("com.apple.MobileSMS", "Tin nhắn"),
        "dien thoai": ("com.apple.mobilephone", "Điện thoại"),
        "phone": ("com.apple.mobilephone", "Điện thoại"),
        "facetime": ("com.apple.facetime", "FaceTime"),
        "may anh": ("com.apple.camera", "Camera"),
        "chup anh": ("com.apple.camera", "Camera"),
        "camera": ("com.apple.camera", "Camera"),
        "dong ho": ("com.apple.mobiletimer", "Đồng hồ"),
        "bao thuc": ("com.apple.mobiletimer", "Đồng hồ"),
        "bam gio": ("com.apple.mobiletimer", "Đồng hồ"),
        "clock": ("com.apple.mobiletimer", "Đồng hồ"),
        "lich": ("com.apple.mobilecal", "Lịch"),
        "calendar": ("com.apple.mobilecal", "Lịch"),
        "ban do": ("com.apple.Maps", "Bản đồ"),
        "maps": ("com.apple.Maps", "Bản đồ"),
        "tep": ("com.apple.DocumentsApp", "Tệp"),
        "quan ly tep": ("com.apple.DocumentsApp", "Tệp"),
        "files": ("com.apple.DocumentsApp", "Tệp"),
        "nhac": ("com.apple.Music", "Nhạc"),
        "am nhac": ("com.apple.Music", "Nhạc"),
        "apple music": ("com.apple.Music", "Nhạc"),
        "music": ("com.apple.Music", "Nhạc"),
        "may tinh": ("com.apple.calculator", "Máy tính"),
        "calculator": ("com.apple.calculator", "Máy tính"),
        "thoi tiet": ("com.apple.weather", "Thời tiết"),
        "weather": ("com.apple.weather", "Thời tiết"),
        "trinh duyet": ("com.apple.mobilesafari", "Safari"),
        "safari": ("com.apple.mobilesafari", "Safari"),
        "sa fa ri": ("com.apple.mobilesafari", "Safari"),
        "app store": ("com.apple.AppStore", "App Store"),
        "cua hang ung dung": ("com.apple.AppStore", "App Store"),
        "cua hang": ("com.apple.AppStore", "App Store"),
        "mail": ("com.apple.mobilemail", "Mail"),
        "thu": ("com.apple.mobilemail", "Mail"),
        "email": ("com.apple.mobilemail", "Mail"),
        "danh ba": ("com.apple.MobileAddressBook", "Danh bạ"),
        "contacts": ("com.apple.MobileAddressBook", "Danh bạ"),
        "suc khoe": ("com.apple.Health", "Sức khỏe"),
        "health": ("com.apple.Health", "Sức khỏe"),
        "vi": ("com.apple.Passbook", "Ví"),
        "wallet": ("com.apple.Passbook", "Ví"),
        "phim tat": ("com.apple.shortcuts", "Phím tắt"),
        "shortcuts": ("com.apple.shortcuts", "Phím tắt"),
        "dich": ("com.apple.Translate", "Dịch"),
        "dich thuat": ("com.apple.Translate", "Dịch"),
        "translate": ("com.apple.Translate", "Dịch"),
        "la ban": ("com.apple.compass", "La bàn"),
        "compass": ("com.apple.compass", "La bàn"),
        "sach": ("com.apple.iBooks", "Sách"),
        "books": ("com.apple.iBooks", "Sách"),
        "tim": ("com.apple.findmy", "Tìm"),
        "find my": ("com.apple.findmy", "Tìm"),
        "nha": ("com.apple.Home", "Nhà"),
        "home": ("com.apple.Home", "Nhà"),
        "chung khoan": ("com.apple.stocks", "Chứng khoán"),
        "stocks": ("com.apple.stocks", "Chứng khoán"),
        "meo": ("com.apple.tips", "Mẹo"),
        "tips": ("com.apple.tips", "Mẹo"),
        "podcast": ("com.apple.podcasts", "Podcasts"),
        "podcasts": ("com.apple.podcasts", "Podcasts")
    ]

    // Maps Vietnamese STT phonetic mishearings of popular apps to canonical search names
    private static let phoneticAppCanonical: [String: String] = [
        "you tube": "youtube",
        "du tup": "youtube",
        "iu tup": "youtube",
        "diu tup": "youtube",
        "yu tup": "youtube",
        "u tup": "youtube",
        "du tube": "youtube",
        "iu tube": "youtube",
        "yo tube": "youtube",
        "ytb": "youtube",
        "gia lo": "zalo",
        "da lo": "zalo",
        "xa lo": "zalo",
        "ra lo": "zalo",
        "za lo": "zalo",
        "phay buc": "facebook",
        "phe buc": "facebook",
        "fay buc": "facebook",
        "face book": "facebook",
        "fb": "facebook",
        "me sen go": "messenger",
        "me sen gio": "messenger",
        "mes": "messenger",
        "tic toc": "tiktok",
        "tich toc": "tiktok",
        "tik tok": "tiktok",
        "in sta": "instagram",
        "in sta gram": "instagram",
        "ig": "instagram",
        "so po ti phai": "spotify",
        "gmaps": "google maps",
        "google map": "google maps",
        "te le gram": "telegram",
        "tele": "telegram",
        "gio meo": "gmail",
        "g mail": "gmail",
        "co rom": "chrome",
        "chorm": "chrome",
        "so pi": "shopee",
        "shop pe": "shopee",
        "cap cat": "capcut",
        "si leo": "sileo",
        "xi leo": "sileo",
        "phiu gia": "filza",
        "phin gia": "filza",
        "phiu da": "filza",
        "de bra": "zebra",
        "net flix": "netflix",
        "dis cord": "discord",
        "chat gpt": "chatgpt"
    ]

    private static func cleanAppTargetQuery(_ rawName: String) -> String {
        var q = normalizeSearchText(rawName)
            .replacingOccurrences(of: "[?!.,;:\"'()]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let removableTrailing = [
            " giup toi", " giup minh", " cho toi", " cho minh", " dum toi", " dum minh",
            " ho toi", " ho minh", " len", " ra", " di", " nhe", " nha", " nao", " ngay", " luon", " voi", " a"
        ]
        var changed = true
        while changed {
            changed = false
            if vietnameseAppAliases[q] != nil { break }
            for s in removableTrailing where q.hasSuffix(s) {
                let candidate = String(q.dropLast(s.count)).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty {
                    q = candidate
                    changed = true
                    break
                }
            }
        }

        let removableLeading = [
            "ung dung ", "phan mem ", "chuong trinh ", "app ", "cai app ", "cai ung dung "
        ]
        changed = true
        while changed {
            changed = false
            if vietnameseAppAliases[q] != nil { break }
            for p in removableLeading where q.hasPrefix(p) {
                let candidate = String(q.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty {
                    q = candidate
                    changed = true
                    break
                }
            }
        }
        return q
    }

    static func resolveAppCandidate(named rawName: String) -> (bundleID: String, displayName: String)? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let cleaned = cleanAppTargetQuery(trimmed)
        guard !cleaned.isEmpty else { return nil }
        let query = phoneticAppCanonical[cleaned] ?? cleaned

        // 1. Direct Apple system Vietnamese/English alias
        if let alias = vietnameseAppAliases[query] {
            return (alias.bundleID, alias.displayName)
        }

        // 2. Search all installed apps via LSApplicationWorkspace
        let apps = ObjCBridge.installedApplications()
        var bestBundleID: String?
        var bestDisplayName: String = trimmed
        var bestScore: Double = 0.0

        for app in apps {
            guard let bundleID = app["bundleID"], let displayName = app["name"] else { continue }
            let normName = normalizeSearchText(displayName)
            let normBundle = normalizeSearchText(bundleID)
            let bundleTail = normBundle.split(separator: ".").last.map(String.init) ?? normBundle

            if normName == query || normBundle == query || bundleTail == query {
                return (bundleID, displayName)
            }

            var score = max(jaroWinkler(query, normName), jaroWinkler(query, bundleTail))
            if normName.contains(query) && query.count >= 2 {
                score = max(score, 0.93)
            } else if query.contains(normName) && normName.count >= 4 && query.count <= normName.count + 5 {
                score = max(score, 0.91)
            } else if bundleTail.contains(query) && query.count >= 3 {
                score = max(score, 0.88)
            }

            if score > bestScore {
                bestScore = score
                bestBundleID = bundleID
                bestDisplayName = displayName
            }
        }

        guard let targetBundleID = bestBundleID, bestScore >= 0.76 else {
            return nil
        }
        return (targetBundleID, bestDisplayName)
    }

    static func openApp(named rawName: String) -> (opened: Bool, message: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "Chưa có tên ứng dụng cần mở.")
        }

        guard let match = resolveAppCandidate(named: trimmed) else {
            return (false, "Không tìm thấy ứng dụng '\(trimmed)' trên iPhone.")
        }

        SiriPlusOverlayManager.shared.dismissPanelIfOpen()
        var opened = false
        let launch = { opened = ObjCBridge.openApplication(withBundleID: match.bundleID) }
        if Thread.isMainThread { launch() } else { DispatchQueue.main.sync(execute: launch) }

        if opened {
            return (true, "Đã mở \(match.displayName) cho bạn.")
        } else {
            return (false, "Không thể mở \(match.displayName) (\(match.bundleID)).")
        }
    }

    // MARK: - v3.3 Pure-Swift PCM WAV Speech Enhancer (High-Pass + Silence Trim + Peak Normalization)

    static func enhanceSpeechWAV(_ wavData: Data) -> Data? {
        guard wavData.count > 44 else { return nil }
        // Locate PCM 'data' chunk dynamically (iOS AVAudioRecorder may insert a 'FLLR' padding chunk before 'data')
        var offset = 12
        var dataStart = -1
        var dataLength = 0
        var sampleRate: UInt32 = 16000

        func readU32LE(_ at: Int) -> UInt32 {
            let b0 = UInt32(wavData[at])
            let b1 = UInt32(wavData[at + 1]) << 8
            let b2 = UInt32(wavData[at + 2]) << 16
            let b3 = UInt32(wavData[at + 3]) << 24
            return b0 | b1 | b2 | b3
        }

        while offset + 8 <= wavData.count {
            let chunkID = String(data: wavData.subdata(in: offset..<(offset + 4)), encoding: .ascii) ?? ""
            let chunkSize = Int(readU32LE(offset + 4))
            let payloadStart = offset + 8
            if chunkID == "fmt " && payloadStart + 8 <= wavData.count {
                sampleRate = readU32LE(payloadStart + 4)
            } else if chunkID == "data" {
                dataStart = payloadStart
                dataLength = min(chunkSize, wavData.count - payloadStart)
                break
            }
            let step = 8 + chunkSize + (chunkSize % 2)
            if step <= 8 { break }
            offset += step
        }

        guard dataStart >= 0, dataLength >= 1600 else { return wavData }
        let sampleCount = dataLength / 2
        var samples = [Float](repeating: 0, count: sampleCount)

        wavData.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            // 1-pole high-pass filter (~80Hz) removes DC offset, wind rumble, and tap thump
            var prevIn: Float = 0
            var prevOut: Float = 0
            let alpha: Float = 0.968
            for i in 0..<sampleCount {
                let p = dataStart + i * 2
                let u16 = UInt16(bytes[p]) | (UInt16(bytes[p + 1]) << 8)
                let x = Float(Int16(bitPattern: u16)) / 32768.0
                let y = alpha * (prevOut + x - prevIn)
                prevIn = x
                prevOut = y
                samples[i] = y
            }
        }

        // Skip first 75ms button-tap transient if recording is longer than 400ms
        let sr = max(8000, Int(sampleRate))
        let skipHead = (sampleCount > (sr * 2) / 5) ? min(sampleCount / 6, (sr * 75) / 1000) : 0
        let frameSize = max(160, sr / 50) // 20ms frame
        let totalFrames = (sampleCount - skipHead) / frameSize
        guard totalFrames > 0 else { return wavData }

        var frameRMS = [Float](repeating: 0, count: totalFrames)
        var maxRMS: Float = 0
        for f in 0..<totalFrames {
            let start = skipHead + f * frameSize
            var sumSq: Float = 0
            for j in start..<(start + frameSize) {
                let s = samples[j]
                sumSq += s * s
            }
            let r = sqrt(sumSq / Float(frameSize))
            frameRMS[f] = r
            if r > maxRMS { maxRMS = r }
        }

        // Reject pure silence / microphone noise floor so Whisper never hallucinates random sentences
        if maxRMS < 0.0040 {
            return nil
        }

        // Trim leading/trailing silence while keeping 180ms generous speech padding (preserves initial/final consonants)
        let threshold = max(0.0035, maxRMS * 0.12)
        var firstActive = 0
        while firstActive < totalFrames && frameRMS[firstActive] < threshold { firstActive += 1 }
        var lastActive = totalFrames - 1
        while lastActive > firstActive && frameRMS[lastActive] < threshold { lastActive -= 1 }

        let padFrames = 9 // 180ms
        let startFrame = max(0, firstActive - padFrames)
        let endFrame = min(totalFrames - 1, lastActive + padFrames)
        let trimStart = skipHead + startFrame * frameSize
        let trimEnd = min(sampleCount, skipHead + (endFrame + 1) * frameSize)
        guard trimEnd - trimStart >= sr / 5 else { return nil }

        // RMS-based gain normalization: target active speech RMS = 0.16 (-16 dBFS), immune to stray finger-tap spikes!
        var activeRMSSum: Float = 0
        var activeFrameCount = 0
        for f in firstActive...lastActive where frameRMS[f] >= threshold {
            activeRMSSum += frameRMS[f]
            activeFrameCount += 1
        }
        let meanActiveRMS = activeFrameCount > 0 ? (activeRMSSum / Float(activeFrameCount)) : maxRMS
        let gain: Float = (meanActiveRMS > 0.001) ? min(12.0, max(1.0, 0.16 / meanActiveRMS)) : 1.0

        let outCount = trimEnd - trimStart
        let pcmBytes = outCount * 2
        var out = Data(capacity: 44 + pcmBytes)
        func putLE<T: FixedWidthInteger>(_ v: T) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        out.append(Data("RIFF".utf8))
        putLE(UInt32(36 + pcmBytes))
        out.append(Data("WAVE".utf8))
        out.append(Data("fmt ".utf8))
        putLE(UInt32(16))
        putLE(UInt16(1))
        putLE(UInt16(1))
        putLE(UInt32(sr))
        putLE(UInt32(sr * 2))
        putLE(UInt16(2))
        putLE(UInt16(16))
        out.append(Data("data".utf8))
        putLE(UInt32(pcmBytes))

        for i in trimStart..<trimEnd {
            // Soft tanh limiter prevents harsh digital clipping on loud plosives
            let boosted = samples[i] * gain
            let limited = abs(boosted) > 0.92 ? tanh(boosted) : boosted
            let clamped = max(-1.0, min(1.0, limited))
            putLE(Int16(clamped * 32767.0))
        }
        return out
    }

    // MARK: - v4.0 Vietnamese STT Post-Correction & Deterministic Intent Router

    static func correctVietnameseSTTQuirks(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let fixes: [(String, String)] = [
            ("(?i)thời\\s+hóa\\s+biểu", "thời khóa biểu"),
            ("(?i)thời\\s+khoa\\s+biểu", "thời khóa biểu"),
            ("(?i)thời\\s+khóa\\s+biếu", "thời khóa biểu"),
            ("(?i)tờ\\s+ca\\s+bê", "thời khóa biểu"),
            ("(?i)\\bdu\\s*túp\\b", "YouTube"),
            ("(?i)\\biu\\s*túp\\b", "YouTube"),
            ("(?i)\\bdiu\\s*túp\\b", "YouTube"),
            ("(?i)\\bgia\\s*lô\\b", "Zalo"),
            ("(?i)\\bphây\\s*búc\\b", "Facebook"),
            ("(?i)\\btích\\s*tóc\\b", "TikTok")
        ]
        for (pattern, replacement) in fixes {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let ns = s as NSString
                s = regex.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum DirectVietnameseIntent {
        case openApp(bundleID: String, displayName: String)
        case weather(city: String?, detailed: Bool)
        case webSearch(query: String)
        case readLatestPhoto(question: String)
        case personalDocument(SavedDocumentItem)
    }

    static func detectDirectIntent(from rawPrompt: String, settings: Settings) -> DirectVietnameseIntent? {
        let norm = normalizeSearchText(rawPrompt)
            .replacingOccurrences(of: "[?!.,;:\"'()]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !norm.isEmpty else { return nil }

        // 1. Direct Open-App intent (flexible matching for polite prefixes/suffixes; blocks photo/file reading & how-to questions)
        if settings.openAppAllowed {
            let nonAppCues = [
                "doc anh", "phan tich anh", "anh moi nhat", "xem anh moi", "chup man hinh",
                "mo file ", "doc file", "doc tep", "bai hat ", "mo nhac cua", "video ", ".txt", ".pdf", ".docx",
                "lam sao", "cach ", "tai sao", "vi sao", "o dau", "nhu the nao", "bi xoa", "bi loi", "khong mo duoc"
            ]
            let isSpecificFileOpen = norm.contains("mo tep ") && norm != "mo tep" && !norm.hasPrefix("mo ung dung tep") && !norm.hasPrefix("mo app tep")
            let isLikelyReadingOrMedia = isSpecificFileOpen || nonAppCues.contains(where: { norm.contains($0) })
            let wordCount = norm.split(separator: " ").count
            if !isLikelyReadingOrMedia && wordCount <= 10 {
                let pattern = "(?:^|\\b)(?:mo|mor|bat|vao|khoi dong|chay)\\s+(.+)$"
                if let regex = try? NSRegularExpression(pattern: pattern, options: []),
                   let m = regex.firstMatch(in: norm, options: [], range: NSRange(location: 0, length: (norm as NSString).length)),
                   m.numberOfRanges > 1 {
                    let rawTail = (norm as NSString).substring(with: m.range(at: 1))
                    let cleanedTarget = cleanAppTargetQuery(rawTail)
                    if !cleanedTarget.isEmpty && cleanedTarget.split(separator: " ").count <= 4 {
                        if let match = resolveAppCandidate(named: cleanedTarget) {
                            return .openApp(bundleID: match.bundleID, displayName: match.displayName)
                        }
                    }
                }
            }
        }

        // 2. Direct Weather / Detailed Weather intent (runs BEFORE personal docs so weather is always live!)
        if settings.weatherAllowed {
            let weatherTriggers = [
                "nhiet do", "thoi tiet", "bao nhieu do", "may do",
                "du bao thoi tiet", "troi co mua", "hom nay co mua", "ngay mai co mua",
                "troi nong khong", "troi lanh khong", "chi so uv", "do am hom nay"
            ]
            if weatherTriggers.contains(where: { norm.contains($0) }) {
                let detailCues = [
                    "chi tiet", "cu the", "day du", "theo gio", "tung gio", "buoi sang", "buoi trua",
                    "buoi chieu", "buoi toi", "sang trua chieu toi", "uv", "do am", "ap suat",
                    "tuan nay", "may ngay toi", "nhung ngay toi", "3 ngay", "nhieu ngay", "mat troi"
                ]
                let isDetailed = detailCues.contains(where: { norm.contains($0) })
                let city = extractCityFromWeatherQuery(rawPrompt)
                return .weather(city: city, detailed: isDetailed)
            }
        }

        // 3. Explicit Google / Web Search intent ("tra google...", "tìm trên google...", "tìm kiếm trên mạng...")
        if settings.webSearchAllowed {
            let searchPrefixes = [
                "tra cuu google ", "tra google ", "tim tren google ", "tim kiem tren google ",
                "tim kiem google ", "search google ", "hoi google ", "tra cuu tren mang ",
                "tim tren mang ", "tra mang ", "google "
            ]
            for sp in searchPrefixes {
                if let range = norm.range(of: sp) {
                    let q = String(norm[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if q.count >= 2 {
                        return .webSearch(query: rawPrompt)
                    }
                }
            }
        }

        // 4. Explicit Read Latest Photo intent
        if settings.readPhotosAllowed {
            let latestPhotoCues = ["doc anh moi nhat", "xem anh moi nhat", "phan tich anh moi nhat", "anh chup man hinh moi nhat"]
            if latestPhotoCues.contains(where: { norm.contains($0) }) {
                return .readLatestPhoto(question: rawPrompt)
            }
        }

        // 5. Personal Brain Grounded Retrieval (always reloads fresh data; matches explicit AND implicit questions!)
        if settings.brainMemoryAllowed {
            if let matchedDoc = PersonalDataStore.shared.findDocument(matching: rawPrompt) {
                return .personalDocument(matchedDoc)
            }
        }

        return nil
    }

    private static func extractCityFromWeatherQuery(_ rawPrompt: String) -> String? {
        // Look for explicit Vietnamese location prepositions: "ở <City>", "tại <City>", "thành phố <City>"
        let pattern = "(?i)(?:\\b(?:ở|tại|thành phố|tp\\.?|tỉnh)\\s+)([\\p{L}\\s]{2,28})"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let ns = rawPrompt as NSString
        guard let match = regex.firstMatch(in: rawPrompt, options: [], range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        var candidate = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip trailing time/detail/question words from extracted place
        let stopRegex = try? NSRegularExpression(pattern: "(?i)\\b(hôm nay|ngày mai|hiện tại|bây giờ|lúc này|chi tiết|cụ thể|đầy đủ|theo giờ|hơn|là bao nhiêu|bao nhiêu|thế nào|như thế nào|ra sao|không|nhỉ|nhé|đi|ạ).*$", options: [])
        if let stopRegex = stopRegex {
            candidate = stopRegex.stringByReplacingMatches(in: candidate, options: [], range: NSRange(location: 0, length: (candidate as NSString).length), withTemplate: "")
        }
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let normCand = normalizeSearchText(candidate)
        let genericPlaces: Set<String> = ["day", "dau", "noi day", "cho nay", "vi tri nay", "vi tri hien tai", "khu vuc nay", "nha", "ngoai troi", "hien tai", "hom nay", "ngay mai"]
        if normCand.count < 2 || genericPlaces.contains(normCand) {
            return nil
        }
        return candidate
    }

    // MARK: - v4.6 Real-Time & Detailed Hourly Weather (Open-Meteo + IP Geolocation — 100% Free, Zero Key)

    static func getWeather(city rawCity: String?, detailed: Bool = false) -> String {
        let cityQuery = (rawCity ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var lat: Double?
        var lon: Double?
        var placeName = cityQuery

        if !cityQuery.isEmpty {
            if let encoded = cityQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=vi") {
                var req = URLRequest(url: url)
                req.timeoutInterval = 10
                let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                   let results = json["results"] as? [[String: Any]],
                   let first = results.first {
                    lat = first["latitude"] as? Double
                    lon = first["longitude"] as? Double
                    placeName = (first["name"] as? String) ?? cityQuery
                }
            }
        }

        // Fallback / auto-detect current location via IP geolocation (no CoreLocation TCC crash in SpringBoard)
        if lat == nil || lon == nil {
            if let url = URL(string: "https://ipwho.is/") {
                var req = URLRequest(url: url)
                req.timeoutInterval = 8
                let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                   (json["success"] as? Bool) != false,
                   let ilat = json["latitude"] as? Double,
                   let ilon = json["longitude"] as? Double {
                    lat = ilat
                    lon = ilon
                    let c = (json["city"] as? String) ?? ""
                    let reg = (json["region"] as? String) ?? ""
                    placeName = !c.isEmpty ? c : (!reg.isEmpty ? reg : "vị trí hiện tại")
                }
            }
        }

        if lat == nil || lon == nil {
            if let url = URL(string: "http://ip-api.com/json/?fields=status,city,regionName,lat,lon") {
                var req = URLRequest(url: url)
                req.timeoutInterval = 8
                let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                   (json["status"] as? String) == "success",
                   let ilat = json["lat"] as? Double,
                   let ilon = json["lon"] as? Double {
                    lat = ilat
                    lon = ilon
                    placeName = (json["city"] as? String) ?? (json["regionName"] as? String) ?? "vị trí hiện tại"
                }
            }
        }

        guard let finalLat = lat, let finalLon = lon else {
            return "Không thể xác định vị trí để lấy dữ liệu thời tiết."
        }

        let forecastURLStr = detailed
            ? "https://api.open-meteo.com/v1/forecast?latitude=\(finalLat)&longitude=\(finalLon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,cloud_cover,surface_pressure&hourly=temperature_2m,precipitation_probability,weather_code&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,uv_index_max,sunrise,sunset&timezone=auto&forecast_days=4"
            : "https://api.open-meteo.com/v1/forecast?latitude=\(finalLat)&longitude=\(finalLon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=2"
        guard let forecastURL = URL(string: forecastURLStr) else {
            return "URL thời tiết không hợp lệ."
        }

        var wReq = URLRequest(url: forecastURL)
        wReq.timeoutInterval = 10
        let (wData, _, wErr) = SiriPlusHTTP.session.synchronousDataTask(with: wReq)
        if let wErr = wErr {
            return "Lỗi lấy dữ liệu thời tiết: \(wErr.localizedDescription)"
        }
        guard let wData = wData,
              let json = try? JSONSerialization.jsonObject(with: wData, options: []) as? [String: Any],
              let current = json["current"] as? [String: Any] else {
            return "Không đọc được dữ liệu thời tiết hiện tại."
        }

        let temp = current["temperature_2m"] as? Double ?? 0
        let feels = current["apparent_temperature"] as? Double ?? temp
        let humidity = current["relative_humidity_2m"] as? Int ?? 0
        let wind = current["wind_speed_10m"] as? Double ?? 0
        let code = current["weather_code"] as? Int ?? 0
        let condition = vietnameseWeatherDescription(for: code)

        var lines: [String] = []
        if detailed {
            let clouds = current["cloud_cover"] as? Int
            let pressure = current["surface_pressure"] as? Double
            var nowLine = "Hiện tại tại \(placeName): \(String(format: "%.1f", temp))°C (cảm giác như \(String(format: "%.1f", feels))°C), \(condition), độ ẩm \(humidity)%, gió \(String(format: "%.1f", wind)) km/h"
            if let clouds = clouds { nowLine += ", mây che phủ \(clouds)%" }
            if let pressure = pressure { nowLine += ", áp suất \(String(format: "%.0f", pressure)) hPa" }
            lines.append(nowLine + ".")

            if let hourly = json["hourly"] as? [String: Any],
               let hTemps = hourly["temperature_2m"] as? [Double],
               let hRains = hourly["precipitation_probability"] as? [Int],
               let hCodes = hourly["weather_code"] as? [Int] {
                let slots: [(label: String, hourIdx: Int)] = [
                    ("Sáng (07h)", 7),
                    ("Trưa (12h)", 12),
                    ("Chiều (17h)", 17),
                    ("Tối (21h)", 21)
                ]
                var slotTexts: [String] = []
                for slot in slots where slot.hourIdx < hTemps.count && slot.hourIdx < hRains.count && slot.hourIdx < hCodes.count {
                    let t = String(format: "%.1f", hTemps[slot.hourIdx])
                    let r = hRains[slot.hourIdx]
                    let c = vietnameseWeatherDescription(for: hCodes[slot.hourIdx])
                    slotTexts.append("\(slot.label): \(t)°C, \(c), khả năng mưa \(r)%")
                }
                if !slotTexts.isEmpty {
                    lines.append("Chi tiết theo khung giờ hôm nay: " + slotTexts.joined(separator: "; ") + ".")
                }
            }

            if let daily = json["daily"] as? [String: Any],
               let maxArr = daily["temperature_2m_max"] as? [Double],
               let minArr = daily["temperature_2m_min"] as? [Double],
               let rainArr = daily["precipitation_probability_max"] as? [Int] {
                let uvArr = daily["uv_index_max"] as? [Double] ?? []
                let mmArr = daily["precipitation_sum"] as? [Double] ?? []
                let sunriseArr = daily["sunrise"] as? [String] ?? []
                let sunsetArr = daily["sunset"] as? [String] ?? []

                if !maxArr.isEmpty && !minArr.isEmpty {
                    var todayExtra = "Tổng quan hôm nay: thấp nhất \(String(format: "%.1f", minArr[0]))°C, cao nhất \(String(format: "%.1f", maxArr[0]))°C, khả năng mưa cao nhất \(rainArr.first ?? 0)%"
                    if let mm = mmArr.first { todayExtra += ", tổng lượng mưa dự kiến \(String(format: "%.1f", mm)) mm" }
                    if let uv = uvArr.first { todayExtra += ", chỉ số UV cao nhất \(String(format: "%.1f", uv))" }
                    if let sr = sunriseArr.first?.split(separator: "T").last,
                       let ss = sunsetArr.first?.split(separator: "T").last {
                        todayExtra += ", mặt trời mọc lúc \(sr) và lặn lúc \(ss)"
                    }
                    lines.append(todayExtra + ".")
                }

                let dayLabels = ["Ngày mai", "Ngày kia", "3 ngày tới"]
                var futureDays: [String] = []
                for idx in 1..<min(4, min(maxArr.count, minArr.count)) {
                    let lbl = dayLabels[idx - 1]
                    let r = idx < rainArr.count ? rainArr[idx] : 0
                    futureDays.append("\(lbl): \(String(format: "%.0f", minArr[idx]))–\(String(format: "%.0f", maxArr[idx]))°C, mưa \(r)%")
                }
                if !futureDays.isEmpty {
                    lines.append("Dự báo các ngày tới: " + futureDays.joined(separator: "; ") + ".")
                }
            }
            return lines.joined(separator: "\n")
        }

        var report = "Thời tiết hiện tại tại \(placeName): \(String(format: "%.1f", temp))°C (cảm giác như \(String(format: "%.1f", feels))°C), \(condition), độ ẩm \(humidity)%, gió \(String(format: "%.1f", wind)) km/h."

        if let daily = json["daily"] as? [String: Any],
           let maxArr = daily["temperature_2m_max"] as? [Double],
           let minArr = daily["temperature_2m_min"] as? [Double],
           let rainArr = daily["precipitation_probability_max"] as? [Int] {
            if !maxArr.isEmpty && !minArr.isEmpty {
                let rainToday = rainArr.first ?? 0
                report += " Hôm nay: thấp nhất \(String(format: "%.0f", minArr[0]))°C, cao nhất \(String(format: "%.0f", maxArr[0]))°C, khả năng mưa \(rainToday)%."
            }
            if maxArr.count > 1 && minArr.count > 1 {
                let rainTomorrow = rainArr.count > 1 ? rainArr[1] : 0
                report += " Ngày mai: \(String(format: "%.0f", minArr[1]))°C – \(String(format: "%.0f", maxArr[1]))°C, khả năng mưa \(rainTomorrow)%."
            }
        }
        return report
    }

    private static func vietnameseWeatherDescription(for wmoCode: Int) -> String {
        switch wmoCode {
        case 0: return "trời quang đãng"
        case 1, 2: return "ít mây"
        case 3: return "nhiều mây"
        case 45, 48: return "có sương mù"
        case 51, 53, 55, 56, 57: return "có mưa phùn"
        case 61, 63: return "có mưa vừa"
        case 65, 66, 67: return "mưa to"
        case 71...77: return "có tuyết rơi"
        case 80, 81, 82: return "có mưa rào"
        case 95, 96, 99: return "có dông sét"
        default: return "thời tiết ôn hòa"
        }
    }

    // MARK: - v4.6 Live 3-Tier Google Search (Gemini Google Search Grounding -> Google News VN RSS -> Wikipedia + DDG)

    static func webSearch(query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return "Chưa có từ khóa tìm kiếm."
        }

        // Tier 1: Real Live Google Search via Gemini Search Grounding (works even when main chat uses Groq!)
        let geminiKey = PreferenceManager.shared.preferences.apiKey(for: "Gemini")
        if !geminiKey.isEmpty {
            if let grounded = searchViaGeminiGoogleGrounding(query: trimmed, apiKey: geminiKey), !grounded.isEmpty {
                return "[Kết quả tìm kiếm trực tiếp trên Google]\n\(grounded)"
            }
        }

        var snippets: [String] = []

        // Tier 2: Official Google News Vietnam RSS (live Vietnamese news & current events, zero key, zero CAPTCHA)
        if let gnewsURL = URL(string: "https://news.google.com/rss/search?q=\(encoded)&hl=vi&gl=VN&ceid=VN:vi") {
            var req = URLRequest(url: gnewsURL)
            req.timeoutInterval = 8
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 15_8 like Mac OS X)", forHTTPHeaderField: "User-Agent")
            let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
            if let data = data, let xml = String(data: data, encoding: .utf8) {
                let items = parseGoogleNewsRSSItems(xml: xml, limit: 5)
                if !items.isEmpty {
                    snippets.append("Tin tức & kết quả Google mới nhất:\n" + items.joined(separator: "\n"))
                }
            }
        }

        // Tier 3a: DuckDuckGo Instant Answer
        if let ddgURL = URL(string: "https://api.duckduckgo.com/?q=\(encoded)&format=json&no_html=1&skip_disambig=1") {
            var req = URLRequest(url: ddgURL)
            req.timeoutInterval = 8
            let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                if let abstract = json["AbstractText"] as? String, !abstract.isEmpty {
                    snippets.append("Tóm tắt: \(abstract)")
                }
                if let answer = json["Answer"] as? String, !answer.isEmpty {
                    snippets.append("Kết quả: \(answer)")
                }
            }
        }

        // Tier 3b: Vietnamese Wikipedia Search
        if let wikiURL = URL(string: "https://vi.wikipedia.org/w/api.php?action=query&list=search&srsearch=\(encoded)&format=json&utf8=1&srlimit=3") {
            var req = URLRequest(url: wikiURL)
            req.timeoutInterval = 8
            req.setValue("SiriPlus/4.6", forHTTPHeaderField: "User-Agent")
            let (data, _, _) = SiriPlusHTTP.session.synchronousDataTask(with: req)
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
               let queryObj = json["query"] as? [String: Any],
               let results = queryObj["search"] as? [[String: Any]] {
                for item in results {
                    let title = item["title"] as? String ?? ""
                    let rawSnippet = (item["snippet"] as? String ?? "")
                        .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    if !title.isEmpty && !rawSnippet.isEmpty {
                        snippets.append("- Wikipedia (\(title)): \(rawSnippet)")
                    }
                }
            }
        }

        if snippets.isEmpty {
            return "Không tìm thấy kết quả trực tuyến cụ thể cho '\(trimmed)'."
        }
        return snippets.joined(separator: "\n")
    }

    private static func searchViaGeminiGoogleGrounding(query: String, apiKey: String) -> String? {
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        for model in ["gemini-2.5-flash-lite", "gemini-2.5-flash"] {
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(encodedKey)") else {
                continue
            }
            let body: [String: Any] = [
                "contents": [["parts": [["text": "Tra cứu Google và trả lời chính xác, cập nhật mới nhất bằng tiếng Việt (không dùng markdown ** hay #): \(query)"]]]],
                "tools": [["google_search": [:] as [String: Any]]],
                "generationConfig": [
                    "temperature": 0.2,
                    "maxOutputTokens": 650,
                    "thinkingConfig": ["thinkingBudget": 0]
                ]
            ]
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 14
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

            let (data, response, error) = SiriPlusHTTP.session.synchronousDataTask(with: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error != nil || code == 401 || code == 403 || code == 429 {
                return nil
            }
            guard code == 200,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                  let cands = json["candidates"] as? [[String: Any]],
                  let content = cands.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                continue
            }
            let text = parts.compactMap { p -> String? in
                if let isThought = p["thought"] as? Bool, isThought { return nil }
                return p["text"] as? String
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return text
            }
        }
        return nil
    }

    private static func parseGoogleNewsRSSItems(xml: String, limit: Int) -> [String] {
        guard let itemRegex = try? NSRegularExpression(pattern: "<item>(.*?)</item>", options: [.dotMatchesLineSeparators]),
              let titleRegex = try? NSRegularExpression(pattern: "<title>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</title>", options: [.dotMatchesLineSeparators]),
              let dateRegex = try? NSRegularExpression(pattern: "<pubDate>(.*?)</pubDate>", options: []) else {
            return []
        }
        let ns = xml as NSString
        let matches = itemRegex.matches(in: xml, options: [], range: NSRange(location: 0, length: ns.length))
        var results: [String] = []
        for m in matches.prefix(limit) {
            let block = ns.substring(with: m.range(at: 1))
            let bns = block as NSString
            guard let tm = titleRegex.firstMatch(in: block, options: [], range: NSRange(location: 0, length: bns.length)) else { continue }
            let rawTitle = bns.substring(with: tm.range(at: 1))
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var dateTag = ""
            if let dm = dateRegex.firstMatch(in: block, options: [], range: NSRange(location: 0, length: bns.length)) {
                dateTag = " (\(bns.substring(with: dm.range(at: 1))))"
            }
            if !rawTitle.isEmpty {
                results.append("- \(rawTitle)\(dateTag)")
            }
        }
        return results
    }

    // MARK: - v2.0 Photos & Image Preparation (Zero TCC Crash)

    static func prepareImageJPEG(_ image: UIImage, maxDimension: CGFloat = 1280) -> Data? {
        let size = image.size
        guard size.width > 0 && size.height > 0 else { return nil }
        let longest = max(size.width, size.height)
        let targetImage: UIImage
        if longest > maxDimension {
            let scale = maxDimension / longest
            let newSize = CGSize(width: round(size.width * scale), height: round(size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: newSize)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        return targetImage.jpegData(compressionQuality: 0.75)
    }

    static func latestPhotoJPEGData(maxDimension: CGFloat = 1280) -> (data: Data, filename: String)? {
        let fm = FileManager.default
        let dcimURL = URL(fileURLWithPath: "/var/mobile/Media/DCIM")
        let validExts: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]
        let resourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey, .isRegularFileKey]

        guard let enumerator = fm.enumerator(
            at: dcimURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var newestURL: URL?
        var newestDate: Date = .distantPast

        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            guard validExts.contains(ext) else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true else { continue }
            let date = values.contentModificationDate ?? values.creationDate ?? .distantPast
            if date > newestDate {
                newestDate = date
                newestURL = fileURL
            }
        }

        guard let photoURL = newestURL,
              let image = UIImage(contentsOfFile: photoURL.path),
              let jpeg = prepareImageJPEG(image, maxDimension: maxDimension) else {
            return nil
        }
        return (jpeg, photoURL.lastPathComponent)
    }

    // MARK: - v2.0 File & PDF Reader

    private static let searchableFileDirs: [String] = [
        "/var/mobile/Documents",
        "/var/mobile/Downloads",
        "/var/mobile/Media/Downloads",
        "/var/mobile/Library/Mobile Documents/com~apple~CloudDocs"
    ]

    static func listUserFiles(query: String? = nil, limit: Int = 25) -> String {
        let fm = FileManager.default
        let normQuery = normalizeSearchText(query ?? "")
        let resourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]

        var found: [(url: URL, date: Date, size: Int)] = []
        for dir in searchableFileDirs {
            guard fm.fileExists(atPath: dir) else { continue }
            let baseURL = URL(fileURLWithPath: dir)
            guard let enumerator = fm.enumerator(
                at: baseURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                let relDepth = fileURL.pathComponents.count - baseURL.pathComponents.count
                if relDepth > 3 {
                    enumerator.skipDescendants()
                    continue
                }
                guard let vals = try? fileURL.resourceValues(forKeys: resourceKeys),
                      vals.isRegularFile == true else { continue }
                if !normQuery.isEmpty {
                    let normName = normalizeSearchText(fileURL.lastPathComponent)
                    if !normName.contains(normQuery) && jaroWinkler(normQuery, normName) < 0.72 {
                        continue
                    }
                }
                found.append((fileURL, vals.contentModificationDate ?? .distantPast, vals.fileSize ?? 0))
            }
        }

        found.sort { $0.date > $1.date }
        let top = found.prefix(limit)
        if top.isEmpty {
            return normQuery.isEmpty
                ? "Không tìm thấy tệp nào trong Documents, Downloads hoặc iCloud Drive."
                : "Không tìm thấy tệp nào khớp với '\(query ?? "")'."
        }

        var lines: [String] = []
        for item in top {
            let kb = max(1, item.size / 1024)
            let parent = item.url.deletingLastPathComponent().lastPathComponent
            lines.append("- \(item.url.lastPathComponent) (\(kb) KB, thư mục \(parent))")
        }
        return lines.joined(separator: "\n")
    }

    static func readFileContent(at url: URL, maxChars: Int = 14000) -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url) else {
                return "Không thể mở file PDF '\(url.lastPathComponent)'."
            }
            var extracted = ""
            let pageCount = pdf.pageCount
            for i in 0..<pageCount {
                if let pageText = pdf.page(at: i)?.string, !pageText.isEmpty {
                    extracted += "--- Trang \(i + 1) ---\n\(pageText)\n"
                }
                if extracted.count >= maxChars {
                    break
                }
            }
            let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "File PDF '\(url.lastPathComponent)' (\(pageCount) trang) là PDF dạng ảnh scan không có lớp văn bản."
            }
            if trimmed.count > maxChars {
                return String(trimmed.prefix(maxChars)) + "\n...[Đã rút gọn bớt do file dài]..."
            }
            return trimmed
        }

        // Cap raw file read size to prevent SpringBoard OOM crashes on huge binary/video files
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if fileSize > 10_000_000 {
            return "Tệp '\(url.lastPathComponent)' quá lớn (\(fileSize / 1_048_576) MB), không thể đọc trực tiếp dạng văn bản."
        }

        guard let data = try? Data(contentsOf: url) else {
            return "Không thể đọc tệp '\(url.lastPathComponent)'."
        }
        if data.isEmpty {
            return "Tệp '\(url.lastPathComponent)' đang trống."
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            if utf8.count > maxChars {
                return String(utf8.prefix(maxChars)) + "\n...[Đã rút gọn bớt do file dài]..."
            }
            return utf8
        }
        if let latin = String(data: data, encoding: .isoLatin1) {
            let safe = latin.count > maxChars ? String(latin.prefix(maxChars)) + "\n...[Đã rút gọn]..." : latin
            return safe
        }
        return "Tệp '\(url.lastPathComponent)' là định dạng nhị phân (\(data.count) bytes) không thể đọc dạng văn bản thuần."
    }

    static func findAndReadFile(named rawInput: String) -> String {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default

        // Direct path inside /var/mobile or /tmp (resolve symlinks & '..' to prevent traversal outside sandbox)
        if trimmed.hasPrefix("/") {
            let stdPath = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().standardizedFileURL.path
            if (stdPath.hasPrefix("/var/mobile/") || stdPath.hasPrefix("/tmp/")) && fm.fileExists(atPath: stdPath) {
                return readFileContent(at: URL(fileURLWithPath: stdPath))
            }
        }

        let normQuery = normalizeSearchText(trimmed)
        var bestURL: URL?
        var bestScore: Double = 0.0

        for dir in searchableFileDirs {
            guard fm.fileExists(atPath: dir) else { continue }
            let baseURL = URL(fileURLWithPath: dir)
            guard let enumerator = fm.enumerator(
                at: baseURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                let relDepth = fileURL.pathComponents.count - baseURL.pathComponents.count
                if relDepth > 3 {
                    enumerator.skipDescendants()
                    continue
                }
                let name = normalizeSearchText(fileURL.lastPathComponent)
                let stem = normalizeSearchText(fileURL.deletingPathExtension().lastPathComponent)
                if name == normQuery || stem == normQuery {
                    bestURL = fileURL
                    bestScore = 1.0
                    break
                }
                var score = max(jaroWinkler(normQuery, name), jaroWinkler(normQuery, stem))
                if name.contains(normQuery) && normQuery.count >= 2 {
                    score = max(score, 0.90)
                }
                if score > bestScore {
                    bestScore = score
                    bestURL = fileURL
                }
            }
            if bestScore >= 1.0 { break }
        }

        guard let targetURL = bestURL, bestScore >= 0.70 else {
            return "Không tìm thấy tệp '\(trimmed)' trong Documents, Downloads hoặc iCloud Drive."
        }
        return "Nội dung tệp '\(targetURL.lastPathComponent)':\n" + readFileContent(at: targetURL)
    }

    // MARK: - String Normalization & Jaro-Winkler

    static func normalizeSearchText(_ text: String) -> String {
        return text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Jaro-Winkler similarity (prefix scale = 0.1, max prefix = 4 when Jaro > 0.7)
    static func jaroWinkler(_ s1: String, _ s2: String) -> Double {
        if s1 == s2 { return 1.0 }
        let a = Array(s1)
        let b = Array(s2)
        if a.isEmpty || b.isEmpty { return 0.0 }

        let matchDistance = max(0, max(a.count, b.count) / 2 - 1)
        var aMatches = Array(repeating: false, count: a.count)
        var bMatches = Array(repeating: false, count: b.count)

        var matches = 0
        for i in 0..<a.count {
            let start = max(0, i - matchDistance)
            let end = min(i + matchDistance + 1, b.count)
            guard start < end else { continue }
            for j in start..<end {
                if bMatches[j] || a[i] != b[j] { continue }
                aMatches[i] = true
                bMatches[j] = true
                matches += 1
                break
            }
        }

        if matches == 0 { return 0.0 }

        var transpositions = 0
        var k = 0
        for i in 0..<a.count where aMatches[i] {
            while !bMatches[k] { k += 1 }
            if a[i] != b[k] { transpositions += 1 }
            k += 1
        }

        let m = Double(matches)
        let jaro = (m / Double(a.count) + m / Double(b.count) + (m - Double(transpositions) / 2.0) / m) / 3.0
        guard jaro > 0.7 else { return jaro }

        var prefix = 0
        let maxPrefix = min(4, min(a.count, b.count))
        while prefix < maxPrefix && a[prefix] == b[prefix] {
            prefix += 1
        }
        return jaro + Double(prefix) * 0.1 * (1.0 - jaro)
    }
}
