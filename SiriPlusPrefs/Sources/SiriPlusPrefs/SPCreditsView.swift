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
            VStack(alignment: .leading, spacing: 20) {
                CreditItem(name: "Uckermark", role: "Developer")
                CreditItem(name: "seroina", role: "Tester & Screenshots")
                CreditItem(name: "edwin", role: "Tester")
                CreditItem(name: "Sora", role: "Tester")
                CreditItem(name: "kpnw930", role: "Tester")
                CreditItem(name: "OmYm_91", role: "Tester")
            }
            .padding(.all)
        }
        .navigationBarTitle("Credits", displayMode: .inline)
    }
}
