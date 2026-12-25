import SwiftUI

/// The main action at the bottom of a screen.
struct WideButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            WideLabel(title)
        }
        .prominentAction()
        .buttonBorderShape(.capsule)
    }
}

struct WideLabel: View {
    var title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, minHeight: Row.target)
    }
}

/// The other thing you could do, below a `WideButton`.
struct QuietButton: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: Row.target).contentShape(.rect)
        }
    }
}
