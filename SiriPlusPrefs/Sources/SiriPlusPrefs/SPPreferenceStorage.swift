import SwiftUI
import Combine
import Comet

private let kSiriPlusPrefsRegistry: String = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/com.uckermark.siriplus.plist")

final class SPPreferenceStorage: ObservableObject {
    static let shared = SPPreferenceStorage()

    static let backends = ["Advanced", "Managed"]
    static let aiProviders = ["Gemini", "Groq", "OpenRouter", "ChatGPT", "Custom"]

    static let geminiModels = [
        "gemini-2.5-flash-lite",
        "gemini-3.5-flash-lite",
        "gemini-2.5-flash",
        "gemini-3.6-flash",
        "gemini-3.8-flash"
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

    // Core & per-provider saved API keys
    @Published(key: "tweakEnabled", registry: kSiriPlusPrefsRegistry) var tweakEnabled: Bool = true
    @Published(key: "apiKey", registry: kSiriPlusPrefsRegistry) var apiKey: String = ""
    @Published(key: "geminiApiKey", registry: kSiriPlusPrefsRegistry) var geminiApiKey: String = ""
    @Published(key: "groqApiKey", registry: kSiriPlusPrefsRegistry) var groqApiKey: String = ""
    @Published(key: "openRouterApiKey", registry: kSiriPlusPrefsRegistry) var openRouterApiKey: String = ""
    @Published(key: "chatGPTApiKey", registry: kSiriPlusPrefsRegistry) var chatGPTApiKey: String = ""
    @Published(key: "customApiKey", registry: kSiriPlusPrefsRegistry) var customApiKey: String = ""
    @Published(key: "customInstructions", registry: kSiriPlusPrefsRegistry) var customInstructions: String = ""
    @Published(key: "contextLength", registry: kSiriPlusPrefsRegistry) var contextLength: Double = 4096.0
    @Published(key: "temperature", registry: kSiriPlusPrefsRegistry) var temperature: Double = 0.7
    @Published(key: "selectedBackend", registry: kSiriPlusPrefsRegistry) var selectedBackend: String = "Advanced"
    @Published(key: "selectedAI", registry: kSiriPlusPrefsRegistry) var selectedAI: String = "Groq"
    @Published(key: "gptModel", registry: kSiriPlusPrefsRegistry) var gptModel: String = "gpt-4o-mini"

    // Per-provider models & custom endpoint
    @Published(key: "geminiModel", registry: kSiriPlusPrefsRegistry) var geminiModel: String = "gemini-3.5-flash-lite"
    @Published(key: "groqModel", registry: kSiriPlusPrefsRegistry) var groqModel: String = "llama-3.3-70b-versatile"
    @Published(key: "openRouterModel", registry: kSiriPlusPrefsRegistry) var openRouterModel: String = "openrouter/free"
    @Published(key: "customBaseURL", registry: kSiriPlusPrefsRegistry) var customBaseURL: String = ""
    @Published(key: "customModel", registry: kSiriPlusPrefsRegistry) var customModel: String = ""

    // Vietnamese expressive neural female voice settings (v4.0)
    @Published(key: "vietnameseMode", registry: kSiriPlusPrefsRegistry) var vietnameseMode: Bool = true
    @Published(key: "vietnameseVoice", registry: kSiriPlusPrefsRegistry) var vietnameseVoice: Bool = true
    @Published(key: "ttsEngine", registry: kSiriPlusPrefsRegistry) var ttsEngine: String = "GeminiNeural"
    @Published(key: "everaiApiKey", registry: kSiriPlusPrefsRegistry) var everaiApiKey: String = ""
    @Published(key: "everaiVoiceCode", registry: kSiriPlusPrefsRegistry) var everaiVoiceCode: String = "vi_female_thuytrang_mb"
    @Published(key: "everaiModel", registry: kSiriPlusPrefsRegistry) var everaiModel: String = "everai-v2.0"
    @Published(key: "fptApiKey", registry: kSiriPlusPrefsRegistry) var fptApiKey: String = ""
    @Published(key: "fptVoice", registry: kSiriPlusPrefsRegistry) var fptVoice: String = "banmai"
    @Published(key: "geminiTTSVoice", registry: kSiriPlusPrefsRegistry) var geminiTTSVoice: String = "Vindemiatrix"
    @Published(key: "geminiTTSModel", registry: kSiriPlusPrefsRegistry) var geminiTTSModel: String = "gemini-3.8-flash-lite-tts"
    @Published(key: "customTTSUrl", registry: kSiriPlusPrefsRegistry) var customTTSUrl: String = ""
    @Published(key: "customTTSVoice", registry: kSiriPlusPrefsRegistry) var customTTSVoice: String = "ngoc_lan"
    @Published(key: "customTTSApiKey", registry: kSiriPlusPrefsRegistry) var customTTSApiKey: String = ""
    @Published(key: "speechRate", registry: kSiriPlusPrefsRegistry) var speechRate: Double = 1.00
    @Published(key: "showFloatingButton", registry: kSiriPlusPrefsRegistry) var showFloatingButton: Bool = true
    @Published(key: "heySiriVietnameseBridge", registry: kSiriPlusPrefsRegistry) var heySiriVietnameseBridge: Bool = true

    // Device & Personal Data tools (full permissions enabled by default)
    @Published(key: "sendMailAllowed", registry: kSiriPlusPrefsRegistry) var sendMailAllowed: Bool = true
    @Published(key: "sysInfoAllowed", registry: kSiriPlusPrefsRegistry) var sysInfoAllowed: Bool = true
    @Published(key: "calendarEntryAllowed", registry: kSiriPlusPrefsRegistry) var calendarEntryAllowed: Bool = true
    @Published(key: "accessContactsAllowed", registry: kSiriPlusPrefsRegistry) var accessContactsAllowed: Bool = true
    @Published(key: "phoneCallAllowed", registry: kSiriPlusPrefsRegistry) var phoneCallAllowed: Bool = true
    @Published(key: "openMapsAllowed", registry: kSiriPlusPrefsRegistry) var openMapsAllowed: Bool = true
    @Published(key: "openAppAllowed", registry: kSiriPlusPrefsRegistry) var openAppAllowed: Bool = true
    @Published(key: "readPhotosAllowed", registry: kSiriPlusPrefsRegistry) var readPhotosAllowed: Bool = true
    @Published(key: "readFilesAllowed", registry: kSiriPlusPrefsRegistry) var readFilesAllowed: Bool = true
    @Published(key: "weatherAllowed", registry: kSiriPlusPrefsRegistry) var weatherAllowed: Bool = true
    @Published(key: "webSearchAllowed", registry: kSiriPlusPrefsRegistry) var webSearchAllowed: Bool = true
    @Published(key: "brainMemoryAllowed", registry: kSiriPlusPrefsRegistry) var brainMemoryAllowed: Bool = true

    // Onboarding flags
    @Published(key: "functionAlertShown", registry: kSiriPlusPrefsRegistry) var functionAlertShown: Bool = false
    @Published(key: "welcomeAlertShown", registry: kSiriPlusPrefsRegistry) var welcomeAlertShown: Bool = false

    private var cancellables: Set<AnyCancellable> = []

    init() {
        // Migrate legacy single `apiKey` into active provider slot once
        let legacy = self.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty {
            switch self.selectedAI {
            case "Gemini": if self.geminiApiKey.isEmpty { self.geminiApiKey = legacy }
            case "Groq": if self.groqApiKey.isEmpty { self.groqApiKey = legacy }
            case "OpenRouter": if self.openRouterApiKey.isEmpty { self.openRouterApiKey = legacy }
            case "ChatGPT": if self.chatGPTApiKey.isEmpty { self.chatGPTApiKey = legacy }
            case "Custom": if self.customApiKey.isEmpty { self.customApiKey = legacy }
            default: break
            }
            self.apiKey = ""
        }

        // Migrate deprecated pitch-shifted TTS engine values cleanly
        let validEngines: Set<String> = ["EverAI", "GeminiNeural", "FPTNeural", "CustomTTS", "Google", "iOS"]
        if !validEngines.contains(self.ttsEngine) {
            self.ttsEngine = "GeminiNeural"
        }
        let validGeminiVoices: Set<String> = ["Vindemiatrix", "Sulafat", "Aoede", "Leda"]
        if !validGeminiVoices.contains(self.geminiTTSVoice) {
            self.geminiTTSVoice = "Vindemiatrix"
        }

        self.objectWillChange
            .sink { _ in
                SPNotificationManager.postNotification(name: "com.uckermark.siriplus")
            }
            .store(in: &cancellables)
    }
}
