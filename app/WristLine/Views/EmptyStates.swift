import SwiftUI
import Charts

// Every empty screen says what is missing and what to do, over the shape of the content in gray.

struct EmptyNote: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.display(20))
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct GhostTrack: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Palette.dim, style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            .padding(6)
    }
}

// MARK: - Home

struct EmptySessionsView: View {
    let onLoadDemo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                GhostTrack().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(Palette.line).frame(width: 110, height: 12)
                    Capsule().fill(Palette.line).frame(width: 70, height: 10)
                }
                Spacer()
                Capsule().fill(Palette.line).frame(width: 34, height: 20)
            }
            .accessibilityHidden(true)
            EmptyNote(title: "No sessions yet",
                      message: "Tap Start recording, or play on the Watch, as you leave the pits. The session shows up here when you finish.")
            Button("Load demo sessions", action: onLoadDemo)
                .buttonStyle(.glass)
        }
        .padding(.vertical, 8)
    }
}

/// Row of the session while it is being analyzed.
struct AnalyzingRow: View {
    var body: some View {
        HStack(spacing: 14) {
            GhostTrack().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("New session").font(.display(18))
                Text("Analyzing").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            ProgressView().tint(Palette.accent)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Session

/// Heart rate over the whole session, when there are no laps.
struct HeartRateTimeline: View {
    let series: DrivingSession.HeartRateSeries

    private var range: ClosedRange<Double> {
        let values = series.points.map(\.bpm)
        return ((values.min() ?? 60) - 5)...((values.max() ?? 120) + 5)
    }

    var body: some View {
        Chart(series.points) { point in
            AreaMark(x: .value("Minute", point.elapsedSeconds / 60),
                     yStart: .value("Base", range.lowerBound),
                     yEnd: .value("Heart rate", point.bpm))
                .foregroundStyle(LinearGradient(colors: [Palette.heart.opacity(0.3), Palette.heart.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Minute", point.elapsedSeconds / 60), y: .value("Heart rate", point.bpm))
                .foregroundStyle(Palette.heart)
                .lineStyle(StrokeStyle(lineWidth: 2))
        }
        .chartYScale(domain: range)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel { if let minute = value.as(Double.self) { Text("\(Int(minute))′") } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel()
            }
        }
        .accessibilityLabel("Heart rate during the session")
    }
}

/// Session saved without a score.
struct NoAnalysisView: View {
    let session: DrivingSession
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            HStack(alignment: .top, spacing: 16) {
                Group {
                    if let map = TrackMaps.map(forTrack: session.track) {
                        TrackMapView(map: map, color: Palette.dim)
                    } else {
                        GhostTrack()
                    }
                }
                .frame(width: 110, height: 150)
                .accessibilityHidden(true)
                EmptyNote(title: "No corner analysis", message: reason)
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle(text: "Heart rate")
                    Spacer()
                    if let average = session.heartRateAverage {
                        Text(LocalizedStringKey("**\(Int(average.rounded()))** avg"
                             + (session.heartRateMaximum.map { ", peak **\(Int($0.rounded()))**" } ?? "")))
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                if let series = session.heartRateSeries, series.points.count > 1 {
                    HeartRateTimeline(series: series).frame(height: 180)
                } else {
                    Text("The Watch didn't detect a heart rate in this session.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Progress

struct EmptyProgressView: View {
    private let ghost: [(low: Double, high: Double, score: Double)] = [
        (52, 80, 66), (60, 86, 74), (48, 78, 63), (66, 90, 79), (70, 92, 82),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionTitle(text: "Consistency")
            Chart(Array(ghost.enumerated()), id: \.offset) { item in
                RuleMark(x: .value("Session", item.offset),
                         yStart: .value("Worst lap", item.element.low),
                         yEnd: .value("Best lap", item.element.high))
                    .foregroundStyle(Palette.line)
                    .lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
            }
            .chartYScale(domain: 20...100)
            .chartXScale(domain: -0.6...4.6)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [25, 50, 75, 100]) { _ in
                    AxisGridLine().foregroundStyle(Palette.line)
                }
            }
            .frame(height: 220)
            .accessibilityHidden(true)
            EmptyNote(title: "See how you improve",
                      message: "After your first analyzed session, this is where you track the score of each session, your sectors, corners and heart rate.")
        }
    }
}
