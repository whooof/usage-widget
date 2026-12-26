import SwiftUI

/// Frosted-glass background + specular border, adapted from swift-compositions'
/// GlassmorphicModifier (self-contained here — no dependency on that
/// package's DesignTokens/SemanticColors, which this project doesn't link).
struct GlassmorphicModifier: ViewModifier {
    var cornerRadius: CGFloat = 10
    var tintOpacity: Double = 0.06
    var borderWidth: CGFloat = 1
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor),
                               in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(Color.white.opacity(tintOpacity))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.white.opacity(0.05)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: borderWidth
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
        }
    }
}

extension View {
    func glassmorphic(cornerRadius: CGFloat = 10) -> some View {
        modifier(GlassmorphicModifier(cornerRadius: cornerRadius))
    }
}
