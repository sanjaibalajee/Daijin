import SwiftUI

/// One new place a day, at a time the user picks.
struct PickReminderView: View {
    @Environment(AppModel.self) private var model
    @State private var time = Date.now

    private var reminder: PickReminder { model.round.reminder }

    var body: some View {
        Page {
            CatView(pose: .stretch).frame(width: 156).frame(maxWidth: .infinity).padding(.vertical, Space.large)
            NoticeToggle("Daily pick", isOn: reminder.setting.isOn) { await reminder.turn(on: $0) }
                .accessibilityIdentifier("pick-toggle")
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            if model.permission.isDenied { NotificationsOff() }
        }
        .navigationTitle("Daily pick")
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
        .onAppear {
            time = model.calendar.date(bySettingHour: reminder.setting.hour, minute: reminder.setting.minute, second: 0, of: .now) ?? .now
        }
        .task(id: time) {
            // The time wheel passes many values on its way.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let parts = model.calendar.dateComponents([.hour, .minute], from: time)
            Task { await reminder.move(hour: parts.hour ?? 11, minute: parts.minute ?? 30) }
        }
    }
}
