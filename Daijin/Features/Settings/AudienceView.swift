import DaijinCore
import SwiftUI

/// Who sees a new photo, by the kind of place it is from. Each visit can still
/// be changed by itself, and earlier ones stay as they are.
struct AudienceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            GroupHeading("New photos")
            ForEach(PlaceCategory.allCases, id: \.self) { category in
                Picker(selection: Binding { model.audienceDefaults.audience(at: category) } set: { model.setAudience($0, at: category) }) {
                    Text("Friends").tag(Visit.Audience.friends)
                    // Slot, engineer C: `Text("Close friends")` with its own tag.
                    Text("Only me").tag(Visit.Audience.onlyMe)
                } label: {
                    HStack(spacing: Space.medium) {
                        IconSlot(category.symbol)
                        Text(category == .other ? "Anywhere else" : category.name)
                    }
                }
                .tint(Color.secondaryInk)
                .accessibilityHint("For photos you take from now on")
                .accessibilityIdentifier("audience-\(category.rawValue)")
            }
        }
        .navigationTitle("Who sees what")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Friends whose visits the user doesn't want to see. They are never told.
struct MutedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    private var muted: [SocialProfile] { model.social.friends.filter { model.social.isMuted($0.id) } }

    var body: some View {
        Page {
            let isLarge = typeSize.isAccessibilitySize
            let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
            ForEach(muted) { person in
                row {
                    HStack(spacing: Space.row) {
                        PersonMark(person.displayName, picture: person.avatarPath, side: 40)
                        Text(person.displayName).lineLimit(isLarge ? 2 : 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("muted-person")
                    Button { Task { await model.social.setMuted(false, person.id) } } label: {
                        Text("Unmute").font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
                    }
                    .buttonStyle(.quietCapsule)
                    .accessibilityLabel("Unmute \(person.displayName)")
                    .accessibilityIdentifier("unmute")
                }
                .padding(.vertical, isLarge ? Space.row : 0)
                .frame(minHeight: Row.height)
            }
        }
        .overlay { if muted.isEmpty { CatNote("Nobody is muted", .friendsTwo, width: 220).accessibilityIdentifier("muted-empty") } }
        .motion(Motion.move, value: muted.map(\.id))
        .navigationTitle("Muted")
        .navigationBarTitleDisplayMode(.inline)
    }
}
