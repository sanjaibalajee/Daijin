import SwiftUI

extension View {
    /// Shows `AppModel.problem` from this screen or sheet when it is frontmost.
    ///
    /// An alert attached underneath a sheet cannot appear, so every sheet that
    /// changes the ledger applies this and the topmost one does the talking.
    func presentsProblems() -> some View {
        modifier(ProblemAlert())
    }
}

private struct ProblemAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear {
                if !model.problemPresenters.contains(id) { model.problemPresenters.append(id) }
            }
            // One sheet can replace another, and the old one leaves last.
            .onDisappear { model.problemPresenters.removeAll { $0 == id } }
            .alert(
                "That didn’t work",
                isPresented: Binding(
                    get: { model.problem != nil && model.problemPresenters.last == id },
                    set: { if !$0 { model.problem = nil } }
                ),
                presenting: model.problem
            ) { _ in
                Button("OK") {}
            } message: { Text($0) }
    }
}
