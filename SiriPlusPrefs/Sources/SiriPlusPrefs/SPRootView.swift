import SwiftUI

private enum SPRootAlert: Int, Identifiable {
    case welcome
    case apiKeyInfo
    case contextInfo
    case customInstructionsInfo
    case temperatureInfo
    case resetConfirmation

    var id: Int { rawValue }
}

struct SPRootView: View {
    @ObservedObject var preferences = SPPreferenceStorage.shared
    @State private var activeAlert: SPRootAlert?
    @State private var showTutorialSheet = false
    @State private var ttsDiagnosticStatus: String = ""

    private var temperatureIcon: String {
        if preferences.temperature <= 0.3 {
            return "thermometer.snowflake"
        } else if preferences.temperature > 0.7 {
            return "thermometer.sun"
        } else {
            return "thermometer"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    // 1. Bật / Tắt Tweak
                    SPToggleView(isOn: $preferences.tweakEnabled) {
                        HStack {
                            Image(systemName: "power")
                            Text("Bật SiriPlus")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: preferences.tweakEnabled ? "checkmark.circle" : "xmark.circle")
                                .foregroundColor(preferences.tweakEnabled ? .green : .red)
                        }
                    }

                    // 2. Nút trợ lý nổi & Giữ để nói
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $preferences.showFloatingButton) {
                            HStack {
                                Image(systemName: "waveform.circle")
                                Text("Hiển thị nút trợ lý nổi trên màn hình")
                            }
                        }
                        Text("Nhấn giữ nút nổi để nói câu hỏi trực tiếp, chạm 1 lần vào nút để gửi cho AI xử lý và đọc câu trả lời.")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Divider()

                        Toggle(isOn: $preferences.heySiriVietnameseBridge) {
                            HStack {
                                Image(systemName: "mic.badge.plus")
                                Text("Chuyển \"Hey Siri\" sang Tiếng Việt")
                            }
                        }
                        Text("Khi bạn gọi \"Hey Siri\" trên iOS 15, SiriPlus sẽ tự tắt Siri tiếng Anh và mở ngay micro nhận diện Tiếng Việt chuẩn (tự gửi khi ngừng nói hoặc chạm nút nổi).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .modifier(SPElementStyle())

                    // 3. Kho Dữ Liệu Cá Nhân — Bộ não trí tuệ riêng của AI
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "brain.head.profile")
                                .foregroundColor(.blue)
                            Text("Kho Dữ Liệu Cá Nhân (Bộ não AI)")
                                .fontWeight(.semibold)
                        }

                        Text("Đây là bộ não trí tuệ riêng của SiriPlus. Mọi ảnh, tệp TXT/PDF và ghi chú bạn nạp vào đây sẽ được AI ghi nhớ lâu dài và tự động sử dụng để trả lời đúng thông tin của riêng bạn.")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        HStack(spacing: 10) {
                            Button(action: {
                                SPNotificationManager.postNotification(name: "com.uckermark.siriplus/open_data_hub")
                            }) {
                                HStack {
                                    Image(systemName: "doc.badge.plus")
                                    Text("Nạp Ảnh / TXT / PDF")
                                        .fontWeight(.medium)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.blue.opacity(0.15))
                                .foregroundColor(.blue)
                                .cornerRadius(10)
                            }

                            Button(action: {
                                SPNotificationManager.postNotification(name: "com.uckermark.siriplus/open_panel")
                            }) {
                                HStack {
                                    Image(systemName: "mic.fill")
                                    Text("Mở Trợ Lý")
                                        .fontWeight(.medium)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.purple.opacity(0.15))
                                .foregroundColor(.purple)
                                .cornerRadius(10)
                            }
                        }
                    }
                    .modifier(SPElementStyle())

                    // 4. Giọng đọc Nữ Tiếng Việt truyền cảm (EverAI Thùy Trang / Gemini Neural / FPT.AI)
                    voiceSettingsCard()

                    // 5. Backend & AI Provider (Giữ tiếng Anh theo yêu cầu)
                    backendCard()

                    // 6. Per-Provider Saved API Key (Giữ tiếng Anh phần API Key)
                    if preferences.selectedBackend == "Advanced" {
                        apiKeyCard()
                    }
                }

                Group {
                    // 7. Độ dài ngữ cảnh
                    if preferences.selectedBackend == "Advanced" {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: "bubble.left.and.bubble.right")
                                Text(String(format: "Độ dài ngữ cảnh: %d", Int(preferences.contextLength)))
                                    .fontWeight(.semibold)
                                Spacer()
                                Button(action: { activeAlert = .contextInfo }) {
                                    Image(systemName: "info.circle")
                                        .foregroundColor(.blue)
                                }
                            }

                            Slider(value: $preferences.contextLength, in: 512.0...8192.0, step: 512.0)
                        }
                        .modifier(SPElementStyle())
                    }

                    // 8. Hướng dẫn tùy chỉnh
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "text.book.closed")
                            Text("Hướng dẫn tùy chỉnh cho AI")
                                .fontWeight(.semibold)
                            Spacer()
                            Button(action: { activeAlert = .customInstructionsInfo }) {
                                Image(systemName: "info.circle")
                                    .foregroundColor(.blue)
                            }
                        }

                        TextField("Tùy chọn (ví dụ: Trả lời ngắn gọn, thân thiện)", text: $preferences.customInstructions)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                    }
                    .modifier(SPElementStyle())

                    // 9. Độ sáng tạo
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: temperatureIcon)
                            Text(String(format: "Độ sáng tạo: %.1f", preferences.temperature))
                                .fontWeight(.semibold)
                            Spacer()
                            Button(action: { activeAlert = .temperatureInfo }) {
                                Image(systemName: "info.circle")
                                    .foregroundColor(.blue)
                            }
                        }

                        Slider(value: $preferences.temperature, in: 0.0...1.0, step: 0.1)
                    }
                    .modifier(SPElementStyle())

                    // 10. Công cụ & Quyền truy cập
                    NavigationLink(destination: SPFunctionView(preferences: preferences)) {
                        HStack {
                            Image(systemName: "wrench.and.screwdriver")
                            Text("Công cụ & Quyền truy cập")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                        .modifier(SPElementStyle())
                    }

                    // 11. Xóa lịch sử trò chuyện
                    Button(action: {
                        SPNotificationManager.postNotification(name: "com.uckermark.siriplus/reset")
                        activeAlert = .resetConfirmation
                    }) {
                        HStack {
                            Image(systemName: "arrow.counterclockwise")
                            Text("Xóa lịch sử trò chuyện")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .modifier(SPElementStyle())
                    }

                    // 12. Thông tin & Tác giả
                    NavigationLink(destination: SPCreditsView()) {
                        HStack {
                            Image(systemName: "person.3")
                            Text("Thông tin & Tác giả")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                        .modifier(SPElementStyle())
                    }
                }
            }
            .padding(.all)
        }
        .sheet(isPresented: $showTutorialSheet) {
            APIKeyTutorialView()
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .welcome:
                return Alert(
                    title: Text("Dùng API Key cá nhân"),
                    message: Text("Ở chế độ API Key, bạn cần nhập khóa API của nhà cung cấp AI (Groq, Gemini, OpenRouter đều có gói miễn phí).\nNhấn biểu tượng chữ (i) cạnh mục API Key để xem hướng dẫn lấy khóa miễn phí."),
                    dismissButton: .default(Text("Đã hiểu"))
                )
            case .apiKeyInfo:
                return Alert(
                    title: Text("API Key"),
                    message: Text("Mỗi nhà cung cấp (Groq, Gemini, OpenRouter, ChatGPT, Custom) sẽ được lưu API Key riêng biệt để bạn chuyển đổi qua lại nhanh chóng mà không cần dán lại."),
                    primaryButton: .default(Text("Hướng dẫn lấy API Key")) {
                        showTutorialSheet = true
                    },
                    secondaryButton: .cancel(Text("Đóng"))
                )
            case .contextInfo:
                return Alert(
                    title: Text("Độ dài ngữ cảnh"),
                    message: Text("Điều chỉnh lượng lịch sử hội thoại mà AI ghi nhớ trong cuộc trò chuyện hiện tại. Giá trị lớn hơn giúp nhớ nhiều câu trước hơn."),
                    dismissButton: .default(Text("Đã hiểu"))
                )
            case .customInstructionsInfo:
                return Alert(
                    title: Text("Hướng dẫn tùy chỉnh"),
                    message: Text("Thiết lập phong cách trả lời riêng cho trợ lý AI.\nVí dụ: \"Trả lời ngắn gọn tối đa 3 câu, dùng giọng văn nhẹ nhàng gần gũi.\""),
                    dismissButton: .default(Text("Đã hiểu"))
                )
            case .temperatureInfo:
                return Alert(
                    title: Text("Độ sáng tạo"),
                    message: Text("Giá trị thấp (0.2 - 0.5) cho câu trả lời chính xác, bám sát dữ liệu. Giá trị cao (0.7 - 1.0) cho câu trả lời tự nhiên, sáng tạo hơn."),
                    dismissButton: .default(Text("Đã hiểu"))
                )
            case .resetConfirmation:
                return Alert(
                    title: Text("Đã làm mới hội thoại"),
                    message: Text("Lịch sử trò chuyện đã được xóa sạch. Các tệp và ảnh trong Kho Dữ Liệu Cá Nhân vẫn được giữ nguyên."),
                    dismissButton: .default(Text("Đóng"))
                )
            }
        }
    }

    // MARK: - Modular Cards (keeps every SwiftUI ViewBuilder cleanly under 10 children)

    private func voiceSettingsCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform")
                Text("Giọng đọc Tiếng Việt")
                    .fontWeight(.semibold)
            }

            Toggle("Trả lời bằng Tiếng Việt", isOn: $preferences.vietnameseMode)
            Toggle("Bật giọng đọc Tiếng Việt", isOn: $preferences.vietnameseVoice)

            if preferences.vietnameseVoice {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nguồn giọng đọc")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Picker("Nguồn giọng đọc", selection: $preferences.ttsEngine) {
                        Text("FPT.AI Neural (Miễn phí 100k/tháng)").tag("FPTNeural")
                        Text("Gemini Neural Nữ (AI Studio miễn phí)").tag("GeminiNeural")
                        Text("Custom TTS Miễn phí (VieNeu / Piper)").tag("CustomTTS")
                        Text("EverAI V2.0 — Thùy Trang").tag("EverAI")
                        Text("Google Tiếng Việt (Không cần key)").tag("Google")
                        Text("iOS Ngoại tuyến (Giọng Linh)").tag("iOS")
                    }
                    .pickerStyle(MenuPickerStyle())
                    .labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                voiceEngineDetailView()

                HStack {
                    Image(systemName: "gauge")
                    Text(String(format: "Tốc độ đọc: %.2fx", preferences.speechRate))
                        .font(.subheadline)
                }
                Slider(value: $preferences.speechRate, in: 0.75...1.40, step: 0.05)

                Button(action: {
                    ttsDiagnosticStatus = "Đang kiểm tra giọng đọc..."
                    SPNotificationManager.postNotification(name: "com.uckermark.siriplus")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        SPNotificationManager.postNotification(name: "com.uckermark.siriplus/test_voice")
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        refreshTTSStatus()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                        refreshTTSStatus()
                    }
                }) {
                    HStack {
                        Image(systemName: "play.circle.fill")
                        Text("Nghe thử giọng đọc ngay")
                            .fontWeight(.medium)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Color.green.opacity(0.16))
                    .foregroundColor(.green)
                    .cornerRadius(10)
                }

                if !ttsDiagnosticStatus.isEmpty {
                    Text(ttsDiagnosticStatus)
                        .font(.caption)
                        .foregroundColor(ttsDiagnosticStatus.contains("Hoạt động tốt") ? .green : .orange)
                }
            }
        }
        .onAppear {
            refreshTTSStatus()
        }
        .modifier(SPElementStyle())
    }

    private func refreshTTSStatus() {
        let path = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusData/tts_status.txt")
        if let txt = try? String(contentsOfFile: path, encoding: .utf8) {
            ttsDiagnosticStatus = txt.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ViewBuilder
    private func voiceEngineDetailView() -> some View {
        if preferences.ttsEngine == "EverAI" {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Giọng EverAI")
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    Picker(preferences.everaiVoiceCode, selection: $preferences.everaiVoiceCode) {
                        Text("Thùy Trang (Nữ Bắc)").tag("vi_female_thuytrang_mb")
                        Text("Hà Linh (Nữ Bắc)").tag("vi_female_halinh_mb")
                        Text("Hoài An (Nữ Bắc)").tag("vi_female_hoaian_mb")
                        Text("Huyền Anh (Nữ Bắc)").tag("vi_female_huyenanh_mb")
                        Text("Kiều Nhi (Nữ Nam)").tag("vi_female_kieunhi_mn")
                        Text("Hạ Cúc (Nữ Bắc)").tag("vi_female_hacuc_mb")
                    }
                    .pickerStyle(MenuPickerStyle())
                    .lineLimit(1)
                }

                SecureField("Dán EverAI API Key (everai.vn/api)", text: $preferences.everaiApiKey)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                TextField("Mã giọng (mặc định: vi_female_thuytrang_mb)", text: $preferences.everaiVoiceCode)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                HStack {
                    Text("Mô hình: everai-v2.0")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Lấy key EverAI") {
                        if let url = URL(string: "https://www.everai.vn/api") {
                            UIApplication.shared.open(url, options: [:], completionHandler: nil)
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.blue)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        } else if preferences.ttsEngine == "GeminiNeural" {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Giọng Neural")
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    Picker(preferences.geminiTTSVoice, selection: $preferences.geminiTTSVoice) {
                        Text("Vindemiatrix (Nhẹ nhàng)").tag("Vindemiatrix")
                        Text("Sulafat (Ấm áp)").tag("Sulafat")
                        Text("Aoede (Trẻ trung)").tag("Aoede")
                        Text("Leda (Trong trẻo)").tag("Leda")
                    }
                    .pickerStyle(MenuPickerStyle())
                    .lineLimit(1)
                }
                SecureField("Dán Gemini API Key (aistudio.google.com)", text: $preferences.geminiApiKey)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                Text("Đồng bộ với Gemini API Key (dùng được ngay cả khi chat bằng Groq). Tự dò mô hình TTS mới nhất.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if preferences.ttsEngine == "FPTNeural" {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Giọng FPT.AI")
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    Picker(preferences.fptVoice, selection: $preferences.fptVoice) {
                        Text("Ban Mai (Nữ Bắc)").tag("banmai")
                        Text("Linh San (Nữ Nam)").tag("linhsan")
                        Text("Mỹ An (Nữ Trung)").tag("myan")
                    }
                    .pickerStyle(MenuPickerStyle())
                    .lineLimit(1)
                }
                SecureField("Dán FPT.AI API Key miễn phí (console.fpt.ai)", text: $preferences.fptApiKey)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                HStack {
                    Text("Miễn phí 100.000 ký tự/tháng, không cần thẻ.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Lấy key miễn phí") {
                        if let url = URL(string: "https://console.fpt.ai") {
                            UIApplication.shared.open(url, options: [:], completionHandler: nil)
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.blue)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        } else if preferences.ttsEngine == "CustomTTS" {
            VStack(alignment: .leading, spacing: 8) {
                TextField("URL máy chủ (/v1/audio/speech)", text: $preferences.customTTSUrl)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                TextField("Tên giọng (ví dụ: ngoc_lan hoặc thuytrang)", text: $preferences.customTTSVoice)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                SecureField("API Key / Token (để trống nếu không cần)", text: $preferences.customTTSApiKey)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                Text("Hỗ trợ máy chủ TTS miễn phí chuẩn OpenAI /v1/audio/speech (VieNeu-TTS clone giọng Thùy Trang hoặc Piper TTS).")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // Keep BACKEND section in English as requested
    private func backendCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "cpu")
                Text("Backend")
                    .fontWeight(.semibold)
            }

            Picker("Backend", selection: $preferences.selectedBackend) {
                Text("API Key (Free / Own)").tag("Advanced")
                Text("Managed").tag("Managed")
            }
            .pickerStyle(SegmentedPickerStyle())
            .onChange(of: preferences.selectedBackend) { newValue in
                if newValue == "Advanced" && !preferences.welcomeAlertShown {
                    preferences.welcomeAlertShown = true
                    activeAlert = .welcome
                }
            }

            if preferences.selectedBackend == "Advanced" {
                Divider()

                HStack {
                    Text("AI Provider")
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    Picker(preferences.selectedAI, selection: $preferences.selectedAI) {
                        Text("Gemini (Free)").tag("Gemini")
                        Text("Groq (Free)").tag("Groq")
                        Text("OpenRouter (Free)").tag("OpenRouter")
                        Text("ChatGPT (OpenAI)").tag("ChatGPT")
                        Text("Custom OpenAI").tag("Custom")
                    }
                    .pickerStyle(MenuPickerStyle())
                    .lineLimit(1)
                }

                Divider()

                modelSelectorView()
            }
        }
        .modifier(SPElementStyle())
    }

    // Keep API KEY section in English as requested
    private func apiKeyCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "key")
                Text("\(preferences.selectedAI) API Key")
                    .fontWeight(.semibold)
                Spacer()
                Button(action: { activeAlert = .apiKeyInfo }) {
                    Image(systemName: "info.circle")
                        .foregroundColor(.blue)
                }
            }

            SecureField(
                preferences.selectedAI == "Custom" ? "Optional for local servers" : "Paste \(preferences.selectedAI) API Key",
                text: activeProviderAPIKeyBinding()
            )
            .id("apikey-\(preferences.selectedAI)")
            .textFieldStyle(RoundedBorderTextFieldStyle())
            .autocapitalization(.none)
            .disableAutocorrection(true)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        (activeProviderAPIKeyBinding().wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && preferences.selectedAI != "Custom")
                            ? Color.red : Color.clear,
                        lineWidth: 2
                    )
            )

            let savedList = savedKeyProvidersSummary()
            if !savedList.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                    Text("Saved API Keys: \(savedList)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .modifier(SPElementStyle())
    }

    private func activeProviderAPIKeyBinding() -> Binding<String> {
        switch preferences.selectedAI {
        case "Gemini": return $preferences.geminiApiKey
        case "Groq": return $preferences.groqApiKey
        case "OpenRouter": return $preferences.openRouterApiKey
        case "ChatGPT": return $preferences.chatGPTApiKey
        case "Custom": return $preferences.customApiKey
        default: return $preferences.apiKey
        }
    }

    private func savedKeyProvidersSummary() -> String {
        var names: [String] = []
        if !preferences.groqApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append("Groq") }
        if !preferences.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append("Gemini") }
        if !preferences.openRouterApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append("OpenRouter") }
        if !preferences.chatGPTApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append("ChatGPT") }
        if !preferences.customApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append("Custom") }
        return names.joined(separator: ", ")
    }

    @ViewBuilder
    private func modelSelectorView() -> some View {
        switch preferences.selectedAI {
        case "Gemini":
            providerModelEditor(
                presets: SPPreferenceStorage.geminiModels,
                binding: $preferences.geminiModel,
                placeholder: "e.g. gemini-3.5-flash-lite"
            )
        case "Groq":
            providerModelEditor(
                presets: SPPreferenceStorage.groqModels,
                binding: $preferences.groqModel,
                placeholder: "e.g. llama-3.3-70b-versatile"
            )
        case "OpenRouter":
            providerModelEditor(
                presets: SPPreferenceStorage.openRouterModels,
                binding: $preferences.openRouterModel,
                placeholder: "e.g. openrouter/free"
            )
        case "ChatGPT":
            providerModelEditor(
                presets: SPPreferenceStorage.chatGPTModels,
                binding: $preferences.gptModel,
                placeholder: "e.g. gpt-4o-mini"
            )
        default:
            VStack(alignment: .leading, spacing: 8) {
                Text("Base URL (OpenAI-compatible)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("https://api.cerebras.ai/v1", text: $preferences.customBaseURL)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                Text("Model ID")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("e.g. llama3.1-8b", text: $preferences.customModel)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
        }
    }

    private func providerModelEditor(presets: [String], binding: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Model")
                Spacer()
                Menu {
                    ForEach(presets, id: \.self) { preset in
                        Button(action: { binding.wrappedValue = preset }) {
                            if binding.wrappedValue == preset {
                                Label(preset, systemImage: "checkmark")
                            } else {
                                Text(preset)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Presets")
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .foregroundColor(.blue)
                }
            }

            TextField(placeholder, text: binding)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .autocapitalization(.none)
                .disableAutocorrection(true)
        }
    }
}
