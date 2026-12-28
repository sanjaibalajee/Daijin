import DaijinCore
import SwiftUI

/// Everything Daijin may say by itself, a switch each. The day and the time are
/// there once a switch is on.
struct RemindersView: View {
    @Environment(AppModel.self) private var model
    @State private var figures = SettingsFigures()

    var body: some View {
        Page(rowsSetHeight: true) {
            Group {
                if model.permission.isDenied { NotificationsOff() }
                PhotoReminderRows(figures: figures)
                PickReminderRows()
                if model.isMoneyShown {
                    WeeklyReminderRows()
                    BillReminderRows()
                }
                if Setting.friendNotices.isOffered(in: model, figures) { SettingLink(.friendNotices) }
            }
            .frame(minHeight: Row.height)
            Gap()
            QuietHoursRows().frame(minHeight: Row.height)
            CatView(pose: .quiet).frame(width: 180).frame(maxWidth: .infinity).padding(.vertical, Space.large)
        }
        .motion(Motion.move, value: isOn)
        .navigationTitle(Setting.reminders.name)
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
        .task { figures = await model.settingsFigures() }
    }

    /// The rows under the switches come and go with these.
    private var isOn: [Bool] {
        [
            model.round.reminder.setting.isOn, model.nudge.plan.nudge != nil, model.dueReminder.reminder != nil,
            model.preferences.notices.quiet != nil, model.permission.isDenied, figures.quietShops > 0,
        ]
    }
}

/// "Take your photo", right after a payment. Off until the user turns it on,
/// and only then does iOS ask about notifications.
private struct PhotoReminderRows: View {
    var figures: SettingsFigures
    @Environment(AppModel.self) private var model

    var body: some View {
        NoticeToggle(.photoReminder, isOn: model.capture.reminderIsOn) { await model.capture.setReminder($0) }
            .disabled(model.capture.isChangingReminder)
            .accessibilityHint("The notification says only: Take your photo")
            .accessibilityIdentifier("photo-reminder-toggle")
        if figures.quietShops > 0 { SettingLink(.quietShops, figures) }
    }
}

/// One new place a day.
private struct PickReminderRows: View {
    @Environment(AppModel.self) private var model
    @State private var time = Date.now

    private var reminder: PickReminder { model.round.reminder }

    var body: some View {
        NoticeToggle(.pickReminder, isOn: reminder.setting.isOn) { await reminder.turn(on: $0) }
            .accessibilityIdentifier("pick-toggle")
            .onAppear { time = model.calendar.today(at: reminder.setting.hour, reminder.setting.minute) }
            .afterSettling(time) {
                let parts = model.calendar.dateComponents([.hour, .minute], from: time)
                guard let hour = parts.hour, let minute = parts.minute, (hour, minute) != (reminder.setting.hour, reminder.setting.minute) else { return }
                await reminder.move(hour: hour, minute: minute)
            }
        if reminder.setting.isOn {
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).underSwitch()
        }
    }
}

/// One reminder a week, on the day and time the user picks.
private struct WeeklyReminderRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var weekday = 1
    @State private var time = Date.now

    private var nudge: NudgeModel { model.nudge }

    var body: some View {
        NoticeToggle(.weeklyReminder, isOn: nudge.plan.nudge != nil) { isOn in
            if isOn { await nudge.turnOn(chosen, calendar: model.calendar) } else { await nudge.turnOff(calendar: model.calendar) }
        }
        .disabled(nudge.isWorking)
        .accessibilityIdentifier("nudge-toggle")
        .onAppear {
            let saved = nudge.plan.nudge ?? .suggested(model.calendar)
            weekday = saved.weekday
            time = model.calendar.today(at: saved.hour, saved.minute)
        }
        .afterSettling(chosen) {
            guard nudge.plan.nudge != nil else { return }
            await nudge.move(to: chosen, calendar: model.calendar)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await nudge.recheck(wanting: chosen, calendar: model.calendar) }
        }
        if nudge.plan.nudge != nil {
            Picker("Day", selection: $weekday) {
                ForEach(weekdays, id: \.self) { day in Text(model.calendar.standaloneWeekdaySymbols[day - 1]).tag(day) }
            }
            .accessibilityIdentifier("nudge-day")
            .underSwitch()
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).underSwitch()
        }
    }

    private var chosen: WeeklyNudge {
        let parts = model.calendar.dateComponents([.hour, .minute], from: time)
        return WeeklyNudge(weekday: weekday, hour: parts.hour ?? 18, minute: parts.minute ?? 0)
    }

    private var weekdays: [Int] { (0..<7).map { (model.calendar.firstWeekday - 1 + $0) % 7 + 1 } }
}

/// Some days before a card bill is due, and once more on the day. Also on the page about Money.
struct BillReminderRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var daysBefore = DueReminder.suggested.daysBefore
    @State private var time = Date.now

    private var due: DueReminderModel { model.dueReminder }

    var body: some View {
        NoticeToggle(.billReminder, isOn: due.reminder != nil) { isOn in
            if isOn { await due.turnOn(chosen, calendar: model.calendar) } else { await due.turnOff(calendar: model.calendar) }
        }
        .disabled(due.isWorking)
        .accessibilityIdentifier("due-toggle")
        .onAppear {
            let saved = due.reminder ?? .suggested
            daysBefore = saved.daysBefore
            time = model.calendar.today(at: saved.hour, saved.minute)
        }
        .afterSettling(chosen) {
            guard due.reminder != nil else { return }
            await due.move(to: chosen, calendar: model.calendar)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await due.recheck(wanting: chosen, calendar: model.calendar) }
        }
        if due.reminder != nil {
            Picker("Remind me", selection: $daysBefore) {
                ForEach(DueReminder.choices, id: \.self) { Text($0 == 1 ? "1 day before" : "\($0) days before").tag($0) }
            }
            .accessibilityIdentifier("due-days")
            .underSwitch()
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).underSwitch()
        }
    }

    private var chosen: DueReminder {
        let parts = model.calendar.dateComponents([.hour, .minute], from: time)
        return DueReminder(daysBefore: daysBefore, hour: parts.hour ?? 9, minute: parts.minute ?? 0)
    }
}

/// When nothing may be said. For everything Daijin notifies about, whichever it is.
private struct QuietHoursRows: View {
    @Environment(AppModel.self) private var model
    @State private var start = Date.now
    @State private var end = Date.now

    var body: some View {
        SettingSwitch(.quietHours, isOn: Binding { model.preferences.notices.quiet != nil } set: { isOn in Task { await keep(isOn ? chosen : nil) } })
            .accessibilityHint("Reminders come before or after them on the same day")
            .accessibilityIdentifier("quiet-toggle")
            .onAppear {
                let quiet = model.preferences.notices.quiet ?? .suggested
                start = model.calendar.today(at: quiet.start / 60, quiet.start % 60)
                end = model.calendar.today(at: quiet.end / 60, quiet.end % 60)
            }
            .afterSettling(chosen) {
                guard let quiet = model.preferences.notices.quiet, quiet != chosen else { return }
                await keep(chosen)
            }
        if model.preferences.notices.quiet != nil {
            DatePicker("From", selection: $start, displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-start").underSwitch()
            DatePicker("Until", selection: $end, displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-end").underSwitch()
        }
    }

    private var chosen: NoticeChoices.Quiet { .init(start: minute(start), end: minute(end)) }

    private func keep(_ quiet: NoticeChoices.Quiet?) async {
        var choices = model.preferences.notices
        choices.quiet = quiet
        await model.setNotices(choices)
    }

    private func minute(_ date: Date) -> Int {
        let parts = model.calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// iOS keeps Daijin quiet, and only its own settings can change that.
struct NotificationsOff: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Text("Notifications are off for Daijin.").foregroundStyle(Color.secondaryInk)
            .accessibilityIdentifier("nudge-blocked")
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
        }
    }
}

private extension View {
    /// Under the name of the switch it belongs to.
    func underSwitch() -> some View {
        tint(Color.secondaryInk).padding(.leading, Row.iconWidth + Space.medium)
    }

    /// Runs once `value` has stopped changing: a time wheel passes many on its way.
    /// Not tied to the view, so that leaving the page doesn't stop it halfway.
    func afterSettling<Value: Equatable>(_ value: Value, _ work: @escaping () async -> Void) -> some View {
        task(id: value) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            Task { await work() }
        }
    }
}

private extension Calendar {
    func today(at hour: Int, _ minute: Int) -> Date { date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now }
}
