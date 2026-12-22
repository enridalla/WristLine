import SwiftUI

/// Full screen recording, from the start to the analyzed session. It ends with End.
struct LiveRecordingView: View {
    @Bindable var vm: HomeViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let index = stepIndex {
                StepBar(current: index).padding(.bottom, 20)
            }
            content
            if let error = vm.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppBackground())
        .animation(.easeInOut(duration: 0.25), value: vm.liveStage)
        .onChange(of: vm.liveStage) { _, stage in
            guard stage == .done else { return }
            // Between transfer and analysis the state briefly goes through .done.
            Task {
                try? await Task.sleep(for: .seconds(2))
                if vm.liveStage == .done { vm.closeLiveRecording() }
            }
        }
        .task(id: vm.live.sendProgress) {
            // Every progress update restarts the task, so it expires after a minute without any.
            // The Watch is probably out of range.
            guard vm.liveStage == .receiving else { return }
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled, vm.liveStage == .receiving { vm.receivingStalled() }
        }
    }

    private var stepIndex: Int? {
        switch vm.liveStage {
        case .starting: 0
        case .calibrating: 1
        case .recording: 2
        default: nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch vm.liveStage {
        case .starting: starting
        case .calibrating: calibrating
        case .recording: recording
        case .receiving: receiving
        case .analyzing, .done: analyzing
        }
    }

    // MARK: Get ready

    private var starting: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Get ready").font(.display(34))
            HStack(spacing: 12) {
                if vm.isWatchRecording {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                } else {
                    ProgressView()
                }
                Text("WristLine open on the Watch")
                    .foregroundStyle(vm.isWatchRecording ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            WheelRing(angle: 0, target: nil, hold: 0, dim: true)
                .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                Text("Hands on the wheel").font(.display(28))
                Text("Same grip as when you race.\nCalibration starts on its own.").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            // A fixed height, so the wheel doesn't jump.
            ZStack {
                if let countdown = vm.countdown {
                    Text("\(countdown)")
                        .font(.display(72))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.default, value: countdown)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90)
        }
    }

    // MARK: Calibration

    private var calibrating: some View {
        let index = vm.calibrationIndex
        let angle: Double = index == 2 ? 90 : (index == 3 ? -90 : 0)
        let hold = vm.live.holdProgress ?? 0
        return VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Calibration").font(.display(34))
                Spacer()
                PoseDots(current: index)
            }
            Spacer(minLength: 0)
            WheelRing(angle: angle, target: angle, hold: hold, dim: false)
                .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                Text(index == 2 ? "Quarter turn right" : (index == 3 ? "Quarter turn left" : "Straight"))
                    .font(.display(28))
                Text(index == 1 ? "Hold still, hands as in a race" : "Keep both hands on the wheel")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Palette.accent).frame(width: proxy.size.width * hold)
                    }
                }
                .frame(height: 5)
                .animation(.linear(duration: 0.2), value: hold)
                Text(hold > 0 ? "Hold it there" : (index == 1 ? "Keep the wheel still" : "Turn and hold still"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Recording

    private var recording: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Group {
                if let since = vm.driveSince ?? vm.recordingSince {
                    Text(timerInterval: since...Date.distantFuture, countsDown: false)
                } else {
                    Text("00:00")
                }
            }
            .font(.display(96))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)

            if let bpm = vm.live.heartRate {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill").foregroundStyle(Palette.heart)
                    Text("\(bpm)").monospacedDigit()
                }
                .font(.title3.weight(.semibold))
                .accessibilityLabel("\(bpm) beats per minute")
            }
            Spacer(minLength: 0)
            HoldToStopButton(isStopping: vm.recordButton == .stopping) { vm.toggleWatchRecording() }
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Receiving data

    private var receiving: some View {
        let progress = vm.live.sendProgress ?? 0
        return VStack(alignment: .leading, spacing: 32) {
            Text("Receiving data").font(.display(34))
            Spacer(minLength: 0)
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 18)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: progress)
                Text("\(Int(progress * 100))%").font(.display(52)).monospacedDigit()
            }
            .frame(width: 200, height: 200)
            .frame(maxWidth: .infinity)
            if let total = vm.live.fileMegabytes, total > 0 {
                Text("\(Int((progress * total).rounded())) of \(Int(total.rounded())) MB")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Analysis

    private var analyzing: some View {
        let progress = vm.analysisProgress
        let corners: String? = progress.laps.map { laps in
            WLFormat.laps(laps) + (progress.passes.map { " · \($0) passes" } ?? "")
        }
        return VStack(alignment: .leading, spacing: 20) {
            Text("Analysis").font(.display(34))
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                AnalysisRow(title: "Steering from the wrist", detail: "axis and zero found", index: 1, completed: progress.completed)
                Divider().overlay(Palette.line)
                AnalysisRow(title: "Laps and corners", detail: corners, index: 2, completed: progress.completed)
                Divider().overlay(Palette.line)
                AnalysisRow(title: "Understeer and oversteer", detail: nil, index: 3, completed: progress.completed)
                Divider().overlay(Palette.line)
                AnalysisRow(title: "Score", detail: nil, index: 4, completed: progress.completed)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct StepBar: View {
    let current: Int
    private let titles = ["Start", "Calibration", "Drive"]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(titles.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(index < current ? Color.white : (index == current ? Palette.accent : Color.white.opacity(0.2)))
                        .frame(height: 3)
                    Text(titles[index])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(index <= current ? .primary : .secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of 3: \(titles[current])")
    }
}

private struct PoseDots: View {
    /// 1-3, like `HomeViewModel.calibrationIndex`.
    let current: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...3, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Palette.accent : (index < current ? Color.white : Color.white.opacity(0.3)))
                    .frame(width: index == current ? 22 : 7, height: 7)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: current)
        .accessibilityLabel("Pose \(current) of 3")
    }
}

private struct AnalysisRow: View {
    let title: String
    let detail: String?
    let index: Int
    /// Completed steps, from `SessionAnalysisPipeline.Progress`.
    let completed: Int

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if index <= completed {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                } else if index == completed + 1 {
                    ProgressView().tint(Palette.accent)
                } else {
                    Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1.5).frame(width: 14, height: 14)
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(index <= completed + 1 ? .primary : .secondary)
                if let detail, index <= completed {
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer()
        }
        .frame(minHeight: 64)
    }
}

/// Hold to end.
private struct HoldToStopButton: View {
    let isStopping: Bool
    let onEnd: () -> Void
    @State private var isPressing = false
    private let holdDuration = 1.2

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.06))
            Circle().stroke(Palette.accent, lineWidth: 4)
            Circle()
                .trim(from: 0, to: isPressing ? 1 : 0)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: isPressing ? holdDuration : 0.2), value: isPressing)
            Text(isStopping ? "…" : "End").font(.display(26)).foregroundStyle(.white)
        }
        .frame(width: 124, height: 124)
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: holdDuration) {
            onEnd()
        } onPressingChanged: { pressing in
            isPressing = pressing
        }
        .disabled(isStopping)
        .accessibilityLabel("End")
        .accessibilityHint("Hold to end the recording")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onEnd() }
    }
}
