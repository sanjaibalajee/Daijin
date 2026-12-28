import DaijinCore
import SwiftUI

/// One kind of automation: setting it up, how it stands, and turning it off. All
/// of them look the same, and none depends on another.
struct MessagesView: View {
    var messages: MessageModel
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isTurningOff = false
    @State private var showsSteps = false
    @State private var isPasting = false

    private var words: SourceWords { SourceWords(messages.channel) }
    private var canPaste: Bool { messages.channel == .sms }

    var body: some View {
        Group {
            if let summary = messages.summary { on(summary) } else { off }
        }
        .navigationTitle(messages.channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await messages.load() }
        .onAppear { messages.forgetSample() }
        .sheet(isPresented: $isPasting) { PasteSheet() }
    }

    // MARK: - Off

    private var off: some View {
        Page {
            Text(words.consent).padding(.vertical, Space.medium)
            sampleRow
            if canPaste { pasteRow }
        }
        .bottomAction {
            WideButton("Turn on") { Task { await messages.turnOn() } }
                .disabled(messages.isWorking)
                .accessibilityIdentifier("turn-on-messages")
        }
    }

    // MARK: - On

    private func on(_ summary: SourceSummary) -> some View {
        let isWaiting = summary.sinceConnecting == 0
        return Page(rowsSetHeight: true) {
            Text(title(summary))
                .fontWeight(.semibold)
                .padding(.vertical, Space.medium)
                .accessibilityIdentifier("messages-status")
            FigureRow(name: "Last \(words.one)", figure: summary.connection.lastSuccessAt?.stamp ?? "None yet")
                .accessibilityElement(children: .combine)
            Gap()
            Group {
                if isWaiting || showsSteps {
                    ShortcutSteps(channel: messages.channel)
                } else {
                    Button("Setup steps") { showsSteps = true }
                }
                sampleRow
                if canPaste { pasteRow }
            }
            .frame(minHeight: Row.height)
            Gap()
            Button("Turn off", role: .destructive) { isTurningOff = true }
                .foregroundStyle(.red)
                .disabled(messages.isWorking)
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("turn-off-messages")
                .confirmationDialog("Turn off \(messages.channel.name)?", isPresented: $isTurningOff, titleVisibility: .visible) {
                    Button("Keep purchases") { Task { await messages.turnOff(removing: false) } }
                    Button("Remove what \(words.they) added", role: .destructive) {
                        Task { await messages.turnOff(removing: true) }
                    }
                } message: {
                    Text("Purchases that you or another source also recorded stay either way. Delete the automation in Shortcuts too.")
                }
        }
        .bottomAction {
            if messages.waiting > 0 {
                WideButton("Add now") { Task { await model.refresh() } }
            } else if isWaiting || showsSteps {
                ShortcutButton(channel: messages.channel)
            } else if summary.toReview > 0 {
                WideButton("Open Review", action: openReview)
            }
        }
    }

    private func title(_ summary: SourceSummary) -> String {
        if messages.waiting > 0 { return messages.waiting == 1 ? "1 \(words.one) saved, not added yet" : "\(messages.waiting) \(words.many) saved, not added yet" }
        if summary.sinceConnecting == 0 { return "Waiting for first \(words.one)" }
        if summary.toReview > 0 { return summary.toReview == 1 ? "1 payment to check" : "\(summary.toReview) payments to check" }
        return "On"
    }

    private var pasteRow: some View {
        Button("Paste a bank message") { isPasting = true }
            .accessibilityIdentifier("open-paste")
    }

    private var sampleRow: some View {
        Button { Task { await messages.trySample() } } label: {
            FigureRow(name: words.sample, figure: sampleResult)
        }
        .foregroundStyle(.primary)
        .disabled(messages.sample == .running)
        .accessibilityIdentifier("sample-message")
    }

    private var sampleResult: String {
        switch messages.sample {
        case .worked: "Works, nothing added"
        case .failed: "Didn’t work"
        case .running, nil: ""
        }
    }
}

/// What each kind of automation calls the things it brings.
private struct SourceWords {
    var one: String
    var many: String
    /// "Remove what … added"
    var they: String
    var sample: String
    var consent: String

    init(_ channel: SourceChannel) {
        switch channel {
        case .mail:
            (one, many, they) = ("email", "emails", "Mail")
            sample = "Try a sample email"
            consent = "Shortcuts hands your bank’s email to Daijin, without Google. It is read on this iPhone and the text isn’t kept."
        case .walletNotice:
            (one, many, they) = ("notification", "notifications", "Wallet")
            sample = "Try a sample notification"
            consent = "Catches Apple Pay in apps and online, where you don’t tap. Shortcuts hands Wallet’s notifications to Daijin. They are read on this iPhone and the text isn’t kept."
        case .bankNotice:
            (one, many, they) = ("notification", "notifications", "bank apps")
            sample = "Try a sample notification"
            consent = "Shortcuts hands the notifications of your bank’s app to Daijin. They are read on this iPhone and the text isn’t kept."
        case .sms, .wallet, .email:
            (one, many, they) = ("message", "messages", "SMS")
            sample = "Try a sample SMS"
            consent = "Shortcuts hands your bank’s messages to Daijin. They are read on this iPhone and the text isn’t kept."
        }
    }
}

/// One numbered thing to do outside Daijin.
struct SetupStep: View {
    var number: Int
    var text: String

    init(_ number: Int, _ text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: "\(number).circle").imageScale(.large).accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, Space.row)
        .accessibilityElement(children: .combine)
    }
}
