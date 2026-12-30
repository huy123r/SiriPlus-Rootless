import Foundation

struct OpenAICompatibleConfig {
    let endpoint: String
    let model: String
    let providerLabel: String
    let extraHeaders: [String: String]
    let requiresAPIKey: Bool
}

struct Settings {
    // Original preference keys preserved for 100% compatibility
    var tweakEnabled: Bool = true
    var apiKey: String = ""
    var customInstructions: String = ""
    var contextLength: Int = 2048
    var temperature: Double = 0.7
    var selectedBackend: String = "Advanced"
    var selectedAI: String = "Gemini"
    var gptModel: String = "gpt-4o-mini"

    // Upgraded 2026 free-tier provider model keys (editable directly in Settings)
    var geminiModel: String = "gemini-3.5-flash-lite"
    var groqModel: String = "llama-3.3-70b-versatile"
    var openRouterModel: String = "openrouter/free"
    var customBaseURL: String = ""
    var customModel: String = ""

    // Vietnamese voice, speed & floating assistant panel (v2.0)
    var vietnameseMode: Bool = true
    var vietnameseVoice: Bool = true
    var ttsEngine: String = "Google" // "Google" (natural online + iOS fallback) or "iOS" (offline Linh)
    var speechRate: Double = 1.05     // 0.8 ... 1.5
    var showFloatingButton: Bool = true

    // Device tool permissions (original + v2.0 tools)
    var sendMailAllowed: Bool = false
    var sysInfoAllowed: Bool = false
    var calendarEntryAllowed: Bool = false
    var accessContactsAllowed: Bool = false
    var phoneCallAllowed: Bool = false
    var openMapsAllowed: Bool = false
    var openAppAllowed: Bool = true
    var readPhotosAllowed: Bool = true
    var readFilesAllowed: Bool = true

    init() {}

    init(dictionary: [String: Any]) {
        self.tweakEnabled = dictionary["tweakEnabled"] as? Bool ?? true
        self.apiKey = (dictionary["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customInstructions = dictionary["customInstructions"] as? String ?? ""
        if let ctxDouble = dictionary["contextLength"] as? Double {
            self.contextLength = Int(ctxDouble)
        } else if let ctxInt = dictionary["contextLength"] as? Int {
            self.contextLength = ctxInt
        } else {
            self.contextLength = 2048
        }
        self.temperature = dictionary["temperature"] as? Double ?? 0.7
        self.selectedBackend = dictionary["selectedBackend"] as? String ?? "Advanced"
        self.selectedAI = dictionary["selectedAI"] as? String ?? "Gemini"
        self.gptModel = Settings.nonEmpty(dictionary["gptModel"] as? String, fallback: "gpt-4o-mini")
        self.geminiModel = Settings.nonEmpty(dictionary["geminiModel"] as? String, fallback: "gemini-3.5-flash-lite")
        self.groqModel = Settings.nonEmpty(dictionary["groqModel"] as? String, fallback: "llama-3.3-70b-versatile")
        self.openRouterModel = Settings.nonEmpty(dictionary["openRouterModel"] as? String, fallback: "openrouter/free")
        self.customBaseURL = (dictionary["customBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customModel = (dictionary["customModel"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        self.vietnameseMode = dictionary["vietnameseMode"] as? Bool ?? true
        self.vietnameseVoice = dictionary["vietnameseVoice"] as? Bool ?? true
        self.ttsEngine = Settings.nonEmpty(dictionary["ttsEngine"] as? String, fallback: "Google")
        self.speechRate = min(1.5, max(0.8, dictionary["speechRate"] as? Double ?? 1.05))
        self.showFloatingButton = dictionary["showFloatingButton"] as? Bool ?? true

        self.sendMailAllowed = dictionary["sendMailAllowed"] as? Bool ?? false
        self.sysInfoAllowed = dictionary["sysInfoAllowed"] as? Bool ?? false
        self.calendarEntryAllowed = dictionary["calendarEntryAllowed"] as? Bool ?? false
        self.accessContactsAllowed = dictionary["accessContactsAllowed"] as? Bool ?? false
        self.phoneCallAllowed = dictionary["phoneCallAllowed"] as? Bool ?? false
        self.openMapsAllowed = dictionary["openMapsAllowed"] as? Bool ?? false
        self.openAppAllowed = dictionary["openAppAllowed"] as? Bool ?? true
        self.readPhotosAllowed = dictionary["readPhotosAllowed"] as? Bool ?? true
        self.readFilesAllowed = dictionary["readFilesAllowed"] as? Bool ?? true
    }

    private static func nonEmpty(_ value: String?, fallback: String) -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return fallback
        }
        return trimmed
    }

    func systemPrompt(includeDeviceTools: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd/yy HH:mm"
        let dateString = formatter.string(from: Date())
        let extra = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = extra.isEmpty ? "" : " \(extra)"

        if vietnameseMode {
            let toolNote = includeDeviceTools
                ? "Bạn có thể tương tác trực tiếp với thiết bị iPhone (mở ứng dụng, đọc ảnh mới nhất, đọc tệp/PDF, danh bạ, lịch, gọi điện, bản đồ, thông tin máy). Khi người dùng yêu cầu mở app, đọc ảnh hoặc đọc tệp, hãy gọi công cụ tương ứng. "
                : ""
            return "Bạn là trợ lý AI SiriPlus. Luôn trả lời ngắn gọn, tự nhiên, rõ ràng, đúng trọng tâm bằng tiếng Việt (chỉ dùng ngôn ngữ khác nếu người dùng yêu cầu). Không dùng ký tự markdown như **, *, #, `. \(toolNote)Thời gian hiện tại (MM/dd/yy HH:mm): \(dateString).\(suffix)"
        } else {
            let toolNote = includeDeviceTools ? "You can directly interact with the users device. " : ""
            return "You provide concise, brief, clear but short answers. \(toolNote)Time (MM/dd/yy HH:mm): \(dateString).\(suffix)"
        }
    }

    func getModel() -> String {
        if selectedBackend == "Managed" {
            return "Managed"
        }
        switch selectedAI {
        case "Gemini", "Groq", "OpenRouter", "ChatGPT", "Custom":
            return selectedAI
        default:
            return "Managed"
        }
    }

    func resolvedOpenAIConfig() throws -> OpenAICompatibleConfig {
        switch selectedAI {
        case "Groq":
            return OpenAICompatibleConfig(
                endpoint: "https://api.groq.com/openai/v1/chat/completions",
                model: groqModel,
                providerLabel: "Groq",
                extraHeaders: [:],
                requiresAPIKey: true
            )
        case "OpenRouter":
            return OpenAICompatibleConfig(
                endpoint: "https://openrouter.ai/api/v1/chat/completions",
                model: openRouterModel,
                providerLabel: "OpenRouter",
                extraHeaders: [
                    "HTTP-Referer": "https://github.com/siriplus",
                    "X-Title": "SiriPlus"
                ],
                requiresAPIKey: true
            )
        case "Custom":
            guard !customBaseURL.isEmpty else {
                throw LLMAPIError(file: "SiriPlus/Settings.swift", description: "Custom Base URL is empty. Set it in SiriPlus Preferences.")
            }
            guard !customModel.isEmpty else {
                throw LLMAPIError(file: "SiriPlus/Settings.swift", description: "Custom Model ID is empty. Set it in SiriPlus Preferences.")
            }
            let normalizedEndpoint = Settings.normalizeChatCompletionsEndpoint(customBaseURL)
            return OpenAICompatibleConfig(
                endpoint: normalizedEndpoint,
                model: customModel,
                providerLabel: "Custom",
                extraHeaders: [:],
                requiresAPIKey: false
            )
        default: // "ChatGPT"
            return OpenAICompatibleConfig(
                endpoint: "https://api.openai.com/v1/chat/completions",
                model: gptModel,
                providerLabel: "OpenAI",
                extraHeaders: [:],
                requiresAPIKey: true
            )
        }
    }

    static func normalizeChatCompletionsEndpoint(_ rawURL: String) -> String {
        var cleaned = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        if cleaned.hasSuffix("/chat/completions") {
            return cleaned
        }
        return cleaned + "/chat/completions"
    }

    func getFunctions() -> [[String: Any]] {
        var functions: [[String: Any]] = []

        if sendMailAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "send_mail",
                    "description": "Sends email using the user's default mail client",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "mail": ["type": "string", "description": "recipient mail address"],
                            "subject": ["type": "string", "description": "email subject"],
                            "content": ["type": "string", "description": "html formatted content"]
                        ],
                        "required": ["mail", "subject", "content"]
                    ]
                ]
            ])
        }

        if sysInfoAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "sys_info",
                    "description": "Gathers device stats (battery level, battery state, version, name, model)",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any]
                    ]
                ]
            ])
        }

        if calendarEntryAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "add_calendar",
                    "description": "Adds entry to default calendar",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "title": ["type": "string", "description": "event title"],
                            "start": ["type": "string", "description": "start date in format \"MM/dd/yy HH:mm\""],
                            "end": ["type": "string", "description": "end date in format \"MM/dd/yy HH:mm\""]
                        ],
                        "required": ["title", "start", "end"]
                    ]
                ]
            ])
        }

        if accessContactsAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "get_contacts",
                    "description": "Gathers phone number and mail of contacts similar to name",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "name": ["type": "string", "description": "contact name to search for"]
                        ],
                        "required": ["name"]
                    ]
                ]
            ])
        }

        if phoneCallAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "call",
                    "description": "Calls phone number",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "phone": ["type": "string", "description": "phone number to call"]
                        ],
                        "required": ["phone"]
                    ]
                ]
            ])
        }

        if openMapsAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "open_maps",
                    "description": "Opens the maps app",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "destination": ["type": "string", "description": "destination to navigate to"]
                        ],
                        "required": ["destination"]
                    ]
                ]
            ])
        }

        if openAppAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "open_app",
                    "description": "Opens an installed application on the iPhone by name (e.g. Zalo, YouTube, Facebook, Safari, Settings, Notes, Photos, Camera, TikTok)",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "app_name": ["type": "string", "description": "Name or bundle ID of the app to open"]
                        ],
                        "required": ["app_name"]
                    ]
                ]
            ])
        }

        if readPhotosAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "read_latest_photo",
                    "description": "Reads and analyzes the most recent photo or screenshot saved in the iPhone Photos library (OCR text, describe, translate, solve)",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "question": ["type": "string", "description": "What the user wants to know about the latest photo"]
                        ],
                        "required": ["question"]
                    ]
                ]
            ])
        }

        if readFilesAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "list_files",
                    "description": "Lists recent files in Documents, Downloads, or iCloud Drive on the iPhone",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Optional filename keyword filter"]
                        ]
                    ]
                ]
            ])

            functions.append([
                "type": "function",
                "function": [
                    "name": "read_file",
                    "description": "Reads the text content of a file (PDF, TXT, MD, JSON, CSV, LOG, code) on the iPhone by filename or path",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "filename": ["type": "string", "description": "Filename or full path of the file to read"]
                        ],
                        "required": ["filename"]
                    ]
                ]
            ])
        }

        return functions
    }
}
