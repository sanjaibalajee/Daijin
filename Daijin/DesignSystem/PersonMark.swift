import DaijinCore
import SwiftUI

/// Someone: their picture, or the first letter of their name on their own soft color,
/// the same one wherever they appear (`Tint(for:)` of the name).
struct PersonMark: View {
    var name: String
    /// The picture's path on the server.
    var picture: String?
    var side: CGFloat = 32
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?
    @ScaledMetric(relativeTo: .body) private var growth = 1.0

    init(_ name: String, picture: String? = nil, side: CGFloat = 32) {
        self.name = name
        self.picture = picture
        self.side = side
    }

    var body: some View {
        Text(name.first.map { String($0).uppercased() } ?? "")
            .font(role.font)
            .fontWeight(.semibold)
            .foregroundStyle(Tint(for: name).color)
            // The circle grows with its letter, up to a third more.
            .dynamicTypeSize(DynamicTypeSize.large...DynamicTypeSize.xxxLarge)
            .frame(width: drawn, height: drawn)
            .background(Tint(for: name).soft, in: .circle)
            .background(Color.ground, in: .circle)
            .overlay {
                // Until it is here, and without one, the letter stands.
                if let picture, let image = image ?? model.moments.remembered(picture, side: Self.decoded) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: drawn, height: drawn).clipShape(.circle).fades()
                }
            }
            .task(id: picture) {
                guard let picture else { return image = nil }
                let isKnown = model.moments.remembered(picture, side: Self.decoded) != nil
                let loaded = await model.moments.thumbnail(named: picture, side: Self.decoded)
                guard !Task.isCancelled else { return }
                withAnimation(isKnown ? nil : Motion.fade) { image = loaded }
            }
            .accessibilityHidden(true)
    }

    /// One size for every circle, so a face is read from its file once.
    private static let decoded: CGFloat = 132

    private var drawn: CGFloat { side * min(max(growth, 1), 1.35) }

    private var role: TextRole {
        switch side {
        case ..<36: .stamp
        case ..<56: .body
        default: .title
        }
    }
}

/// A few people at once, each circle a little over the one before.
struct PersonMarks: View {
    var people: [SocialProfile]
    var side: CGFloat = 28

    init(_ people: [SocialProfile], side: CGFloat = 28) {
        // Two visits of one friend are one face.
        self.people = people.reduce(into: []) { all, one in if !all.contains(where: { $0.id == one.id }) { all.append(one) } }
        self.side = side
    }

    var body: some View {
        HStack(spacing: -side * 0.28) {
            ForEach(people.prefix(3)) { person in
                PersonMark(person.displayName, picture: person.avatarPath, side: side)
                    // A rim of the page keeps two grays apart.
                    .overlay { Circle().strokeBorder(Color.ground, lineWidth: 2).padding(-2) }
            }
        }
        .accessibilityHidden(true)
    }
}
