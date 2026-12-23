import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// Export a copy, or erase the personal ledger.
struct DataView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var document: ExportDocument?
    @State private var isExporting = false
    @State private var isErasing = false

    var body: some View {
        Page {
            Button("Export spreadsheet") { export(.commaSeparatedText) }
            Button("Export everything") { export(.json) }
            // The sample is cleared from Settings instead.
            if !model.isDemo {
                Gap()
                Button("Erase my ledger", role: .destructive) { isErasing = true }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("erase")
                    .confirmationDialog("Erase my ledger?", isPresented: $isErasing, titleVisibility: .visible) {
                        Button("Erase everything", role: .destructive) {
                            Task { await model.eraseEverything() }
                        }
                    } message: {
                        Text("Deletes everything Daijin has on this iPhone, including the sample ledger. This can’t be undone.")
                    }
            }
        }
        .navigationTitle("Export and erase")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: document?.contentType ?? .json,
            defaultFilename: model.isDemo ? "Daijin sample" : "Daijin"
        ) { result in
            document = nil
            if case .failure = result { model.problem = "The file wasn’t saved. Try another location." }
        }
    }

    private func export(_ type: UTType) {
        guard let store = model.store else { return }
        Task {
            do {
                let export = try await store.export()
                let data = type == .json ? try export.jsonData() : export.csvData(calendar: model.calendar)
                document = ExportDocument(data: data, contentType: type)
                isExporting = true
            } catch {
                model.problem = "The export couldn’t be prepared. Unlock your iPhone and try again."
            }
        }
    }
}

/// Export data handed straight to the system's save panel.
nonisolated struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]

    var data: Data
    var contentType: UTType

    init(data: Data, contentType: UTType) {
        self.data = data
        self.contentType = contentType
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        contentType = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
