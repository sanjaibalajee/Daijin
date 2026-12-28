import SwiftUI

extension View {
    /// The undo message, when there is one.
    func ledgerBottomBar() -> some View { modifier(LedgerBottomBar()) }
}

private struct LedgerBottomBar: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let toast = model.toast {
                        UndoToast(toast: toast)
                            // Only while it shows: the page keeps its full height otherwise.
                            .padding(.horizontal, Space.medium)
                            .padding(.bottom, Space.small)
                            .id(toast.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .motion(Motion.quick, value: model.toast?.id)
            }
    }
}

/// Adds spending, from the bar at the top. Floating over the rows it stood on
/// their amounts, which all end where it was. Money opens the page itself, so
/// that nothing hangs on a button the lock takes away.
struct AddEntryButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        button
            .accessibilityLabel("Add spending")
            .accessibilityIdentifier("add-entry")
    }

    @ViewBuilder
    private var button: some View {
        if #available(iOS 26, *) {
            Button { model.wantsEntry = true } label: { Image(systemName: "plus") }
                .prominentAction(.persimmon, ink: .onAccent)
        } else {
            // A bar without glass has no round button of its own.
            Button { model.wantsEntry = true } label: {
                Image(systemName: "plus.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.onAccent, Color.persimmon)
                    .type(.title)
                    .frame(minWidth: Row.target, minHeight: Row.target, alignment: .trailing)
                    .contentShape(.rect)
            }
        }
    }
}

/// The undo message as a small floating bar.
private struct UndoToast: View {
    var toast: AppModel.Toast
    @Environment(AppModel.self) private var model

    var body: some View {
        UndoMessage(toast: toast)
            .padding(.leading, Space.large)
            .padding(.trailing, Space.medium)
            .padding(.vertical, Space.half)
            .frame(minHeight: Row.height)
            .floatingSurface()
            .accessibilityAction(.escape) { model.dismissToast(toast.id) }
    }
}

/// Says what just happened and offers to reverse it.
struct UndoMessage: View {
    var toast: AppModel.Toast
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        HStack(spacing: Space.medium) {
            Text(toast.message)
                .font(TextRole.sub.font)
                .frame(maxWidth: .infinity, alignment: .leading)
            if toast.undo != nil {
                Button("Undo") { Task { await model.undo(toast) } }
                    .fontWeight(.semibold)
                    .frame(minWidth: Row.target, minHeight: Row.target)
                    .accessibilityIdentifier("undo")
                // With VoiceOver the message waits for an answer, so it needs one
                // that isn't undoing.
                if voiceOverEnabled {
                    Button("Dismiss", systemImage: "xmark") { model.dismissToast(toast.id) }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: Row.target, minHeight: Row.target)
                }
            }
        }
    }
}
