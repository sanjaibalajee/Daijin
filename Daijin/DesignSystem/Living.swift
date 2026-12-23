import SwiftUI

/// Redraws its content a few times a second for slow, decorative movement.
///
/// Holds still, passing `nil`, whenever movement is unwanted or unseen: Reduce
/// Motion, Low Power Mode, another tab or screen in front, or the app inactive.
struct Living<Content: View>: View {
    var framesPerSecond: Double
    @ViewBuilder var content: (TimeInterval?) -> Content

    @State private var isOnScreen = false
    @State private var isSavingPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let isUnwanted = reduceMotion || isSavingPower
        TimelineView(
            .animation(minimumInterval: 1 / framesPerSecond, paused: isUnwanted || !isOnScreen || scenePhase != .active)
        ) { context in
            content(isUnwanted ? nil : context.date.timeIntervalSinceReferenceDate)
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)
        ) { _ in
            isSavingPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}
