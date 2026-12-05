import SwiftUI
import UIKit

/// Unified motion timing, spring curves, and geometry helpers shared across
/// SwiftUI and UIKit surfaces. Exit durations stay brisker than entrances,
/// animations avoid linear/ease-in curves, and Reduced Motion always falls
/// back to short non-vestibular fades.
enum MotionTokens {
    enum Duration {
        static let pressDown: TimeInterval = 0.09
        static let microHighlight: TimeInterval = 0.10
        static let exitFast: TimeInterval = 0.12
        static let iconSwap: TimeInterval = 0.15
        static let progress: TimeInterval = 0.16
        static let collapse: TimeInterval = 0.19
        static let enterPopup: TimeInterval = 0.22
        static let expand: TimeInterval = 0.26
        static let settle: TimeInterval = 0.26
        static let layoutMorph: TimeInterval = 0.28
        static let reducedMotion: TimeInterval = 0.12
    }

    enum Spring {
        static let defaultDamping: CGFloat = 0.94
        static let briskDamping: CGFloat = 0.96
        static let tactileDamping: CGFloat = 0.84
        static let settleDamping: CGFloat = 0.90
    }

    enum SwiftUIMotion {
        static func standard(reduceMotion: Bool) -> Animation {
            reduceMotion
                ? .easeOut(duration: Duration.reducedMotion)
                : .spring(response: 0.28, dampingFraction: 0.94)
        }

        static func snappy(reduceMotion: Bool) -> Animation {
            reduceMotion
                ? .easeOut(duration: Duration.reducedMotion)
                : .spring(response: 0.22, dampingFraction: 0.95)
        }

        static func exit(reduceMotion: Bool) -> Animation {
            .easeOut(duration: reduceMotion ? 0.10 : Duration.exitFast)
        }

        static func progress(reduceMotion: Bool) -> Animation {
            .easeOut(duration: reduceMotion ? 0.10 : Duration.progress)
        }

        static func bannerTransition(reduceMotion: Bool) -> AnyTransition {
            if reduceMotion {
                return .asymmetric(
                    insertion: AnyTransition.opacity.animation(standard(reduceMotion: true)),
                    removal: AnyTransition.opacity.animation(exit(reduceMotion: true))
                )
            }
            return .asymmetric(
                insertion: AnyTransition.move(edge: .top).combined(with: .opacity).animation(standard(reduceMotion: false)),
                removal: AnyTransition.move(edge: .top).combined(with: .opacity).animation(exit(reduceMotion: false))
            )
        }
    }

    @MainActor
    enum UIKitMotion {
        static func springAnimator(
            duration: TimeInterval,
            dampingRatio: CGFloat = Spring.defaultDamping,
            initialVelocity: CGVector = .zero,
            animations: @escaping () -> Void
        ) -> UIViewPropertyAnimator {
            let timing = UISpringTimingParameters(
                dampingRatio: dampingRatio,
                initialVelocity: initialVelocity
            )
            let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
            animator.isInterruptible = true
            animator.isUserInteractionEnabled = true
            animator.addAnimations(animations)
            return animator
        }

        static func easeOutAnimator(
            duration: TimeInterval,
            animations: @escaping () -> Void
        ) -> UIViewPropertyAnimator {
            let timing = UICubicTimingParameters(animationCurve: .easeOut)
            let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
            animator.isInterruptible = true
            animator.isUserInteractionEnabled = true
            animator.addAnimations(animations)
            return animator
        }
    }

    enum Geometry {
        /// Apple-style asymptotic rubber-band resistance for soft boundaries.
        static func rubberband(_ overshoot: CGFloat, dimension: CGFloat = 36, constant: CGFloat = 0.45) -> CGFloat {
            guard overshoot != 0, dimension > 0, overshoot.isFinite else { return 0 }
            let sign: CGFloat = overshoot < 0 ? -1 : 1
            let magnitude = abs(overshoot)
            return sign * (magnitude * dimension * constant) / (dimension + constant * magnitude)
        }

        /// Zero-allocation hit test for a rounded rectangle / capsule.
        static func point(_ point: CGPoint, inRoundedRect rect: CGRect, cornerRadius: CGFloat) -> Bool {
            guard rect.contains(point) else { return false }
            let r = min(max(0, cornerRadius), min(rect.width, rect.height) / 2)
            guard r > 0 else { return true }
            let innerLeft = rect.minX + r
            let innerRight = rect.maxX - r
            let innerTop = rect.minY + r
            let innerBottom = rect.maxY - r
            let dx: CGFloat
            if point.x < innerLeft {
                dx = innerLeft - point.x
            } else if point.x > innerRight {
                dx = point.x - innerRight
            } else {
                return true
            }
            let dy: CGFloat
            if point.y < innerTop {
                dy = innerTop - point.y
            } else if point.y > innerBottom {
                dy = point.y - innerBottom
            } else {
                return true
            }
            return dx * dx + dy * dy <= r * r
        }
    }
}
