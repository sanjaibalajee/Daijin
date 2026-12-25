import DaijinCore
import SwiftUI

/// One reminder a week, on the day and time the user picks.
struct NudgeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var weekday = 1
    @State private var time = Date.now

    private var nudge: NudgeModel { model.nudge }

    var body: some View {
        Page {
            Toggle("Weekly reminder", isOn: isOn)
                .tint(Color.secondaryInk)
                .disabled(nudge.isWorking)
                .accessibilityIdentifier("nudge-toggle")
            Picker("Day", selection: $weekday) {
                ForEach(weekdays, id: \.self) { day in
                    Text(model.calendar.standaloneWeekdaySymbols[day - 1]).tag(day)
                }
            }
            .accessibilityIdentifier("nudge-day")
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            if nudge.isBlocked { NotificationsOff() }
        }
        .navigationTitle("Weekly reminder")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: showSaved)
        // It may have been allowed while another page was open.
        .task { await nudge.recheck(wanting: nil, calendar: model.calendar) }
        .task(id: chosen) {
            guard nudge.plan.nudge != nil else { return }
            // The time wheel passes many values on its way.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            // Not tied to this view: leaving the screen must not stop it halfway.
            Task { await nudge.move(to: chosen, calendar: model.calendar) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await nudge.recheck(wanting: chosen, calendar: model.calendar) }
        }
    }

    private var isOn: Binding<Bool> {
        Binding { nudge.plan.nudge != nil } set: { isOn in
            Task {
                if isOn {
                    await nudge.turnOn(chosen, calendar: model.calendar)
                } else {
                    await nudge.turnOff(calendar: model.calendar)
                }
            }
        }
    }

    private var chosen: WeeklyNudge {
        let parts = model.calendar.dateComponents([.hour, .minute], from: time)
        return WeeklyNudge(weekday: weekday, hour: parts.hour ?? 18, minute: parts.minute ?? 0)
    }

    private var weekdays: [Int] { (0..<7).map { (model.calendar.firstWeekday - 1 + $0) % 7 + 1 } }

    private func showSaved() {
        let saved = nudge.plan.nudge ?? .suggested(model.calendar)
        weekday = saved.weekday
        time = model.calendar.date(bySettingHour: saved.hour, minute: saved.minute, second: 0, of: .now) ?? .now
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
