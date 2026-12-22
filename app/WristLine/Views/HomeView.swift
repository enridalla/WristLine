import SwiftUI

/// Home with the next session, the recording and the archive.
struct HomeView: View {
    @State private var vm = HomeViewModel()

    var body: some View {
        NavigationStack {
            List {
                Section { nextSession }
                if let error = vm.errorMessage { Section { errorRow(error) } }
                if vm.isAnalyzing {
                    Section { AnalyzingRow().listRowBackground(Color.clear) }
                }
                if vm.sessions.isEmpty && !vm.isAnalyzing {
                    Section {
                        EmptySessionsView { vm.loadDemoSessions() }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    } header: {
                        SectionTitle(text: "Sessions").foregroundStyle(Color.white).textCase(nil)
                    }
                }
                ForEach(Array(vm.sessionsByDay.enumerated()), id: \.element.day) { index, group in
                    Section {
                        ForEach(group.sessions) { session in
                            NavigationLink(value: session.id) {
                                SessionRow(session: session, isNew: session.id == vm.justAnalyzedID)
                            }
                                .swipeActions { Button("Delete", role: .destructive) { vm.delete(session) } }
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 8) {
                            if index == 0 {
                                SectionTitle(text: "Sessions")
                                    .foregroundStyle(Color.white)   // Section headers are gray by default.
                            }
                            Text(group.day).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("WristLine")
            .navigationDestination(for: UUID.self) { id in
                if let session = vm.session(id: id) { SessionDetailView(session: session) }
            }
            .navigationDestination(for: AllCornersRoute.self) { route in
                if let session = vm.session(id: route.sessionID) {
                    AllCornersView(rows: SessionPresentation(session: session).cornersByNumber, sessionID: session.id)
                }
            }
            .navigationDestination(for: CornerRoute.self) { route in
                if let session = vm.session(id: route.sessionID) {
                    CornerDetailView(session: session, corner: route.corner, allSessions: vm.sessions)
                }
            }
            .sheet(isPresented: $vm.showsSetup) { SessionSetupView(vm: vm) }
            .safeAreaInset(edge: .bottom) {
                if vm.showsAnalyzedToast, let id = vm.justAnalyzedID, let session = vm.session(id: id) {
                    AnalyzedToast(session: session) { vm.dismissJustAnalyzed() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: vm.showsAnalyzedToast)
            .fullScreenCover(isPresented: $vm.showsLiveRecording) { LiveRecordingView(vm: vm) }
            .onAppear { vm.refresh() }
        }
    }

    // MARK: - Next session

    private var nextSession: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 20) {
                TrackMapView(map: TrackMaps.map(forTrack: vm.selectedTrack), lineWidth: 3)
                    .frame(width: 84, height: 144)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    TrackTitle(name: vm.selectedTrack, size: 28)
                    Text(vm.selectedCar).foregroundStyle(.secondary)
                    Button("Change") { vm.openSetup(.track) }
                        .underline()
                        .buttonStyle(.plain)
                        .frame(minHeight: 36)
                        .accessibilityHint("Choose track, car and setup")
                }
            }
            recordButton
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// Red to start, dark with a red border while recording.
    @ViewBuilder
    private var recordButton: some View {
        let isRecording = vm.recordButton == .recording || vm.recordButton == .stopping
        let isBusy = vm.recordButton == .starting || vm.recordButton == .stopping
        if isRecording {
            Button { vm.toggleWatchRecording() } label: {
                HStack(spacing: 10) {
                    RecordingLED()
                    Text(vm.recordButton == .stopping ? "Stopping…" : "Stop recording")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .overlay { Capsule().strokeBorder(Palette.accent, lineWidth: 2).allowsHitTesting(false) }
            .disabled(isBusy)
        } else {
            Button { vm.toggleWatchRecording() } label: {
                HStack(spacing: 10) {
                    if vm.recordButton == .starting {
                        Text("Starting…")
                    } else {
                        Image(systemName: "record.circle").foregroundStyle(Palette.accent)
                        Text("Start recording")
                    }
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .overlay { Capsule().strokeBorder(Palette.accent, lineWidth: 2).allowsHitTesting(false) }
            .disabled(isBusy)
        }
    }

    private func errorRow(_ error: String) -> some View {
        HStack(alignment: .top) {
            Text(error).font(.subheadline)
            Spacer()
            Button("Close", systemImage: "xmark") { vm.errorMessage = nil }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .listRowBackground(Color.clear)
    }
}

/// Row of a session in the archive.
private struct SessionRow: View {
    let session: DrivingSession
    var isNew = false

    var body: some View {
        HStack(spacing: 14) {
            TrackMapView(map: TrackMaps.map(forTrack: session.track), highlights: highlights,
                         lineWidth: 1.5, highlightWidth: 3.2, color: Palette.track)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.track).font(.body.weight(.semibold)).lineLimit(1)
                    if isNew {
                        Text("New")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Palette.accent))
                    }
                }
                Text(details).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if let score = session.cleanPercent {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(Int(score.rounded()))").font(.display(24)).monospacedDigit()
                        .lineLimit(1).fixedSize()
                    LapStrip(scores: session.laps.compactMap(\.cleanPercent))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        let laps = session.laps.count
        return WLFormat.time(session.date) + (laps > 0 ? ", \(WLFormat.laps(laps))" : "")
    }

    private var highlights: [TrackHighlight] {
        SessionPresentation(session: session).mapHighlights.map {
            TrackHighlight(corner: $0.corner, start: $0.start, end: $0.end, color: $0.color, showsLabel: false)
        }
    }
}

/// Shown when a recording has been analyzed.
private struct AnalyzedToast: View {
    let session: DrivingSession
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
            Text("\(session.track) analyzed").lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            NavigationLink(value: session.id) { Text("Open").fontWeight(.semibold) }
                .simultaneousGesture(TapGesture().onEnded { onClose() })
            Button("Close", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .frame(height: 48)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

/// One small bar per lap, as tall as the score.
private struct LapStrip: View {
    let scores: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(scores.enumerated()), id: \.offset) { _, score in
                Capsule().fill(Palette.mark).frame(width: 3, height: max(2, (score - 40) / 60 * 16))
            }
        }
        .frame(height: 16, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

struct RecordingLED: View {
    @State private var isDim = false

    var body: some View {
        Circle()
            .fill(Palette.accent)
            .frame(width: 10, height: 10)
            .shadow(color: Palette.accent.opacity(0.8), radius: isDim ? 1 : 5)
            .opacity(isDim ? 0.45 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: isDim)
            .onAppear { isDim = true }
            .accessibilityHidden(true)
    }
}
