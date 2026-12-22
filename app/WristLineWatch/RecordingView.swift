import SwiftUI

/// Watch screen, one view per state.
struct RecordingView: View {
    private let vm = RecordingViewModel.shared

    var body: some View {
        Group {
            if vm.isRecording && vm.isCalibrating {
                CalibrationView(vm: vm)
            } else if vm.isRecording {
                RecordingPages(vm: vm)
            } else if vm.isSending {
                SendingView(progress: vm.sendProgress)
            } else if vm.justSent {
                SentView()
            } else {
                StartView(vm: vm)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.isRecording)
        .animation(.easeInOut(duration: 0.25), value: vm.isCalibrating)
        .animation(.easeInOut(duration: 0.25), value: vm.isSending)
        .animation(.easeInOut(duration: 0.25), value: vm.justSent)
    }
}

// MARK: - Ready

private struct StartView: View {
    let vm: RecordingViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if let configuration = vm.displayedConfiguration {
                    Text(configuration.track)
                        .font(.display(24))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                    Text(Self.carName(configuration.car))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                } else {
                    Text("Choose track and car on iPhone")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }

                if vm.hasStatusToShow {
                    Text(vm.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(WatchPalette.accent)
                        .lineLimit(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button {
                    vm.toggle()
                } label: {
                    ZStack {
                        Circle().strokeBorder(vm.configuration == nil ? Color.white.opacity(0.2) : WatchPalette.accent,
                                              lineWidth: 4)
                        Image(systemName: "play.fill")
                            .font(.system(size: 20))
                            .offset(x: 2)
                    }
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(vm.configuration == nil)
                .accessibilityLabel("Start")
            }
        }
        .padding(.horizontal, 6)
    }

    /// The model year is dropped on the Watch.
    static func carName(_ name: String) -> String {
        name.replacingOccurrences(of: #" (19|20)\d\d$"#, with: "", options: .regularExpression)
    }
}

// MARK: - Calibration

private struct CalibrationView: View {
    let vm: RecordingViewModel

    var body: some View {
        VStack(spacing: 2) {
            if let countdown = vm.countdown {
                WatchWheelRing(angle: 0, target: nil, hold: 0, dim: true)
                Text("Hands on wheel")
                    .font(.display(16))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("in \(countdown) s")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            } else if let step = vm.calibrationStep {
                WatchWheelRing(angle: step.wheelAngle, target: step.wheelAngle, hold: vm.holdProgress, dim: false)
                Text(step.shortTitle)
                    .font(.display(16))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(step.rawValue) of 3")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Steering wheel with the pose to reach, angles in degrees (0 at the top, 90 right, -90 left).
private struct WatchWheelRing: View {
    let angle: Double
    /// Where to put the pose marker, nil during the countdown.
    let target: Double?
    /// 0-1, how full the marker is.
    let hold: Double
    let dim: Bool

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 3)
            // The arc goes clockwise, so it is mirrored for poses to the left.
            if let target, target != 0 {
                Circle()
                    .trim(from: 0, to: abs(target) / 360)
                    .stroke(WatchPalette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: target < 0 ? -1 : 1)
            }
            if let target {
                TargetMark(hold: hold, size: 12)
                    .offset(y: -50)
                    .rotationEffect(.degrees(target))
            }
            Image("Wheel")
                .resizable()
                .scaledToFit()
                .frame(width: 84)
                .rotationEffect(.degrees(angle))
                .animation(.spring(duration: 0.6), value: angle)
                .opacity(dim ? 0.55 : 1)
        }
        .frame(width: 100, height: 100)
        .padding(.top, 4)
    }
}

/// Fills up while the wrist stays still.
private struct TargetMark: View {
    let hold: Double
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.black)
            Circle().fill(Color.white.opacity(hold))
            Circle().strokeBorder(Color.white, lineWidth: 2)
        }
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.15), value: hold)
    }
}

// MARK: - Recording

/// The end button is on the second page, so it can't be pressed by mistake.
private struct RecordingPages: View {
    let vm: RecordingViewModel

    var body: some View {
        TabView {
            LiveView(vm: vm)
            EndSessionView { vm.toggle() }
        }
        .tabViewStyle(.page)
    }
}

private struct LiveView: View {
    let vm: RecordingViewModel
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 8) {
            Circle()
                .fill(WatchPalette.accent)
                .frame(width: 10, height: 10)
                .opacity(pulse ? 0.3 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            Text(vm.elapsedText)
                .font(.display(44))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Label(vm.heartRateText, systemImage: vm.hasHeartRate ? "heart.fill" : "heart")
                .font(.title3.weight(.semibold))
                .foregroundStyle(vm.hasHeartRate ? WatchPalette.accent : .secondary)
        }
    }
}

/// Hold for `holdDuration` seconds to end.
private struct EndSessionView: View {
    let onEnd: () -> Void
    @State private var isPressing = false

    private let holdDuration = 1.2

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.15), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: isPressing ? 1 : 0)
                    .stroke(WatchPalette.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: isPressing ? holdDuration : 0.2), value: isPressing)
                Image(systemName: "stop.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(WatchPalette.accent)
            }
            .frame(width: 92, height: 92)
            .contentShape(Circle())
            .onLongPressGesture(minimumDuration: holdDuration) {
                onEnd()
            } onPressingChanged: { pressing in
                isPressing = pressing
            }

            Text("Hold to end")
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Transfer

private struct SendingView: View {
    let progress: Double

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.15), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(WatchPalette.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: progress)
                Text("\(Int(progress * 100))%")
                    .font(.display(26))
                    .monospacedDigit()
            }
            .frame(width: 104, height: 104)

            Text("Sending to iPhone")
                .font(.footnote.weight(.semibold))
        }
    }
}

private struct SentView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 36, weight: .bold))
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.white.opacity(0.15)))
            Text("Sent")
                .font(.footnote.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }
}

enum WatchPalette {
    static let accent = Color(red: 212 / 255, green: 0, blue: 0)
}
