import SwiftUI
import Charts

struct SessionDetailView: View {
    let session: DrivingSession

    private var vm: SessionPresentation { SessionPresentation(session: session) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if let score = vm.score {
                    VStack(alignment: .leading, spacing: 16) {
                        scoreRow(score)
                        if hasSetup { setupBlock }
                    }
                    mapAndSummary
                    lapGrid
                    corners
                    lapsAndHeartRate
                } else {
                    if hasSetup { setupBlock }
                    NoAnalysisView(session: session, reason: vm.unavailableMessage)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(AppBackground())
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            TrackTitle(name: vm.title, size: 40)
            Text(vm.subtitle).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var setupName: String? { session.setupName.flatMap { $0.isEmpty ? nil : $0 } }
    private var setupNotes: String? { session.setupNotes.flatMap { $0.isEmpty ? nil : $0 } }
    private var hasSetup: Bool { setupName != nil || setupNotes != nil }

    /// Setup with the red line, because it is a note and not measured data.
    private var setupBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = setupName {
                Text("\(Text("Setup: ").foregroundStyle(.secondary))\(Text(name).fontWeight(.semibold))")
                    .font(.subheadline)
            }
            if let notes = setupNotes {
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 2) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Setup: " + [setupName, setupNotes].compactMap { $0 }.joined(separator: ". "))
    }

    private func scoreRow(_ score: Int) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 16) {
            Reveal { CountUp(value: score, progress: $0) }.font(.display(104)).monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Score").font(.headline)
                Text("corner balance,\nout of 100").font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
            Spacer()
            InfoButton(items: [
                InfoItem(.none, "The normal balance of driving at the limit costs nothing. Beyond that, the more you understeer or oversteer, the less the corner is worth."),
                InfoItem(.pass(.understeer), "Understeer, the front slides"),
                InfoItem(.pass(.oversteer), "Oversteer, the rear slides past the limit"),
            ])
        }
    }

    private var mapAndSummary: some View {
        // As tall as the column on the right.
        HStack(alignment: .top, spacing: 16) {
            Reveal(duration: 1.2) { TrackMapView(map: vm.map, highlights: vm.mapHighlights, color: Palette.mark, progress: $0) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Track map with the corners to review")
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "Balance")
                    if vm.hasEpisodes {
                        Reveal { BalanceBar(understeerShare: vm.understeerShare).wipe($0) }
                    } else {
                        Capsule().fill(Palette.line).frame(height: 10)
                    }
                    HStack {
                        Text("Under **\(vm.understeerCount)**")
                        Spacer()
                        Text("Over **\(vm.oversteerCount)**")
                    }
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Sectors")
                    ForEach(vm.sectors) { row in
                        Reveal(delay: Double(row.sector - 1) * 0.12) { SectorBar(row: row, progress: $0) }
                    }
                }
            }
            .frame(width: 168)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var lapGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                SectionTitle(text: "Lap by lap")
                InfoButton(items: SessionDetailView.passLegend)
            }
            Reveal { LapGridView(corners: vm.mapCorners, rows: vm.lapRows, progress: $0) }
        }
    }

    private var corners: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionTitle(text: "Corners")
                InfoButton(items: SessionDetailView.passLegend)
                Spacer()
                Text("score").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.bottom, 10)
            ForEach(vm.cornerRows.prefix(4)) { row in
                NavigationLink(value: CornerRoute(sessionID: session.id, corner: row.corner)) {
                    CornerRowView(row: row)
                }
                .buttonStyle(.plain)
            }
            NavigationLink(value: AllCornersRoute(sessionID: session.id)) {
                HStack {
                    Text("All \(vm.cornerRows.count) corners")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 52)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
            }
            .buttonStyle(.plain)
        }
    }

    private var lapsAndHeartRate: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: vm.heartRateAverage == nil ? "Laps" : "Laps & BPM")
                Spacer()
                if vm.heartRateAverage == nil {
                    Text("no heart rate").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                } else if let average = vm.heartRateAverage {
                    Label {
                        Text(LocalizedStringKey("**\(average)** avg" + (vm.heartRateMaximum.map { ", peak **\($0)**" } ?? "")))
                    } icon: {
                        Image(systemName: "heart.fill")
                    }
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Reveal { LapHeartChart(bars: vm.lapBars, best: vm.bestLap, worst: vm.worstLap, progress: $0) }
                .frame(height: 180)
        }
    }
}

extension SessionDetailView {
    static let passLegend: [InfoItem] = [
        InfoItem(.pass(.oversteer), "Oversteer"),
        InfoItem(.pass(.understeer), "Understeer"),
        InfoItem(.pass(.maybeOversteer), "Near the limit"),
        InfoItem(.pass(.clean), "Balanced"),
        InfoItem(.pass(.none), "Not evaluated"),
    ]
}

struct CornerRoute: Hashable {
    let sessionID: UUID
    let corner: Int
}

// MARK: - Components

struct BalanceBar: View {
    let understeerShare: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let share = min(max(understeerShare, 0), 1)
            // The gap is only needed between two parts.
            let gap: CGFloat = share > 0 && share < 1 ? 2 : 0
            let under = max(width * share - gap / 2, 0)
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.oversteer)
                    .frame(width: max(width - under - gap, 0))
                    .offset(x: under + gap)
                Rectangle().fill(Palette.understeer).frame(width: under)
            }
            .frame(width: width, height: 10, alignment: .leading)
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .accessibilityLabel("Understeer in \(Int((understeerShare * 100).rounded())) percent of the episodes")
    }
}

struct SectorBar: View {
    let row: SessionPresentation.SectorRow
    var progress = 1.0

    var body: some View {
        HStack(spacing: 8) {
            Text("S\(row.sector)").font(.footnote).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.line)
                    Capsule().fill(row.isWeakest ? Color.white : Palette.dim)
                        .frame(width: geometry.size.width * Double(row.percent ?? 0) / 100 * progress)
                }
            }
            .frame(height: 4)
            Text(row.percent.map { "\($0)%" } ?? "–").font(.subheadline.bold()).monospacedDigit()
                .lineLimit(1).fixedSize()
                .frame(minWidth: 44, alignment: .trailing)
                .layoutPriority(1)
        }
    }
}

/// One row per lap, one column per corner, corners split by sector.
struct LapGridView: View {
    let corners: [(corner: Int, sector: Int)]
    let rows: [SessionPresentation.LapRow]
    var progress = 1.0

    @State private var width: CGFloat = 350

    private let spacing: CGFloat = 3
    private let sectorGap: CGFloat = 6
    private let lapColumn: CGFloat = 24
    private let scoreColumn: CGFloat = 34

    /// At most 18 points, less if there are many corners.
    private var cell: CGFloat {
        let gaps = CGFloat(corners.count + 1) * spacing + CGFloat(sectorCount - 1) * sectorGap
        let free = width - lapColumn - scoreColumn - gaps
        return max(8, min(18, (free / CGFloat(max(corners.count, 1))).rounded(.down)))
    }

    private var sectorCount: Int { Set(corners.map(\.sector)).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: spacing) {
                Text("Lap").frame(width: lapColumn, alignment: .leading)
                ForEach(Array(corners.enumerated()), id: \.offset) { index, item in
                    if startsSector(index) { Spacer().frame(width: sectorGap) }
                    Text("\(item.corner)").fontWeight(.bold).foregroundStyle(.primary)
                        .frame(width: cell).minimumScaleFactor(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Score").frame(width: scoreColumn, alignment: .trailing)
            }
            .font(.caption2).foregroundStyle(.secondary)

            ForEach(Array(rows.enumerated()), id: \.element.id) { line, row in
                HStack(spacing: spacing) {
                    Text("\(row.number)").font(.footnote).foregroundStyle(.secondary).frame(width: lapColumn, alignment: .leading)
                    ForEach(Array(row.states.enumerated()), id: \.offset) { index, state in
                        if startsSector(index) { Spacer().frame(width: sectorGap) }
                        PassMark(state: state, size: cell, corner: cell * 0.28)
                    }
                    Spacer(minLength: 0)
                    Text(row.score.map(String.init) ?? "–")
                        .font(.subheadline.bold())
                        .foregroundStyle(row.score == nil ? .secondary : .primary)
                        .frame(width: scoreColumn, alignment: .trailing)
                }
                .monospacedDigit()
                .frame(height: cell + 4)
                .opacity(progress)
                .offset(x: (1 - progress) * -12)
                .animation(.easeOut(duration: 0.35).delay(Double(line) * 0.05), value: progress)   // One lap after the other.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.score.map { "Lap \(row.number), score \($0)" } ?? "Lap \(row.number), partial")
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func startsSector(_ index: Int) -> Bool {
        index > 0 && corners[index].sector != corners[index - 1].sector
    }
}

struct CornerRowView: View {
    let row: SessionPresentation.CornerRow

    var body: some View {
        HStack(spacing: 12) {
            Circle().strokeBorder(row.color, lineWidth: 3).frame(width: 14, height: 14).frame(width: 18)
            VStack(alignment: .leading, spacing: 7) {
                Text("Turn \(row.corner)").fontWeight(.semibold)
                    .font(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                PassDots(states: row.states)
            }
            Spacer()
            Text(row.cleanText).font(.display(20)).monospacedDigit()
                .lineLimit(1).fixedSize()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(minHeight: 62)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .contentShape(Rectangle())
    }
}

struct AllCornersRoute: Hashable {
    let sessionID: UUID
}

struct AllCornersView: View {
    let rows: [SessionPresentation.CornerRow]
    let sessionID: UUID

    private var sectors: [Int] { Array(Set(rows.map(\.sector))).sorted() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(sectors, id: \.self) { sector in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            SectionTitle(text: "Sector \(sector)")
                            Spacer()
                            Text("score").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.bottom, 8)
                        ForEach(rows.filter { $0.sector == sector }) { row in
                            NavigationLink(value: CornerRoute(sessionID: sessionID, corner: row.corner)) {
                                CornerRowView(row: row)
                            }
                            .buttonStyle(.plain)
                        }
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

/// Clean corners per lap and average heart rate, with its scale on the right.
struct LapHeartChart: View {
    let bars: [SessionPresentation.LapBar]
    let best: Int?
    let worst: Int?
    /// 0-1, bars and heart rate rise from the bottom.
    var progress = 1.0

    /// Heart rate mapped to the 0-100 scale of the bars.
    private var bpmRange: ClosedRange<Double> {
        let values = bars.compactMap(\.bpm)
        guard let low = values.min(), let high = values.max() else { return 85...100 }
        return (low - 3)...max(high + 3, low + 10)
    }
    private var hasHeartRate: Bool { bars.contains { $0.bpm != nil } }
    private var bpmTicks: [Double] {
        let low = bpmRange.lowerBound.rounded(.up), high = bpmRange.upperBound.rounded(.down)
        return [low, ((low + high) / 2).rounded(), high].map(scaled)
    }
    private func scaled(_ bpm: Double) -> Double {
        (bpm - bpmRange.lowerBound) / (bpmRange.upperBound - bpmRange.lowerBound) * 100
    }

    var body: some View {
        Chart {
            ForEach(bars) { bar in
                if let score = bar.score {
                    let highlighted = bar.number == best || bar.number == worst
                    BarMark(x: .value("Lap", "\(bar.number)"), y: .value("Score", score * progress))
                        .foregroundStyle(highlighted ? Color.white : Palette.dim)
                        .cornerRadius(4)
                        .annotation(position: .top) {
                            if highlighted { Text("\(Int(score.rounded()))").font(.caption.bold()) }
                        }
                }
            }
            ForEach(bars.filter { $0.bpm != nil }) { bar in
                LineMark(x: .value("Lap", "\(bar.number)"), y: .value("Heart rate", scaled(bar.bpm!) * progress))
                    .foregroundStyle(Palette.heart)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Lap", "\(bar.number)"), y: .value("Heart rate", scaled(bar.bpm!) * progress))
                    .foregroundStyle(Palette.heart)
                    .symbolSize(20)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: hasHeartRate ? bpmTicks : []) { value in
                AxisValueLabel {
                    if let y = value.as(Double.self) {
                        Text("\(Int((bpmRange.lowerBound + y / 100 * (bpmRange.upperBound - bpmRange.lowerBound)).rounded()))")
                    }
                }
            }
        }
        .accessibilityLabel("Clean corners per lap with average heart rate")
    }
}
