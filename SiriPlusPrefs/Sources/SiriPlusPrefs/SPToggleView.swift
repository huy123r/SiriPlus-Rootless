import SwiftUI

struct SPToggleView<Content: View>: View {
    @Binding var isOn: Bool
    let content: () -> Content

    var body: some View {
        Button(action: {
            isOn.toggle()
        }) {
            content()
                .modifier(SPElementStyle())
        }
    }
}
