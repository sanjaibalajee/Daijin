import SwiftUI

/// A page that couldn't read what it shows: the cat with the torn photo, and one
/// button to try once more.
struct LoadFailed: View {
    var retry: () -> Void

    var body: some View {
        VStack(spacing: Space.medium) {
            CatNote(UIApplication.shared.isProtectedDataAvailable ? "This couldn’t be loaded" : "Unlock your iPhone to see this", .tornPhoto)
                .accessibilityIdentifier("load-failed")
            Button("Try again", action: retry)
                .buttonStyle(.quietCapsule(.persimmon))
                .accessibilityIdentifier("load-again")
        }
    }
}

extension View {
    /// Shows `LoadFailed` in the middle of a page with nothing on it. Set `hasFailed`
    /// from `AppModel.couldNotLoad(_:isBlank:)`.
    func showsFailure(_ hasFailed: Binding<Bool>, isBlank: Bool, retry: @escaping () async -> Void) -> some View {
        overlay {
            if hasFailed.wrappedValue, isBlank {
                LoadFailed {
                    hasFailed.wrappedValue = false
                    Task { await retry() }
                }
            }
        }
    }
}
