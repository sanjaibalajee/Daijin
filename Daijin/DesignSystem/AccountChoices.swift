import DaijinCore
import SwiftUI

/// One account out of several, for a decision that starts without an answer.
struct AccountChoices: View {
    var accounts: [Account]
    @Binding var selection: Account.ID?
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        ForEach(accounts) { account in
            let isChosen = selection == account.id
            Button { selection = account.id } label: {
                HStack(spacing: Space.medium) {
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .imageScale(.large)
                        .frame(width: iconWidth)
                        .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                    Text(account.fullName).multilineTextAlignment(.leading)
                }
                .frame(minHeight: 44)
            }
            .foregroundStyle(.primary)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
    }
}

struct NewAccountLabel: View {
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        HStack(spacing: Space.medium) {
            Image(systemName: "plus").imageScale(.large).frame(width: iconWidth)
            Text("New account")
        }
        .frame(minHeight: 44)
    }
}
