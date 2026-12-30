import SwiftUI

struct InstructionStep: View {
    let number: Int
    let text: String
    var urlString: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number).")
                .fontWeight(.semibold)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let urlString = urlString, let url = URL(string: urlString) {
                Button(action: {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }) {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .foregroundColor(.blue)
                }
            }
        }
    }
}

struct APIKeyTutorialView: View {
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 1. Google Gemini (Free Tier)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Obtaining a Free API Key for Gemini (Google AI Studio)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Check if you are in a supported country:", urlString: "https://ai.google.dev/available_regions")
                        InstructionStep(number: 2, text: "Go to Google AI Studio:", urlString: "https://aistudio.google.com/apikey")
                        InstructionStep(number: 3, text: "Login with your Google account or create a new one")
                        InstructionStep(number: 4, text: "Click 'Create API key' (no credit card required)")
                        InstructionStep(number: 5, text: "Copy the generated API key and paste it in SiriPlus Preferences")
                    }
                    .modifier(SPElementStyle())

                    // 2. Groq Cloud (Free Tier)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Obtaining a Free API Key for Groq (Ultra-fast)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Go to Groq Console:", urlString: "https://console.groq.com/keys")
                        InstructionStep(number: 2, text: "Sign in with Google, GitHub, or email (free tier, no card needed)")
                        InstructionStep(number: 3, text: "Click 'Create API Key'")
                        InstructionStep(number: 4, text: "Select Groq in SiriPlus Preferences and paste your key")
                    }
                    .modifier(SPElementStyle())

                    // 3. OpenRouter (Free Tier)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Obtaining a Free API Key for OpenRouter (openrouter/free)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Go to OpenRouter Keys:", urlString: "https://openrouter.ai/keys")
                        InstructionStep(number: 2, text: "Create a free account and click 'Create Key'")
                        InstructionStep(number: 3, text: "Select OpenRouter and keep model 'openrouter/free' (auto-routes to active free models)")
                        InstructionStep(number: 4, text: "Paste the API key in SiriPlus Preferences")
                    }
                    .modifier(SPElementStyle())

                    // 4. OpenAI ChatGPT (Paid)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Obtaining an API Key for ChatGPT from OpenAI")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Go to the OpenAI website:", urlString: "https://platform.openai.com")
                        InstructionStep(number: 2, text: "Log in or create a new account")
                        InstructionStep(number: 3, text: "Setup payment information under Settings -> Billing")
                        InstructionStep(number: 4, text: "Navigate to the Settings -> API key page")
                        InstructionStep(number: 5, text: "Create new secret key")
                        InstructionStep(number: 6, text: "Copy the generated API key")
                        InstructionStep(number: 7, text: "Paste the API key in SiriPlus Preferences in the API key field")
                    }
                    .modifier(SPElementStyle())
                }
                .padding(.all)
            }
            .navigationBarTitle("API Key Tutorial", displayMode: .inline)
            .navigationBarItems(trailing: Button("Done") {
                presentationMode.wrappedValue.dismiss()
            })
        }
    }
}
