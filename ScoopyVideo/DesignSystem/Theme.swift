import SwiftUI

/// Spacing scale on a 4-pt grid.
enum Spacing {
    static let xxSmall: CGFloat = 2
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
    static let xxLarge: CGFloat = 32
}

/// Corner radii shared by cards, thumbnails, and chips.
enum Radius {
    static let small: CGFloat = 6
    static let medium: CGFloat = 10
    static let large: CGFloat = 14
}

/// Motion tokens. Springs are critically damped by default (no overshoot);
/// bounce is reserved for interactions that carry momentum.
enum Motion {
    /// Default for state changes: damping 1.0, response 0.35 s.
    static let standard = Animation.spring(response: 0.35, dampingFraction: 1)
    /// Quick feedback for presses and hovers.
    static let snappy = Animation.spring(response: 0.2, dampingFraction: 1)
    /// Sheets and drawers: a little life, damping 0.85.
    static let sheet = Animation.spring(response: 0.3, dampingFraction: 0.85)
    /// Replacement used when Reduce Motion is on: a short cross-fade.
    static let reduced = Animation.easeOut(duration: 0.15)

    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

extension View {
    /// Applies an animation that falls back to a cross-fade when Reduce Motion is on.
    func scoopyAnimation<Value: Equatable>(_ animation: Animation = Motion.standard, value: Value) -> some View {
        modifier(ReducedMotionAnimation(animation: animation, value: value))
    }
}

private struct ReducedMotionAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.resolved(animation, reduceMotion: reduceMotion), value: value)
    }
}
