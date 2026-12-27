import DaijinCore
import SwiftUI

/// What stays on this iPhone, what goes to whom, and how to get rid of it.
/// Each line says what the code does: change one with the other.
struct PrivacyView: View {
    /// Closes the sheet this page is in, before a jump to another tab.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            group("On this iPhone", [
                ("indianrupeesign", "What you paid, and your budget"),
                ("creditcard", "Your cards and accounts"),
                ("lock", "Visits set to “Only me”"),
                ("bookmark", "Your list of places to go"),
                ("figure.2.arms.open", "Who was with you"),
                ("externaldrive", "Its backup may hold a copy"),
            ])
            if model.social.isOffered {
                group("Friends get", [
                    ("person.crop.circle", "Your name, handle, picture and the line about you"),
                    ("camera", "A visit’s photo, two hours later"),
                    ("mappin", "Its place, and where the photo was taken"),
                    ("clock", "When you were there"),
                    ("fork.knife", "What you had"),
                    ("pawprint", "Your paws, and “Want to go” on visits"),
                    ("star", "Your four favourites"),
                    ("envelope", "Replies and notes, only the one you write to"),
                    ("calendar", "Your plans, only the people you ask"),
                ])
            }
            group("Apple Maps is asked", [
                ("location", "What is near you when you take a photo"),
                ("magnifyingglass", "What you search for"),
            ])
            if model.gmail.isAvailable {
                group("Google is asked", [("envelope", "For your bank’s emails, if you connect Gmail")])
            }
            group("Never sent", [
                ("indianrupeesign", "Amounts"),
                ("creditcard", "Card and account numbers"),
                ("message", "Bank messages and emails"),
                ("chart.bar", "How you use Daijin"),
            ])
            if model.social.isOffered {
                group("Our server also keeps", [
                    ("heart", "Who your close friends are"),
                    ("bell", "Where Apple delivers this iPhone’s notifications, while they are on"),
                    ("bell.slash", "Whom you muted or hid, so they don’t notify you"),
                ])
                group("Friends never get", [
                    ("location.slash", "Where you are right now"),
                    ("person.2.slash", "Whether they are a close friend, or muted"),
                ])
            }
            spotlight
            deleting
            pages
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Read, never tapped.
    @ViewBuilder
    private func group(_ title: String, _ rows: [(symbol: String, words: String)]) -> some View {
        heading(title)
        ForEach(rows, id: \.words) { row in
            HStack(spacing: Space.medium) {
                IconSlot(row.symbol)
                Text(row.words)
            }
            .accessibilityElement(children: .combine)
        }
        Gap()
    }

    /// They are on this iPhone too, but show what they know outside of Daijin.
    @ViewBuilder
    private var spotlight: some View {
        heading("Spotlight and Siri")
        Toggle(isOn: Binding { model.spotlight.isOn } set: { model.spotlight.setOn($0) }) {
            HStack(spacing: Space.medium) {
                IconSlot("magnifyingglass")
                Text("Find places, visits and dishes")
            }
        }
        .tint(Color.secondaryInk)
        .accessibilityHint("Never amounts, friends, who was there or visits set to “Only me”")
        .accessibilityIdentifier("privacy-spotlight")
        Gap()
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var deleting: some View {
        heading("Delete")
        NavigationLink("Everything on this iPhone") { DataView() }
            .accessibilityIdentifier("privacy-erase")
        if model.social.phase == .ready {
            Button("Your account and what friends see") {
                dismiss()
                model.social.wantsAccount = true
                model.tab = .friends
            }
            .accessibilityHint("Opens your account in Friends")
            .accessibilityIdentifier("privacy-account")
        }
    }

    /// Only what the owner of this build has set.
    @ViewBuilder
    private var pages: some View {
        let pages = OwnerPages.ofThisBuild
        if !pages.isEmpty {
            Gap()
            if let policy = pages.policy { Link("Privacy policy", destination: policy) }
            if let terms = pages.terms { Link("Terms", destination: terms) }
            if let support = pages.support { Link("Write to us", destination: support) }
        }
    }
}

extension OwnerPages {
    /// From `Config/Supabase.local.xcconfig`, by way of Info.plist.
    static var ofThisBuild: OwnerPages {
        func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        return OwnerPages(policy: value("DaijinPolicyPage"), terms: value("DaijinTermsPage"), support: value("DaijinSupportEmail"))
    }
}
