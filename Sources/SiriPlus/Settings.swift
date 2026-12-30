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
    var apiKey: String = "" // Legacy fallback key
    var geminiApiKey: String = ""
    var groqApiKey: String = ""
    var openRouterApiKey: String = ""
    var chatGPTApiKey: String = ""
    var customApiKey: String = ""
    var customInstructions: String = ""
    var contextLength: Int = 4096
    var temperature: Double = 0.7
    var selectedBackend: String = "Advanced"
    var selectedAI: String = "Groq"
    var gptModel: String = "gpt-4o-mini"

    // Upgraded 2026 free-tier provider model keys (editable directly in Settings)
    var geminiModel: String = "gemini-3.5-flash-lite"
    var groqModel: String = "llama-3.3-70b-versatile"
    var openRouterModel: String = "openrouter/free"
    var customBaseURL: String = ""
    var customModel: String = ""

    // J.A.R.V.I.S. v3.3 persona, young smooth female Vietnamese voice & Iron Man 3 Arc Reactor HUD
    var vietnameseMode: Bool = true
    var vietnameseVoice: Bool = true
    var jarvisPersona: Bool = true
    var ttsEngine: String = "YoungFemale"    // "YoungFemale" (default, smooth gapless female), "GeminiFemale", "JarvisDSP", "JarvisGemini", "Google", "iOS"
    var geminiTTSVoice: String = "Aoede"     // Female: Aoede/Leda/Kore/Zephyr | Male: Charon/Orus/Fenrir
    var geminiTTSModel: String = "gemini-2.5-flash-preview-tts"
    var femalePitchCents: Double = 50.0      // 0 ... +160 cents gentle youthful brightness
    var jarvisPitchCents: Double = -260.0    // -420 ... 0 cents for male timbre
    var speechRate: Double = 1.00            // 0.8 ... 1.5
    var showFloatingButton: Bool = true

    // Device & Jarvis Brain tools
    var sendMailAllowed: Bool = false
    var sysInfoAllowed: Bool = true
    var calendarEntryAllowed: Bool = false
    var accessContactsAllowed: Bool = false
    var phoneCallAllowed: Bool = false
    var openMapsAllowed: Bool = false
    var openAppAllowed: Bool = true
    var readPhotosAllowed: Bool = true
    var readFilesAllowed: Bool = true
    var weatherAllowed: Bool = true
    var webSearchAllowed: Bool = true
    var brainMemoryAllowed: Bool = true

    init() {}

    init(dictionary: [String: Any]) {
        self.tweakEnabled = dictionary["tweakEnabled"] as? Bool ?? true
        self.apiKey = (dictionary["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.geminiApiKey = (dictionary["geminiApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.groqApiKey = (dictionary["groqApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.openRouterApiKey = (dictionary["openRouterApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.chatGPTApiKey = (dictionary["chatGPTApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customApiKey = (dictionary["customApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customInstructions = dictionary["customInstructions"] as? String ?? ""
        if let ctxDouble = dictionary["contextLength"] as? Double {
            self.contextLength = Int(ctxDouble)
        } else if let ctxInt = dictionary["contextLength"] as? Int {
            self.contextLength = ctxInt
        } else {
            self.contextLength = 4096
        }
        self.temperature = dictionary["temperature"] as? Double ?? 0.7
        self.selectedBackend = dictionary["selectedBackend"] as? String ?? "Advanced"
        self.selectedAI = dictionary["selectedAI"] as? String ?? "Groq"
        self.gptModel = Settings.nonEmpty(dictionary["gptModel"] as? String, fallback: "gpt-4o-mini")
        self.geminiModel = Settings.nonEmpty(dictionary["geminiModel"] as? String, fallback: "gemini-3.5-flash-lite")
        self.groqModel = Settings.nonEmpty(dictionary["groqModel"] as? String, fallback: "llama-3.3-70b-versatile")
        self.openRouterModel = Settings.nonEmpty(dictionary["openRouterModel"] as? String, fallback: "openrouter/free")
        self.customBaseURL = (dictionary["customBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customModel = (dictionary["customModel"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        self.vietnameseMode = dictionary["vietnameseMode"] as? Bool ?? true
        self.vietnameseVoice = dictionary["vietnameseVoice"] as? Bool ?? true
        self.jarvisPersona = dictionary["jarvisPersona"] as? Bool ?? true
        self.ttsEngine = Settings.nonEmpty(dictionary["ttsEngine"] as? String, fallback: "YoungFemale")
        self.geminiTTSVoice = Settings.nonEmpty(dictionary["geminiTTSVoice"] as? String, fallback: "Aoede")
        self.geminiTTSModel = Settings.nonEmpty(dictionary["geminiTTSModel"] as? String, fallback: "gemini-2.5-flash-preview-tts")
        self.femalePitchCents = min(160.0, max(0.0, dictionary["femalePitchCents"] as? Double ?? 50.0))
        self.jarvisPitchCents = min(0.0, max(-420.0, dictionary["jarvisPitchCents"] as? Double ?? -260.0))
        self.speechRate = min(1.5, max(0.8, dictionary["speechRate"] as? Double ?? 1.00))
        self.showFloatingButton = dictionary["showFloatingButton"] as? Bool ?? true

        self.sendMailAllowed = dictionary["sendMailAllowed"] as? Bool ?? false
        self.sysInfoAllowed = dictionary["sysInfoAllowed"] as? Bool ?? true
        self.calendarEntryAllowed = dictionary["calendarEntryAllowed"] as? Bool ?? false
        self.accessContactsAllowed = dictionary["accessContactsAllowed"] as? Bool ?? false
        self.phoneCallAllowed = dictionary["phoneCallAllowed"] as? Bool ?? false
        self.openMapsAllowed = dictionary["openMapsAllowed"] as? Bool ?? false
        self.openAppAllowed = dictionary["openAppAllowed"] as? Bool ?? true
        self.readPhotosAllowed = dictionary["readPhotosAllowed"] as? Bool ?? true
        self.readFilesAllowed = dictionary["readFilesAllowed"] as? Bool ?? true
        self.weatherAllowed = dictionary["weatherAllowed"] as? Bool ?? true
        self.webSearchAllowed = dictionary["webSearchAllowed"] as? Bool ?? true
        self.brainMemoryAllowed = dictionary["brainMemoryAllowed"] as? Bool ?? true
    }

    private static func nonEmpty(_ value: String?, fallback: String) -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return fallback
        }
        return trimmed
    }

    /// Returns the dedicated saved API key for the given provider, falling back to legacy `apiKey` if unset.
    func apiKey(for provider: String? = nil) -> String {
        let target = provider ?? selectedAI
        let dedicated: String
        switch target {
        case "Gemini": dedicated = geminiApiKey
        case "Groq": dedicated = groqApiKey
        case "OpenRouter": dedicated = openRouterApiKey
        case "ChatGPT": dedicated = chatGPTApiKey
        case "Custom": dedicated = customApiKey
        default: dedicated = apiKey
        }
        if !dedicated.isEmpty {
            return dedicated
        }
        // Only fall back to legacy apiKey on a fresh upgrade where no per-provider key has been saved yet
        let hasAnyDedicated = !geminiApiKey.isEmpty || !groqApiKey.isEmpty || !openRouterApiKey.isEmpty || !chatGPTApiKey.isEmpty || !customApiKey.isEmpty
        return (!hasAnyDedicated && target == selectedAI) ? apiKey : ""
    }

    private static func vietnameseWeekday(for date: Date) -> String {
        let weekday = Calendar.current.component(.weekday, from: date)
        switch weekday {
        case 1: return "Chủ Nhật"
        case 2: return "Thứ Hai"
        case 3: return "Thứ Ba"
        case 4: return "Thứ Tư"
        case 5: return "Thứ Năm"
        case 6: return "Thứ Sáu"
        case 7: return "Thứ Bảy"
        default: return ""
        }
    }

    func systemPrompt(includeDeviceTools: Bool = true) -> String {
        let now = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let fmt = DateFormatter()
        fmt.dateFormat = "dd/MM/yyyy HH:mm"
        let todayStr = "\(Settings.vietnameseWeekday(for: now)), \(fmt.string(from: now))"
        fmt.dateFormat = "dd/MM/yyyy"
        let tomorrowStr = "\(Settings.vietnameseWeekday(for: tomorrow)), \(fmt.string(from: tomorrow))"

        let extra = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = extra.isEmpty ? "" : "\nChỉ dẫn bổ sung của ngài: \(extra)"
        let brainContext = brainMemoryAllowed ? JarvisBrain.shared.buildPromptContext() : ""
        let brainBlock = brainContext.isEmpty ? "" : "\n\n\(brainContext)"

        if vietnameseMode {
            let identity = jarvisPersona
                ? "Bạn là J.A.R.V.I.S. — trợ lý AI cá nhân thông minh, điềm tĩnh và lịch lãm theo phong cách J.A.R.V.I.S. của Tony Stark. Gọi người dùng là 'ngài' (hoặc 'thưa ngài') và xưng 'tôi'. Luôn trả lời ngắn gọn, sắc bén, tự nhiên bằng tiếng Việt để đọc thành tiếng thật mượt (tuyệt đối không dùng ký tự markdown như **, *, #, `)."
                : "Bạn là trợ lý AI SiriPlus. Luôn trả lời ngắn gọn, tự nhiên, rõ ràng bằng tiếng Việt. Không dùng ký tự markdown như **, *, #, `."

            let toolGuide = includeDeviceTools
                ? """
                
                Hướng dẫn dùng công cụ:
                - Hỏi thời tiết / nhiệt độ ("tại đây", "ở nơi này", hoặc tên thành phố): BẮT BUỘC gọi công cụ `get_weather`.
                - Nhờ mở ứng dụng (YouTube, Zalo, Facebook, Cài đặt...): BẮT BUỘC gọi `open_app`.
                - Hỏi về thời khóa biểu, tài liệu, ảnh hoặc thông tin đã lưu trong Trí não: kiểm tra mục [DỮ LIỆU TRÍ NÃO JARVIS ĐÃ LƯU] bên dưới hoặc gọi `read_brain_item` / `list_brain_items`.
                - Khi người dùng chia sẻ thông tin cá nhân quan trọng về bản thân (tên, lớp, sở thích, thói quen, lịch trình): tự động gọi `remember_fact` để ghi nhớ lâu dài.
                - Khi cần thông tin thời sự/kiến thức thực tế: gọi `web_search`.
                """
                : ""

            return "\(identity)\nThời gian hiện tại: \(todayStr). Ngày mai là: \(tomorrowStr).\(toolGuide)\(suffix)\(brainBlock)"
        } else {
            let identity = jarvisPersona
                ? "You are J.A.R.V.I.S., a calm, refined, intelligent personal AI assistant in the style of Tony Stark's J.A.R.V.I.S. Address the user as 'Sir'. Keep answers concise, clear, and free of markdown formatting."
                : "You provide concise, brief, clear answers without markdown."
            return "\(identity) Current time: \(todayStr). Tomorrow: \(tomorrowStr).\(suffix)\(brainBlock)"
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
                    "X-Title": "SiriPlus Jarvis"
                ],
                requiresAPIKey: true
            )
        case "Custom":
            guard !customBaseURL.isEmpty else {
                throw LLMAPIError(file: "SiriPlus/Settings.swift", description: "Custom Base URL đang trống.")
            }
            guard !customModel.isEmpty else {
                throw LLMAPIError(file: "SiriPlus/Settings.swift", description: "Custom Model ID đang trống.")
            }
            return OpenAICompatibleConfig(
                endpoint: Settings.normalizeChatCompletionsEndpoint(customBaseURL),
                model: customModel,
                providerLabel: "Custom",
                extraHeaders: [:],
                requiresAPIKey: false
            )
        default:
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

        if weatherAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "get_weather",
                    "description": "ALWAYS use this tool for temperature ('nhiệt độ', 'bao nhiêu độ'), weather ('thời tiết'), rain ('có mưa không'), or forecast questions. Leave city empty to auto-detect current location. NEVER use open_maps for weather.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "city": ["type": "string", "description": "Optional city name (e.g. 'Hà Nội', 'TP Hồ Chí Minh'). Leave empty for current location."]
                        ]
                    ]
                ]
            ])
        }

        if openAppAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "open_app",
                    "description": "Opens an installed application on the iPhone by name (e.g. YouTube, Zalo, Facebook, Safari, Settings, Notes, Photos, Camera, TikTok)",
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

        if brainMemoryAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "remember_fact",
                    "description": "Permanently remembers an important personal fact, preference, name, habit, or note about the user into Jarvis's long-term memory",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "fact": ["type": "string", "description": "Concise fact to remember in Vietnamese"]
                        ],
                        "required": ["fact"]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "forget_fact",
                    "description": "Removes saved facts matching a keyword from Jarvis's long-term memory",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "keyword": ["type": "string", "description": "Keyword to forget"]
                        ],
                        "required": ["keyword"]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "list_brain_items",
                    "description": "Lists all images (such as timetables/schedules) and PDF/TXT files permanently saved in Jarvis's Brain vault",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "read_brain_item",
                    "description": "Reads the full stored content of a saved image (e.g. timetable/thời khóa biểu) or document (PDF/TXT) from Jarvis's Brain vault",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Title or topic keyword of the saved brain item (e.g. 'thời khóa biểu', filename)"]
                        ],
                        "required": ["query"]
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

        if webSearchAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "web_search",
                    "description": "Searches Wikipedia (Vietnamese) and DuckDuckGo for factual or up-to-date information",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Search query"]
                        ],
                        "required": ["query"]
                    ]
                ]
            ])
        }

        if sysInfoAllowed {
            functions.append([
                "type": "function",
                "function": [
                    "name": "sys_info",
                    "description": "Gathers device stats (battery level, battery state, iOS version, device model)",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any]
                    ]
                ]
            ])
        }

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
                    "description": "ONLY use when the user explicitly asks for driving/walking directions or navigation ('chỉ đường', 'dẫn đường', 'tìm đường tới...'). NEVER use for weather, temperature, or opening other apps.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "destination": ["type": "string", "description": "destination address or place to navigate to"]
                        ],
                        "required": ["destination"]
                    ]
                ]
            ])
        }

        return functions
    }
}
