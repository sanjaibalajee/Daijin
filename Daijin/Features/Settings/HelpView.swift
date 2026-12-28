import DaijinCore
import SwiftUI

/// How to tell us, a look around, and the questions people ask, found by any of
/// their words. Every answer says what the code does: change one with the other.
struct HelpView: View {
    var openSample: () -> Void
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @State private var open: Set<String> = []

    var body: some View {
        Page {
            if typed.isEmpty {
                CatView(pose: .help).frame(width: 220).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
                SettingLink(.report)
                if !model.isDemo {
                    Button(action: openSample) { SettingLabel(setting: .openDemo) }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier(Setting.openDemo.identifier)
                }
                SettingLink(.about)
                GroupHeading("Questions")
            }
            ForEach(found) { question in
                DisclosureGroup(isExpanded: Binding { open.contains(question.id) } set: { if $0 { open.insert(question.id) } else { open.remove(question.id) } }) {
                    Text(question.answer)
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, Space.medium)
                        .accessibilityIdentifier("help-answer")
                } label: {
                    Text(question.ask)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
                        // On the label: on the group it would take the place of every name inside.
                        .accessibilityIdentifier("help-question")
                }
                .tint(Color.secondaryInk)
            }
        }
        .overlay { if found.isEmpty { CatNote("No answer to that yet", .confused, width: 120).accessibilityIdentifier("help-none") } }
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search questions")
        .navigationTitle(Setting.help.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var found: [HelpQuestion] {
        WordSearch.matches(typed, in: HelpQuestion.all.filter { model.social.isOffered || !$0.isAboutFriends }, name: \.ask) { [$0.answer] }
    }
}

struct HelpQuestion: Identifiable {
    var ask: String
    var answer: String
    var isAboutFriends = false
    var id: String { ask }

    static let all: [HelpQuestion] = [
        .init(ask: "Who sees my photos?", answer: "Your friends in Daijin, two hours after you shared one, if it is from a café, restaurant, bakery or dessert place. One that is more than a day old by then they see at once. Photos from anywhere else stay with you. Change that in Settings, Privacy, Who sees my photos, or for one visit on its page.", isAboutFriends: true),
        .init(ask: "Can friends see what I paid?", answer: "No. Amounts, cards and bank messages never leave this iPhone, and a visit friends get has no place for them.", isAboutFriends: true),
        .init(ask: "Can friends see where I am right now?", answer: "No. A new visit reaches them two hours later at the earliest, and Daijin never sends a live location.", isAboutFriends: true),
        .init(ask: "Who reads what I write on a plan?", answer: "Everyone on that plan, also those who aren’t your friends. Hold a line of yours to delete it. A day after the plan, all of it is gone.", isAboutFriends: true),
        .init(ask: "What are close friends?", answer: "A list only you see. Set a visit to Close friends and nobody else gets it. Take someone off the list and those visits go from their phone. They are never told, either way.", isAboutFriends: true),
        .init(ask: "Do people know that I muted or blocked them?", answer: "No. Nobody is told that they are muted. Blocking ends the friendship, and neither of you sees the other again. Daijin doesn’t say so to them either.", isAboutFriends: true),
        .init(ask: "Can someone I blocked come back with a new account?", answer: "Not with the same Apple Account. If they delete theirs and sign up again, your block still holds, for a year.", isAboutFriends: true),
        .init(ask: "What happens when I report someone?", answer: "A person looks at the report. Until you say otherwise you don’t see them any more: your account in Friends lists whom you hid. They aren’t told.", isAboutFriends: true),
        .init(ask: "Who can find me?", answer: "Anyone who types the first three letters of your handle, or more. Switch off Found by search in your account, and only your code or link leads to you.", isAboutFriends: true),
        .init(ask: "Why did a friend’s news come late?", answer: "News from friends can take a while when Daijin is closed, above all without a good connection. During your quiet hours nothing is said, and the news comes after them.", isAboutFriends: true),
        .init(ask: "How do I delete my account?", answer: "Open Friends, then your account, then Delete account. It removes your name, your friends, and every visit and photo you shared. Your journal stays on this iPhone.", isAboutFriends: true),
        .init(ask: "Can I see what the server knows about me?", answer: "Yes. In Settings, Backup, Export, tap What the server holds about you. You get a file with all of it.", isAboutFriends: true),
        .init(ask: "Can I use a photo I took earlier?", answer: "No. Photos are taken in Daijin while you are there. A visit without one can still get it on the same day."),
        .init(ask: "I forgot to take a photo. Can I still add the visit?", answer: "Yes. Find the place on the map, open its menu and tap I was here. Friends only get visits with a photo, so this one stays with you."),
        .init(ask: "Why isn’t my visit on the map?", answer: "A visit needs a place to have a pin. Open it in the Journal and say where it was."),
        .init(ask: "I deleted a visit. Can I get it back?", answer: "Yes, for 30 days: tap Undo right after, or bring it back from Recently deleted in the Journal. After that the photo is removed for good. A backup made before still has it."),
        .init(ask: "How do payments get into Daijin?", answer: "From Apple Pay, or from what Axis or HSBC write to you, whichever you switch on in Settings, Money, Where payments come from. You can also add one yourself in Money."),
        .init(ask: "Why does a payment wait in Review?", answer: "Because Daijin isn’t sure: two entries may be one payment, or the amount, the card or the shop isn’t clear. It asks you instead of guessing."),
        .init(ask: "Why isn’t my card bill counted as spending?", answer: "What you bought with the card is counted already. Paying the bill only moves money, and so does a transfer between your own accounts."),
        .init(ask: "How do I move to a new iPhone?", answer: "Make a backup in Settings, Backup, and keep it in iCloud Drive or send it over with AirDrop. On the new iPhone, open that file, or tap Restore a backup in Settings, Backup. Then sign in to Friends and connect your sources again."),
        .init(ask: "What is in a backup?", answer: "Your visits, photos, places, who you were with, places you want to go to, and your settings. Payments and cards too, unless you switch them off."),
        .init(ask: "Is my journal in the iPhone’s own backup?", answer: "Yes, if that backup is on: your visits and photos always, and payments until Daijin reads your bank’s email. From then on they are left out, and only a backup made in Daijin has them. Settings, Backup says how it stands."),
        .init(ask: "How do I hide my money?", answer: "In Settings, Money, Lock Money asks for Face ID or your passcode first. Show Money takes the tab away. Nothing is deleted, and amounts stay off the map and the Journal unless you switch them on."),
        .init(ask: "I forgot my backup’s password", answer: "Then that file can’t be opened by anyone. If your journal is still on an iPhone, make a new backup there."),
        .init(ask: "What is the difference between a backup and an export?", answer: "A backup is for Daijin, to bring everything back. An export is for you and other apps: a spreadsheet, or a folder with your photos."),
        .init(ask: "Why did no reminder come?", answer: "Check that notifications are on for Daijin in the iPhone’s settings, and your quiet hours. A reminder that falls into them comes before or after, on the same day. The photo reminder is left out."),
        .init(ask: "How do I put the widget on my Home Screen?", answer: "Hold the Home Screen, tap Edit, then Add Widget, and look for Daijin. It shows a photo or a place, never an amount."),
        .init(ask: "What happens with the sample?", answer: "It is made up and has files of its own. Nothing you do there changes your journal, and clearing it leaves your own visits and payments alone."),
        .init(ask: "How do I delete everything?", answer: "In Settings, Backup, Erase everything. It deletes every payment, visit and photo in Daijin on this iPhone. Backups you put elsewhere stay where they are."),
    ]
}
