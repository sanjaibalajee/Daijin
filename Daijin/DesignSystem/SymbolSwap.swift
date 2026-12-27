import SwiftUI

extension View {
    /// An outline that fills, or one symbol taking another's place. It
    /// cross-fades when the user asked for less movement.
    func swapsSymbol(on value: some Equatable) -> some View { modifier(SymbolSwap(value: value)) }
}

private struct SymbolSwap<Value: Equatable>: ViewModifier {
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .motion(Motion.quick, value: value)
    }
}
