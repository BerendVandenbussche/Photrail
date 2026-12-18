import SwiftUI
import MapKit

/// Sheet for choosing the user's home by searching Apple Maps for any city — no longer
/// limited to cities resolved from photos. Picking a result stores its coordinate.
struct HomeLocationView: View {
    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismiss

    @State private var completer = LocalSearchCompleter()
    @State private var resolving = false
    /// The place being edited; `.new` for "Add a place".
    @State private var editing: EditTarget?

    private enum EditTarget: Identifiable {
        case new
        case existing(HomePlace)
        var id: String {
            switch self {
            case .new: "new"
            case .existing(let place): place.id.uuidString
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let home = appVM.homeDisplayName {
                        HStack {
                            Image(systemName: "house.fill").foregroundStyle(.tint)
                            Text(home)
                            Spacer()
                            Button("Clear") { appVM.clearHome() }
                                .font(.subheadline)
                        }
                    } else {
                        Text("No home set").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Home")
                } footer: {
                    Text("Search for your home city. Photos near home aren't trips, and distances are measured from it.")
                }

                Section {
                    ForEach(appVM.homePlaces) { place in
                        Button { editing = .existing(place) } label: { placeRow(place) }
                    }
                    .onDelete { offsets in
                        for index in offsets { appVM.deletePlace(id: appVM.homePlaces[index].id) }
                    }
                    Button { editing = .new } label: {
                        Label("Add a Place", systemImage: "plus")
                    }
                } header: {
                    Text("Other places")
                } footer: {
                    Text("Where you lived, work or study, or family you visit often. Photos there aren't trips, just like at home. The countries still count.")
                }

                if completer.isSearching && completer.results.isEmpty {
                    Section("Results") {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching…").foregroundStyle(.secondary)
                        }
                    }
                } else if !completer.results.isEmpty {
                    Section("Results") {
                        ForEach(completer.results, id: \.self) { result in
                            Button {
                                Task { await select(result) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .disabled(resolving)
                        }
                    }
                }
            }
            .searchable(text: $completer.query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search for your home city")
            .overlay {
                if resolving { ProgressView() }
            }
            .navigationTitle("Home & Places")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { target in
                switch target {
                case .new: PlaceEditorView(place: nil)
                case .existing(let place): PlaceEditorView(place: place)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private func placeRow(_ place: HomePlace) -> some View {
        HStack(spacing: 12) {
            Image(systemName: place.kind.systemImage)
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).foregroundStyle(.primary)
                Text(Self.detail(for: place)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// "Lived here · Sep 2025 – Jan 2026", or just the kind when it always applies.
    static func detail(for place: HomePlace) -> String {
        let kind = String(localized: place.kind.title)
        let format = Date.FormatStyle().month(.abbreviated).year()
        switch (place.from, place.until) {
        case let (from?, until?): return "\(kind) · \(from.formatted(format)) – \(until.formatted(format))"
        case let (from?, nil): return "\(kind) · \(String(localized: "since \(from.formatted(format))"))"
        case let (nil, until?): return "\(kind) · \(String(localized: "until \(until.formatted(format))"))"
        case (nil, nil): return kind
        }
    }

    private func select(_ suggestion: LocalSearchCompleter.Suggestion) async {
        resolving = true
        defer { resolving = false }
        guard let place = await completer.resolve(suggestion) else { return }
        appVM.setHome(name: place.name,
                      latitude: place.latitude,
                      longitude: place.longitude,
                      countryCode: place.countryCode)
        dismiss()
    }
}
