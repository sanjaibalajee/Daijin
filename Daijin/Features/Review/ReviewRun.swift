import DaijinCore
import SwiftUI

/// What an answer leads to while several questions come one after the other.
/// Outside a run there is none, and a question closes when it is answered.
struct ReviewFlow {
    var answered: () -> Void
    var later: () -> Void
}

extension EnvironmentValues {
    @Entry var reviewFlow: ReviewFlow?
}

extension Optional where Wrapped == ReviewFlow {
    func answered(or dismiss: DismissAction) {
        if let self { self.answered() } else { dismiss() }
    }

    func later(or dismiss: DismissAction) {
        if let self { self.later() } else { dismiss() }
    }
}

/// Everything that waits, one question after the other: an answer brings the next
/// one, Undo brings the last one back, and at the end the cat dances.
struct ReviewRun: View {
    enum Step: Identifiable {
        /// Payments to people, all of them together.
        case people
        case item(ReviewItem)

        var id: String {
            switch self {
            case .people: "people"
            case .item(let item): item.id
            }
        }
    }

    /// In this order, the one that was tapped first.
    @State var steps: [Step]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    /// Questions that were answered, and so are gone unless that is undone.
    @State private var answered: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack {
                if steps.indices.contains(index) {
                    question(steps[index])
                        .id(steps[index].id)
                        .transition(reduceMotion ? .opacity : .push(from: .trailing))
                } else {
                    finished.transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .motion(Motion.move, value: index)
        .pageGround()
        .environment(\.reviewFlow, ReviewFlow(answered: { move(isAnswer: true) }, later: { move(isAnswer: false) }))
        .lockedByMoney()
        .onChange(of: model.reviewItems) {
            // The question in front keeps up: some of its payments may be settled by now.
            if steps.indices.contains(index) { _ = isWaiting(&steps[index]) }
            goBackIfUndone()
        }
        .sensoryFeedback(Haptic.cat, trigger: isFinished) { $1 }
    }

    private var isFinished: Bool { index >= steps.count }

    @ViewBuilder
    private func question(_ step: Step) -> some View {
        switch step {
        case .people: PeopleDecisionSheet()
        case .item(let item): ReviewDecision(item: item)
        }
    }

    /// How far it is, for as long as there is something to answer.
    private var bar: some View {
        HStack(spacing: Space.medium) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .frame(minWidth: Row.target, minHeight: Row.target)
                .contentShape(.rect)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("review-close")
            // Up here: at the bottom it moved the answers about, just as the next one is tapped.
            if let toast = model.toast {
                UndoMessage(toast: toast).id(toast.id).transition(.opacity)
            } else {
                ProgressView(value: Double(min(index, steps.count)), total: Double(max(steps.count, 1)))
                    .tint(Tint.leaf.color)
                    .accessibilityHidden(true)
            }
            Text(isFinished ? "Done" : "\(index + 1) of \(steps.count)")
                .type(.sub)
                .monospacedDigit()
                .rollsDigits(index)
                .fixedSize()
                .accessibilityIdentifier("review-place")
        }
        .padding(.leading, Space.small)
        .padding(.trailing, Space.page)
        .padding(.top, Space.small)
        .motion(Motion.quick, value: model.toast?.id)
    }

    private var finished: some View {
        CenteredPage {
            if model.reviewItems.isEmpty {
                CatNote("All sorted", CatMotion.Clip.dance)
            } else {
                CatNote(model.reviewItems.count == 1 ? "1 waits for later" : "\(model.reviewItems.count) wait for later", CatArt.happy)
            }
        }
        .bottomAction {
            WideButton("Done") { dismiss() }.accessibilityIdentifier("review-done")
        }
    }

    // MARK: - Moving on

    /// To the next question that is still one: an answer can settle several.
    private func move(isAnswer: Bool) {
        guard steps.indices.contains(index) else { return }
        if isAnswer { answered.insert(steps[index].id) }
        var next = index + 1
        while next < steps.count, !isWaiting(&steps[next]) { next += 1 }
        index = next
    }

    /// Whether a step still asks something, and brings it up to date.
    private func isWaiting(_ step: inout Step) -> Bool {
        switch step {
        case .people: return !model.reviewItems.unidentifiedPayments.isEmpty
        case .item(let item):
            guard let now = model.reviewItems.first(where: { $0.id == item.id }) else { return false }
            step = .item(now)
            return true
        }
    }

    /// Undo puts a question back where it was.
    private func goBackIfUndone() {
        var waiting = Set(model.reviewItems.map(\.id))
        if !model.reviewItems.unidentifiedPayments.isEmpty { waiting.insert(ReviewRun.Step.people.id) }
        guard let back = steps.prefix(index).lastIndex(where: { answered.contains($0.id) && waiting.contains($0.id) }) else { return }
        answered.remove(steps[back].id)
        _ = isWaiting(&steps[back])
        index = back
    }
}
