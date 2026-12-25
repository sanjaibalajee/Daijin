import SwiftUI

extension View {
    /// The persistent add button, and the undo message when there is one.
    func ledgerBottomBar(showsAdd: Bool = true) -> some View {
        modifier(LedgerBottomBar(showsAdd: showsAdd))
    }
}

private struct LedgerBottomBar: ViewModifier {
    var showsAdd: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAdding = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                VStack(alignment: .trailing, spacing: Space.small) {
                    if let toast = model.toast {
                        UndoToast(toast: toast)
                            .id(toast.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    if showsAdd {
                        Button {
                            isAdding = true
                        } label: {
                            Image(systemName: "plus")
                                .type(.title)
                                .fontWeight(.regular)
                                .frame(width: Row.target, height: Row.target)
                        }
                        .prominentAction(.persimmon, ink: .onAccent)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Add spending")
                        .accessibilityIdentifier("add-entry")
                    }
                }
                .padding(.horizontal, Space.medium)
                .padding(.bottom, Space.small)
                .motion(Motion.quick, value: model.toast?.id)
            }
            .sheet(isPresented: $isAdding) { EntryEditor(mode: .add) }
    }
}

/// Says what just happened and offers to reverse it.
private struct UndoToast: View {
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
        .padding(.leading, Space.large)
        .padding(.trailing, Space.medium)
        .padding(.vertical, Space.half)
        .frame(minHeight: Row.height)
        .floatingSurface()
        .accessibilityAction(.escape) { model.dismissToast(toast.id) }
    }
}
