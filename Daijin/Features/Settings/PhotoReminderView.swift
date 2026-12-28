import SwiftUI

/// "Take your photo", as a notification right after a payment. Off until the
/// user turns it on, and only then does iOS ask about notifications.
struct PhotoReminderView: View {
    @Environment(AppModel.self) private var model

    private var capture: CaptureModel { model.capture }

    var body: some View {
        Page {
            NoticeToggle("Photo reminder", isOn: capture.reminderIsOn) { await capture.setReminder($0) }
                .disabled(capture.isChangingReminder)
                .accessibilityHint("After you pay, a notification that says only: Take your photo")
                .accessibilityIdentifier("photo-reminder-toggle")
            if model.permission.isDenied { NotificationsOff() }
        }
        .navigationTitle("Photo reminder")
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
    }
}
