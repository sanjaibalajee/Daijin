import SwiftUI

/// The control a screen opens from. The screen grows out of it and goes back
/// into it, so it is always clear where it came from.
enum Origin: Hashable {
    case capture, search, profile
}

extension EnvironmentValues {
    /// Shared by the whole app: the control and its screen are far apart in it.
    @Entry var origins: Namespace.ID?
}

extension View {
    /// Marks the control that `grows(from:)` starts at.
    func isOrigin(_ origin: Origin) -> some View { modifier(OriginMark(origin: origin)) }

    /// Opens a full-screen cover or a sheet out of its control. Opened from
    /// somewhere the control isn't on screen, it comes up as the system has it.
    func grows(from origin: Origin) -> some View { modifier(OriginZoom(origin: origin)) }
}

private struct OriginMark: ViewModifier {
    var origin: Origin
    @Environment(\.origins) private var origins

    func body(content: Content) -> some View {
        if let origins { content.matchedTransitionSource(id: origin, in: origins) } else { content }
    }
}

private struct OriginZoom: ViewModifier {
    var origin: Origin
    @Environment(\.origins) private var origins

    func body(content: Content) -> some View {
        if let origins { content.navigationTransition(.zoom(sourceID: origin, in: origins)) } else { content }
    }
}
