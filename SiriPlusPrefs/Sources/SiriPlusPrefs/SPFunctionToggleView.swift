import SwiftUI

struct SPFunctionToggleView: View {
    let iconName: String
    let title: String
    @Binding var bindTo: Bool

    var body: some View {
        SPToggleView(isOn: $bindTo) {
            HStack {
                Image(systemName: iconName)
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: bindTo ? "checkmark.circle" : "xmark.circle")
                    .foregroundColor(bindTo ? .green : .red)
            }
        }
    }
}
