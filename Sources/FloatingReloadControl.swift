import SwiftUI
import UIKit

/// Five actions in one compact floating capsule. Each cell has an exclusive
/// drag/tap recognizer: moving any cell never invokes its action.
struct FloatingReloadControl: View {
    let reload: () -> Void
    let back: () -> Void
    let screenshot: () -> Void
    let paste: () -> Void
    let share: () -> Void
    let canBack: Bool
    let capturing: Bool

    @AppStorage("floatingReloadX") private var storedX = 1.0
    @AppStorage("floatingReloadY") private var storedY = 0.60
    @AppStorage("floatingToolbarExpanded") private var expanded = false
    @GestureState private var dragOffset: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let width: CGFloat = 44
    private let margin: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let rowHeight = min(40, max(24, (size.height - 2 * margin - 8) / 6))
            let height = expanded ? rowHeight * 6 + 8 : 44
            let layout = FloatingToolbarLayout(
                width: Double(size.width), height: Double(size.height),
                panelWidth: Double(width), panelHeight: Double(height), margin: Double(margin)
            )
            let origin = layout.position(x: storedX, y: storedY)
            let point = layout.bounded(x: origin.x + Double(dragOffset.width),
                                       y: origin.y + Double(dragOffset.height))
            VStack(spacing: 0) {
                if expanded {
                    cell("arrow.clockwise", "Reload page", height: rowHeight, enabled: true, layout: layout, action: reload)
                    cell("clipboard", "Paste text", height: rowHeight, enabled: true, layout: layout, action: paste)
                    cell("camera.viewfinder", "Capture screenshot", height: rowHeight, enabled: !capturing, layout: layout, action: screenshot)
                    cell("chevron.left", "Go back", height: rowHeight, enabled: canBack, layout: layout, action: back)
                    cell("square.and.arrow.up", "Share current page", height: rowHeight, enabled: true, layout: layout, action: share)
                    Divider().padding(.horizontal, 9)
                        .frame(height: 1)
                    cell("chevron.up.2", "Collapse toolbar", height: rowHeight - 1, enabled: true, layout: layout, action: toggle)
                } else {
                    cell("ellipsis", "Expand toolbar", height: 44, enabled: true, layout: layout, action: toggle)
                }
            }
            .padding(.vertical, expanded ? 4 : 0)
            .frame(width: width, height: height)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.25), radius: 4, x: 0, y: 2)
            .position(x: CGFloat(point.x), y: CGFloat(point.y))
        }
    }

    private func cell(_ symbol: String, _ label: String, height: CGFloat, enabled: Bool,
                      layout: FloatingToolbarLayout, action: @escaping () -> Void) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.30))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($dragOffset) { value, state, _ in state = value.translation }
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first(let drag):
                            let next = layout.moved(x: storedX, y: storedY,
                                dx: Double(drag.translation.width), dy: Double(drag.translation.height))
                            storedX = next.x
                            storedY = next.y
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        case .second:
                            activate(enabled: enabled, action: action)
                        }
                    }
            )
            .accessibilityLabel(Text(NSLocalizedString(label, comment: "")))
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(Text(enabled ? "" : NSLocalizedString("Unavailable", comment: "")))
            .accessibilityAction { activate(enabled: enabled, action: action) }
    }

    private func activate(enabled: Bool, action: () -> Void) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        action()
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            expanded.toggle()
        }
    }
}
