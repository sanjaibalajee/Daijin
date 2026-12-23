import Foundation

/// Where this launch keeps its data.
struct LaunchConfiguration {
    var ledgerDirectory: URL
    var defaults: UserDefaults
    var gmail: GmailModel

    static var current: LaunchConfiguration {
        let base = URL.applicationSupportDirectory
        #if DEBUG
        // UI tests run against their own folder so they never touch a real ledger.
        if let name = ProcessInfo.processInfo.environment["DAIJIN_TEST_LEDGER"], !name.isEmpty {
            return LaunchConfiguration(
                ledgerDirectory: base.appending(path: "UITests/\(name)", directoryHint: .isDirectory),
                defaults: UserDefaults(suiteName: "uitests.\(name)") ?? .standard,
                // Tests never reach Google, whatever they tap.
                gmail: .rehearsal(ProcessInfo.processInfo.environment["DAIJIN_FAKE_GMAIL"] ?? "")
            )
        }
        #endif
        return LaunchConfiguration(
            ledgerDirectory: base.appending(path: "Ledgers", directoryHint: .isDirectory),
            defaults: .standard,
            gmail: .live()
        )
    }
}
