import AppIntents

/// Starts today's round on the map.
struct OpenRoundIntent: AppIntent {
    static let title: LocalizedStringResource = "Open today’s round"
    static let description = IntentDescription("Shows today’s stops on your map.")
    static let openAppWhenRun = true

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        FrontScreen.clear()
        app.tab = .map
        app.wantsRound = true
        return .result()
    }
}

/// What Siri, Spotlight and the Action button know without any setting up.
struct DaijinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TakePhotoIntent(), phrases: ["Take a photo with \(.applicationName)", "Open the \(.applicationName) camera"],
            shortTitle: "Take a photo", systemImageName: "camera"
        )
        AppShortcut(
            intent: OpenRoundIntent(), phrases: ["Open today’s round in \(.applicationName)", "Show my \(.applicationName) round"],
            shortTitle: "Today’s round", systemImageName: "map"
        )
    }
}
