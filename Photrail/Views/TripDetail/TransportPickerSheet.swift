import SwiftUI

/// "How did you travel?" for a trip, or "How will you travel?" for a planned one: any of car,
/// train, bus, boat and plane. Plane leads on to the flights, which the page edits in its own
/// sheet. Every change is saved straight away.
struct TransportPickerSheet: View {
    /// Whether the trip is a plan, which only changes the wording.
    let isPlanned: Bool
    let flightCount: Int
    let onSelect: (Set<TripTransport>) -> Void
    /// Opens the flights editor once this sheet has closed.
    let onEditFlights: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<TripTransport>

    init(chosen: [TripTransport], flightCount: Int, isPlanned: Bool = false,
         onSelect: @escaping (Set<TripTransport>) -> Void, onEditFlights: @escaping () -> Void) {
        self.isPlanned = isPlanned
        self.flightCount = flightCount
        self.onSelect = onSelect
        self.onEditFlights = onEditFlights
        _selected = State(initialValue: Set(chosen))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(TripTransport.allCases) { mode in
                        let locked = mode == .plane && flightCount > 0
                        Button {
                            toggle(mode)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mode.symbol)
                                    .foregroundStyle(.tint)
                                    .frame(width: 24)
                                Text(mode.title).foregroundStyle(.primary)
                                Spacer()
                                if selected.contains(mode) || locked {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .disabled(locked)
                    }
                } footer: {
                    footer
                }

                if selected.contains(.plane) || flightCount > 0 {
                    Section {
                        Button {
                            dismiss()
                            onEditFlights()
                        } label: {
                            Label(flightCount > 0 ? "Edit Flights" : "Add Flights",
                                  systemImage: "airplane.departure")
                        }
                    }
                }
            }
            .navigationTitle(isPlanned ? Text("How Will You Travel?") : Text("How Did You Travel?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var footer: Text {
        if isPlanned {
            return flightCount > 0
                ? Text("Pick everything you'll use. Plane stays on while the trip has flights.")
                : Text("Pick everything you'll use.")
        }
        return flightCount > 0
            ? Text("Pick everything you used. Plane stays on while the trip has flights.")
            : Text("Pick everything you used.")
    }

    private func toggle(_ mode: TripTransport) {
        if selected.contains(mode) { selected.remove(mode) } else { selected.insert(mode) }
        onSelect(selected)
        Haptics.soft()
    }
}
