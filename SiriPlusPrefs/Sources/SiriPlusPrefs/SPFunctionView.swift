import SwiftUI

struct SPFunctionView: View {
    @ObservedObject var preferences: SPPreferenceStorage
    @State private var showInfoAlert = false

    private var showsGeminiWarning: Bool {
        preferences.selectedBackend == "Managed" || preferences.selectedAI == "Gemini"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Group {
                    if showsGeminiWarning {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text("Please note that enabling functions may significantly reduce the quality of responses when using Gemini or Managed. Unfortunately, there are currently no solutions available to mitigate this issue")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .modifier(SPElementStyle())
                    }

                    SPFunctionToggleView(iconName: "cloud.sun", title: "Thời tiết & Nhiệt độ hiện tại", bindTo: $preferences.weatherAllowed)
                    SPFunctionToggleView(iconName: "magnifyingglass", title: "Tra cứu kiến thức trực tuyến", bindTo: $preferences.webSearchAllowed)
                    SPFunctionToggleView(iconName: "tray.full", title: "Trí nhớ & Kho Ảnh/Tệp Jarvis", bindTo: $preferences.brainMemoryAllowed)
                    SPFunctionToggleView(iconName: "app.badge", title: "Mở ứng dụng (Open Apps)", bindTo: $preferences.openAppAllowed)
                    SPFunctionToggleView(iconName: "photo", title: "Đọc ảnh mới nhất (Photos Vision)", bindTo: $preferences.readPhotosAllowed)
                    SPFunctionToggleView(iconName: "doc.text", title: "Đọc & tìm tệp PDF/TXT (Files)", bindTo: $preferences.readFilesAllowed)
                }

                Group {
                    SPFunctionToggleView(iconName: "envelope", title: "Send email", bindTo: $preferences.sendMailAllowed)
                    SPFunctionToggleView(iconName: "gearshape", title: "System info", bindTo: $preferences.sysInfoAllowed)
                    SPFunctionToggleView(iconName: "calendar", title: "Add calendar entry", bindTo: $preferences.calendarEntryAllowed)
                    SPFunctionToggleView(iconName: "person.crop.circle", title: "Access contacts", bindTo: $preferences.accessContactsAllowed)
                    SPFunctionToggleView(iconName: "phone", title: "Phone call", bindTo: $preferences.phoneCallAllowed)
                    SPFunctionToggleView(iconName: "map", title: "Open maps", bindTo: $preferences.openMapsAllowed)
                }
            }
            .padding(.all)
        }
        .navigationBarTitle("Functions", displayMode: .inline)
        .navigationBarItems(trailing: Button(action: {
            showInfoAlert = true
        }) {
            Image(systemName: "info.circle")
        })
        .onAppear {
            if !preferences.functionAlertShown {
                preferences.functionAlertShown = true
                showInfoAlert = true
            }
        }
        .alert(isPresented: $showInfoAlert) {
            Alert(
                title: Text("Customize Functions"),
                message: Text("This tab allows you to customize which functions the AI can access.\nToggle functions to customize your SiriPlus experience."),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}
