import DaijinCore
import SwiftUI

/// What friends do that Daijin may say on the lock screen, each kind by itself.
struct FriendNoticesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let notices = model.social.notices, isOn = notices.isOn && !model.permission.isDenied
        Page {
            NoticeToggle("From friends", isOn: notices.isOn) {
                await notices.set($0)
                await model.social.pushes.follow()
            }
                .accessibilityIdentifier("friend-notices-toggle")
            if model.permission.isDenied { NotificationsOff() }
            Gap()
            ForEach(NoticeChoices.Kind.allCases, id: \.self) { kind in
                Toggle(kind.name, isOn: Binding { isOn && model.preferences.notices[kind] } set: { isOn in
                    var choices = model.preferences.notices
                    choices[kind] = isOn
                    Task { await model.setNotices(choices) }
                })
                .tint(Color.secondaryInk)
                .disabled(!isOn)
                .accessibilityIdentifier("notice-\(kind.rawValue)")
            }
        }
        .navigationTitle("From friends")
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
    }
}

/// When nothing may be said. For everything Daijin notifies about, whichever it is.
struct QuietHoursView: View {
    @Environment(AppModel.self) private var model
    @State private var start = Date.now
    @State private var end = Date.now

    var body: some View {
        Page {
            CatView(pose: .quiet).frame(width: 220).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
            Toggle("Quiet hours", isOn: Binding { model.preferences.notices.quiet != nil } set: { keep($0 ? chosen : nil) })
                .tint(Color.secondaryInk)
                .accessibilityHint("Reminders come before or after them on the same day")
                .accessibilityIdentifier("quiet-toggle")
            DatePicker("From", selection: $start, displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-start")
            DatePicker("Until", selection: $end, displayedComponents: .hourAndMinute).accessibilityIdentifier("quiet-end")
        }
        .navigationTitle("Quiet hours")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let quiet = model.preferences.notices.quiet ?? .suggested
            start = date(quiet.start)
            end = date(quiet.end)
        }
        .task(id: chosen) {
            // The time wheel passes many values on its way.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let quiet = model.preferences.notices.quiet, quiet != chosen else { return }
            keep(chosen)
        }
    }

    private var chosen: NoticeChoices.Quiet { .init(start: minute(start), end: minute(end)) }

    /// Not tied to this view: leaving the screen must not stop it halfway.
    private func keep(_ quiet: NoticeChoices.Quiet?) {
        var choices = model.preferences.notices
        choices.quiet = quiet
        Task { await model.setNotices(choices) }
    }

    private func date(_ minute: Int) -> Date {
        model.calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
    }

    private func minute(_ date: Date) -> Int {
        let parts = model.calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
