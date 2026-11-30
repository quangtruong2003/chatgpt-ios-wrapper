import SwiftUI
import UIKit

/// A single floating reload affordance. Drag and tap are mutually exclusive,
/// and the drag uses global coordinates so moving the control cannot distort its gesture.
struct FloatingReloadControl: View {
    let reload: () -> Void

    @AppStorage("floatingReloadX") private var storedX = 1.0
    @AppStorage("floatingReloadY") private var storedY = 0.60
    @GestureState private var dragOffset: CGSize = .zero

    private let diameter: CGFloat = 48
    private let margin: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let inset = diameter / 2 + margin
            let travelX = max(0, size.width - 2 * inset)
            let travelY = max(0, size.height - 2 * inset)
            let origin = CGPoint(
                x: min(inset, size.width / 2) + travelX * CGFloat(clamp(storedX)),
                y: min(inset, size.height / 2) + travelY * CGFloat(clamp(storedY))
            )
            let displayed = CGPoint(
                x: bounded(origin.x + dragOffset.width, length: size.width, inset: inset),
                y: bounded(origin.y + dragOffset.height, length: size.height, inset: inset)
            )

            Circle()
                .fill(.ultraThinMaterial)
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1)
                }
                .overlay {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .frame(width: diameter, height: diameter)
                .shadow(color: .black.opacity(0.28), radius: 4, x: 0, y: 2)
                .contentShape(Circle())
                .position(displayed)
                .gesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .updating($dragOffset) { value, state, _ in
                            state = value.translation
                        }
                        .exclusively(before: TapGesture())
                        .onEnded { result in
                            switch result {
                            case .first(let drag):
                                if travelX > 0 {
                                    storedX = clamp(Double((origin.x + drag.translation.width - inset) / travelX))
                                }
                                if travelY > 0 {
                                    storedY = clamp(Double((origin.y + drag.translation.height - inset) / travelY))
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            case .second:
                                activate()
                            }
                        }
                )
                .accessibilityLabel(Text(NSLocalizedString("Reload page", comment: "")))
                .accessibilityHint(Text(NSLocalizedString("Drag to move; tap to reload", comment: "")))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { activate() }
        }
    }

    private func activate() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        reload()
    }

    private func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1, max(0, value))
    }

    private func bounded(_ value: CGFloat, length: CGFloat, inset: CGFloat) -> CGFloat {
        let edge = min(inset, length / 2)
        return min(length - edge, max(edge, value))
    }
}
