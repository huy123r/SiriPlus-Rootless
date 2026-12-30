import SwiftUI

struct SPElementStyle: ViewModifier {
    @State private var isAnimating = false

    func body(content: Content) -> some View {
        content
            .padding(.all)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .circular)
                    .fill(Color(UIColor.systemBackground))
                    .shadow(color: Color.gray.opacity(0.4), radius: 3, x: 3, y: 3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .circular)
                    .stroke(Color(UIColor.label).opacity(0.5), lineWidth: 1)
            )
            .foregroundColor(Color(UIColor.label))
            .scaleEffect(isAnimating ? 1 : 0.5)
            .opacity(isAnimating ? 1 : 0)
            .animation(.easeInOut(duration: 0.3))
            .onAppear {
                withAnimation(.easeInOut(duration: 0.3)) {
                    isAnimating = true
                }
            }
    }
}
