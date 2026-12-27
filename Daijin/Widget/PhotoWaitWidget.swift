import ActivityKit
import SwiftUI
import WidgetKit

/// "Take your photo", for the half hour after a payment: the cat with its
/// camera, where that was, and the time running down.
struct PhotoWaitWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PhotoWait.self) { context in
            PhotoWaitCard(wait: context.attributes, isOver: context.isStale)
                .activityBackgroundTint(Color("Ground"))
        } dynamicIsland: { context in
            let wait = context.attributes, isOver = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { PhotoWaitCat().frame(width: 56, height: 48) }
                DynamicIslandExpandedRegion(.center) { PhotoWaitWords(wait: wait) }
                DynamicIslandExpandedRegion(.trailing) {
                    if !isOver { TimeRunning(wait: wait).font(.headline).padding(.trailing, 4) }
                }
                DynamicIslandExpandedRegion(.bottom) { PhotoWaitButtons(wait: wait).padding(.top, 4) }
            } compactLeading: {
                Image(systemName: "camera.fill").foregroundStyle(Color("Persimmon")).accessibilityLabel("Take your photo")
            } compactTrailing: {
                if !isOver { TimeRunning(wait: wait).font(.footnote.weight(.semibold)) }
            } minimal: {
                Image(systemName: "camera.fill").foregroundStyle(Color("Persimmon")).accessibilityLabel("Take your photo")
            }
            .keylineTint(Color("Persimmon"))
        }
    }
}

private struct PhotoWaitCard: View {
    var wait: PhotoWait
    var isOver: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                PhotoWaitCat().frame(width: 64, height: 54)
                PhotoWaitWords(wait: wait)
                if !isOver { TimeRunning(wait: wait).font(.title3.weight(.semibold)) }
            }
            PhotoWaitButtons(wait: wait)
        }
        .padding(16)
        .foregroundStyle(.primary)
    }
}

private struct PhotoWaitCat: View {
    var body: some View {
        Image("Cat/pose-camera").resizable().scaledToFit().accessibilityHidden(true)
    }
}

/// Never what was paid. Where it was is hidden on a locked iPhone that hides such things.
private struct PhotoWaitWords: View {
    var wait: PhotoWait

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Take your photo").font(.headline)
            if let name = wait.name { Text(name).font(.subheadline).foregroundStyle(.secondary).privacySensitive() }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Minutes and seconds, counted by iOS. Such a text takes all the width it can get.
private struct TimeRunning: View {
    var wait: PhotoWait

    var body: some View {
        Text(timerInterval: wait.opensAt...max(wait.opensAt, wait.closesAt), countsDown: true)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .foregroundStyle(Color("Persimmon"))
            .frame(maxWidth: 58, alignment: .trailing)
            .accessibilityLabel("Time left")
    }
}

private struct PhotoWaitButtons: View {
    var wait: PhotoWait

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: NotNowIntent(window: wait.window)) {
                Text("Not now").frame(maxWidth: .infinity, minHeight: 28)
            }
            .tint(.secondary)
            Button(intent: TakePhotoIntent()) {
                Label("Camera", systemImage: "camera.fill").frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color("OnAccent"))
            .tint(Color("Persimmon"))
        }
        .font(.subheadline.weight(.semibold))
        .buttonBorderShape(.capsule)
    }
}
