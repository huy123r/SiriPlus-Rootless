import SwiftUI
import Combine
import Comet

private let kSiriPlusPrefsRegistry: String = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/com.uckermark.siriplus.plist")

final class SPPreferenceStorage: ObservableObject {
    static let shared = SPPreferenceStorage()

    static let backends = ["Advanced", "Managed"]
    static let aiProviders = ["Gemini", "Groq", "OpenRouter", "ChatGPT", "Custom"]

    static let geminiModels = [
        "gemini-3.5-flash-lite",
        "gemini-3.6-flash",
        "gemini-3.8-flash",
        "gemini-helium",
        "gemini-4-hydrogen"
    ]

    static let groqModels = [
        "llama-3.3-70b-versatile",
        "llama-3.1-8b-instant",
        "openai/gpt-oss-120b",
        "openai/gpt-oss-20b",
        "qwen/qwen3.8-27b"
    ]

    static let openRouterModels = [
        "openrouter/free",
        "nvidia/nemotron-3.5-lightning:free",
        "nvidia/nemotron-3.5-super-vl:free",
        "z-ai/glm-5.3:free",
        "prime-intellect/intellect-4:free"
    ]

    static let chatGPTModels = [
        "gpt-4o-mini",
        "gpt-4.1-mini",
        "gpt-4.1-nano",
        "gpt-4o"
    ]

    // Original preference keys
    @Published(key: "tweakEnabled", registry: kSiriPlusPrefsRegistry) var tweakEnabled: Bool = true
    @Published(key: "apiKey", registry: kSiriPlusPrefsRegistry) var apiKey: String = ""
    @Published(key: "customInstructions", registry: kSiriPlusPrefsRegistry) var customInstructions: String = ""
    @Published(key: "contextLength", registry: kSiriPlusPrefsRegistry) var contextLength: Double = 4096.0
    @Published(key: "temperature", registry: kSiriPlusPrefsRegistry) var temperature: Double = 0.7
    @Published(key: "selectedBackend", registry: kSiriPlusPrefsRegistry) var selectedBackend: String = "Advanced"
    @Published(key: "selectedAI", registry: kSiriPlusPrefsRegistry) var selectedAI: String = "Gemini"
    @Published(key: "gptModel", registry: kSiriPlusPrefsRegistry) var gptModel: String = "gpt-4o-mini"

    // Upgraded per-provider free model & custom endpoint keys
    @Published(key: "geminiModel", registry: kSiriPlusPrefsRegistry) var geminiModel: String = "gemini-3.5-flash-lite"
    @Published(key: "groqModel", registry: kSiriPlusPrefsRegistry) var groqModel: String = "llama-3.3-70b-versatile"
    @Published(key: "openRouterModel", registry: kSiriPlusPrefsRegistry) var openRouterModel: String = "openrouter/free"
    @Published(key: "customBaseURL", registry: kSiriPlusPrefsRegistry) var customBaseURL: String = ""
    @Published(key: "customModel", registry: kSiriPlusPrefsRegistry) var customModel: String = ""

    // J.A.R.V.I.S. v3.0 persona, male Vietnamese voice & Arc Reactor HUD
    @Published(key: "vietnameseMode", registry: kSiriPlusPrefsRegistry) var vietnameseMode: Bool = true
    @Published(key: "vietnameseVoice", registry: kSiriPlusPrefsRegistry) var vietnameseVoice: Bool = true
    @Published(key: "jarvisPersona", registry: kSiriPlusPrefsRegistry) var jarvisPersona: Bool = true
    @Published(key: "ttsEngine", registry: kSiriPlusPrefsRegistry) var ttsEngine: String = "JarvisDSP"
    @Published(key: "geminiTTSVoice", registry: kSiriPlusPrefsRegistry) var geminiTTSVoice: String = "Charon"
    @Published(key: "geminiTTSModel", registry: kSiriPlusPrefsRegistry) var geminiTTSModel: String = "gemini-2.5-flash-preview-tts"
    @Published(key: "jarvisPitchCents", registry: kSiriPlusPrefsRegistry) var jarvisPitchCents: Double = -340.0
    @Published(key: "speechRate", registry: kSiriPlusPrefsRegistry) var speechRate: Double = 1.02
    @Published(key: "showFloatingButton", registry: kSiriPlusPrefsRegistry) var showFloatingButton: Bool = true

    // Device & Brain tool toggles
    @Published(key: "sendMailAllowed", registry: kSiriPlusPrefsRegistry) var sendMailAllowed: Bool = false
    @Published(key: "sysInfoAllowed", registry: kSiriPlusPrefsRegistry) var sysInfoAllowed: Bool = true
    @Published(key: "calendarEntryAllowed", registry: kSiriPlusPrefsRegistry) var calendarEntryAllowed: Bool = false
    @Published(key: "accessContactsAllowed", registry: kSiriPlusPrefsRegistry) var accessContactsAllowed: Bool = false
    @Published(key: "phoneCallAllowed", registry: kSiriPlusPrefsRegistry) var phoneCallAllowed: Bool = false
    @Published(key: "openMapsAllowed", registry: kSiriPlusPrefsRegistry) var openMapsAllowed: Bool = false
    @Published(key: "openAppAllowed", registry: kSiriPlusPrefsRegistry) var openAppAllowed: Bool = true
    @Published(key: "readPhotosAllowed", registry: kSiriPlusPrefsRegistry) var readPhotosAllowed: Bool = true
    @Published(key: "readFilesAllowed", registry: kSiriPlusPrefsRegistry) var readFilesAllowed: Bool = true
    @Published(key: "weatherAllowed", registry: kSiriPlusPrefsRegistry) var weatherAllowed: Bool = true
    @Published(key: "webSearchAllowed", registry: kSiriPlusPrefsRegistry) var webSearchAllowed: Bool = true
    @Published(key: "brainMemoryAllowed", registry: kSiriPlusPrefsRegistry) var brainMemoryAllowed: Bool = true

    // UI onboarding flags (original keys)
    @Published(key: "functionAlertShown", registry: kSiriPlusPrefsRegistry) var functionAlertShown: Bool = false
    @Published(key: "welcomeAlertShown", registry: kSiriPlusPrefsRegistry) var welcomeAlertShown: Bool = false

    private var cancellables: Set<AnyCancellable> = []

    init() {
        self.objectWillChange
            .sink { _ in
                SPNotificationManager.postNotification(name: "com.uckermark.siriplus")
            }
            .store(in: &cancellables)
    }
}
