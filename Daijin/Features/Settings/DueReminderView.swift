import DaijinCore
import SwiftUI

/// A reminder some days before a card bill is due, and once more on the day.
struct DueReminderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var daysBefore = DueReminder.suggested.daysBefore
    @State private var time = Date.now

    private var due: DueReminderModel { model.dueReminder }

    var body: some View {
        Page {
            Toggle("Bill reminder", isOn: isOn)
                .tint(Color.secondaryInk)
                .disabled(due.isWorking)
                .accessibilityIdentifier("due-toggle")
            Picker("Remind me", selection: $daysBefore) {
                ForEach(DueReminder.choices, id: \.self) { Text($0 == 1 ? "1 day before" : "\($0) days before").tag($0) }
            }
            .accessibilityIdentifier("due-days")
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            if due.isBlocked { NotificationsOff() }
        }
        .navigationTitle("Bill reminder")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: showSaved)
        // It may have been allowed while another page was open.
        .task { await due.recheck(wanting: nil, calendar: model.calendar) }
        .task(id: chosen) {
            guard due.reminder != nil else { return }
            // The time wheel passes many values on its way.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            // Not tied to this view: leaving the screen must not stop it halfway.
            Task { await due.move(to: chosen, calendar: model.calendar) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await due.recheck(wanting: chosen, calendar: model.calendar) }
        }
    }

    private var isOn: Binding<Bool> {
        Binding { due.reminder != nil } set: { isOn in
            Task {
                if isOn { await due.turnOn(chosen, calendar: model.calendar) } else { await due.turnOff(calendar: model.calendar) }
            }
        }
    }

    private var chosen: DueReminder {
        let parts = model.calendar.dateComponents([.hour, .minute], from: time)
        return DueReminder(daysBefore: daysBefore, hour: parts.hour ?? 9, minute: parts.minute ?? 0)
    }

    private func showSaved() {
        let saved = due.reminder ?? .suggested
        daysBefore = saved.daysBefore
        time = model.calendar.date(bySettingHour: saved.hour, minute: saved.minute, second: 0, of: .now) ?? .now
    }
}
