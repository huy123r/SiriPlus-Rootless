import Foundation
import SiriPlusC

final class PreferenceManager {
    static let shared = PreferenceManager()

    let preferencesFilePath: String
    var preferences: Settings

    private init() {
        self.preferencesFilePath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/com.uckermark.siriplus.plist")
        self.preferences = Settings()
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
