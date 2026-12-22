import SwiftUI

/// Steering wheel with the pose to reach, angles in degrees (0 at the top, 90 right, -90 left).
struct WheelRing: View {
    let angle: Double
    let target: Double?
    let hold: Double
    let dim: Bool
    var size: CGFloat = 300

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.1), lineWidth: 5)
            if let target, target != 0 {
                Circle()
                    .trim(from: 0, to: abs(target) / 360)
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: target < 0 ? -1 : 1)
            }
            if let target {
                ZStack {
                    Circle().fill(Palette.bgBottom)
                    Circle().fill(Color.white.opacity(hold))
                    Circle().strokeBorder(Color.white, lineWidth: 2.5)
                }
                .frame(width: 18, height: 18)
                .offset(y: -size / 2)
                .rotationEffect(.degrees(target))
                .animation(.linear(duration: 0.2), value: hold)
            }
            Image("Wheel")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.84)
                .rotationEffect(.degrees(angle))
                .animation(.spring(duration: 0.6), value: angle)
                .opacity(dim ? 0.55 : 1)
        }
        .frame(width: size, height: size)
    }
}
