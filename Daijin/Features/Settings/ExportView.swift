import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// A copy for the user and other apps: a spreadsheet, or a folder with the photos.
struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var document: ExportDocument?
    @State private var isExporting = false
    /// The server was asked and hasn't answered yet.
    @State private var isAsking = false

    var body: some View {
        Page {
            row("Export spreadsheet", "Your payments, for Excel or Numbers", "tablecells") { export(.commaSeparatedText) }
            row("Export everything", "Payments, visits and photos in a folder", "folder") { export(.folder) }
            Text("Anyone who gets the file can read it. To bring everything back into Daijin, make a backup instead.")
                .type(.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.medium)
            if !model.isDemo, model.social.isSignedIn {
                row("What the server holds about you", "Your profile, what you shared and who your friends are", "person.crop.circle") { exportServerCopy() }
                    .disabled(isAsking)
                    .accessibilityIdentifier("export-server")
            }
            if let problem = model.moneyLock.message { Text(problem).foregroundStyle(Color.secondaryInk) }
        }
        .navigationTitle(Setting.export.name)
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: document?.contentType ?? .folder,
            defaultFilename: document?.contentType == .json ? "Daijin on the server" : model.isDemo ? "Daijin sample" : "Daijin"
        ) { result in
            document = nil
            if case .failure = result { model.problem = "The file wasn’t saved. Try another location." }
        }
    }

    private func row(_ title: String, _ words: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.medium) {
                IconSlot(symbol, tint: .iris)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                    Text(words).type(.sub)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.vertical, Space.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
        .accessibilityHint(words)
    }

    /// The server knows nothing about money, so the lock has no say in it.
    private func exportServerCopy() {
        isAsking = true
        Task {
            defer { isAsking = false }
            do {
                document = ExportDocument(serverCopy: try await model.social.exportMe())
                isExporting = true
            } catch is CancellationError {
            } catch {
                model.problem = "The server couldn’t be asked. Check your connection and try again."
            }
        }
    }

    private func export(_ type: UTType) {
        guard let store = model.store, let journal = model.journal else { return }
        Task {
            // Both hold amounts, so whoever may not see Money may not take them along.
            if model.isMoneyLocked { guard await model.moneyLock.unlock(reason: "Export your payments") else { return } }
            do {
                let ledger = try await store.export()
                if type == .folder {
                    let visits = try await journal.export()
                    let photos = visits.photoNames.compactMap(model.moments.url(named:))
                    document = ExportDocument(files: ["payments.json": try ledger.jsonData(), "journal.json": try visits.jsonData()], photos: photos)
                } else {
                    document = ExportDocument(spreadsheet: ledger.csvData(calendar: model.calendar))
                }
                isExporting = true
            } catch {
                model.problem = "The export couldn’t be prepared. Unlock your iPhone and try again."
            }
        }
    }
}

/// Export data handed straight to the system's save panel: one spreadsheet, the
/// server's own words, or a folder with the payments, the journal and its photos.
nonisolated struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .json, .folder]

    var contentType: UTType
    /// By name. Outside a folder there is only the one.
    private var files: [String: Data]
    /// Copied by the system when it writes, so they are never all in memory.
    private var photos: [URL] = []

    init(spreadsheet: Data) {
        contentType = .commaSeparatedText
        files = ["": spreadsheet]
    }

    init(serverCopy: Data) {
        contentType = .json
        files = ["": serverCopy]
    }

    init(files: [String: Data], photos: [URL]) {
        contentType = .folder
        self.files = files
        self.photos = photos
    }

    /// Daijin only writes these.
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        if contentType != .folder { return FileWrapper(regularFileWithContents: files[""] ?? Data()) }
        var contents = files.mapValues { FileWrapper(regularFileWithContents: $0) }
        var pictures: [String: FileWrapper] = [:]
        for url in photos {
            // A photo whose file is gone must not cost the user the rest.
            if let picture = try? FileWrapper(url: url) { pictures[url.lastPathComponent] = picture }
        }
        if !pictures.isEmpty { contents["Photos"] = FileWrapper(directoryWithFileWrappers: pictures) }
        return FileWrapper(directoryWithFileWrappers: contents)
    }
}
