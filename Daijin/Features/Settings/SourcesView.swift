import DaijinCore
import SwiftUI

/// What fills the ledger. Only manual entry works so far, and the page says so
/// instead of offering buttons that do nothing.
struct SourcesView: View {
    private let planned = ["Gmail", "Apple Pay", "Statements", "Bank SMS"]

    var body: some View {
        Page {
            row("Added by you", "On")
            ForEach(planned, id: \.self) { row($0, "Later") }
            Gap()
            row("Last sync", "Never")
            row("Checked against a statement", "Never")
        }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ name: String, _ status: String) -> some View {
        FigureRow(name: name, figure: status).accessibilityElement(children: .combine)
    }
}
