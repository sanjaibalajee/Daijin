import SwiftUI

/// On a map without a visit, before today's pick: how it starts.
struct FirstPhotoStrip: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.startCapture() } label: {
            HStack(spacing: Space.small) {
                Image(.Cat.sit).resizable().scaledToFit().frame(width: 28, height: 28).accessibilityHidden(true)
                Text("Take your first photo").fontWeight(.semibold)
            }
            .font(TextRole.sub.font)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.leading, Space.small)
            .padding(.trailing, Space.medium)
            .frame(minHeight: Row.target)
            .contentShape(.capsule)
            .floatingSurface(isInteractive: true, tint: .persimmon)
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer { Text("Take your first photo") }
        .accessibilityHint("Opens the camera")
        .accessibilityIdentifier("first-photo")
    }
}
