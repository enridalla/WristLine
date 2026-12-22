import SwiftUI

/// Goes from 0 to 1 the first time the content is visible in the scroll view.
///
/// With Reduce Motion on, the content is shown complete right away.
struct Reveal<Content: View>: View {
    var duration = 0.9
    var delay = 0.0
    @ViewBuilder let content: (Double) -> Content

    @State private var progress = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content(reduceMotion ? 1 : progress)
            .onScrollVisibilityChange(threshold: 0.25) { isVisible in
                guard isVisible, progress == 0 else { return }
                withAnimation(.easeInOut(duration: duration).delay(delay)) { progress = 1 }
            }
    }
}

/// Number that counts up to its value. The final text sets the size, so nothing around it moves.
struct CountUp: View, Animatable {
    let value: Int
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Text("\(value)")
            .hidden()
            .overlay(alignment: .trailing) { Text("\(Int((Double(value) * progress).rounded()))") }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(value)")
    }
}

extension View {
    /// Uncovers the view from left to right.
    func wipe(_ progress: Double) -> some View {
        mask(alignment: .leading) {
            Rectangle()
                .padding(-20)   // Points and labels can stick out of the frame.
                .scaleEffect(x: max(progress, 0.001), y: 1, anchor: .leading)
        }
    }
}
