import SwiftUI

/// The icon on the Home Screen: Daijin's own, or the cat on a plain page.
struct AppIconPage: View {
    @Environment(AppModel.self) private var model
    @State private var chosen = Choice.current
    /// Counts icons changed, for the hand to feel.
    @State private var changes = 0

    enum Choice: String, CaseIterable, Identifiable {
        case usual, awake, asleep, peeking

        var id: Self { self }

        /// What iOS calls it. The app's own icon has no name.
        var iconName: String? {
            switch self {
            case .usual: nil
            case .awake: "CatAwake"
            case .asleep: "CatAsleep"
            case .peeking: "CatPeeking"
            }
        }

        var name: String {
            switch self {
            case .usual: "Sky"
            case .awake: "Awake"
            case .asleep: "Asleep"
            case .peeking: "Peeking"
            }
        }

        /// An app can't show its own icons, so these are small copies.
        var picture: Image { Image("Icons/\(iconName ?? "Usual")Preview") }

        static var current: Choice {
            let name = UIApplication.shared.alternateIconName
            return allCases.first { $0.iconName == name } ?? .usual
        }
    }

    var body: some View {
        Page {
            ForEach(Choice.allCases) { choice in
                Button { choose(choice) } label: { row(choice) }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(choice.name)
                    .accessibilityAddTraits(choice == chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("icon-\(choice.rawValue)")
            }
        }
        .navigationTitle("App icon")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(Haptic.selection, trigger: changes)
    }

    /// One to a row: four side by side left a narrow iPhone and large words no room.
    private func row(_ choice: Choice) -> some View {
        HStack(spacing: Space.medium) {
            choice.picture
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                // The shape and hairline of the Home Screen, or white on white has no edge.
                .clipShape(.rect(cornerRadius: 15, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.separator) }
            Text(choice.name).frame(maxWidth: .infinity, alignment: .leading)
            if choice == chosen { Image(systemName: "checkmark").fontWeight(.semibold).fades() }
        }
        .padding(.vertical, Space.small)
        .contentShape(.rect)
        .motion(Motion.quick, value: chosen)
    }

    private func choose(_ choice: Choice) {
        guard choice != chosen, UIApplication.shared.supportsAlternateIcons else { return }
        let before = chosen
        chosen = choice
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
                changes += 1
            } catch {
                chosen = before
                model.problem = "The icon couldn’t be changed. Try again."
            }
        }
    }
}
