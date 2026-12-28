import DaijinCore
import SwiftUI

/// Tells the moderator about a visit, a line somebody wrote or a person, with a
/// short reason.
struct ReportSheet: View {
    var profile: SocialProfile
    /// `nil`, like `line`, when it is about the person.
    var visit: SharedVisit?
    /// A note, a reply or a line in a plan, which is hidden as soon as it is reported.
    var line: Line?
    /// Told once the sheet is gone, if a report was sent.
    var onSent: () -> Void = {}
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var reason: Reason?
    @State private var words = ""
    @State private var isSending = false
    @State private var isSent = false
    @FocusState private var isWriting: Bool

    enum Line: Hashable {
        case note(LeftNote.ID), reply(VisitReply.ID), planLine(PlanLine.ID)
    }

    private enum Reason: String, CaseIterable, Identifiable {
        case isPrivate = "Shows something private"
        case isMean = "Bullying or harassment"
        case isHarmful = "Nudity or violence"
        case isFake = "Spam, or not who they say"
        case other = "Something else"

        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isSent { sent } else { choices }
            }
            .pageGround()
            .navigationTitle(isSent ? "" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isSent {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
        .presentationDetents([.large])
        // On its way it can't be left: only here is said that it arrived.
        .interactiveDismissDisabled(isSending)
        .onDisappear {
            guard isSent else { return }
            onSent()
            Task { await app.social.reportClosed() }
        }
        .presentsProblems()
    }

    private var title: String {
        switch line {
        case .note: "Report this note"
        case .reply: "Report this reply"
        case .planLine: "Report this line"
        case nil: visit == nil ? "Report \(profile.firstName)" : "Report this visit"
        }
    }

    private var choices: some View {
        Page {
            ForEach(Reason.allCases) { choice in
                Button {
                    reason = choice
                    isWriting = choice == .other
                } label: {
                    ChoiceRow(name: choice.rawValue, isChosen: reason == choice)
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(reason == choice ? .isSelected : [])
                .accessibilityIdentifier("report-reason")
            }
            if reason == .other {
                TextField("What’s wrong?", text: $words, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($isWriting)
                    .padding(.vertical, Space.row)
                    .onChange(of: words) { if !ServerText.fits(words, SocialReport.reasonLimit) { words = ServerText.shortened(words, to: SocialReport.reasonLimit) } }
                    .accessibilityIdentifier("report-words")
            }
        }
        .bottomAction {
            WideButton("Send report") { send() }
                .disabled(text.isEmpty || isSending)
                .accessibilityIdentifier("report-send")
        }
    }

    private var sent: some View {
        VStack(spacing: Space.medium) {
            Image(systemName: "checkmark").type(.title).accessibilityHidden(true)
            Text(sentLine).multilineTextAlignment(.center).accessibilityIdentifier("report-sent")
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .bottomAction {
            VStack(spacing: Space.small) {
                WideButton("Done") { dismiss() }.accessibilityIdentifier("report-done")
                QuietButton("Block \(profile.firstName)") {
                    Task {
                        await app.social.block(profile.id)
                        dismiss()
                    }
                }
                .accessibilityIdentifier("report-block")
            }
        }
        .sensoryFeedback(Haptic.saved, trigger: isSent, condition: { $1 })
    }

    private var isAboutPerson: Bool { visit == nil && line == nil }

    private var sentLine: String {
        let thanks = "Thank you. A person will look at it."
        return isAboutPerson ? thanks + " \(profile.firstName) is hidden now." : thanks
    }

    private var text: String {
        guard let reason else { return "" }
        return reason == .other ? words.trimmingCharacters(in: .whitespacesAndNewlines) : reason.rawValue
    }

    private func send() {
        isSending = true
        let report: SocialReport = switch line {
        case .note(let id): .note(id, reason: text)
        case .reply(let id): .reply(id, reason: text)
        case .planLine(let id): .planLine(id, reason: text)
        case nil: if let visit { .visit(visit.id, reason: text) } else { .profile(profile.id, reason: text) }
        }
        Task {
            isSent = await app.social.report(report, of: isAboutPerson ? profile : nil)
            isSending = false
        }
    }
}

/// One of several answers, with a check beside the chosen one.
struct ChoiceRow: View {
    var name: String
    var isChosen: Bool

    var body: some View {
        HStack(spacing: Space.medium) {
            Text(name).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark").fontWeight(.semibold).opacity(isChosen ? 1 : 0).accessibilityHidden(true)
        }
        .padding(.vertical, Space.half)
        .frame(minHeight: Row.height)
    }
}
