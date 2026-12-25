import SwiftUI

/// Someone, as the first letter of their name in a gray circle. Always the same
/// gray: no color stands for a person.
struct PersonMark: View {
    var name: String
    var side: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var growth = 1.0

    init(_ name: String, side: CGFloat = 32) {
        self.name = name
        self.side = side
    }

    var body: some View {
        Text(name.first.map { String($0).uppercased() } ?? "")
            .font(role.font)
            .fontWeight(.semibold)
            .foregroundStyle(.primary)
            // The circle grows with its letter, up to a third more.
            .dynamicTypeSize(DynamicTypeSize.large...DynamicTypeSize.xxxLarge)
            .frame(width: drawn, height: drawn)
            .background(Color.surfaceRaised, in: .circle)
            .accessibilityHidden(true)
    }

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
    var names: [String]
    var side: CGFloat = 28

    var body: some View {
        HStack(spacing: -side * 0.28) {
            ForEach(Array(names.prefix(3).enumerated()), id: \.offset) { _, name in
                PersonMark(name, side: side)
                    // A rim of the page keeps two grays apart.
                    .overlay { Circle().strokeBorder(Color.ground, lineWidth: 2).padding(-2) }
            }
        }
        .accessibilityHidden(true)
    }
}
