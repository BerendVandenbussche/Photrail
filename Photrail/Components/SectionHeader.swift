import SwiftUI

struct SectionHeader: View {
    var title: LocalizedStringKey
    var action: (() -> Void)? = nil
    var actionLabel: LocalizedStringKey = "See all"

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.bold))
            Spacer()
            if let action {
                Button(actionLabel, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
    }
}
