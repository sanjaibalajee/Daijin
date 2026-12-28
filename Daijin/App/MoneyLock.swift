import LocalAuthentication
import Observation
import SwiftUI

/// Money behind Face ID or the iPhone's passcode, for whoever shows their map
/// around. Off until the user turns it on.
///
/// It hides pages; it doesn't seal anything. What seals the ledger is iOS,
/// while the iPhone is locked.
@Observable
final class MoneyLock {
    nonisolated enum Answer: Sendable {
        case yes
        /// Called off, by the user or by iOS. Nothing to explain.
        case calledOff
        case failed
        /// Without a passcode there is nobody iOS could recognise.
        case noPasscode
    }

    typealias Ask = @Sendable (_ reason: String) async -> Answer

    private(set) var isOn: Bool
    /// Money may not be seen now. Never while the lock is off.
    private(set) var isLocked: Bool
    /// Face ID or the passcode page is up.
    private(set) var isAsking = false
    /// Why it last said no, in words for the page that asked. `nil` when there is nothing to say.
    private(set) var message: String?

    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ask: Ask
    private static let key = "moneyLock"
    /// Away for less than this, the user is still the one who left.
    private static let patience: TimeInterval = 60

    init(defaults: UserDefaults, ask: @escaping Ask = MoneyLock.owner) {
        self.defaults = defaults
        self.ask = ask
        isOn = defaults.bool(forKey: Self.key)
        isLocked = defaults.bool(forKey: Self.key)
    }

    /// Returns whether Money may be seen. Asks only when it is locked.
    ///
    /// - Parameter reason: What for, as iOS says it on its passcode page: "See your money".
    @discardableResult
    func unlock(reason: String = "See your money") async -> Bool {
        guard isLocked else { return true }
        guard await isOwner(reason) else { return false }
        isLocked = false
        return true
    }

    /// Turns the lock on or off, once iOS knows the user. Returns whether it is
    /// now as asked; if not, `message` says why where that needs saying.
    @discardableResult
    func turn(on: Bool) async -> Bool {
        guard on != isOn else { return true }
        guard await isOwner(on ? "Lock Money" : "Stop locking Money") else { return false }
        isOn = on
        isLocked = false
        defaults.set(on, forKey: Self.key)
        return true
    }

    /// See `AppModel.readSettingsAgain`.
    func readAgain() {
        let kept = defaults.bool(forKey: Self.key)
        guard kept != isOn else { return }
        isOn = kept
        isLocked = kept
    }

    /// The app left the screen.
    func left(at date: Date) { leftAt = leftAt ?? date }

    /// The app is coming back, before anything of it can be seen.
    func returned(at date: Date) {
        guard let leftAt else { return }
        self.leftAt = nil
        // A clock that was turned back meanwhile is no reason to stay open.
        if isOn, date.timeIntervalSince(leftAt) >= Self.patience || date < leftAt { isLocked = true }
    }

    /// Everything was erased.
    func forget() {
        isOn = false
        isLocked = false
        message = nil
        leftAt = nil
        defaults.removeObject(forKey: Self.key)
    }

    private func isOwner(_ reason: String) async -> Bool {
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        message = nil
        switch await ask(reason) {
        case .yes: return true
        case .calledOff: break
        case .failed: message = "That didn’t work. Try again."
        case .noPasscode: message = "This iPhone has no passcode. Set one in the iPhone’s Settings first, then try again."
        }
        return false
    }

    /// Face ID or Touch ID, and the passcode for whoever has neither.
    nonisolated static let owner: Ask = { reason in
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .yes : .failed
        } catch let error as LAError {
            return switch error.code {
            case .passcodeNotSet: .noPasscode
            case .userCancel, .appCancel, .systemCancel: .calledOff
            default: .failed
            }
        } catch {
            return .failed
        }
    }

    #if DEBUG
    /// `DAIJIN_FAKE_LOCK=yes`, `no` or `nopasscode`: a test can't show its face.
    static var rehearsed: Ask? {
        let answer: Answer
        switch ProcessInfo.processInfo.environment["DAIJIN_FAKE_LOCK"] {
        case "yes": answer = .yes
        case "no": answer = .failed
        case "nopasscode": answer = .noPasscode
        default: return nil
        }
        return { _ in answer }
    }
    #endif
}

extension View {
    /// For a page or a sheet with amounts on it: while Money is locked, a page
    /// that says so stands in its place. What was half typed there is gone then.
    func lockedByMoney() -> some View { modifier(LockedByMoney()) }
}

private struct LockedByMoney: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        if model.isMoneyLocked { MoneyLockedPage() } else { content }
    }
}

private struct MoneyLockedPage: View {
    @Environment(AppModel.self) private var model

    private var lock: MoneyLock { model.moneyLock }

    var body: some View {
        CenteredPage {
            VStack(spacing: Space.large) {
                CatView(pose: .key).frame(width: 156)
                Text("Money is locked")
                    .type(.title)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("money-locked")
                if let message = lock.message {
                    Text(message)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("money-lock-message")
                }
            }
            .padding(Space.page)
        }
        .pageGround()
        .bottomAction {
            WideButton("Unlock", isBusy: lock.isAsking) { Task { await lock.unlock() } }
                .accessibilityIdentifier("unlock-money")
        }
    }
}
