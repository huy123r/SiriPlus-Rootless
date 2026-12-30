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
            return "CalendarError: Access denied (\(msg))"
        case .failedToSaveEvent(let msg):
            return "CalendarError: Failed to save event (\(msg))"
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
                stateText = "Unplugged"
            case .charging:
                stateText = "Charging"
            case .full:
                stateText = "Full"
            default:
                stateText = "Unknown"
            }
            result = "Battery Level: \(batteryPercent)%\nBattery State: \(stateText)\nModel: \(device.model)\nSystem Name: \(device.systemName)\nSystem Version: \(device.systemVersion)"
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
            return "Unable to fetch contacts."
        }

        if matched.isEmpty {
            return "No matching contacts found for \(name)."
        }

        var output = ""
        for contact in matched {
            output += "\(contact.name): \(contact.phone ?? "no phone") \(contact.mail ?? "no mail")\n"
        }
        return output
    }

    static func addCalendarEntry(title: String, startDate: Date, endDate: Date) throws {
        let store = EKEventStore()
        var grantedAccess = false
        var accessError: Error?

        let semaphore = DispatchSemaphore(value: 0)
        if #available(iOS 17.0, *) {
            store.requestFullAccessToEvents { granted, error in
                grantedAccess = granted
                accessError = error
                semaphore.signal()
            }
        } else {
            store.requestAccess(to: .event) { granted, error in
                grantedAccess = granted
                accessError = error
                semaphore.signal()
            }
        }
        _ = semaphore.wait(timeout: .distantFuture)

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

    // MARK: - v2.0 App Launcher (LSApplicationWorkspace)

    private static let vietnameseAppAliases: [String: String] = [
        "cai dat": "com.apple.Preferences",
        "settings": "com.apple.Preferences",
        "anh": "com.apple.mobileslideshow",
        "thu vien anh": "com.apple.mobileslideshow",
        "photos": "com.apple.mobileslideshow",
        "ghi chu": "com.apple.mobilenotes",
        "notes": "com.apple.mobilenotes",
        "tin nhan": "com.apple.MobileSMS",
        "messages": "com.apple.MobileSMS",
        "dien thoai": "com.apple.mobilephone",
        "phone": "com.apple.mobilephone",
        "may anh": "com.apple.camera",
        "camera": "com.apple.camera",
        "dong ho": "com.apple.mobiletimer",
        "clock": "com.apple.mobiletimer",
        "lich": "com.apple.mobilecal",
        "calendar": "com.apple.mobilecal",
        "ban do": "com.apple.Maps",
        "maps": "com.apple.Maps",
        "tep": "com.apple.DocumentsApp",
        "files": "com.apple.DocumentsApp",
        "nhac": "com.apple.Music",
        "music": "com.apple.Music",
        "may tinh": "com.apple.calculator",
        "calculator": "com.apple.calculator",
        "thoi tiet": "com.apple.weather",
        "weather": "com.apple.weather",
        "trinh duyet": "com.apple.mobilesafari",
        "safari": "com.apple.mobilesafari",
        "app store": "com.apple.AppStore",
        "mail": "com.apple.mobilemail",
        "thu": "com.apple.mobilemail",
        "danh ba": "com.apple.MobileAddressBook",
        "contacts": "com.apple.MobileAddressBook"
    ]

    static func openApp(named rawName: String) -> (opened: Bool, message: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "Chưa có tên ứng dụng cần mở.")
        }
        let query = normalizeSearchText(trimmed)

        // 1. Direct Vietnamese/system alias match
        if let aliasBundleID = vietnameseAppAliases[query] {
            var ok = false
            let launch = { ok = ObjCBridge.openApplication(withBundleID: aliasBundleID) }
            if Thread.isMainThread { launch() } else { DispatchQueue.main.sync(execute: launch) }
            if ok {
                return (true, "Đã mở \(trimmed).")
            }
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
                bestBundleID = bundleID
                bestDisplayName = displayName
                bestScore = 1.0
                break
            }

            var score = max(jaroWinkler(query, normName), jaroWinkler(query, bundleTail))
            if normName.contains(query) || query.contains(normName) && normName.count >= 3 {
                score = max(score, 0.92)
            } else if bundleTail.contains(query) && query.count >= 3 {
                score = max(score, 0.88)
            }

            if score > bestScore {
                bestScore = score
                bestBundleID = bundleID
                bestDisplayName = displayName
            }
        }

        guard let targetBundleID = bestBundleID, bestScore >= 0.75 else {
            return (false, "Không tìm thấy ứng dụng '\(trimmed)' trên iPhone.")
        }

        var opened = false
        let launch = { opened = ObjCBridge.openApplication(withBundleID: targetBundleID) }
        if Thread.isMainThread { launch() } else { DispatchQueue.main.sync(execute: launch) }

        if opened {
            return (true, "Thưa ngài, tôi đang mở \(bestDisplayName).")
        } else {
            return (false, "Không thể mở \(bestDisplayName) (\(targetBundleID)).")
        }
    }

    // MARK: - v3.0 Real-Time Weather (Open-Meteo + IP Geolocation — 100% Free, Zero Key)

    static func getWeather(city rawCity: String?) -> String {
        let cityQuery = (rawCity ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var lat: Double?
        var lon: Double?
        var placeName = cityQuery

        if !cityQuery.isEmpty {
            if let encoded = cityQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=vi") {
                var req = URLRequest(url: url)
                req.timeoutInterval = 10
                let (data, _, _) = URLSession.shared.synchronousDataTask(with: req)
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
                let (data, _, _) = URLSession.shared.synchronousDataTask(with: req)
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
                let (data, _, _) = URLSession.shared.synchronousDataTask(with: req)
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

        let forecastURLStr = "https://api.open-meteo.com/v1/forecast?latitude=\(finalLat)&longitude=\(finalLon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=2"
        guard let forecastURL = URL(string: forecastURLStr) else {
            return "URL thời tiết không hợp lệ."
        }

        var wReq = URLRequest(url: forecastURL)
        wReq.timeoutInterval = 10
        let (wData, _, wErr) = URLSession.shared.synchronousDataTask(with: wReq)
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

    // MARK: - v3.0 Free Web & Vietnamese Wikipedia Search

    static func webSearch(query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return "Chưa có từ khóa tìm kiếm."
        }

        var snippets: [String] = []

        // 1. DuckDuckGo Instant Answer
        if let ddgURL = URL(string: "https://api.duckduckgo.com/?q=\(encoded)&format=json&no_html=1&skip_disambig=1") {
            var req = URLRequest(url: ddgURL)
            req.timeoutInterval = 8
            let (data, _, _) = URLSession.shared.synchronousDataTask(with: req)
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

        // 2. Vietnamese Wikipedia Search
        if let wikiURL = URL(string: "https://vi.wikipedia.org/w/api.php?action=query&list=search&srsearch=\(encoded)&format=json&utf8=1&srlimit=3") {
            var req = URLRequest(url: wikiURL)
            req.timeoutInterval = 8
            req.setValue("SiriPlusJarvis/3.0", forHTTPHeaderField: "User-Agent")
            let (data, _, _) = URLSession.shared.synchronousDataTask(with: req)
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
               let queryObj = json["query"] as? [String: Any],
               let results = queryObj["search"] as? [[String: Any]] {
                for item in results {
                    let title = item["title"] as? String ?? ""
                    let rawSnippet = (item["snippet"] as? String ?? "")
                        .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    if !title.isEmpty && !rawSnippet.isEmpty {
                        snippets.append("- \(title): \(rawSnippet)")
                    }
                }
            }
        }

        if snippets.isEmpty {
            return "Không tìm thấy kết quả trực tuyến cụ thể cho '\(trimmed)'."
        }
        return snippets.joined(separator: "\n")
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

        // Direct path inside /var/mobile or /tmp
        if trimmed.hasPrefix("/var/mobile/") || trimmed.hasPrefix("/tmp/") {
            if fm.fileExists(atPath: trimmed) {
                return readFileContent(at: URL(fileURLWithPath: trimmed))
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
