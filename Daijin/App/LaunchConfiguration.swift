import DaijinCore
import Foundation

/// Where this launch keeps its data.
struct LaunchConfiguration {
    var ledgerDirectory: URL
    var defaults: UserDefaults
    var gmail: GmailModel
    var wallet: WalletModel

    static var current: LaunchConfiguration {
        let base = URL.applicationSupportDirectory
        #if DEBUG
        // UI tests run against their own folder so they never touch a real ledger.
        if let name = testLedger, !name.isEmpty {
            return LaunchConfiguration(
                ledgerDirectory: base.appending(path: "UITests/\(name)", directoryHint: .isDirectory),
                defaults: UserDefaults(suiteName: "uitests.\(name)") ?? .standard,
                // Tests never reach Google, whatever they tap.
                gmail: .rehearsal(ProcessInfo.processInfo.environment["DAIJIN_FAKE_GMAIL"] ?? ""),
                wallet: wallet(in: base.appending(path: "UITests/\(name)-wallet", directoryHint: .isDirectory))
            )
        }
        #endif
        return LaunchConfiguration(
            ledgerDirectory: base.appending(path: "Ledgers", directoryHint: .isDirectory),
            defaults: .standard,
            gmail: .live(),
            wallet: wallet(in: base.appending(path: "Wallet", directoryHint: .isDirectory))
        )
    }

    /// Kept apart from the ledgers, whose folder is sealed while the iPhone is locked.
    private static func wallet(in directory: URL) -> WalletModel {
        WalletModel(
            inbox: WalletInbox(directory: directory),
            sampleDirectory: .temporaryDirectory.appending(path: "WalletSample", directoryHint: .isDirectory)
        )
    }

    #if DEBUG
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
