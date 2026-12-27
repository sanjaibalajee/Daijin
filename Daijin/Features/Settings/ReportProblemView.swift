import DaijinCore
import SwiftUI

/// Everything a report would hold, word for word, before it goes anywhere. The
/// user sends it themselves, or doesn't.
struct ReportProblemView: View {
    @Environment(AppModel.self) private var model
    @State private var text: String?

    var body: some View {
        Page {
            GroupHeading("What it says")
            if let text {
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Space.small)
                    .accessibilityIdentifier("report-text")
                Gap()
                if let mail = mail(text) {
                    Link("Write to us", destination: mail).accessibilityIdentifier("report-mail")
                }
                ShareLink("Share", item: text)
                    .accessibilityIdentifier("report-share")
            }
        }
        .navigationTitle("Report a problem")
        .navigationBarTitleDisplayMode(.inline)
        .task { text = await model.makeReport().text }
    }

    /// A new email with the same text in it, where this build has an address.
    private func mail(_ text: String) -> URL? {
        guard let support = OwnerPages.ofThisBuild.support, var parts = URLComponents(url: support, resolvingAgainstBaseURL: false) else { return nil }
        parts.queryItems = [URLQueryItem(name: "subject", value: "Daijin"), URLQueryItem(name: "body", value: "\n\n" + text)]
        return parts.url
    }
}
