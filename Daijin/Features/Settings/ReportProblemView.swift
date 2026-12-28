import DaijinCore
import SwiftUI

/// What went wrong, in the user's words, with a few facts about the app under
/// them. They send it themselves, or don't, and can read every word first.
struct ReportProblemView: View {
    /// Daijin closed by itself, and offered to send this.
    var afterCrash = false
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var words = ""
    @State private var facts: String?
    /// No mail app took it, so it goes out another way.
    @State private var cantMail = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Page {
            CatView(pose: .confused).frame(width: 120).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
            Text(afterCrash ? "What were you doing?" : "What went wrong?").fontWeight(.semibold).accessibilityHidden(true)
            TextField(afterCrash ? "I was looking at…" : "I tapped… and then…", text: $words, axis: .vertical)
                .lineLimit(3...8)
                .focused($isFocused)
                .padding(.vertical, Space.small)
                .accessibilityLabel(afterCrash ? "What were you doing?" : "What went wrong?")
                .accessibilityIdentifier("report-words")
            if let facts {
                DisclosureGroup {
                    Text(facts)
                        .type(.sub)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Space.small)
                        .accessibilityIdentifier("report-text")
                } label: {
                    Text("Also sent: version, counts and crashes, never what you paid or where").frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
                        // On the label: on the group it would take the place of every name inside.
                        .accessibilityIdentifier("report-facts")
                }
                .tint(Color.secondaryInk)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .bottomAction {
            if let facts {
                let text = Self.text(words, facts)
                if !cantMail, let mail = Self.mail(text) {
                    WideButton("Send") { openURL(mail) { cantMail = !$0 } }.accessibilityIdentifier("report-send")
                } else {
                    ShareLink(item: text) { WideLabel(cantMail ? "Send another way" : "Send") }
                        .prominentAction()
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("report-share")
                }
            }
        }
        .navigationTitle(Setting.report.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { facts = await model.makeReport().text }
        .onAppear { isFocused = afterCrash }
    }

    private static func text(_ words: String, _ facts: String) -> String {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? facts : words + "\n\n" + facts
    }

    /// A new email with the same text in it, where this build has an address.
    private static func mail(_ text: String) -> URL? {
        guard let support = OwnerPages.ofThisBuild.support, var parts = URLComponents(url: support, resolvingAgainstBaseURL: false) else { return nil }
        parts.queryItems = [URLQueryItem(name: "subject", value: "Daijin"), URLQueryItem(name: "body", value: text)]
        return parts.url
    }
}
