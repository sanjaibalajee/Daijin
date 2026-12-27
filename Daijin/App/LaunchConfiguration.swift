import DaijinCore
import Foundation
#if DEBUG
import UIKit
#endif

/// Where this launch keeps its data.
struct LaunchConfiguration {
    var ledgerDirectory: URL
    /// The journal's two files, and its photos in `Moments/`. Apart from the
    /// ledgers, because it can be read while the iPhone is locked and they can't.
    var journalDirectory: URL
    /// The tab in front when the app opens, and what `Money` has pushed.
    var startTab = MainTabs.Destination.map
    var startPath: [LedgerRoute] = []
    /// Stands in for the iPhone's location, so a test never meets the system's question.
    var location: Coordinate?
    /// The iPhone's camera, or one that hands back pictures the app ships.
    var camera = CameraChoice.whatIsThere
    var defaults: UserDefaults
    /// Who opens Money when it is locked: Face ID or the passcode, or a test's answer.
    var asksOwner = MoneyLock.owner
    /// Whether the Home Screen widget and Spotlight hear of this ledger. Never of a test's.
    var feedsWidget = false
    var gmail: GmailModel
    var wallet: WalletModel
    var sms: MessageModel
    var mail: MessageModel
    var walletNotices: MessageModel
    var bankNotices: MessageModel

    static var current: LaunchConfiguration {
        let base = URL.applicationSupportDirectory
        let start = Self.start
        #if DEBUG
        // UI tests run against their own folder so they never touch a real ledger.
        if let name = testLedger, !name.isEmpty {
            // A test waits for every animation to end, dozens of times.
            // `DAIJIN_KEEP_MOTION` leaves them on, to look at how things move.
            if ProcessInfo.processInfo.environment["DAIJIN_KEEP_MOTION"] == nil { UIView.setAnimationsEnabled(false) }
            // Straight to the sample, to look at a screen without tapping there.
            if ProcessInfo.processInfo.environment["DAIJIN_OPEN_SAMPLE"] != nil {
                UserDefaults(suiteName: "uitests.\(name)")?.set("demo", forKey: "activeLedger")
            }
            let defaults = UserDefaults(suiteName: "uitests.\(name)") ?? .standard
            applyMoneyArguments(to: defaults, opensOnMoney: start.tab == .money)
            return LaunchConfiguration(
                ledgerDirectory: base.appending(path: "UITests/\(name)", directoryHint: .isDirectory),
                journalDirectory: base.appending(path: "UITests/\(name)-journal", directoryHint: .isDirectory),
                startTab: start.tab,
                startPath: start.path,
                location: pretendLocation,
                // Tests never open a real camera, wherever they run.
                camera: .scripted,
                defaults: defaults,
                asksOwner: MoneyLock.rehearsed ?? MoneyLock.owner,
                // Tests never reach Google, whatever they tap.
                gmail: .rehearsal(ProcessInfo.processInfo.environment["DAIJIN_FAKE_GMAIL"] ?? ""),
                wallet: wallet(in: base.appending(path: "UITests/\(name)-wallet", directoryHint: .isDirectory)),
                sms: messages(.sms, in: base.appending(path: "UITests/\(name)-sms", directoryHint: .isDirectory)),
                mail: messages(.mail, in: base.appending(path: "UITests/\(name)-mail", directoryHint: .isDirectory)),
                walletNotices: messages(.walletNotice, in: base.appending(path: "UITests/\(name)-wallet-notices", directoryHint: .isDirectory)),
                bankNotices: messages(.bankNotice, in: base.appending(path: "UITests/\(name)-bank-notices", directoryHint: .isDirectory))
            )
        }
        #endif
        return LaunchConfiguration(
            ledgerDirectory: base.appending(path: "Ledgers", directoryHint: .isDirectory),
            journalDirectory: base.appending(path: "Journal", directoryHint: .isDirectory),
            startTab: start.tab,
            startPath: start.path,
            defaults: .standard,
            feedsWidget: true,
            gmail: .live(),
            wallet: wallet(in: base.appending(path: "Wallet", directoryHint: .isDirectory)),
            sms: messages(.sms, in: base.appending(path: "Messages", directoryHint: .isDirectory)),
            mail: messages(.mail, in: base.appending(path: "Mail", directoryHint: .isDirectory)),
            walletNotices: messages(.walletNotice, in: base.appending(path: "WalletNotifications", directoryHint: .isDirectory)),
            bankNotices: messages(.bankNotice, in: base.appending(path: "BankNotifications", directoryHint: .isDirectory))
        )
    }

    /// The app opens on the map. Debug builds take `-startTab map`, `journal` or
    /// `money`, and `activity` or `review` for those pages inside Money, to look
    /// at a screen without tapping there.
    private static var start: (tab: MainTabs.Destination, path: [LedgerRoute]) {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "startTab") {
        case "journal": return (.journal, [])
        case "money": return (.money, [])
        case "activity": return (.money, [.activity])
        case "review": return (.money, [.review])
        default: break
        }
        #endif
        return (.map, [])
    }

    /// Kept apart from the ledgers, whose folder is sealed while the iPhone is locked.
    private static func wallet(in directory: URL) -> WalletModel {
        WalletModel(
            inbox: WalletInbox(directory: directory),
            sampleDirectory: .temporaryDirectory.appending(path: "WalletSample", directoryHint: .isDirectory)
        )
    }

    private static func messages(_ channel: SourceChannel, in directory: URL) -> MessageModel {
        MessageModel(
            inbox: MessageInbox(directory: directory, channel: channel),
            sampleDirectory: .temporaryDirectory.appending(path: "MessageSample", directoryHint: .isDirectory)
        )
    }

    #if DEBUG
    /// `-moneyPart on`, `hidden` or `undecided`, and `-showsAmounts 1`, for a test's
    /// ledger. One that opens on Money has turned it on, unless it says otherwise.
    private static func applyMoneyArguments(to defaults: UserDefaults, opensOnMoney: Bool) {
        if let part = UserDefaults.standard.string(forKey: "moneyPart").flatMap(MoneyPart.init) {
            defaults.set(part.rawValue, forKey: Preferences.moneyKey)
        } else if opensOnMoney, defaults.string(forKey: Preferences.moneyKey) == nil {
            defaults.set(MoneyPart.on.rawValue, forKey: Preferences.moneyKey)
        }
        if UserDefaults.standard.object(forKey: "showsAmounts") != nil {
            defaults.set(UserDefaults.standard.bool(forKey: "showsAmounts"), forKey: Preferences.amountsKey)
        }
    }

    /// `DAIJIN_FAKE_LOCATION=12.97,77.59`: where the iPhone pretends to be.
    private static var pretendLocation: Coordinate? {
        let parts = (ProcessInfo.processInfo.environment["DAIJIN_FAKE_LOCATION"] ?? "").split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? Coordinate(latitude: parts[0], longitude: parts[1]) : nil
    }

    /// An automation launches the app without a test's environment. A test that
    /// needs this leaves its ledger's name behind, for exactly one such launch.
    private static var testLedger: String? {
        let key = "uitests.next"
        let environment = ProcessInfo.processInfo.environment
        if let name = environment["DAIJIN_TEST_LEDGER"] {
            UserDefaults.standard.set(environment["DAIJIN_TEST_NEXT_LAUNCH"] == nil ? nil : name, forKey: key)
            return name
        }
        defer { UserDefaults.standard.removeObject(forKey: key) }
        return UserDefaults.standard.string(forKey: key)
    }
    #endif
}
