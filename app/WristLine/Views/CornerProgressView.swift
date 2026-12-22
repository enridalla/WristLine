import SwiftUI
import Charts

struct CornerTrendRoute: Hashable {
    let track: String
    let corner: Int
}

struct CornerProgressView: View {
    let vm: CornerProgressViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if vm.scorePoints.count > 1 { scoreChart }
                balance
                if !vm.steeringLines.isEmpty { steering }
                sessions
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 110)   // Room for the floating button.
        }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(vm.title).font(.display(40))
                    .lineLimit(1).fixedSize().layoutPriority(1)
                    Text(vm.subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                if let score = vm.latestScore {
                    HStack(alignment: .lastTextBaseline, spacing: 12) {
                        Reveal { CountUp(value: score, progress: $0) }.font(.display(88)).monospacedDigit()
                            .lineLimit(1).fixedSize().layoutPriority(1)
                        if let change = vm.recentChange { ChangeBadge(change: change, size: 22) }
                        InfoButton(items: [
                            InfoItem(.none, "Corner score in the latest session"),
                            InfoItem(.arrow, vm.changeInfo),
                        ])
                    }
                }
            }
            Spacer(minLength: 0)
            TrackMapView(map: vm.map, highlights: vm.highlight, lineWidth: 2, highlightWidth: 7, color: Palette.track)
                .frame(width: 110, height: 190)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Score

    private var scoreChart: some View {
        let points = vm.scorePoints
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Score")
            Reveal(duration: 1.2) { progress in
                Chart {
                    ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                        AreaMark(x: .value("Session", index), yStart: .value("Base", 40), yEnd: .value("Score", point.score))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.35), Palette.accent.opacity(0)],
                                                            startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Session", index), y: .value("Score", point.score))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color.white)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                        PointMark(x: .value("Session", index), y: .value("Score", point.score))
                            .symbol {
                                Circle().fill(point.isLatest ? Palette.accent : Color.white)
                                    .frame(width: point.isLatest ? 12 : 8, height: point.isLatest ? 12 : 8)
                                    .overlay(Circle().stroke(Palette.bgBottom, lineWidth: 2))
                            }
                    }
                }
                .chartYScale(domain: 40...100)
                .chartXScale(domain: -0.4...(Double(max(points.count - 1, 1)) + 0.4))
                .chartYAxis {
                    AxisMarks(position: .leading, values: [50, 75, 100]) { _ in
                        AxisGridLine().foregroundStyle(Palette.line)
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: Array(points.indices)) { value in
                        AxisValueLabel {
                            if let index = value.as(Int.self), points.indices.contains(index) {
                                Text(points[index].day).fontWeight(points[index].isLatest ? .semibold : .regular)
                            }
                        }
                    }
                }
                .frame(height: 190)
                .accessibilityLabel("Corner score in the latest sessions")
                .wipe(progress)
            }
        }
    }

    // MARK: - Understeer and oversteer

    private var balance: some View {
        let bars = vm.balanceBars
        let sessions = Array(Set(bars.map(\.index))).sorted()
        let lastIndex = sessions.last ?? 0
        let top = max(25, ((bars.map(\.percent).max() ?? 0) / 25).rounded(.up) * 25)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SectionTitle(text: "Under and oversteer")
                InfoButton(items: [
                    InfoItem(.bar(Palette.understeer), "Understeer"),
                    InfoItem(.bar(Palette.oversteer), "Oversteer"),
                    InfoItem(.none, "Passes over the threshold, in all sessions"),
                ])
                Spacer()
            }
            // A categorical axis keeps the two bars of a session side by side.
            Reveal { progress in
                Chart(bars) { bar in
                    BarMark(x: .value("Session", "\(bar.index)"), y: .value("Passes", bar.percent * progress))
                        .position(by: .value("Phenomenon", bar.phenomenon), axis: .horizontal, span: .ratio(0.7))
                        .foregroundStyle(by: .value("Phenomenon", bar.phenomenon))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                .chartForegroundStyleScale(["Understeer": Palette.understeer, "Oversteer": Palette.oversteer])
                .chartLegend(.hidden)
                .chartYScale(domain: 0...top)
                .chartYAxis {
                    AxisMarks(position: .leading, values: Array(stride(from: 0, through: top, by: 25))) { value in
                        AxisGridLine().foregroundStyle(Palette.line)
                        AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))%") } }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: sessions.map { "\($0)" }) { value in
                        AxisValueLabel {
                            if let key = value.as(String.self), let index = Int(key),
                               let bar = bars.first(where: { $0.index == index }) {
                                Text(bar.day).fontWeight(index == lastIndex ? .semibold : .regular)
                            }
                        }
                    }
                }
                .frame(height: 170)
                .accessibilityLabel("Share of passes with understeer and with oversteer, session by session")
            }
        }
    }

    // MARK: - Steering

    private func lineColor(_ line: CornerProgressViewModel.SteeringLine) -> Color {
        line.recency >= 1 ? .white : Color.white.opacity(0.25 + 0.35 * line.recency)
    }

    private var steering: some View {
        let lines = vm.steeringLines
        let best = vm.best
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SectionTitle(text: "Steering")
                InfoButton(items: lines.reversed().map { InfoItem(.line(lineColor($0)), $0.day) }
                           + (best.map { [InfoItem(.dashed, "Best, lap \($0.lap) on \($0.day)")] } ?? []))
                Spacer()
            }
            Reveal(duration: 1.2) { progress in
                Chart {
                    RectangleMark(xStart: .value("Start", vm.cornerRange.lowerBound),
                                  xEnd: .value("End", vm.cornerRange.upperBound),
                                  yStart: .value("Low", vm.steeringDomain.lowerBound),
                                  yEnd: .value("High", vm.steeringDomain.upperBound))
                        .foregroundStyle(Color.white.opacity(0.04))
                    if let best {
                        ForEach(Array(best.values.enumerated()), id: \.offset) { i, v in
                            LineMark(x: .value("Time", Double(i)), y: .value("Degrees", v), series: .value("Series", "Best"))
                                .foregroundStyle(Palette.mark)
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        }
                    }
                    ForEach(lines) { line in
                        ForEach(Array(line.values.enumerated()), id: \.offset) { i, v in
                            LineMark(x: .value("Time", Double(i)), y: .value("Degrees", v), series: .value("Series", line.id.uuidString))
                                .foregroundStyle(lineColor(line))
                                .lineStyle(StrokeStyle(lineWidth: line.recency >= 1 ? 2.5 : 2))
                        }
                    }
                }
                .chartYScale(domain: vm.steeringDomain)
                .chartXAxis { cornerAxis(vm.cornerRange) }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [-50.0, 0.0, 50.0]) { value in
                        AxisGridLine().foregroundStyle(Palette.line)
                        AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))°") } }
                    }
                }
                .frame(height: 190)
                .accessibilityLabel("Median steering in the corner over the latest sessions")
                .wipe(progress)
            }
        }
    }

    // MARK: - Latest sessions

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SectionTitle(text: "Sessions")
                InfoButton(items: [
                    InfoItem(.pass(.oversteer), "One dot per lap"),
                    InfoItem(.none, "Corner score"),
                ])
                Spacer()
            }
            .padding(.bottom, 10)
            ForEach(vm.sessionRows) { row in
                NavigationLink(value: CornerRoute(sessionID: row.id, corner: vm.corner)) {
                    HStack(spacing: 12) {
                        Text(row.day).font(.subheadline.weight(row.isLatest ? .semibold : .regular))
                            .foregroundStyle(row.isLatest ? .primary : .secondary)
                            .monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: 52, alignment: .leading)
                        PassDots(states: row.states)
                        Spacer(minLength: 8)
                        Text("\(row.score)").font(.display(20)).monospacedDigit()
                            .lineLimit(1).fixedSize()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 56)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Turn \(vm.corner), \(row.day), score \(row.score)")
            }
        }
    }
}
