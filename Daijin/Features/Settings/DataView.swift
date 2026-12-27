import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// Export a copy of everything, photos included, or erase it all.
struct DataView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var document: ExportDocument?
    @State private var isExporting = false
    @State private var isErasing = false

    var body: some View {
        Page {
            Button("Export spreadsheet") { export(.commaSeparatedText) }
            Button("Export everything") { export(.folder) }
            // The sample is cleared from Settings instead.
            if !model.isDemo {
                Gap()
                Button(role: .destructive) { isErasing = true } label: {
                    HStack(spacing: Space.medium) {
                        Text("Erase everything")
                        if model.isErasing { ProgressView() }
                    }
                }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("erase")
                    .confirmationDialog("Erase everything?", isPresented: $isErasing, titleVisibility: .visible) {
                        Button("Erase everything", role: .destructive) {
                            Task { await model.eraseEverything() }
                        }
                    } message: {
                        Text(
                            model.social.isSignedIn
                                ? "Deletes every payment, visit and photo in Daijin on this iPhone, and signs you out of Friends. Your account and what friends see stay until you delete the account. This can’t be undone."
                                : "Deletes every payment, visit and photo in Daijin on this iPhone, and the sample. This can’t be undone."
                        )
                    }
            }
        }
        .disabled(model.isErasing)
        .navigationTitle(model.isDemo ? "Export" : "Export and erase")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(model.isErasing)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: document?.contentType ?? .folder,
            defaultFilename: model.isDemo ? "Daijin sample" : "Daijin"
        ) { result in
            document = nil
            if case .failure = result { model.problem = "The file wasn’t saved. Try another location." }
        }
    }

    private func export(_ type: UTType) {
        guard let store = model.store, let journal = model.journal else { return }
        Task {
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

/// Export data handed straight to the system's save panel: one spreadsheet, or
/// a folder with the payments, the journal and its photos.
nonisolated struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .folder]

    var contentType: UTType
    /// By name. A spreadsheet is the only one of its export.
    private var files: [String: Data]
    /// Copied by the system when it writes, so they are never all in memory.
    private var photos: [URL] = []

    init(spreadsheet: Data) {
        contentType = .commaSeparatedText
        files = ["": spreadsheet]
    }

    init(files: [String: Data], photos: [URL]) {
        contentType = .folder
        self.files = files
        self.photos = photos
    }

    /// Daijin only writes these.
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        if contentType == .commaSeparatedText { return FileWrapper(regularFileWithContents: files[""] ?? Data()) }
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
