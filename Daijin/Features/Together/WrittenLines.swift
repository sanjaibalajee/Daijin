import DaijinCore
import SwiftUI

/// What a line in a bubble is made of, in a conversation and on a plan alike.
struct WrittenLine: Identifiable {
    var id: String
    /// `nil` for somebody the user no longer knows.
    var author: SocialProfile?
    var text: String
    var isMine: Bool
    /// "Kabir · 6:40 PM" above it, where that isn't plain from the line before.
    var heading: String?
    var isWaiting = false
    var isNotSent = false
}

/// One line in a bubble: somebody else's on the left with their picture and in
/// their color, the user's own on the right.
struct LineBubble: View {
    var line: WrittenLine
    /// What its identifiers begin with: "reply" or "plan-line".
    var identifier: String
    var remove: () -> Void
    var retry: () -> Void
    /// Offered where there is somebody to name.
    var report: () -> Void

    private var canReport: Bool { !line.isMine && line.author != nil }
    private var name: String { line.isMine ? "You" : line.author?.firstName ?? "Somebody" }

    var body: some View {
        HStack(alignment: .top, spacing: Space.small) {
            if line.isMine { Spacer(minLength: Space.extraLarge) } else { PersonMark(line.author?.displayName ?? "", picture: line.author?.avatarPath, side: 28) }
            VStack(alignment: line.isMine ? .trailing : .leading, spacing: Space.half) {
                if let heading = line.heading { Text(heading).type(.stamp).foregroundStyle(Color.secondaryInk) }
                Text(line.text)
                    .foregroundStyle(line.isMine ? Color.onAccent : Color.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, 10)
                    .background(line.isMine ? Color.persimmon : Tint(for: line.author?.displayName ?? "").soft, in: .rect(cornerRadius: Radius.photo, style: .continuous))
                    .opacity(line.isNotSent ? 0.6 : 1)
                if line.isWaiting {
                    Label("Not sent yet", systemImage: "clock").type(.stamp).foregroundStyle(Color.secondaryInk)
                } else if line.isNotSent {
                    Label("Not sent", systemImage: "exclamationmark.circle").type(.stamp).foregroundStyle(Color.secondaryInk)
                    HStack(spacing: Space.small) {
                        Button("Try again", action: retry).buttonStyle(.quietCapsule).accessibilityIdentifier("\(identifier)-retry")
                        Button("Delete", role: .destructive, action: remove).buttonStyle(.quietCapsule).accessibilityIdentifier("\(identifier)-not-sent-delete")
                    }
                    .font(TextRole.sub.font)
                }
            }
            if !line.isMine { Spacer(minLength: Space.extraLarge) }
        }
        .contentShape(.rect)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc", action: copy).accessibilityIdentifier("\(identifier)-copy")
            if line.isMine {
                Button("Delete", systemImage: "trash", role: .destructive, action: remove).accessibilityIdentifier("\(identifier)-delete")
            } else if canReport {
                Button("Report", systemImage: "flag", action: report).accessibilityIdentifier("\(identifier)-report")
            }
        }
        .accessibilityElement(children: line.isNotSent ? .contain : .ignore)
        .accessibilityLabel("\(name): \(line.text)")
        .accessibilityValue(line.isWaiting ? "Not sent yet" : line.isNotSent ? "Not sent" : "")
        .accessibilityActions {
            Button("Copy", action: copy)
            if line.isMine { Button("Delete", action: remove) } else if canReport { Button("Report", action: report) }
        }
        .accessibilityIdentifier(line.isMine ? "\(identifier)-mine" : "\(identifier)-theirs")
    }

    private func copy() { UIPasteboard.general.string = line.text }
}

/// Where a line is written, with its way to send it. It stands at the foot of
/// the page, above the keyboard.
struct LineField: View {
    var prompt: String
    @Binding var text: String
    /// As many characters as the server takes.
    var limit: Int
    var identifier: String
    var isWriting: FocusState<Bool>.Binding
    /// Handed the words without the space around them.
    var send: (String) -> Void

    private var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(alignment: .bottom, spacing: Space.small) {
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(1...5)
                .focused(isWriting)
                .padding(.leading, Space.medium)
                .padding(.vertical, Space.row)
                .onChange(of: text) { if !ServerText.fits(text, limit) { text = ServerText.shortened(text, to: limit) } }
                .accessibilityIdentifier("\(identifier)-text")
            Button {
                let words = line
                guard !words.isEmpty else { return }
                text = ""
                send(words)
            } label: {
                Image(systemName: "arrow.up")
                    .fontWeight(.semibold)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(line.isEmpty ? Color.secondaryInk : Color.onAccent)
                    .frame(width: 34, height: 34)
                    .background(line.isEmpty ? Color.clear : Color.persimmon, in: .circle)
                    .frame(width: Row.target, height: Row.target)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(line.isEmpty)
            .motion(Motion.quick, value: line.isEmpty)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("\(identifier)-send")
        }
        .floatingSurface(in: .rect(cornerRadius: 24, style: .continuous))
    }
}

extension String {
    /// Words that couldn't be kept, back in the field before what was typed since.
    mutating func takeBack(_ words: String) { self = isEmpty ? words : "\(words) \(self)" }
}
