import DaijinCore
import SwiftUI

/// "Take your photo · 24 min", above the tab bar while a payment's half hour
/// runs, with the cat looking over it. It opens the camera, and can be sent away.
struct CaptureStrip: View {
    var window: CaptureWindow
    @Environment(AppModel.self) private var app

    private static let catWidth: CGFloat = 46

    var body: some View {
        let paws = Self.catWidth * CatView.pawShare
        TimelineView(.periodic(from: .now, by: 15)) { clock in
            let left = window.remaining(at: clock.date)
            HStack(spacing: 0) {
                Button { app.startCapture() } label: {
                    HStack(spacing: 0) {
                        Text("Take your photo").fontWeight(.semibold)
                        Text(" · \(TimeLeft.minutes(left)) min").foregroundStyle(Color.secondaryInk).monospacedDigit()
                    }
                    .font(TextRole.sub.font)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.leading, Space.medium)
                    .frame(minHeight: Row.target)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer { Text("Take your photo, \(TimeLeft.spoken(left))") }
                .accessibilityLabel("Take your photo, \(TimeLeft.spoken(left))")
                .accessibilityHint("Opens the camera")
                .accessibilityIdentifier("capture-strip")
                Button { Task { await app.capture.dismissWindow() } } label: {
                    Image(systemName: "xmark")
                        .font(TextRole.stamp.font)
                        .foregroundStyle(Color.secondaryInk)
                        .frame(width: Row.target, height: Row.target)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer { Label("Not now", systemImage: "xmark") }
                .accessibilityLabel("Not now")
                .accessibilityIdentifier("capture-strip-dismiss")
            }
            .floatingSurface(isInteractive: true)
        }
        // The cat has its paws on the strip's upper edge, clear of the map's own
        // mark at the leading side.
        .overlay(alignment: .topTrailing) {
            CatView(pose: .peek)
                .frame(width: Self.catWidth)
                .alignmentGuide(.top) { $0[.bottom] - paws }
                .padding(.trailing, Row.target + Space.small)
        }
    }
}
