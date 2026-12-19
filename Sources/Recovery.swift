import AppKit

// Persist only paths and editing parameters. Private working directories
// survive abnormal termination until macOS purges temporary files.
struct SessionState: Codable {
    var files: [URL]
    var recipe: Recipe
    var index: Int
    var page: Int
    var mode: String
    var split: String
    var sections: String
    var splitMode: Int
    static let key = "PDFStudio.interruptedSession"
}
extension Studio {
    func saveSession() {
        guard trackingSession else { return }
        if files.isEmpty {
            UserDefaults.standard.removeObject(forKey: SessionState.key)
            return
        }
        let state = SessionState(
            files: files.map { $0.folder != nil ? $0.url : $0.original }, recipe: recipe,
            index: files.firstIndex(where: { $0.id == selected }) ?? 0, page: number, mode: mode.rawValue,
            split: split, sections: sections, splitMode: splitMode == .chapters ? 2 : splitMode == .ranges ? 1 : 0)
        UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: SessionState.key)
    }
    func resumeSession() {
        let saved = UserDefaults.standard.data(forKey: SessionState.key)
        trackingSession = true
        guard let saved, let state = try? JSONDecoder().decode(SessionState.self, from: saved),
            state.recipe.edges.count == 4
        else {
            saveSession()
            return
        }
        let list = state.files.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !list.isEmpty else {
            saveSession()
            return
        }
        let alert = NSAlert()
        alert.messageText = "恢复上次中断的工作？"
        alert.informativeText = "可重新打开 \(list.count) 份文稿，恢复页面设计与已应用的工作副本。加密文稿需重新输入密码。"
        alert.addButton(withTitle: "恢复工作")
        alert.addButton(withTitle: "跳过")
        guard alert.runModal() == .alertFirstButtonReturn else {
            saveSession()
            return
        }
        Task {
            await task?.value
            load(list)
            await task?.value
            restoring = true
            recipe = state.recipe
            split = state.split
            sections = state.sections
            splitMode = state.splitMode == 2 ? .chapters : state.splitMode == 1 ? .ranges : .fixed
            mode = Mode(rawValue: state.mode) ?? .separate
            if state.files.indices.contains(state.index),
                let item = files.first(where: { $0.original == state.files[state.index] })
            {
                select(item)
                go(state.page)
            }
            restoring = false
            saveSession()
        }
    }
}
