import DaijinCore
import SwiftUI

/// One account out of several, for a decision that starts without an answer.
struct AccountChoices: View {
    var accounts: [Account]
    @Binding var selection: Account.ID?

    var body: some View {
        ForEach(accounts) { account in
            let isChosen = selection == account.id
            Button { selection = account.id } label: {
                HStack(spacing: Space.medium) {
                    IconSlot { Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").imageScale(.large) }
                        .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                    Text(account.fullName).multilineTextAlignment(.leading)
                }
                .frame(minHeight: Row.target)
            }
            .foregroundStyle(.primary)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
    }
}

struct NewAccountLabel: View {
    var body: some View {
        HStack(spacing: Space.medium) {
            IconSlot { Image(systemName: "plus").imageScale(.large) }
            Text("New account")
        }
        .frame(minHeight: Row.target)
    }
}
