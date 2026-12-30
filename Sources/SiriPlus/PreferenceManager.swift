import Foundation
import SiriPlusC

final class PreferenceManager {
    static let shared = PreferenceManager()

    let preferencesFilePath: String
    private let lock = NSLock()
    private var _preferences: Settings

    var preferences: Settings {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _preferences
        }
        set {
            lock.lock()
            _preferences = newValue
            lock.unlock()
        }
    }

    private init() {
        self.preferencesFilePath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/com.uckermark.siriplus.plist")
        self._preferences = Settings()
    }

    func updatePreferences() {
        let url = URL(fileURLWithPath: preferencesFilePath)
        guard FileManager.default.fileExists(atPath: preferencesFilePath) else {
            self.preferences = Settings()
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            if let dict = plist as? [String: Any] {
                self.preferences = Settings(dictionary: dict)
                NSLog("[SiriPlus] prefs updated")
            }
        } catch {
            NSLog("[SiriPlus] error updating prefs: %@", error.localizedDescription)
        }
    }
}
