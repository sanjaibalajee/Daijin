import DaijinCore
import SwiftUI

/// Eating-out payments nobody placed yet, after the month's visits: the newest
/// few, and the others on request. A tap says where it was. What was no visit is
/// put aside from the row's menu.
struct UnplacedPayments: View {
    /// Newest first.
    var items: [WaitingPayment]
    var place: (WaitingPayment) -> Void
    @Environment(AppModel.self) private var app
    @State private var showsAll = false

    /// As many as don't push the month away.
    private static let few = 3

    var body: some View {
        Text("No place yet")
            .fontWeight(.semibold)
            .padding(.bottom, Space.half)
            .frame(minHeight: Row.height + Space.small, alignment: .bottomLeading)
            .accessibilityAddTraits(.isHeader)
        // One more is a row, not a button that says so.
        let isShort = showsAll || items.count <= Self.few + 1
        ForEach(isShort ? items : Array(items.prefix(Self.few))) { item in
            HStack(spacing: 0) {
                Button { place(item) } label: { UnplacedRow(item: item) }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("unplaced")
                Menu {
                    options(item)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.secondaryInk)
                        .frame(width: Row.target, height: Row.target)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More about \(item.payment.merchantName)")
                .accessibilityIdentifier("unplaced-more")
            }
            .padding(.trailing, -Space.row)
            .contextMenu { options(item) }
            .fades()
        }
        if !isShort {
            Button("All \(items.count)") { withAnimation(Motion.gentle(Motion.move)) { showsAll = true } }
                .buttonStyle(.quietCapsule(.honey))
                .padding(.top, Space.small)
                .accessibilityIdentifier("unplaced-all")
        }
    }

    @ViewBuilder
    private func options(_ item: WaitingPayment) -> some View {
        let shop = item.payment.merchantName
        Button("Choose the place", systemImage: "mappin.and.ellipse") { place(item) }
        Button("Not a visit", systemImage: "minus.circle") { Task { await app.setNotVisit(item.payment) } }
            .accessibilityIdentifier("unplaced-not")
        Button("Never for \(shop)", systemImage: "nosign") { Task { await app.neverVisit(shopOf: item.payment) } }
            .accessibilityIdentifier("unplaced-never")
    }
}
