import SwiftUI

// MARK: - Colors

/// App colors, red for actions and selection, yellow for oversteer, purple for understeer.
enum Palette {
    static let accent = Color(red: 0.83, green: 0.0, blue: 0.0)       // #D40000 Rosso Corsa
    static let oversteer = Color(red: 1.0, green: 0.76, blue: 0.2)    // #FFC233
    static let understeer = Color(red: 0.69, green: 0.29, blue: 0.79) // #B14AC9
    static let heart = accent
    static let clean = Color.white.opacity(0.22)
    static let track = Color.white.opacity(0.18)
    static let line = Color.white.opacity(0.08)
    static let mark = Color.white.opacity(0.6)
    static let dim = Color.white.opacity(0.3)
    static let bgTop = Color(red: 0.039, green: 0.031, blue: 0.031)   // #0A0808
    static let bgBottom = Color(red: 0.082, green: 0.067, blue: 0.071) // #151112
}

struct AppBackground: View {
    var body: some View {
        LinearGradient(colors: [Palette.bgTop, Palette.bgBottom], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

// MARK: - Typography

/// Track name as a title, wraps between words, two lines at most.
struct TrackTitle: View {
    let name: String
    let size: CGFloat
    var lines = 2

    var body: some View {
        Text(name)
            .font(.display(size))
            .lineLimit(lines)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct InfoItem: Identifiable {
    enum Symbol {
        case none, line(Color), dashed, bar(Color), band, tick, arrow, pass(PassState)
    }
    let symbol: Symbol
    let text: String
    var id: String { text }
    var hasSymbol: Bool {
        if case .none = symbol { return false }
        return true
    }

    init(_ symbol: Symbol, _ text: String) {
        self.symbol = symbol
        self.text = text
    }
}

/// The "i" next to a title, opens the legend.
struct InfoButton: View {
    let items: [InfoItem]
    @State private var isShowing = false

    var body: some View {
        Button {
            isShowing = true
        } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-12)
        .accessibilityLabel("Explanation")
        .popover(isPresented: $isShowing) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        if item.hasSymbol {
                            InfoSymbol(symbol: item.symbol).frame(width: 22)
                        }
                        Text(item.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
            .frame(width: 280, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct InfoSymbol: View {
    let symbol: InfoItem.Symbol

    var body: some View {
        switch symbol {
        case .none: EmptyView()
        case .line(let color): Capsule().fill(color).frame(width: 18, height: 3)
        case .dashed:
            Path { $0.move(to: CGPoint(x: 0, y: 1.5)); $0.addLine(to: CGPoint(x: 18, y: 1.5)) }
                .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: 18, height: 3)
        case .bar(let color): RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 16)
        case .band: RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.18)).frame(width: 18, height: 12)
        case .tick: Capsule().fill(Color.secondary).frame(width: 2, height: 16)
        case .arrow: Image(systemName: "arrowtriangle.up.fill").font(.caption).foregroundStyle(.secondary)
        case .pass(let state): PassMark(state: state, size: 14, corner: 4)
        }
    }
}

/// Section title, always on one line.
struct SectionTitle: View {
    let text: String
    var size: CGFloat = 22

    var body: some View {
        Text(text)
            .font(.display(size))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Corner pass

/// State of a pass as it is drawn.
///
/// Below `noticeable` (0.25) it is balanced, from there slightly too much (outlined square),
/// from `tooMuch` (0.5) too much (filled square). Only for the graphics, the score uses the continuous values.
enum PassState {
    case none, clean, maybeUndersteer, maybeOversteer, understeer, oversteer, both

    init(_ pass: SessionResult.CornerPass?) {
        guard let pass, pass.evaluable else { self = .none; return }
        let us = pass.understeerLevel, os = pass.oversteerLevel
        let out = SessionResult.tooMuch, near = SessionResult.noticeable
        // The order matters, too much comes before slightly too much and oversteer wins a tie.
        if us >= out && os >= out { self = .both }
        else if os >= out { self = .oversteer }
        else if us >= out { self = .understeer }
        else if os >= near && os >= us { self = .maybeOversteer }
        else if us >= near { self = .maybeUndersteer }
        else { self = .clean }
    }
}

/// Square in the grid or dot in the rows.
struct PassMark: View {
    let state: PassState
    var size: CGFloat = 18
    var corner: CGFloat = 5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner)
        switch state {
        case .none:
            Capsule().fill(Palette.dim).frame(width: size * 0.4, height: 1.5).frame(width: size, height: size)
        case .clean:
            shape.fill(Palette.clean).frame(width: size, height: size)
        case .maybeUndersteer:
            shape.strokeBorder(Palette.understeer, lineWidth: 2).frame(width: size, height: size)
        case .maybeOversteer:
            shape.strokeBorder(Palette.oversteer, lineWidth: 2).frame(width: size, height: size)
        case .understeer:
            shape.fill(Palette.understeer).frame(width: size, height: size)
        case .oversteer:
            shape.fill(Palette.oversteer).frame(width: size, height: size)
        case .both:
            shape.fill(LinearGradient(stops: [.init(color: Palette.understeer, location: 0.5),
                                              .init(color: Palette.oversteer, location: 0.5)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
        }
    }
}

struct PassDots: View {
    let states: [PassState]
    var size: CGFloat = 10

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                PassMark(state: state, size: size, corner: size / 2)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Map

/// Stretch of the map to color, start and end are 0-1 lap positions.
struct TrackHighlight: Identifiable {
    let corner: Int
    let start: Double
    let end: Double
    let color: Color
    var showsLabel = true
    var id: Int { corner }
}

/// Track outline with highlighted corners, only if the map is aligned to the lap.
struct TrackMapView: View {
    let map: TrackMap?
    var highlights: [TrackHighlight] = []
    var lineWidth: CGFloat = 2.5
    var highlightWidth: CGFloat = 6
    var color: Color = Palette.mark
    /// 0-1, how much of the outline is drawn. The highlights follow.
    var progress = 1.0

    var body: some View {
        GeometryReader { geometry in
            if let map {
                let points = Self.fit(map, in: geometry.size, padding: highlightWidth * 2)
                ZStack {
                    Path { path in path.addLines(points); path.closeSubpath() }
                        .trim(from: 0, to: progress)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    if map.aligned {
                        let labels = Self.labelPositions(points, highlights: highlights.filter(\.showsLabel))
                        ForEach(highlights) { highlight in
                            Path { $0.addLines(Self.segment(points, from: highlight.start, to: highlight.end)) }
                                .trim(from: 0, to: progress)
                                .stroke(highlight.color, style: StrokeStyle(lineWidth: highlightWidth, lineCap: .round))
                                .opacity(progress)
                                .animation(.easeOut(duration: 0.4).delay(0.8), value: progress)
                            if let position = labels[highlight.corner] {
                                Text("\(highlight.corner)")
                                    .font(.caption.weight(.bold))
                                    .position(position)
                                    .opacity(progress)
                                    .animation(.easeOut(duration: 0.4).delay(1), value: progress)
                            }
                        }
                    }
                }
            }
        }
    }

    static func fit(_ map: TrackMap, in size: CGSize, padding: CGFloat) -> [CGPoint] {
        let scale = min((size.width - 2 * padding) / map.width, (size.height - 2 * padding) / map.height)
        let dx = (size.width - map.width * scale) / 2
        let dy = (size.height - map.height * scale) / 2
        return map.points.map { CGPoint(x: dx + $0[0] * scale, y: dy + $0[1] * scale) }
    }

    /// Piece of the outline between two lap positions.
    static func segment(_ points: [CGPoint], from start: Double, to end: Double) -> [CGPoint] {
        let n = points.count
        let first = Int(start * Double(n)), last = Int(end * Double(n))
        guard n > 1, last >= first else { return [] }
        return (first...last).map { points[$0 % n] }
    }

    /// Position of the corner numbers. Tries a few positions and takes the first free one, if there is none it takes the farthest from the other labels.
    static func labelPositions(_ points: [CGPoint], highlights: [TrackHighlight]) -> [Int: CGPoint] {
        let minLabelDistance: CGFloat = 20   // Between two numbers.
        let minTrackDistance: CGFloat = 10   // Between a number and the track.
        var placed: [Int: CGPoint] = [:]

        for highlight in highlights {
            var candidates: [CGPoint] = []
            for along in [0.5, 0.25, 0.75] {
                let position = highlight.start + (highlight.end - highlight.start) * along
                for distance: CGFloat in [16, 26, 36, -16, -26] {
                    candidates.append(labelPosition(points, at: position, distance: distance))
                }
            }
            func nearestLabel(_ p: CGPoint) -> CGFloat {
                placed.values.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .infinity
            }
            func nearestTrack(_ p: CGPoint) -> CGFloat {
                points.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? .infinity
            }
            let free = candidates.first { nearestLabel($0) >= minLabelDistance && nearestTrack($0) >= minTrackDistance }
            placed[highlight.corner] = free ?? candidates.max { nearestLabel($0) < nearestLabel($1) }
        }
        return placed
    }

    static func labelPosition(_ points: [CGPoint], at position: Double, distance: CGFloat = 16) -> CGPoint {
        let n = points.count
        let i = (Int(position * Double(n)) % n + n) % n
        let a = points[(i + n - 1) % n], b = points[(i + 1) % n], p = points[i]
        var normal = CGPoint(x: -(b.y - a.y), y: b.x - a.x)
        let length = max(hypot(normal.x, normal.y), 0.001)
        normal = CGPoint(x: normal.x / length, y: normal.y / length)
        let center = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(n),
                             y: points.map(\.y).reduce(0, +) / CGFloat(n))
        if (p.x - center.x) * normal.x + (p.y - center.y) * normal.y < 0 {
            normal = CGPoint(x: -normal.x, y: -normal.y)
        }
        return CGPoint(x: p.x + normal.x * distance, y: p.y + normal.y * distance)
    }
}

// MARK: - Formats

/// Dates and durations. The app is in English, order and 12/24 h follow the region of the iPhone.
enum WLFormat {
    static let locale = Locale.current

    /// "6 July, 13:58" or "July 6, 1:58 PM"
    static func dayAndTime(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(locale)) + ", "
            + date.formatted(.dateTime.hour().minute().locale(locale))
    }

    /// "6 July" or "July 6"
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(locale))
    }

    /// "13:58" or "1:58 PM"
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(locale))
    }

    /// "6/7" or "7/6"
    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.defaultDigits).locale(locale))
    }

    /// "1 lap" or "12 laps"
    static func laps(_ count: Int) -> String {
        count == 1 ? "1 lap" : "\(count) laps"
    }
}
