import DaijinCore
import Foundation

/// What the Friends screens ask of the rest of the app.
extension AppModel {
    /// Shows a friend's place on the map, if the map has it. Nothing enters the
    /// journal. Returns `false` for a place only the friend has.
    func showOnMap(_ spot: SharedSpot) -> Bool {
        guard let id = social.mapID(of: spot) else { return false }
        showPlace(id)
        return true
    }

    /// Keeps a friend's place under "Want to go". Only this puts it in the journal.
    func wantToGo(_ place: Place) async -> Bool {
        guard let journal else { return false }
        do {
            let kept = try await journal.upsertPlace(place)
            try await journal.savePlace(kept.id)
            journalChanged()
            return true
        } catch {
            problem = "The place couldn’t be saved. Unlock your iPhone and try again."
            return false
        }
    }

    /// Takes a place off the "Want to go" list, and tells the friends who heard
    /// of it that it isn't so any more. Every way off the list comes through here.
    func noLongerWantToGo(_ id: Place.ID) async {
        guard let journal else { return }
        do {
            let place = try await journal.place(id)
            try await journal.unsavePlace(id)
            journalChanged()
            if let place { await social.withdrawWants(at: place) }
        } catch {
            problem = "The place couldn’t be removed. Unlock your iPhone and try again."
        }
    }

    /// "Today 9:14 AM", "Tuesday 9:14 AM" within the week on screen, the date before that.
    func friendlyTime(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: clock) { return "Today, \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: clock), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday, \(time)" }
        guard let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: clock).day, (0..<7).contains(days) else {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return "\(date.formatted(.dateTime.weekday(.wide))), \(time)"
    }

    /// The same for a photo or a visit in a list, where one from before this week still says its time.
    func photoTime(_ date: Date) -> String {
        guard let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: clock).day, (0..<7).contains(days) else { return date.stamp }
        return friendlyTime(date)
    }

    /// "since Tuesday": when friends' visits were last looked at.
    func since(_ look: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: look), to: calendar.startOfDay(for: social.clock)).day ?? 0
        return switch days {
        case ...0: "today"
        case 1: "since yesterday"
        case ..<7: "since \(look.formatted(.dateTime.weekday(.wide)))"
        default: "since \(look.formatted(.dateTime.day().month(.wide)))"
        }
    }

    /// "This week", "Last week", then the days.
    func title(of week: DateInterval) -> String {
        if week.contains(clock) { return "This week" }
        if let before = calendar.date(byAdding: .weekOfYear, value: -1, to: clock), week.contains(before) { return "Last week" }
        let last = week.end - 1
        return (week.start..<last).formatted(Date.IntervalFormatStyle().day().month(.wide))
    }
}
