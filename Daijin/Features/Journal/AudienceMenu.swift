import DaijinCore
import SwiftUI

extension Visit.Audience {
    var name: String {
        switch self {
        case .friends: "Friends"
        case .closeFriends: "Close friends"
        case .onlyMe: "Only me"
        }
    }

    var symbol: String {
        switch self {
        case .friends: "person.2"
        case .closeFriends: "heart"
        case .onlyMe: "lock"
        }
    }

    fileprivate var tint: Tint {
        switch self {
        case .friends: .sea
        case .closeFriends: .rose
        case .onlyMe: .stone
        }
    }
}

/// Who sees a visit, as one row: a tap offers the three.
struct AudienceMenu: View {
    @Binding var audience: Visit.Audience
    /// On the look step the row is quieter and lower than on a page.
    var isQuiet = false

    var body: some View {
        Menu {
            Picker("Who sees it", selection: $audience) {
                ForEach(Visit.Audience.allCases, id: \.self) { choice in
                    Label(choice.name, systemImage: choice.symbol).tag(choice)
                }
            }
        } label: {
            HStack(spacing: Space.medium) {
                IconSlot(audience.symbol).swapsSymbol(audience)
                // Among other settings a row says what it is about first.
                if !isQuiet { Text("Who sees it").frame(maxWidth: .infinity, alignment: .leading) }
                HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                    Text(audience.name).foregroundStyle(Color.secondaryInk)
                    Image(systemName: "chevron.up.chevron.down").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk)
                }
                .frame(maxWidth: isQuiet ? .infinity : nil, alignment: .leading)
            }
            .foregroundStyle(isQuiet ? Color.secondaryInk : .primary)
            .frame(minHeight: isQuiet ? Row.target : Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(Haptic.selection, trigger: audience)
        .accessibilityLabel("Who sees it")
        .accessibilityValue(audience.name)
        .accessibilityIdentifier("visit-audience")
    }
}

/// The same as a small button under a visit's headline: only its symbol and the name.
struct AudienceChip: View {
    @Binding var audience: Visit.Audience
    /// Who still sees it until the choice is sent.
    var note: String?

    var body: some View {
        Menu {
            Section {
                Picker("Who sees it", selection: $audience) {
                    ForEach(Visit.Audience.allCases, id: \.self) { choice in
                        Label(choice.name, systemImage: choice.symbol).tag(choice)
                    }
                }
            } header: {
                if let note { Text(note) }
            }
        } label: {
            HStack(spacing: Space.half) {
                Image(systemName: audience.symbol).swapsSymbol(audience)
                Text(audience.name)
                Image(systemName: "chevron.down").font(TextRole.stamp.font)
            }
            .font(TextRole.sub.font)
            .foregroundStyle(audience.tint.color)
            .padding(.horizontal, Space.row)
            .frame(minHeight: 34)
            .background(audience.tint.soft, in: .capsule)
            .frame(minHeight: Row.target)
            .contentShape(.rect)
        }
        .buttonStyle(ChipStyle())
        .sensoryFeedback(Haptic.selection, trigger: audience)
        .accessibilityLabel("Who sees it")
        .accessibilityValue([audience.name, note].compactMap(\.self).joined(separator: ", "))
        .accessibilityIdentifier("visit-audience")
    }
}
