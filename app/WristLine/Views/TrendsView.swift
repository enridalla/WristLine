import SwiftUI
import Charts

/// Progress on a track. The explanations are in the "i" buttons.
struct TrackProgressView: View {
    let track: String
    let vm: ProgressViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        TrackTitle(name: track, size: 34)
                        if let last = vm.sessions(on: track).last {
                            Text("Last driven \(WLFormat.day(last.date))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if let summary = vm.summary(on: track) { header(summary) }
                    Reveal(duration: 1.2) { scoreChart(track, start: vm.summary(on: track)?.startScore).wipe($0) }
                }
                sectors(track)
                corners(track)
                scoreAndHeartRate(track)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(AppBackground())
        .navigationTitle(track)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Top

    private func header(_ summary: ProgressViewModel.Summary) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Reveal { CountUp(value: summary.recentScore, progress: $0) }.font(.display(104)).monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                if let change = summary.change {
                    ChangeBadge(change: change, size: 28)
                }
                infoButton(summary)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            Reveal(duration: 1.2) {
                TrackMapView(map: TrackMaps.map(forTrack: track), lineWidth: 3, highlightWidth: 1.5,
                             color: Palette.accent, progress: $0)
            }
                .frame(maxWidth: 96, maxHeight: 128)
                .accessibilityHidden(true)
        }
    }

    private func infoButton(_ summary: ProgressViewModel.Summary) -> some View {
        InfoButton(items: [
            InfoItem(.none, summary.groupSize > 1 ? "Average of the last \(summary.groupSize) sessions" : "Latest session"),
            InfoItem(.arrow, "Compared with the first ones"),
            InfoItem(.dashed, "Where you started"),
            InfoItem(.band, "Worst and best lap"),
        ])
    }

    // MARK: - Score

    private func scoreChart(_ track: String, start: Int?) -> some View {
        let columns = vm.columns(on: track)
        return Chart {
            if let start, columns.count > 1 {
                RuleMark(y: .value("Start", start))
                    .foregroundStyle(Palette.dim)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text("start").font(.caption2).foregroundStyle(.secondary)
                    }
            }
            ForEach(columns) { column in
                // From the worst lap to the best.
                RuleMark(x: .value("Session", column.index),
                         yStart: .value("Worst lap", column.worstLap),
                         yEnd: .value("Best lap", column.bestLap))
                    .foregroundStyle(Color.white.opacity(0.14))
                    .lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
                AreaMark(x: .value("Session", column.index),
                         yStart: .value("Base", 40), yEnd: .value("Score", column.score))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.35), Palette.accent.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Session", column.index), y: .value("Score", column.score))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.white)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                PointMark(x: .value("Session", column.index), y: .value("Score", column.score))
                    .symbol {
                        Circle()
                            .fill(Color.white)
                            .frame(width: column.isLatest ? 12 : 8, height: column.isLatest ? 12 : 8)
                            .overlay(Circle().stroke(Palette.bgBottom, lineWidth: 2))
                    }
            }
        }
        .chartYScale(domain: 40...100)
        .chartXScale(domain: -0.4...(Double(max(columns.count - 1, 1)) + 0.4))
        .chartYAxis {
            AxisMarks(position: .leading, values: [50, 75, 100]) { _ in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel()
            }
        }
        .chartXAxis {
            AxisMarks(values: columns.map(\.index)) { value in
                AxisValueLabel {
                    if let index = value.as(Int.self), let column = columns.first(where: { $0.index == index }) {
                        Text(column.day).fontWeight(column.isLatest ? .semibold : .regular)
                    }
                }
            }
        }
        .frame(height: 230)
        .accessibilityLabel("Score of each session, with the range between worst and best lap")
    }

    // MARK: - Sectors

    @ViewBuilder
    private func sectors(_ track: String) -> some View {
        let changes = vm.sectorChanges(on: track)
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                TitleWithInfo(title: Text("Sectors"),
                              info: [InfoItem(.line(.white), "Now"), InfoItem(.tick, "At the start")])
                ForEach(changes) { change in
                    Reveal(delay: Double(change.sector - 1) * 0.12) { SectorChangeRow(change: change, progress: $0) }
                }
            }
        }
    }

    // MARK: - Corners

    @ViewBuilder
    private func corners(_ track: String) -> some View {
        let improved = vm.improvedCorners(on: track)
        let stalled = vm.stalledCorners(on: track)
        let rows = improved + stalled
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                TitleWithInfo(title: Text("Corners"),
                              info: [InfoItem(.none, "Corner score, latest session"), InfoItem(.arrow, "Compared with the start")])
                    .padding(.bottom, 12)
                if !improved.isEmpty {
                    Text("Most improved").font(.subheadline.weight(.semibold)).padding(.bottom, 8)
                    ForEach(improved) { CornerTrendRow(trend: $0, track: track) }
                }
                if !stalled.isEmpty {
                    Text("Flat or down").font(.subheadline.weight(.semibold))
                        .padding(.top, improved.isEmpty ? 0 : 18).padding(.bottom, 8)
                    ForEach(stalled) { CornerTrendRow(trend: $0, track: track) }
                }
                let count = vm.allCorners(on: track).count
                if count > rows.count {
                    NavigationLink(value: AllCornerTrendsRoute(track: track)) {
                        HStack {
                            Text("All \(count) corners")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 52)
                        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Score and heart rate

    @ViewBuilder
    private func scoreAndHeartRate(_ track: String) -> some View {
        let columns = vm.columns(on: track)
        if vm.heartRateChange(on: track) != nil {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "Score and heart rate")
                Reveal { ScoreHeartChart(columns: columns, progress: $0) }.frame(height: 180)
                HStack(spacing: 24) {
                    ValueLegend(name: "Score", values: columns.map(\.score), unit: "") {
                        RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.6)).frame(width: 8, height: 14)
                    }
                    ValueLegend(name: "BPM", values: columns.compactMap(\.bpm), unit: "") {
                        Capsule().fill(Palette.heart).frame(width: 14, height: 3)
                    }
                }
            }
        }
    }
}

struct AllCornerTrendsRoute: Hashable {
    let track: String
}

/// All the corners of the track, split by sector.
struct AllCornerTrendsView: View {
    let track: String
    let corners: [ProgressViewModel.CornerTrend]

    private var sectors: [Int] { Array(Set(corners.map(\.sector))).sorted() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(sectors, id: \.self) { sector in
                    VStack(alignment: .leading, spacing: 0) {
                        SectionTitle(text: "Sector \(sector)").padding(.bottom, 8)
                        ForEach(corners.filter { $0.sector == sector }) { CornerTrendRow(trend: $0, track: track) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(AppBackground())
        .navigationTitle("Corners")
    }
}

/// Legend entry with first and last value, e.g. BPM 142 → 135.
private struct ValueLegend<Swatch: View>: View {
    let name: String
    let values: [Double]
    let unit: String
    @ViewBuilder let swatch: Swatch

    var body: some View {
        if let first = values.first, let last = values.last {
            HStack(spacing: 6) {
                swatch
                Text(name).foregroundStyle(.secondary)
                if values.count > 1 {
                    Text("\(Int(first.rounded())) →").foregroundStyle(.secondary)
                }
                Text("\(Int(last.rounded()))\(unit)").fontWeight(.semibold)
            }
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
    }
}

private struct TitleWithInfo: View {
    let title: Text
    let info: [InfoItem]

    var body: some View {
        HStack(spacing: 8) {
            title.font(.display(22))
            InfoButton(items: info)
        }
    }
}

/// The arrow gives the sign, the number is always positive.
struct ChangeBadge: View {
    let change: Int
    var size: CGFloat = 20
    var unit = ""
    var color: Color = .white

    var body: some View {
        HStack(spacing: 4) {
            if change != 0 {
                Image(systemName: change > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: size * 0.55))
            }
            Text("\(abs(change))\(unit)").font(.display(size)).monospacedDigit()
                .lineLimit(1).fixedSize()
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(change == 0 ? "unchanged" : "\(change > 0 ? "up" : "down") \(abs(change))\(unit)")
    }
}

/// Sector, bar for now and tick for where you started.
private struct SectorChangeRow: View {
    let change: ProgressViewModel.SectorChange
    var progress = 1.0

    var body: some View {
        HStack(spacing: 12) {
            Text("Sector \(change.sector)").font(.body.weight(.semibold)).frame(width: 84, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.line)
                    Capsule().fill(Color.white).frame(width: width * CGFloat(change.last) / 100 * progress)
                    // The dark edge keeps the tick visible over the bar.
                    Capsule().fill(Color.secondary)
                        .frame(width: 2, height: 18)
                        .padding(.horizontal, 1.5)
                        .background(Palette.bgTop)
                        .offset(x: min(max(width * CGFloat(change.first) / 100 - 2.5, 0), width - 5))
                }
                .frame(height: 10)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 18)
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(change.last)%").font(.display(20)).monospacedDigit()
                    .lineLimit(1).fixedSize()
                ChangeBadge(change: change.last - change.first, size: 13, color: .secondary)
            }
            .frame(width: 72, alignment: .trailing)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sector \(change.sector), from \(change.first) to \(change.last) percent clean corners")
    }
}

/// Row of a corner in the progress screen.
private struct CornerTrendRow: View {
    let trend: ProgressViewModel.CornerTrend
    let track: String

    var body: some View {
        NavigationLink(value: CornerTrendRoute(track: track, corner: trend.corner)) { content }
            .buttonStyle(.plain)
    }

    private var content: some View {
        HStack(spacing: 12) {
            Circle().strokeBorder(trend.color, lineWidth: 3).frame(width: 14, height: 14)
            Text("Turn \(trend.corner)").font(.body.weight(.semibold))
            Spacer(minLength: 8)
            Reveal { progress in
                Chart(Array(trend.series.enumerated()), id: \.offset) { item in
                    LineMark(x: .value("Session", item.offset), y: .value("Clean", item.element))
                        .foregroundStyle(trend.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(width: 64, height: 26)
                .wipe(progress)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(trend.latest)%").font(.display(20)).monospacedDigit()
                    .lineLimit(1).fixedSize()
                ChangeBadge(change: trend.change, size: 13, color: .secondary)
            }
            .frame(width: 72, alignment: .trailing)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Turn \(trend.corner), \(trend.latest) percent clean passes, \(trend.change) points compared with the first sessions")
    }
}

/// Score per session and average heart rate, with two scales.
private struct ScoreHeartChart: View {
    let columns: [ProgressViewModel.Column]
    /// 0-1, bars and heart rate rise from the bottom.
    var progress = 1.0

    private var bpmRange: ClosedRange<Double> {
        let values = columns.compactMap(\.bpm)
        guard let low = values.min(), let high = values.max() else { return 80...100 }
        return (low - 4)...max(high + 4, low + 12)
    }

    /// Heart rate mapped to the 0-100 scale.
    private func scaled(_ bpm: Double) -> Double {
        (bpm - bpmRange.lowerBound) / (bpmRange.upperBound - bpmRange.lowerBound) * 100
    }

    var body: some View {
        Chart {
            ForEach(columns) { column in
                BarMark(x: .value("Session", "\(column.index)"), y: .value("Score", column.score * progress), width: 22)
                    .foregroundStyle(Color.white.opacity(column.isLatest ? 0.9 : 0.28))
                    .cornerRadius(5)
            }
            ForEach(columns.filter { $0.bpm != nil }) { column in
                LineMark(x: .value("Session", "\(column.index)"), y: .value("Heart rate", scaled(column.bpm!) * progress))
                    .foregroundStyle(Palette.heart)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                PointMark(x: .value("Session", "\(column.index)"), y: .value("Heart rate", scaled(column.bpm!) * progress))
                    .foregroundStyle(Palette.heart)
                    .symbolSize(40)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let key = value.as(String.self), let column = columns.first(where: { "\($0.index)" == key }) {
                        Text(column.day).fontWeight(column.isLatest ? .semibold : .regular)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [50, 100]) { _ in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel()
            }
            AxisMarks(position: .trailing, values: [scaled(bpmRange.lowerBound + 4), scaled(bpmRange.upperBound - 4)]) { value in
                AxisValueLabel {
                    if let position = value.as(Double.self) {
                        let bpm = bpmRange.lowerBound + position / 100 * (bpmRange.upperBound - bpmRange.lowerBound)
                        Text("\(Int(bpm.rounded()))")
                    }
                }
            }
        }
        .accessibilityLabel("Score and average heart rate of each session")
    }
}
