import SwiftUI

/// "How did you travel?" for a trip: any of car, train, bus, boat and plane. Plane leads on
/// to the flights, which the trip page edits in its own sheet.
struct TransportPickerSheet: View {
    let trip: Trip
    /// Opens the flights editor once this sheet has closed.
    let onEditFlights: () -> Void

    @Environment(AppViewModel.self) private var appVM
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<TripTransport> = []

    private var flightCount: Int { appVM.flights(for: trip).count }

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
                    Text(flightCount > 0
                         ? "Pick everything you used. Plane stays on while the trip has flights."
                         : "Pick everything you used.")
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
            .navigationTitle("How Did You Travel?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { selected = Set(appVM.chosenTransport(for: trip)) }
    }

    private func toggle(_ mode: TripTransport) {
        if selected.contains(mode) { selected.remove(mode) } else { selected.insert(mode) }
        appVM.setTransport(selected, for: trip)
        Haptics.soft()
    }
}
