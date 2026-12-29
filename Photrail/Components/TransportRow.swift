import SwiftUI

/// How a past or planned trip is travelled, as the row under its map that opens
/// `TransportPickerSheet`: a question until something is picked, then the modes and the route
/// of any flights.
struct TransportRow: View {
    let modes: [TripTransport]
    /// In travel order.
    let flights: [PlannedTrip.Flight]
    /// Whether the trip is a plan, which only changes the wording.
    var isPlanned = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: modes.first?.symbol ?? "car.fill")
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                if modes.isEmpty {
                    (isPlanned ? Text("How will you travel?") : Text("How did you travel?"))
                        .foregroundStyle(.primary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        if modes == [.plane] && !flights.isEmpty {
                            Text("\(flights.count) flights").foregroundStyle(.primary)
                        } else {
                            Text(TripTransport.listText(modes)).foregroundStyle(.primary)
                        }
                        if !flights.isEmpty {
                            Text(verbatim: AppViewModel.routeCodes(flights).joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer()
                Image(systemName: modes.isEmpty ? "plus.circle.fill" : "chevron.right")
                    .font(modes.isEmpty ? .body : .caption)
                    .foregroundStyle(modes.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .padding(AppCard.padding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
