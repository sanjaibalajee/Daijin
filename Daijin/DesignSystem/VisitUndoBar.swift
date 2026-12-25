import SwiftUI

extension View {
    /// "Visit deleted" and its Undo, above whatever is at the bottom of the
    /// screen. The same message as the ledger's, for the journal.
    ///
    /// - Parameter isInFront: Whether this screen is the one being looked at.
    ///   Tabs stay alive behind each other, and only one of them should be
    ///   felt and heard.
    func visitUndoBar(isInFront: Bool = true) -> some View { modifier(VisitUndoBar(isInFront: isInFront)) }
}

private struct VisitUndoBar: ViewModifier {
    var isInFront: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    /// The sample's message never shows over the user's own journal.
    private var toast: VisitOffer.Toast? {
        model.visitOffer.toast.flatMap { $0.ledger == model.ledger ? $0 : nil }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let toast {
                        bar(toast)
                            // Only while it shows: the page keeps its full height otherwise.
                            .padding(.horizontal, Space.medium)
                            .padding(.bottom, Space.small)
                            .id(toast.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .motion(Motion.quick, value: toast?.id)
            }
            .task(id: toast?.id) { await expire() }
            .sensoryFeedback(Haptic.saved, trigger: model.visitOffer.saves) { _, _ in isInFront }
            .sensoryFeedback(Haptic.failed, trigger: model.visitOffer.failures) { _, _ in isInFront }
    }

    private func bar(_ toast: VisitOffer.Toast) -> some View {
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
                    Button("Dismiss", systemImage: "xmark") { model.dismissVisitToast(toast.id) }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: Row.target, minHeight: Row.target)
                }
            }
        }
        .padding(.leading, Space.large)
        .padding(.trailing, Space.medium)
        .padding(.vertical, Space.half)
        .frame(minHeight: Row.height)
        .floatingSurface()
        // A group, so that Undo keeps its own name inside it.
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { model.dismissVisitToast(toast.id) }
        .accessibilityIdentifier("visit-toast")
    }

    /// Said once, and gone after a while unless VoiceOver is waiting for an answer.
    private func expire() async {
        guard let toast else { return }
        if isInFront { AccessibilityNotification.Announcement(toast.message).post() }
        guard !voiceOverEnabled || toast.undo == nil else { return }
        try? await Task.sleep(for: .seconds(toast.undo == nil ? 3 : 7))
        if !Task.isCancelled { model.dismissVisitToast(toast.id) }
    }
}
