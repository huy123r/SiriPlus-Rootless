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
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. Lấy Groq API Key (Miễn phí, siêu nhanh)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Mở trang Groq Console:", urlString: "https://console.groq.com/keys")
                        InstructionStep(number: 2, text: "Đăng nhập Google / GitHub (miễn phí, không cần thẻ)")
                        InstructionStep(number: 3, text: "Nhấn 'Create API Key', sao chép và dán vào mục Groq API Key")
                    }
                    .modifier(SPElementStyle())

                    VStack(alignment: .leading, spacing: 10) {
                        Text("2. Lấy Gemini API Key (Miễn phí AI + Giọng Nữ Neural)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Mở Google AI Studio:", urlString: "https://aistudio.google.com/apikey")
                        InstructionStep(number: 2, text: "Đăng nhập tài khoản Google của bạn")
                        InstructionStep(number: 3, text: "Nhấn 'Create API key' và dán vào mục Gemini API Key")
                    }
                    .modifier(SPElementStyle())

                    VStack(alignment: .leading, spacing: 10) {
                        Text("3. Lấy EverAI API Key (Giọng nữ Thùy Trang V2.0)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Mở trang quản lý API EverAI:", urlString: "https://www.everai.vn/api")
                        InstructionStep(number: 2, text: "Tạo / sao chép API Key từ tài khoản EverAI của bạn")
                        InstructionStep(number: 3, text: "Chọn nguồn giọng đọc 'EverAI V2.0 — Thùy Trang' và dán key vào")
                    }
                    .modifier(SPElementStyle())

                    VStack(alignment: .leading, spacing: 10) {
                        Text("4. Lấy OpenRouter API Key (Miễn phí openrouter/free)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Mở trang OpenRouter Keys:", urlString: "https://openrouter.ai/keys")
                        InstructionStep(number: 2, text: "Tạo khóa mới và dán vào mục OpenRouter API Key")
                    }
                    .modifier(SPElementStyle())

                    VStack(alignment: .leading, spacing: 10) {
                        Text("5. Lấy FPT.AI API Key (Giọng Ban Mai / Linh San)")
                            .font(.headline)
                        InstructionStep(number: 1, text: "Mở FPT.AI Console:", urlString: "https://console.fpt.ai/")
                        InstructionStep(number: 2, text: "Tạo dự án TTS và sao chép API Key dán vào mục FPT.AI")
                    }
                    .modifier(SPElementStyle())
                }
                .padding(.all)
            }
            .navigationBarTitle("API Key Tutorial", displayMode: .inline)
            .navigationBarItems(trailing: Button("Xong") {
                presentationMode.wrappedValue.dismiss()
            })
        }
    }
}
