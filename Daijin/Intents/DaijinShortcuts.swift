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

/// Shows the one place the cat picked for today.
struct OpenPickIntent: AppIntent {
    static let title: LocalizedStringResource = "Open today’s pick"
    static let description = IntentDescription("Shows the place picked for today on your map.")
    static let openAppWhenRun = true

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.spotlight.open(.pick)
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
        AppShortcut(
            intent: OpenPickIntent(), phrases: ["Open today’s pick in \(.applicationName)", "Show today’s pick in \(.applicationName)"],
            shortTitle: "The cat’s pick", systemImageName: "mappin"
        )
        AppShortcut(
            intent: OpenPlaceIntent(), phrases: ["Show \(\.$target) in \(.applicationName)", "Open \(\.$target) in \(.applicationName)"],
            shortTitle: "Show a place", systemImageName: "mappin.and.ellipse"
        )
        AppShortcut(
            intent: FindDishIntent(), phrases: ["Find my \(\.$dish) in \(.applicationName)", "Find \(\.$dish) in \(.applicationName)"],
            shortTitle: "Find a dish", systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: AddSpendingIntent(), phrases: ["Add spending in \(.applicationName)", "Write down a payment in \(.applicationName)"],
            shortTitle: "Add spending", systemImageName: "indianrupeesign"
        )
    }
}
