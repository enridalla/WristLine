import SwiftUI
import Charts

/// Progress tab, with a single track it opens the detail directly.
struct TrendsView: View {
    @State private var query = ""

    private var vm: ProgressViewModel { ProgressViewModel(sessions: SessionStore.shared.sessions) }

    var body: some View {
        NavigationStack {
            content
                .navigationDestination(for: TrackRoute.self) { route in
                    TrackProgressView(track: route.track, vm: vm)
                }
                .navigationDestination(for: AllCornerTrendsRoute.self) { route in
                    AllCornerTrendsView(track: route.track, corners: vm.allCorners(on: route.track))
                }
                .navigationDestination(for: CornerTrendRoute.self) { route in
                    CornerProgressView(vm: CornerProgressViewModel(track: route.track, corner: route.corner,
                                                                   sessions: SessionStore.shared.sessions))
                }
                .navigationDestination(for: CornerRoute.self) { route in
                    if let session = SessionStore.shared.sessions.first(where: { $0.id == route.sessionID }) {
                        CornerDetailView(session: session, corner: route.corner, allSessions: SessionStore.shared.sessions)
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        let tracks = vm.tracks
        if tracks.count == 1 {
            TrackProgressView(track: tracks[0], vm: vm)
        } else if tracks.isEmpty {
            ScrollView {
                EmptyProgressView().padding(.horizontal, 20).padding(.bottom, 40)
            }
            .background(AppBackground())
            .navigationTitle("Progress")
        } else {
            list(tracks)
        }
    }

    private func list(_ tracks: [String]) -> some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        let searching = !text.isEmpty
        let others = searching ? tracks.filter { HomeViewModel.matches($0, text) } : Array(tracks.dropFirst())
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !searching, let latest = tracks.first {
                    NavigationLink(value: TrackRoute(track: latest)) { LatestTrackCard(track: latest, vm: vm) }
                        .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 4) {
                    SectionTitle(text: searching ? (others.count == 1 ? "1 track" : "\(others.count) tracks")
                                                 : "Other tracks")
                        .padding(.bottom, 6)
                    if others.isEmpty {
                        Text("No tracks matching “\(text)”")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                    ForEach(others, id: \.self) { track in
                        NavigationLink(value: TrackRoute(track: track)) { TrackProgressRow(track: track, vm: vm) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(AppBackground())
        .navigationTitle("Progress")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tracks")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
}

struct TrackRoute: Hashable {
    let track: String
}

/// Last track you drove on.
private struct LatestTrackCard: View {
    let track: String
    let vm: ProgressViewModel

    var body: some View {
        let summary = vm.summary(on: track)
        let columns = vm.columns(on: track)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Latest track")
                            .font(.footnote.weight(.semibold)).kerning(0.5)
                            .textCase(.uppercase)
                            .foregroundStyle(.secondary)
                        Text(track).font(.title3.weight(.semibold)).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let last = vm.sessions(on: track).last {
                            Text("Last driven \(WLFormat.day(last.date))").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let summary {
                        HStack(alignment: .lastTextBaseline, spacing: 10) {
                            Reveal { CountUp(value: summary.recentScore, progress: $0) }.font(.display(72)).monospacedDigit()
                                .lineLimit(1).fixedSize()
                            if let change = summary.change { ChangeBadge(change: change, size: 22) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Reveal(duration: 1.2) {
                    TrackMapView(map: TrackMaps.map(forTrack: track), lineWidth: 3, highlightWidth: 1.5,
                                 color: Palette.accent, progress: $0)
                }
                    .frame(width: 104, height: 150)
                    .accessibilityHidden(true)
            }
            if columns.count > 1 {
                Reveal(duration: 1.2) { MiniScoreChart(columns: columns, start: summary?.startScore).wipe($0) }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white.opacity(0.08)))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the progress on this track")
    }
}

/// Small score trend.
private struct MiniScoreChart: View {
    let columns: [ProgressViewModel.Column]
    let start: Int?

    var body: some View {
        VStack(spacing: 6) {
            Chart {
                if let start {
                    RuleMark(y: .value("Start", start))
                        .foregroundStyle(Palette.dim)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                ForEach(columns) { column in
                    AreaMark(x: .value("Session", column.index),
                             yStart: .value("Base", lowest), yEnd: .value("Score", column.score))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.3), Palette.accent.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Session", column.index), y: .value("Score", column.score))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.white)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    PointMark(x: .value("Session", column.index), y: .value("Score", column.score))
                        .symbol {
                            Circle().fill(Color.white)
                                .frame(width: column.isLatest ? 10 : 7, height: column.isLatest ? 10 : 7)
                        }
                }
            }
            .chartYScale(domain: lowest...highest)
            .chartXScale(domain: -0.2...(Double(columns.count - 1) + 0.2))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 56)
            HStack {
                Text(columns.first?.day ?? "")
                Spacer()
                Text(columns.last?.day ?? "").fontWeight(.semibold).foregroundStyle(.primary)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private var lowest: Double { min(columns.map(\.score).min() ?? 0, Double(start ?? 100)) - 4 }
    private var highest: Double { max(columns.map(\.score).max() ?? 100, Double(start ?? 0)) + 4 }
}

private struct TrackProgressRow: View {
    let track: String
    let vm: ProgressViewModel

    var body: some View {
        let summary = vm.summary(on: track)
        HStack(spacing: 14) {
            TrackMapView(map: TrackMaps.map(forTrack: track), lineWidth: 2, highlightWidth: 1.5, color: Palette.mark)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(track).font(.body.weight(.semibold)).lineLimit(1)
                if let last = vm.sessions(on: track).last {
                    Text("Last driven \(WLFormat.day(last.date))").font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            if let summary {
                Text("\(summary.recentScore)").font(.display(22)).monospacedDigit()
                ChangeBadge(change: summary.change ?? 0, size: 13, color: Color.white.opacity(0.8))
                    .opacity(summary.change == nil ? 0 : 1)
                    .frame(width: 30, alignment: .trailing)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
        }
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
