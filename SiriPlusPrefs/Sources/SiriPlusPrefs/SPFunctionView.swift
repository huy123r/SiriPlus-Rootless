import SwiftUI

struct SPFunctionView: View {
    @ObservedObject var preferences: SPPreferenceStorage
    @State private var showInfoAlert = false

    private var showsGeminiWarning: Bool {
        preferences.selectedBackend == "Managed" || preferences.selectedAI == "Gemini"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if showsGeminiWarning {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text("Lưu ý: Bật quá nhiều công cụ cùng lúc có thể làm giảm độ ổn định trên một số mô hình Gemini hoặc Managed. Nên chỉ bật các mục bạn thực sự dùng.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .modifier(SPElementStyle())
                    }

                    Button(action: {
                        preferences.weatherAllowed = true
                        preferences.webSearchAllowed = true
                        preferences.brainMemoryAllowed = true
                        preferences.openAppAllowed = true
                        preferences.readPhotosAllowed = true
                        preferences.readFilesAllowed = true
                        preferences.sendMailAllowed = true
                        preferences.sysInfoAllowed = true
                        preferences.calendarEntryAllowed = true
                        preferences.accessContactsAllowed = true
                        preferences.phoneCallAllowed = true
                        preferences.openMapsAllowed = true
                    }) {
                        HStack {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundColor(.green)
                            Text("Bật tất cả quyền (Mở app, Tệp, Ảnh, Google)")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .modifier(SPElementStyle())
                    }

                    SPFunctionToggleView(iconName: "cloud.sun", title: "Thời tiết & Nhiệt độ (Chi tiết)", bindTo: $preferences.weatherAllowed)
                    SPFunctionToggleView(iconName: "magnifyingglass", title: "Tra cứu Google & Tin tức trực tuyến", bindTo: $preferences.webSearchAllowed)
                    SPFunctionToggleView(iconName: "folder.fill", title: "Kho Dữ Liệu Cá Nhân (Ảnh, TXT, PDF)", bindTo: $preferences.brainMemoryAllowed)
                    SPFunctionToggleView(iconName: "app.badge", title: "Mở ứng dụng trên máy", bindTo: $preferences.openAppAllowed)
                    SPFunctionToggleView(iconName: "photo", title: "Đọc ảnh mới nhất trong Thư viện", bindTo: $preferences.readPhotosAllowed)
                    SPFunctionToggleView(iconName: "doc.text", title: "Đọc & tìm tệp PDF/TXT trên máy", bindTo: $preferences.readFilesAllowed)
                }

                Group {
                    SPFunctionToggleView(iconName: "envelope", title: "Soạn thư điện tử (Email)", bindTo: $preferences.sendMailAllowed)
                    SPFunctionToggleView(iconName: "gearshape", title: "Thông tin thiết bị (Pin, iOS)", bindTo: $preferences.sysInfoAllowed)
                    SPFunctionToggleView(iconName: "calendar", title: "Thêm sự kiện vào Lịch", bindTo: $preferences.calendarEntryAllowed)
                    SPFunctionToggleView(iconName: "person.crop.circle", title: "Tra cứu Danh bạ", bindTo: $preferences.accessContactsAllowed)
                    SPFunctionToggleView(iconName: "phone", title: "Gọi điện thoại", bindTo: $preferences.phoneCallAllowed)
                    SPFunctionToggleView(iconName: "map", title: "Chỉ đường trên Bản đồ", bindTo: $preferences.openMapsAllowed)
                }
            }
            .padding(.all)
        }
        .navigationBarTitle("Công cụ & Quyền", displayMode: .inline)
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
                title: Text("Tùy chỉnh công cụ AI"),
                message: Text("Chọn các chức năng bạn cho phép SiriPlus truy cập như xem thời tiết, mở ứng dụng, đọc Kho Dữ Liệu Cá Nhân hoặc tra cứu trực tuyến."),
                dismissButton: .default(Text("Đã hiểu"))
            )
        }
    }
}
