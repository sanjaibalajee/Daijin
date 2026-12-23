import SwiftUI

struct AcknowledgementsView: View {
    var body: some View {
        Page {
            Section {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryInk)
                    .textSelection(.enabled)
            } header: {
                Text("GRDB.swift 7.12.1").font(.subheadline).textCase(nil)
            }
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var notice: String {
        guard
            let url = Bundle.main.url(forResource: "GRDB-LICENSE", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "MIT License. Copyright (C) 2015-2025 Gwendal Roué" }
        return text
    }
}
