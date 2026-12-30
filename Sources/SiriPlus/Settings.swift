import Foundation

struct OpenAICompatibleConfig {
    let endpoint: String
    let model: String
    let providerLabel: String
    let extraHeaders: [String: String]
    let requiresAPIKey: Bool
}

struct Settings {
    // Core & per-provider saved API keys
    var tweakEnabled: Bool = true
    var apiKey: String = "" // Legacy fallback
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

    // Per-provider models & custom endpoint
    var geminiModel: String = "gemini-3.5-flash-lite"
    var groqModel: String = "llama-3.3-70b-versatile"
    var openRouterModel: String = "openrouter/free"
    var customBaseURL: String = ""
    var customModel: String = ""

    // Vietnamese expressive neural female voice settings (EverAI, FPT.AI Free, Gemini Free, Custom TTS, Google, iOS)
    var vietnameseMode: Bool = true
    var vietnameseVoice: Bool = true
    var ttsEngine: String = "GeminiNeural"     // "FPTNeural", "GeminiNeural", "CustomTTS", "EverAI", "Google", "iOS"
    var everaiApiKey: String = ""
    var everaiVoiceCode: String = "vi_female_thuytrang_mb"
    var everaiModel: String = "everai-v2.0"
    var fptApiKey: String = ""
    var fptVoice: String = "banmai"            // "banmai", "linhsan", "myan"
    var geminiTTSVoice: String = "Vindemiatrix" // "Vindemiatrix", "Sulafat", "Aoede", "Leda"
    var geminiTTSModel: String = "gemini-3.8-flash-lite-tts"
    var customTTSUrl: String = ""
    var customTTSVoice: String = "ngoc_lan"
    var customTTSApiKey: String = ""
    var speechRate: Double = 1.00
    var showFloatingButton: Bool = true
    var heySiriVietnameseBridge: Bool = true

    // Device & Personal Data tools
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
        let rawEngine = Settings.nonEmpty(dictionary["ttsEngine"] as? String, fallback: "GeminiNeural")
        // Migrate deprecated pitch-shifted engine IDs cleanly to real neural voice
        let validEngines: Set<String> = ["EverAI", "GeminiNeural", "FPTNeural", "CustomTTS", "Google", "iOS"]
        self.ttsEngine = validEngines.contains(rawEngine) ? rawEngine : "GeminiNeural"
        self.everaiApiKey = (dictionary["everaiApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.everaiVoiceCode = Settings.nonEmpty(dictionary["everaiVoiceCode"] as? String, fallback: "vi_female_thuytrang_mb")
        self.everaiModel = Settings.nonEmpty(dictionary["everaiModel"] as? String, fallback: "everai-v2.0")
        self.fptApiKey = (dictionary["fptApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.fptVoice = Settings.nonEmpty(dictionary["fptVoice"] as? String, fallback: "banmai")
        self.geminiTTSVoice = Settings.nonEmpty(dictionary["geminiTTSVoice"] as? String, fallback: "Vindemiatrix")
        self.geminiTTSModel = Settings.nonEmpty(dictionary["geminiTTSModel"] as? String, fallback: "gemini-3.8-flash-lite-tts")
        self.customTTSUrl = (dictionary["customTTSUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.customTTSVoice = Settings.nonEmpty(dictionary["customTTSVoice"] as? String, fallback: "ngoc_lan")
        self.customTTSApiKey = (dictionary["customTTSApiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.speechRate = min(1.5, max(0.75, dictionary["speechRate"] as? Double ?? 1.00))
        self.showFloatingButton = dictionary["showFloatingButton"] as? Bool ?? true
        self.heySiriVietnameseBridge = dictionary["heySiriVietnameseBridge"] as? Bool ?? true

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

    /// Returns the dedicated saved API key for the given provider; only falls back to legacy `apiKey` if no dedicated key exists yet.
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

    static func vietnameseDateContext() -> String {
        let now = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let fmt = DateFormatter()
        fmt.dateFormat = "dd/MM/yyyy HH:mm"
        let todayStr = "\(vietnameseWeekday(for: now)), \(fmt.string(from: now))"
        fmt.dateFormat = "dd/MM/yyyy"
        let tomorrowStr = "\(vietnameseWeekday(for: tomorrow)), \(fmt.string(from: tomorrow))"
        return "Thời gian hiện tại (Hôm nay): \(todayStr). Ngày mai là: \(tomorrowStr)."
    }

    func systemPrompt(includeDeviceTools: Bool = true) -> String {
        let dateLine = Settings.vietnameseDateContext()
        let extra = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = extra.isEmpty ? "" : "\nHướng dẫn thêm từ người dùng: \(extra)"
        let dataContext = brainMemoryAllowed ? PersonalDataStore.shared.buildPromptContext() : ""
        let dataBlock = dataContext.isEmpty ? "" : "\n\n\(dataContext)"

        if vietnameseMode {
            let identity = "Bạn là SiriPlus — trợ lý AI tiếng Việt nhẹ nhàng, thông minh và tự nhiên. Xưng 'mình' và gọi người dùng là 'bạn'. Trả lời ngắn gọn, chính xác, mềm mại để đọc thành tiếng thật mượt mà (không dùng ký tự markdown như **, *, #, `)."

            let toolGuide = includeDeviceTools
                ? """

                Nguyên tắc bộ não cá nhân & công cụ:
                - Toàn bộ phần [GHI CHÚ CÁ NHÂN] và [BỘ NÃO DỮ LIỆU CÁ NHÂN] bên dưới là bộ não trí tuệ riêng của bạn do người dùng cung cấp (chứa thời khóa biểu, thông tin cá nhân, ảnh chụp, tài liệu TXT/PDF...). Mọi câu hỏi dù trực tiếp hay gián tiếp (ví dụ hỏi ngày mai học gì, ai là giáo viên chủ nhiệm, lớp nào, nội dung tài liệu, thông tin cá nhân...) BẮT BUỘC phải tra cứu và trả lời chính xác từ bộ não cá nhân này, tuyệt đối không tự bịa thêm.
                - Khi hỏi thời tiết hoặc nhiệt độ ("hôm nay", "tại đây", hoặc tên thành phố): BẮT BUỘC gọi `get_weather`, tuyệt đối không gọi `open_maps`.
                - Khi nhờ mở ứng dụng (YouTube, Zalo, Facebook, Cài đặt...): BẮT BUỘC gọi `open_app`.
                - Khi người dùng chia sẻ thông tin cá nhân muốn bạn ghi nhớ lâu dài: gọi `save_personal_note`.
                - Khi cần tra cứu kiến thức thực tế bên ngoài: gọi `web_search`.
                """
                : ""

            return "\(identity)\n\(dateLine)\(toolGuide)\(suffix)\(dataBlock)"
        } else {
            return "You are SiriPlus, a helpful, concise personal AI assistant. Keep answers brief, natural, and free of markdown formatting. \(dateLine)\(suffix)\(dataBlock)"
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
                    "name": "save_personal_note",
                    "description": "Permanently saves a personal fact, preference, name, or reminder note about the user",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "note": ["type": "string", "description": "Concise note to remember in Vietnamese"]
                        ],
                        "required": ["note"]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "forget_personal_note",
                    "description": "Deletes saved personal notes matching a keyword",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "keyword": ["type": "string", "description": "Keyword to delete"]
                        ],
                        "required": ["keyword"]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "list_personal_documents",
                    "description": "Lists all images (timetables/photos) and PDF/TXT files uploaded into the user's Personal Data Hub",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any]
                    ]
                ]
            ])
            functions.append([
                "type": "function",
                "function": [
                    "name": "read_personal_document",
                    "description": "Reads the full content of a saved image (such as a timetable / thời khóa biểu) or document (TXT/PDF) from the user's Personal Data Hub",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "Title or topic keyword (e.g. 'thời khóa biểu', filename)"]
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
                    "description": "Reads and analyzes the most recent photo or screenshot in the iPhone Photos library",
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
                    "description": "Reads the text content of a file (PDF, TXT, MD, JSON, CSV) on the iPhone by filename or path",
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
                    "description": "Searches Wikipedia (Vietnamese) and DuckDuckGo for factual information",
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
