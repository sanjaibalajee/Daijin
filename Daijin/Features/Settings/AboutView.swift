import DaijinCore
import SwiftUI

/// Which Daijin this is, whose work is in it, and the pages of who publishes it.
struct AboutView: View {
    var body: some View {
        Page {
            CatView(pose: .proud).frame(width: 156).frame(maxWidth: .infinity).padding(.vertical, Space.large)
            FigureRow(name: "Version", figure: AppVersion.full).accessibilityElement(children: .combine).accessibilityIdentifier("version")
            NavigationLink("Acknowledgements") { AcknowledgementsView() }
                .accessibilityIdentifier("acknowledgements")
            OwnerPageRows()
        }
        .navigationTitle("About Daijin")
        .navigationBarTitleDisplayMode(.inline)
    }
}
