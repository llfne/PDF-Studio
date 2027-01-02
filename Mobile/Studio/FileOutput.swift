import SwiftUI
import UIKit

enum FileOutput {
    // Keep room for the extension and localized suffix, including decomposed Unicode.
    static func stem(_ raw: String) -> String {
        let blocked = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let title = raw.components(separatedBy: blocked).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var short = ""
        for c in title {
            guard (short + String(c)).decomposedStringWithCanonicalMapping.utf8.count <= 148 else { break }
            short.append(c)
        }
        return short.isEmpty ? "文稿" : short
    }

    static func discard(_ url: URL) {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        guard UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().resolvingSymlinksInPath().path == base.path else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

// UIKit can rebuild the picker while the SwiftUI sheet is disappearing.
// Keep the input alive until the last picker and its presentation are gone.
final class ExportFile {
    let url: URL
    init(_ url: URL) { self.url = url }
    deinit { FileOutput.discard(url) }
}

// A direct "Save to Files" path works even when the share sheet's actions are customized.
struct SaveCopyPicker: UIViewControllerRepresentable {
    let file: ExportFile
    let finish: (String?) -> Void

    func makeCoordinator() -> Handler { Handler(file, finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Handler: NSObject, UIDocumentPickerDelegate {
        private var finish: ((String?) -> Void)?
        private let file: ExportFile
        init(_ file: ExportFile, _ finish: @escaping (String?) -> Void) {
            self.file = file
            self.finish = finish
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish?(urls.first?.lastPathComponent)
            finish = nil
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish?(nil)
            finish = nil
        }
    }
}
