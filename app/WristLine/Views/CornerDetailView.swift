import SwiftUI
import Charts

struct CornerDetailView: View {
    @State private var vm: CornerDetailViewModel

    init(session: DrivingSession, corner: Int, allSessions: [DrivingSession]) {
        _vm = State(initialValue: CornerDetailViewModel(session: session, corner: corner, allSessions: allSessions))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                laps
                if vm.profile.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(text: "Steering")
                        EmptyNote(title: "Chart unavailable", message: vm.missingProfileReason)
                    }
                } else {
                    steering
                }
                if vm.history.count > 1 { history }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 110)   // Room for the floating button.
        }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(vm.title).font(.display(40))
                    .lineLimit(1).fixedSize().layoutPriority(1)
                Text(vm.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            TrackMapView(map: vm.map, highlights: vm.highlight, lineWidth: 2, highlightWidth: 7, color: Palette.track)
                .frame(width: 110, height: 190)
                .accessibilityHidden(true)
        }
    }

    private var laps: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Laps")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(vm.lapChips) { chip in
                        LapChipView(chip: chip, isSelected: chip.lap == vm.selectedLap) {
                            vm.selectedLap = chip.lap
                        }
                    }
                }
                .padding(4)
            }
        }
    }

    private var steering: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionTitle(text: "Steering on lap \(vm.selectedLap)")
                InfoButton(items: [
                    InfoItem(.line(vm.traceColor), "This lap"),
                    InfoItem(.dashed, vm.bestPass.map { "Best of the session (lap \($0.lap))" } ?? "Best of the session"),
                    InfoItem(.band, "The other laps"),
                ])
                Spacer()
            }
            Reveal(duration: 1.2) { progress in
                Chart {
                    RectangleMark(xStart: .value("Start", vm.cornerRange.lowerBound),
                                  xEnd: .value("End", vm.cornerRange.upperBound),
                                  yStart: .value("Low", vm.yDomain.lowerBound), yEnd: .value("High", vm.yDomain.upperBound))
                        .foregroundStyle(Color.white.opacity(0.04))
                    ForEach(vm.profile.filter { $0.low != nil && $0.high != nil }) { point in
                        AreaMark(x: .value("Time", Double(point.index)),
                                 yStart: .value("Low", point.low!), yEnd: .value("High", point.high!))
                            .foregroundStyle(Color.white.opacity(0.14))
                    }
                    ForEach(vm.profile.filter { $0.best != nil }) { point in
                        LineMark(x: .value("Time", Double(point.index)), y: .value("Degrees", point.best!),
                                 series: .value("Series", "Best"))
                            .foregroundStyle(Palette.mark)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                    ForEach(vm.profile) { point in
                        LineMark(x: .value("Time", Double(point.index)), y: .value("Degrees", point.lap),
                                 series: .value("Series", "Lap"))
                            .foregroundStyle(vm.traceColor)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                }
                .chartXAxis { cornerAxis(vm.cornerRange) }
                .chartYScale(domain: vm.yDomain)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [-50.0, 0.0, 50.0]) { value in
                        AxisGridLine().foregroundStyle(Palette.line)
                        AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))°") } }
                    }
                }
                .frame(height: 200)
                .accessibilityLabel("Steering on lap \(vm.selectedLap) compared with the best lap of the session")
                .animation(.easeInOut(duration: 0.3), value: vm.selectedLap)   // Morph the trace into the new lap.
                .wipe(progress)
            }

            HStack(alignment: .top, spacing: 16) {
                readout(vm.countersteerText, "oversteer",
                        color: vm.countersteerFlagged ? Palette.oversteer : .white)
                readout(vm.midCornerText, "understeer",
                        color: vm.midCornerFlagged ? Palette.understeer : .white)
            }
            .padding(.top, 6)
        }
    }

    private func readout(_ value: String, _ label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value).font(.display(30)).foregroundStyle(color).monospacedDigit()
                .lineLimit(1).fixedSize()
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: "In your sessions")
                Spacer()
                Text("score").font(.footnote).foregroundStyle(.secondary)
            }
            Reveal { progress in
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(vm.history) { bar in
                        VStack(spacing: 6) {
                            Text("\(bar.percent)%").font(.footnote.bold()).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.7)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(bar.isCurrent ? Color.white : Palette.dim)
                                .frame(height: max(4, Double(bar.percent) * 0.8 * progress))
                            Text(bar.label).font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .monospacedDigit()
                .frame(height: 110, alignment: .bottom)
            }
            Text("Corner score, session by session. This one is in white.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct LapChipView: View {
    let chip: CornerDetailViewModel.LapChip
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                PassMark(state: chip.state, size: 22, corner: 11)
                if chip.state != .none {
                    Text("\(chip.lap)")
                        .font(.caption2.bold())
                        .foregroundStyle(chip.state == .oversteer || chip.state == .both ? Palette.bgTop : .white)
                }
            }
            .padding(2)
            .overlay { if isSelected { Circle().strokeBorder(.white, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .disabled(!chip.selectable)
        .accessibilityLabel("Lap \(chip.lap)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Axis of the steering charts, with entry and exit at the edges of the corner.
func cornerAxis(_ range: ClosedRange<Double>) -> some AxisContent {
    AxisMarks(values: [range.lowerBound, range.upperBound]) { value in
        AxisTick(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Palette.dim)
        AxisValueLabel(anchor: .top) {
            Text((value.as(Double.self) ?? 0) <= range.lowerBound ? "entry" : "exit")
        }
    }
}
