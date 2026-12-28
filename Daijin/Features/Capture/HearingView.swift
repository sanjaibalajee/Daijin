import SwiftUI

/// What tells Daijin of a payment, one way to a row, and what each can do.
struct HearingChoice: View {
    var pick: (HearingWay) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            ForEach(HearingWay.allCases.filter { $0.isOffered(in: app) }) { row($0) }
            // Said before the choice: another bank's messages would never bring a reminder.
            Text("Apple Pay works with any card. Banks work with Axis and HSBC, and ask only where you took a photo before.")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.small)
                .accessibilityIdentifier("hear-banks")
        }
    }

    private func row(_ way: HearingWay) -> some View {
        Button { pick(way) } label: {
            HStack(spacing: Space.medium) {
                IconSlot(way.symbol, tint: way.tint)
                Text(way.name).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if way.isOn(in: app) { Text("On").foregroundStyle(Color.secondaryInk) }
                Image(systemName: "chevron.right").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
            }
            .frame(minHeight: Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Sets it up")
        .accessibilityIdentifier("hear-\(way.rawValue)")
    }
}

/// The choice, and behind each way the page Settings has for it.
struct HearingSheet: View {
    /// Closes the sheet and shows Review.
    var openReview: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [HearingWay]

    /// - Parameter way: Opens there, with the choice one step back.
    init(opensOn way: HearingWay? = nil, openReview: @escaping () -> Void) {
        self.openReview = openReview
        _path = State(initialValue: way.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                HearingChoice { path = [$0] }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.medium)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .pageGround()
            .navigationTitle("What tells Daijin you paid?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { done }
            .navigationDestination(for: HearingWay.self) { page($0).lockedByMoney().toolbar { done } }
        }
        .presentsProblems()
        .task {
            await app.wallet.load()
            await app.sms.load()
            await app.bankNotices.load()
            await app.gmail.load()
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("hearing-done") }
    }

    @ViewBuilder
    private func page(_ way: HearingWay) -> some View {
        switch way {
        case .applePay: ApplePayView(openReview: openReview)
        case .sms: MessagesView(messages: app.sms, openReview: openReview)
        case .bankNotices: MessagesView(messages: app.bankNotices, openReview: openReview)
        case .gmail: GmailView(openReview: openReview)
        }
    }
}

/// On the map while the reminder is on and nothing could ever set it off. Put
/// away, it doesn't come back.
struct HearingStrip: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 0) {
            Button { app.hearingAsk = HearingAsk() } label: {
                HStack(spacing: Space.small) {
                    Image(systemName: "bell").foregroundStyle(Tint.rose.color).accessibilityHidden(true)
                    Text("Reminder not set up yet").fontWeight(.semibold)
                }
                .font(TextRole.sub.font)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, Space.medium)
                .frame(minHeight: Row.target)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityShowsLargeContentViewer { Text("Reminder not set up yet") }
            .accessibilityLabel("Reminder not set up yet. Nothing tells Daijin when you pay")
            .accessibilityHint("Opens the ways to set it up")
            .accessibilityIdentifier("hearing-strip")
            Button { app.capture.putAwayMissingSource() } label: {
                Image(systemName: "xmark")
                    .font(TextRole.stamp.font)
                    .foregroundStyle(Color.secondaryInk)
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityShowsLargeContentViewer { Label("Put away", systemImage: "xmark") }
            .accessibilityLabel("Put away")
            .accessibilityIdentifier("hearing-strip-dismiss")
        }
        .floatingSurface(isInteractive: true, tint: .rose)
    }
}
