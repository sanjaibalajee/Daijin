import SwiftUI

struct AcknowledgementsView: View {
    var body: some View {
        Page {
            notice(
                "Place data © OpenStreetMap contributors and Overture Maps Foundation", file: "PLACES-NOTICE",
                fallback: "Open Database License (ODbL) 1.0. openstreetmap.org/copyright, overturemaps.org"
            )
            notice("Starter places, licence", file: "PLACES-LICENSE", fallback: "Open Database License (ODbL) 1.0")
            notice("Sample photos", text: Self.samplePhotos ?? "Wikimedia Commons, CC0 1.0")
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
        notice(title, text: Self.text(file, "txt") ?? fallback)
    }

    private func notice(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text(title)
            Text(text)
                .type(.sub)
                .textSelection(.enabled)
        }
        .padding(.vertical, Space.medium)
    }

    private static func text(_ file: String, _ type: String) -> String? {
        Bundle.main.url(forResource: file, withExtension: type).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The pictures in the sample journal, from the table that came with them:
    /// who took each one and where it is from.
    private static var samplePhotos: String? {
        guard let table = text("SAMPLE-PHOTOS-SOURCES", "md") else { return nil }
        let rows = table.split(separator: "\n").compactMap { line -> String? in
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 4, cells[0].hasPrefix("`sample-") else { return nil }
            let page = cells[1].trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            return "\(cells[2]), \(page)"
        }
        guard !rows.isEmpty else { return nil }
        return (["From Wikimedia Commons under CC0 1.0. Cropped and resized."] + rows).joined(separator: "\n")
    }
}
