import SwiftUI

/// "Take your photo", as a notification right after a payment. Off until the
/// user turns it on, and only then does iOS ask about notifications.
struct PhotoReminderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    private var capture: CaptureModel { model.capture }

    var body: some View {
        Page {
            Toggle("Photo reminder", isOn: isOn)
                .tint(Color.secondaryInk)
                .disabled(capture.isChangingReminder)
                .accessibilityHint("After you pay, a notification that says only: Take your photo")
                .accessibilityIdentifier("photo-reminder-toggle")
            if capture.reminderIsBlocked { NotificationsOff() }
        }
        .navigationTitle("Photo reminder")
        .navigationBarTitleDisplayMode(.inline)
        // It may have been allowed while another page was open.
        .task { await capture.recheckReminder() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await capture.recheckReminder() }
        }
    }

    private var isOn: Binding<Bool> {
        Binding { capture.reminderIsOn } set: { isOn in
            Task { await capture.setReminder(isOn) }
        }
    }
}
