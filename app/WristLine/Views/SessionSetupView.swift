import SwiftUI

/// Track, Car and Setup tabs.
struct SessionSetupView: View {
    @Bindable var vm: HomeViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Picker("Tab", selection: $vm.setupTab) {
                        Text("Track").tag(HomeViewModel.SetupTab.track)
                        Text("Car").tag(HomeViewModel.SetupTab.car)
                        Text("Setup").tag(HomeViewModel.SetupTab.setup)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)

                    switch vm.setupTab {
                    case .track: trackTab
                    case .car: carTab
                    case .setup: setupTab
                    }
                }
                .padding(.vertical, 12)
            }
            .background(AppBackground())
            .navigationTitle("Session setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Palette.accent)
                }
            }
            .onChange(of: vm.setupTab) { _, _ in query = "" }
            .onDisappear { vm.setupSheetClosed() }
        }
    }

    // MARK: - Track

    private var trackTab: some View {
        VStack(alignment: .leading, spacing: 24) {
            SearchField(prompt: "Search tracks", text: $query)
            let list = isSearching ? vm.orderedTracks.filter { HomeViewModel.matches($0.name, query) } : vm.orderedTracks
            if list.isEmpty {
                EmptyResult(text: "No tracks matching “\(query)”")
            } else {
                CardGrid {
                    ForEach(list) { track in
                        TrackCard(track: track, isSelected: vm.selectedTrack == track.name,
                                  hasAnalysis: vm.hasMap(track)) { vm.selectTrack(track) }
                    }
                }
            }
            if !vm.trackMapAvailable {
                Note(text: "This track only has heart rate, no corner analysis.", symbol: "info.circle")
            }
        }
    }

    // MARK: - Car

    private var carTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            SearchField(prompt: "Search cars", text: $query)
            if isSearching {
                let found = vm.allCarsByBrand.filter { HomeViewModel.matches($0.name, query) }
                if found.isEmpty {
                    EmptyResult(text: "No cars matching “\(query)”")
                } else {
                    CardGrid {
                        ForEach(found) { car in
                            CarCard(car: car, isSelected: vm.selectedCar == car.name, showsCategory: true) { vm.selectCar(car) }
                        }
                    }
                }
            } else {
                Picker("Category", selection: $vm.selectedCarCategory) {
                    ForEach(vm.carCategories, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                CardGrid {
                    ForEach(vm.cars(in: vm.selectedCarCategory)) { car in
                        CarCard(car: car, isSelected: vm.selectedCar == car.name) { vm.selectCar(car) }
                    }
                }
            }
            if !vm.selectedClassWasValidated {
                Note(text: "The model is validated on GT3 cars. With this car the results are only indicative.",
                     symbol: "exclamationmark.triangle")
            }
        }
    }

    // MARK: - Setup

    private var setupTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(vm.selectedCar)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("Setup name", text: $vm.setupName,
                      prompt: Text("Setup name").foregroundStyle(Palette.dim))
                .font(.display(28))
                .submitLabel(.done)
                .padding(.top, 2)
                .padding(.bottom, 18)

            Divider().overlay(Palette.line)
            HStack {
                Text("Steering ratio")
                Spacer()
                Button {
                    vm.steerRatio -= 1
                } label: {
                    Image(systemName: "minus").frame(width: 44, height: 44)
                }
                .disabled(vm.steerRatio <= RecordingConfiguration.steerRatioRange.lowerBound)
                .accessibilityLabel("Decrease")
                Text("\(vm.steerRatio)")
                    .font(.display(22))
                    .monospacedDigit()
                    .frame(minWidth: 34)
                Button {
                    vm.steerRatio += 1
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .disabled(vm.steerRatio >= RecordingConfiguration.steerRatioRange.upperBound)
                .accessibilityLabel("Increase")
            }
            .buttonStyle(.plain)
            .frame(minHeight: 60)
            Divider().overlay(Palette.line)

            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(.subheadline).foregroundStyle(.secondary)
                TextField("Notes", text: $vm.setupNotes,
                          prompt: Text("What you changed, how it feels").foregroundStyle(Palette.dim),
                          axis: .vertical)
                    .lineLimit(3...12)
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 20)
    }
}

/// The search only applies to the open tab.
private struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
        .padding(.horizontal, 20)
    }
}

/// Two-column grid, cards 150 wide.
private struct CardGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            content
        }
        .padding(.horizontal, 20)
    }
}

private struct Note: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
    }
}

private struct EmptyResult: View {
    let text: String

    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
    }
}

/// Track card, gray outline if there is no analysis.
private struct TrackCard: View {
    let track: ACCTrack
    let isSelected: Bool
    let hasAnalysis: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                TrackMapView(map: TrackMaps.all[track.id], lineWidth: 2.2, highlightWidth: 1.5,
                             color: isSelected ? Palette.accent : (hasAnalysis ? Palette.mark : Palette.dim))
                    .frame(width: 128, height: 86)
                Text(track.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(hasAnalysis || isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132)
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.name + (hasAnalysis ? "" : ", heart rate only"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Car card, shorter because it only has text.
private struct CarCard: View {
    let car: ACCCar
    let isSelected: Bool
    var showsCategory = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(car.brand).font(.display(20))
                    .foregroundStyle(isSelected ? Palette.accent : .white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(car.model).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(showsCategory ? "\(car.category), \(car.year)" : car.year)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 92, maxHeight: 92, alignment: .leading)
            .background(CardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CardBackground: View {
    let isSelected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(Color.white.opacity(isSelected ? 0.08 : 0.03))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? Palette.accent : Color.white.opacity(0.1), lineWidth: isSelected ? 2 : 1)
            }
    }
}
