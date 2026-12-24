import DaijinCore
import SwiftUI

/// Why the figure above may be short. Shows nothing when there is no reason.
struct GapNotes: View {
    var gaps: [SpendingGap]
    var period: DateInterval

    var body: some View {
        ForEach(gaps, id: \.self) { gap in
            switch gap {
            case .waitingInReview:
                NavigationLink(value: LedgerRoute.evidence(.inReview(period))) { line(gap) }
                    .buttonStyle(PressableStyle())
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityIdentifier("gap-review")
            case .noRupeeAmount:
                NavigationLink(value: LedgerRoute.evidence(.unpriced(period))) { line(gap) }
                    .buttonStyle(PressableStyle())
                    .navigationLinkIndicatorVisibility(.hidden)
            case .notRecordedBefore, .startedOn, .needsSignIn, .nothingSince:
                line(gap)
            }
        }
    }

    private func line(_ gap: SpendingGap) -> some View {
        Text(text(gap))
            .font(.subheadline)
            .foregroundStyle(Color.secondaryInk)
            .frame(minHeight: isAction(gap) ? 44 : 28, alignment: .leading)
            .contentShape(.rect)
    }

    private func isAction(_ gap: SpendingGap) -> Bool {
        switch gap {
        case .waitingInReview, .noRupeeAmount: true
        case .notRecordedBefore, .startedOn, .needsSignIn, .nothingSince: false
        }
    }

    private func text(_ gap: SpendingGap) -> String {
        switch gap {
        case .notRecordedBefore(let date): "Records start \(day(date))"
        case .startedOn(let channel, let date): "\(name(channel)) from \(day(date))"
        case .needsSignIn(let channel): "\(name(channel)) needs sign-in"
        // Daijin asks Gmail, so this says when it last did. The others come by themselves.
        case .nothingSince(.email, let date): "Gmail last checked \(day(date))"
        case .nothingSince(let channel, let date): "\(name(channel)) quiet since \(day(date))"
        case .waitingInReview(let count): "\(count) undecided in Review"
        case .noRupeeAmount(let count): "\(count) without a rupee amount"
        }
    }

    private func name(_ channel: SourceChannel) -> String { channel.name }

    private func day(_ date: Date) -> String { DateInterval(start: date, duration: 0).days }
}
