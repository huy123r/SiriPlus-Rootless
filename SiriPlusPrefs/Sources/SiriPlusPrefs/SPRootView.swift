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
            VStack(alignment: .leading, spacing: 20) {
                Group {
                    // Enable / Disable Tweak
                    SPToggleView(isOn: $preferences.tweakEnabled) {
                        HStack {
                            Image(systemName: "power")
                            Text("Enable SiriPlus")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: preferences.tweakEnabled ? "checkmark.circle" : "xmark.circle")
                                .foregroundColor(preferences.tweakEnabled ? .green : .red)
                        }
                    }

                    // J.A.R.V.I.S. Mark XLII Arc Reactor & Voice Settings (v3.1)
                    SPToggleView(isOn: $preferences.showFloatingButton) {
                        HStack {
                            Image(systemName: "scope")
                            Text("Nút nổi Lò Phản Ứng J.A.R.V.I.S.")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: preferences.showFloatingButton ? "checkmark.circle" : "xmark.circle")
                                .foregroundColor(preferences.showFloatingButton ? .green : .red)
                        }
                    }

                    Button(action: {
                        SPNotificationManager.postNotification(name: "com.uckermark.siriplus/open_panel")
                    }) {
                        HStack {
                            Image(systemName: "mic.circle.fill")
                                .foregroundColor(.blue)
                            Text("Mở Bảng HUD J.A.R.V.I.S. (Hội thoại & Trí não)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .modifier(SPElementStyle())
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "waveform")
                            Text("J.A.R.V.I.S. & Giọng Tiếng Việt")
                                .fontWeight(.semibold)
                        }

                        Toggle("Phong cách J.A.R.V.I.S. (xưng Tôi / Ngài)", isOn: $preferences.jarvisPersona)
                        Toggle("Trả lời bằng Tiếng Việt", isOn: $preferences.vietnameseMode)
                        Toggle("Bật giọng đọc Tiếng Việt", isOn: $preferences.vietnameseVoice)

                        if preferences.vietnameseVoice {
                            Divider()
                            HStack {
                                Text("Giọng đọc")
                                Spacer()
                                Picker(preferences.ttsEngine, selection: $preferences.ttsEngine) {
                                    Text("Nữ trẻ trung, nhẹ nhàng (Miễn phí, mọi key)").tag("YoungFemale")
                                    Text("Nữ Studio Gemini (Dùng key Gemini)").tag("GeminiFemale")
                                    Text("Google Tiếng Việt tự nhiên (Nguyên bản)").tag("Google")
                                    Text("J.A.R.V.I.S. Nam trầm (Miễn phí, mọi key)").tag("JarvisDSP")
                                    Text("J.A.R.V.I.S. Nam Studio Gemini").tag("JarvisGemini")
                                    Text("iOS Offline (Linh)").tag("iOS")
                                }
                                .pickerStyle(MenuPickerStyle())
                            }

                            if preferences.ttsEngine == "GeminiFemale" {
                                HStack {
                                    Text("Giọng nữ Gemini")
                                    Spacer()
                                    Picker(preferences.geminiTTSVoice, selection: $preferences.geminiTTSVoice) {
                                        Text("Aoede (Trẻ trung, nhẹ nhàng)").tag("Aoede")
                                        Text("Leda (Mềm mại, êm tai)").tag("Leda")
                                        Text("Kore (Dịu dàng, thanh lịch)").tag("Kore")
                                        Text("Zephyr (Trong trẻo, tươi tắn)").tag("Zephyr")
                                    }
                                    .pickerStyle(MenuPickerStyle())
                                }
                                TextField("gemini-2.5-flash-preview-tts", text: $preferences.geminiTTSModel)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            }

                            if preferences.ttsEngine == "JarvisGemini" {
                                HStack {
                                    Text("Giọng nam Gemini")
                                    Spacer()
                                    Picker(preferences.geminiTTSVoice, selection: $preferences.geminiTTSVoice) {
                                        Text("Charon (Trầm, điềm tĩnh)").tag("Charon")
                                        Text("Orus (Chững chạc, dứt khoát)").tag("Orus")
                                        Text("Fenrir (Mạnh mẽ)").tag("Fenrir")
                                    }
                                    .pickerStyle(MenuPickerStyle())
                                }
                                TextField("gemini-2.5-flash-preview-tts", text: $preferences.geminiTTSModel)
                                    .textFieldStyle(RoundedBorderTextFieldStyle())
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            }

                            if preferences.ttsEngine == "YoungFemale" {
                                HStack {
                                    Image(systemName: "tuningfork")
                                    Text(String(format: "Độ trong trẻo giọng nữ: +%.0f cents", preferences.femalePitchCents))
                                        .font(.subheadline)
                                }
                                Slider(value: $preferences.femalePitchCents, in: 0.0...160.0, step: 10.0)
                            }

                            if preferences.ttsEngine == "JarvisDSP" {
                                HStack {
                                    Image(systemName: "tuningfork")
                                    Text(String(format: "Độ trầm giọng nam: %.0f cents", preferences.jarvisPitchCents))
                                        .font(.subheadline)
                                }
                                Slider(value: $preferences.jarvisPitchCents, in: -420.0...0.0, step: 20.0)
                            }

                            HStack {
                                Image(systemName: "gauge")
                                Text(String(format: "Tốc độ đọc: %.2fx", preferences.speechRate))
                                    .font(.subheadline)
                            }
                            Slider(value: $preferences.speechRate, in: 0.8...1.5, step: 0.05)
                        }
                    }
                    .modifier(SPElementStyle())

                    // Backend & Provider Selection Card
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
                                Spacer()
                                Picker(preferences.selectedAI, selection: $preferences.selectedAI) {
                                    Text("Gemini (Free)").tag("Gemini")
                                    Text("Groq (Free)").tag("Groq")
                                    Text("OpenRouter (Free)").tag("OpenRouter")
                                    Text("ChatGPT (OpenAI)").tag("ChatGPT")
                                    Text("Custom OpenAI API").tag("Custom")
                                }
                                .pickerStyle(MenuPickerStyle())
                            }

                            Divider()

                            modelSelectorView()
                        }
                    }
                    .modifier(SPElementStyle())

                    // Per-Provider Saved API Key Card (each provider remembers its own key automatically)
                    if preferences.selectedBackend == "Advanced" {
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
                                preferences.selectedAI == "Custom" ? "Optional for local servers" : "Dán \(preferences.selectedAI) API Key (tự lưu riêng)",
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
                                    Text("Đã lưu sẵn key: \(savedList)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .modifier(SPElementStyle())
                    }
                }

                Group {
                    // Context Length Slider (shown in Advanced mode)
                    if preferences.selectedBackend == "Advanced" {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: "bubble.left.and.bubble.right")
                                Text(String(format: "Context length: %d", Int(preferences.contextLength)))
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

                    // Custom Instructions Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "text.book.closed")
                            Text("Custom Instructions")
                                .fontWeight(.semibold)
                            Spacer()
                            Button(action: { activeAlert = .customInstructionsInfo }) {
                                Image(systemName: "info.circle")
                                    .foregroundColor(.blue)
                            }
                        }

                        TextField("Optional", text: $preferences.customInstructions)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                    }
                    .modifier(SPElementStyle())

                    // Temperature Slider Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: temperatureIcon)
                            Text(String(format: "Temperature: %.1f", preferences.temperature))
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

                    // Functions Navigation
                    NavigationLink(destination: SPFunctionView(preferences: preferences)) {
                        HStack {
                            Image(systemName: "wrench.and.screwdriver")
                            Text("Functions")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                        .modifier(SPElementStyle())
                    }

                    // Reset Chat Context Button
                    Button(action: {
                        SPNotificationManager.postNotification(name: "com.uckermark.siriplus/reset")
                        activeAlert = .resetConfirmation
                    }) {
                        HStack {
                            Image(systemName: "wand.and.stars")
                            Text("Reset chat context")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .modifier(SPElementStyle())
                    }

                    // Credits Navigation
                    NavigationLink(destination: SPCreditsView()) {
                        HStack {
                            Image(systemName: "person.3")
                            Text("Credits")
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
                    title: Text("Using a custom API key"),
                    message: Text("To use a mode different from Managed, you need to provide an API key for accessing the AI models directly.\nIf you're unsure how to obtain an API key, don't worry!\nSimply tap on the info icon next to the API key field for more guidance."),
                    dismissButton: .default(Text("OK"))
                )
            case .apiKeyInfo:
                return Alert(
                    title: Text("API Key"),
                    message: Text("An API key is a unique identifier that allows you to access services or data from a provider's API. \nTo use SiriPlus you need to get an API key from one of the supported APIs."),
                    primaryButton: .default(Text("API Key Tutorial")) {
                        showTutorialSheet = true
                    },
                    secondaryButton: .cancel(Text("Close"))
                )
            case .contextInfo:
                return Alert(
                    title: Text("Context length"),
                    message: Text("Adjusting this slider changes how much of the conversation history the AI considers.\n\nShorter context: Focused on recent conversation.\nLonger context: Considers more of the conversation.\n\nThe whole conversation will have about 0.75 times the amount of words as it has tokens."),
                    dismissButton: .default(Text("OK"))
                )
            case .customInstructionsInfo:
                return Alert(
                    title: Text("Custom Instructions"),
                    message: Text("Define who the AI responds as and how it should answer:\n\nRespond As: Choose the persona or character the AI should embody.\n\nAnswer Style: Specify how the AI should reply.\n\nExample: \"You are Albert Einstein, a brilliant physicist known for your groundbreaking theories. You respond in precise and scientific language.\""),
                    dismissButton: .default(Text("OK"))
                )
            case .temperatureInfo:
                return Alert(
                    title: Text("Temperature"),
                    message: Text("Lower values for temperature result in more predictable responses, while higher values generate more creative results."),
                    dismissButton: .default(Text("OK"))
                )
            case .resetConfirmation:
                return Alert(
                    title: Text("Chat Reset"),
                    message: Text("Conversation history has been cleared."),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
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
        default: // "Custom"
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
