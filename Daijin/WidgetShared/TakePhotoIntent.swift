import AppIntents

/// Opens Daijin's camera: from Control Center, the Lock Screen, the Action
/// button, Siri or Shortcuts. It only opens it. Nothing is taken or kept
/// without the user's own tap.
///
/// The app and the widget extension both have this type, because a control
/// needs it in both. iOS runs it in the app.
struct TakePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Take a photo"
    static let description = IntentDescription("Opens Daijin’s camera.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDoor.openCamera?()
        return .result()
    }
}

/// How something the extension also knows reaches the app. Set as the app
/// starts, and never in the extension.
@MainActor
enum AppDoor {
    static var openCamera: (() -> Void)?
    /// The user won't take the photo this window waits for.
    static var notNow: (@MainActor (String) async -> Void)?
}
