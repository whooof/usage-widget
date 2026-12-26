import SwiftUI

/// A small hover-aware icon button, used for Refresh/Quit in the popover
/// footer. Plain SwiftUI Buttons give no hover feedback inside a
/// MenuBarExtra `.window`-style popover, which reads as "unresponsive"
/// even when the click registers — this makes the interactive state visible.
struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var isDisabled: Bool = false

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isDisabled ? Color.secondary.opacity(0.4) : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovering && !isDisabled ? Color.secondary.opacity(0.15) : Color.clear)
        )
        .disabled(isDisabled)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: isHovering)
        .accessibilityLabel(label)
    }
}
