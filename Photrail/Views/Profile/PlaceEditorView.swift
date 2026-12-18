import SwiftUI

/// Adds or edits one of the user's places: where it is, what it is, and optionally when.
struct PlaceEditorView: View {
    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismiss

    @State private var place: HomePlace?
    @State private var kind: HomePlace.Kind
    @State private var hasPeriod: Bool
    @State private var from: Date
    @State private var until: Date
    @State private var completer = LocalSearchCompleter()
    @State private var resolving = false
    private let isNew: Bool
    /// Kept when the location is changed, so editing replaces the place instead of adding one.
    private let placeID: HomePlace.ID

    init(place: HomePlace?) {
        _place = State(initialValue: place)
        _kind = State(initialValue: place?.kind ?? .lived)
        _hasPeriod = State(initialValue: place?.from != nil || place?.until != nil)
        _from = State(initialValue: place?.from ?? Calendar.current.date(byAdding: .year, value: -1, to: Date())!)
        _until = State(initialValue: place?.until ?? Date())
        isNew = place == nil
        placeID = place?.id ?? UUID()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let place {
                        HStack {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(.tint)
                            Text(place.name)
                            Spacer()
                            Button("Change") { self.place = nil }
                                .font(.subheadline)
                        }
                    } else {
                        TextField("Search for a city", text: $completer.query)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                        if completer.isSearching && completer.results.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Searching…").foregroundStyle(.secondary)
                            }
                        }
                        ForEach(completer.results, id: \.self) { result in
                            Button {
                                Task { await select(result) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(resolving)
                        }
                    }
                } header: {
                    Text("Place")
                }

                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(HomePlace.Kind.allCases) { kind in
                            Label { Text(kind.title) } icon: { Image(systemName: kind.systemImage) }
                                .tag(kind)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section {
                    Toggle("Only for a period", isOn: $hasPeriod.animation())
                    if hasPeriod {
                        DatePicker("From", selection: $from, in: ...until, displayedComponents: .date)
                        DatePicker("Until", selection: $until, in: from..., displayedComponents: .date)
                    }
                } footer: {
                    Text("For an internship, studies or a previous home. Photos there in that period aren't trips; trips from there still are.")
                }

                if !isNew {
                    Section {
                        Button("Delete Place", role: .destructive) {
                            appVM.deletePlace(id: placeID)
                            dismiss()
                        }
                    }
                }
            }
            .overlay { if resolving { ProgressView() } }
            .navigationTitle(isNew ? "Add Place" : "Edit Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(place == nil)
                }
            }
        }
    }

    private func select(_ suggestion: LocalSearchCompleter.Suggestion) async {
        resolving = true
        defer { resolving = false }
        guard let resolved = await completer.resolve(suggestion) else { return }
        place = HomePlace(id: placeID, name: resolved.name, latitude: resolved.latitude,
                          longitude: resolved.longitude, kind: kind)
        completer.query = ""
    }

    private func save() {
        guard var place else { return }
        place.kind = kind
        place.from = hasPeriod ? from : nil
        place.until = hasPeriod ? until : nil
        appVM.savePlace(place)
        Haptics.success()
        dismiss()
    }
}
