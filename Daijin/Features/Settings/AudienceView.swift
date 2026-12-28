import DaijinCore
import SwiftUI

/// Who sees a new photo: one answer for the usual places, and another one for a
/// kind of place where the user wants that. Each visit can still be changed by
/// itself, and earlier ones stay as they are.
struct AudienceView: View {
    @Environment(AppModel.self) private var model
    @State private var showsKinds = false

    var body: some View {
        let shared = model.audienceDefaults.shared
        Page {
            CatView(pose: .privacy).frame(width: 180).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
            ForEach(Visit.Audience.allCases, id: \.self) { audience in
                Button {
                    var defaults = model.audienceDefaults
                    for category in AudienceDefaults.usual { defaults.set(audience, at: category) }
                    model.setAudience(defaults)
                } label: {
                    HStack(spacing: Space.medium) {
                        IconSlot(audience.symbol)
                        ChoiceRow(name: audience.name, isChosen: shared == audience)
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(shared == audience ? .isSelected : [])
                .accessibilityIdentifier("audience-all-\(audience.rawValue)")
            }
            Text(model.audienceDefaults.keepsNightsPrivate ? "For photos you take from now on. Bars, breweries and anywhere else stay with you." : "For photos you take from now on.")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.small)
            DisclosureGroup(isExpanded: $showsKinds) {
                ForEach(PlaceCategory.allCases, id: \.self, content: kind)
            } label: {
                Text("Different for some places").frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
                    // On the label: on the group it would take the place of every name inside.
                    .accessibilityIdentifier("audience-kinds")
            }
            .tint(Color.secondaryInk)
        }
        .sensoryFeedback(Haptic.selection, trigger: model.audienceDefaults)
        .navigationTitle(Setting.audience.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { showsKinds = showsKinds || shared == nil || !model.audienceDefaults.keepsNightsPrivate }
    }

    private func kind(_ category: PlaceCategory) -> some View {
        Picker(selection: Binding { model.audienceDefaults.audience(at: category) } set: { model.setAudience($0, at: category) }) {
            ForEach(Visit.Audience.allCases, id: \.self) { Text($0.name).tag($0) }
        } label: {
            HStack(spacing: Space.medium) {
                IconSlot(category.symbol, tint: category.tint)
                Text(category == .other ? "Anywhere else" : category.name)
            }
        }
        .tint(Color.secondaryInk)
        .accessibilityIdentifier("audience-\(category.rawValue)")
    }
}

extension AudienceDefaults {
    /// The kinds of place whose photos friends get unless the user says otherwise.
    static let usual: [PlaceCategory] = PlaceCategory.allCases.filter { Visit.defaultAudience(at: $0) == .friends }

    /// The one answer for all the usual places. `nil` once they differ.
    var shared: Visit.Audience? {
        guard let first = Self.usual.first.map({ audience(at: $0) }), Self.usual.allSatisfy({ audience(at: $0) == first }) else { return nil }
        return first
    }

    /// Whether every other kind of place is still the user's alone.
    var keepsNightsPrivate: Bool {
        PlaceCategory.allCases.allSatisfy { Self.usual.contains($0) || audience(at: $0) == Visit.defaultAudience(at: $0) }
    }

    /// The closer of the two answers for each kind of place.
    func narrowed(by other: AudienceDefaults) -> AudienceDefaults {
        var kept = self
        for category in PlaceCategory.allCases where other.audience(at: category).closeness > audience(at: category).closeness {
            kept.set(other.audience(at: category), at: category)
        }
        return kept
    }
}

private extension Visit.Audience {
    /// The fewer people, the higher.
    var closeness: Int {
        switch self {
        case .friends: 0
        case .closeFriends: 1
        case .onlyMe: 2
        }
    }
}

/// Everyone the user doesn't want to see: muted, hidden after a report, or
/// blocked. Nobody is told.
struct ApartView: View {
    @Environment(AppModel.self) private var model

    private var social: SocialModel { model.social }
    private var muted: [SocialProfile] { social.friends.filter { social.isMuted($0.id) } }

    var body: some View {
        let muted = self.muted
        Page {
            if !muted.isEmpty {
                GroupHeading("Muted")
                ForEach(muted) { person in
                    TakenBackRow(name: person.displayName, action: "Unmute", identifiers: ("muted-person", "unmute")) {
                        await social.setMuted(false, person.id)
                    } lead: {
                        PersonMark(person.displayName, picture: person.avatarPath, side: 40)
                    }
                }
            }
            if !social.hidden.isEmpty {
                GroupHeading("Hidden")
                ForEach(social.hidden) { person in
                    TakenBackRow(name: person.displayName, action: "Show", identifiers: ("hidden-person", "unhide")) {
                        await social.unhide(person.id)
                    } lead: {
                        PersonMark(person.displayName, side: 40)
                    }
                }
            }
            if !social.blocked.isEmpty {
                GroupHeading("Blocked")
                ForEach(social.blocked) { person in
                    TakenBackRow(name: person.displayName, action: "Unblock", identifiers: ("blocked-person", "unblock")) {
                        _ = await social.unblock(person.id)
                    } lead: {
                        PersonMark(person.displayName, side: 40)
                    }
                }
            }
        }
        .overlay {
            if muted.isEmpty, social.hidden.isEmpty, social.blocked.isEmpty {
                CatNote("Nobody is muted or blocked", .earmuffs).accessibilityIdentifier("muted-empty")
            }
        }
        .motion(Motion.move, value: muted.map(\.id) + social.hidden.map(\.id) + social.blocked.map(\.id))
        .navigationTitle(Setting.apart.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await social.refreshBlocked() }
    }
}
