import Foundation
import UIKit
import Contacts
import EventKit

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
        let query = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try store.enumerateContacts(with: request) { contact, _ in
                let fullName = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fullName.isEmpty else { return }

                let lowerFull = fullName.lowercased()
                let parts = lowerFull.split(separator: " ").map(String.init)
                let firstWord = parts.first ?? lowerFull
                let lastWord = parts.last ?? lowerFull

                let scoreFull = jaroWinkler(query, lowerFull)
                let scoreFirst = jaroWinkler(query, firstWord)
                let scoreLast = jaroWinkler(query, lastWord)

                if scoreFull > 0.85 || scoreFirst > 0.85 || scoreLast > 0.85 {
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
