import SwiftUI

struct CreditItem: View {
    let name: String
    let role: String

    var body: some View {
        HStack(alignment: .center) {
            Text(name)
                .fontWeight(.semibold)
            Spacer()
            Text(role)
                .foregroundColor(.secondary)
        }
        .modifier(SPElementStyle())
    }
}

struct SPCreditsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CreditItem(name: "Uckermark", role: "Tác giả gốc")
                CreditItem(name: "Bvn Repo", role: "Đóng gói Rootless")
                CreditItem(name: "SiriPlus AI v4.0", role: "Tiếng Việt, Kho Dữ Liệu & Giọng Neural")
                CreditItem(name: "seroina", role: "Kiểm thử & Giao diện")
                CreditItem(name: "edwin", role: "Kiểm thử")
                CreditItem(name: "Sora", role: "Kiểm thử")
            }
            .padding(.all)
        }
        .navigationBarTitle("Thông tin & Tác giả", displayMode: .inline)
    }
}
