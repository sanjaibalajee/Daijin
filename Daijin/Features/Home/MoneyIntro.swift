import DaijinCore
import SwiftUI

/// What the Money tab shows until the user has decided about it: what it does,
/// one button to start, and one that puts the tab away. Then, once, whether to
/// lock it.
struct MoneyIntro: View {
    @Environment(AppModel.self) private var model
    @State private var asksForLock = false

    var body: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                CatView(pose: asksForLock ? .key : .wallet).frame(width: 184).id(asksForLock).fades()
                VStack(spacing: Space.small) {
                    Text(asksForLock ? "Lock Money?" : "See what you spend")
                        .type(.title)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(asksForLock
                        ? "Show friends your map without showing your money. Face ID or your passcode opens it."
                        : "What is left for each day, your cards and their bills. It stays on this iPhone, and friends never see it.")
                        .foregroundStyle(Color.secondaryInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = model.moneyLock.message, asksForLock { Text(message).multilineTextAlignment(.center) }
            }
            .padding(Space.page)
            .frame(maxWidth: 420)
        }
        .pageGround()
        .bottomAction {
            VStack(spacing: Space.half) {
                if asksForLock {
                    WideButton("Lock Money", isBusy: model.moneyLock.isAsking) {
                        Task { if await model.moneyLock.turn(on: true) { model.preferences.money = .on } }
                    }
                    .accessibilityIdentifier("money-lock-on")
                    QuietButton("Not now") { model.preferences.money = .on }
                        .accessibilityIdentifier("money-lock-later")
                } else {
                    WideButton("Turn on Money") { asksForLock = true }
                        .accessibilityIdentifier("money-on")
                    QuietButton("Not now") { model.preferences.money = .hidden }
                        .accessibilityHint("Puts the Money tab away. Settings brings it back.")
                        .accessibilityIdentifier("money-hide")
                }
            }
        }
        .motion(Motion.quick, value: asksForLock)
        .sensoryFeedback(Haptic.selection, trigger: asksForLock)
    }
}
