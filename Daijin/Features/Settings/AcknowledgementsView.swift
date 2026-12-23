import SwiftUI

struct AcknowledgementsView: View {
    var body: some View {
        Page {
            notice("GRDB.swift 7.12.1", file: "GRDB-LICENSE", fallback: "MIT License. Copyright (C) 2015-2025 Gwendal Roué")
            notice("GoogleUtilities, network code", file: "LOGGER-LICENSE", fallback: "MIT License. Copyright (c) 2017 Landon J. Fuller")
            notice(Self.google.formatted(.list(type: .and)), file: "APACHE-2.0-LICENSE", fallback: "Apache License 2.0")
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Google sign-in and what it brings along. Versions match `Package.resolved`.
    private static let google = [
        "GoogleSignIn-iOS 9.2.0", "AppAuth-iOS 2.1.0", "GTMAppAuth 5.0.0", "gtm-session-fetcher 3.5.0",
        "GoogleUtilities 8.1.6", "App Check 11.3.2", "Google interop 101.0.0", "Promises 2.4.1",
    ]

    private func notice(_ title: String, file: String, fallback: String) -> some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text(title)
            Text(text(file) ?? fallback)
                .font(.subheadline)
                .foregroundStyle(Color.secondaryInk)
                .textSelection(.enabled)
        }
        .padding(.vertical, Space.medium)
    }

    private func text(_ file: String) -> String? {
        Bundle.main.url(forResource: file, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
