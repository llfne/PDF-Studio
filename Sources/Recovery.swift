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
    var variants: [Recipe]?
    var sources: [[PageOrigin]?]?
    var revisionOrigins: [URL?]?
    static let key = "PDFStudio.interruptedSession"

    fileprivate struct Input {
        let index: Int
        let url: URL
        var origin: URL?
        var folder: RevisionFolder?
    }

    // Never acquire cleanup ownership of a directory supplied by a manifest.
    // Make a fresh private copy, then use the normal PDF reader/password prompt.
    fileprivate func prepare() async -> ([Input], [String]) {
        let fm = FileManager.default
        var inputs = [Input]()
        var errors = [String]()
        for (i, url) in files.enumerated() where url.isFileURL {
            guard let revisionOrigins, revisionOrigins.indices.contains(i),
                let origin = revisionOrigins[i], origin.isFileURL
            else {
                if fm.fileExists(atPath: url.path) { inputs.append(Input(index: i, url: url)) }
                continue
            }
            do {
                let stamp = try FileStamp(url)
                let folder = try RevisionFolder()
                let copy = folder.url.appendingPathComponent(url.lastPathComponent)
                try fm.copyItem(at: url.resolvingSymlinksInPath(), to: copy)
                guard try FileStamp(url) == stamp else { throw Problem("工作副本已改变") }
                inputs.append(Input(index: i, url: copy, origin: origin, folder: folder))
            } catch {
                errors.append(origin.lastPathComponent + " · 无法恢复工作副本，" + error.localizedDescription)
            }
        }
        return (inputs, errors)
    }
}

extension Studio {
    func sessionState() -> SessionState {
        var state = SessionState(
            files: files.map { $0.folder != nil ? $0.url : $0.original }, recipe: design.common,
            index: files.firstIndex(where: { $0.id == selected }) ?? 0, page: number, mode: mode.rawValue,
            split: split, sections: sections, splitMode: splitMode == .chapters ? 2 : splitMode == .ranges ? 1 : 0)
        if design.independent { state.variants = files.map { design.value($0.id) } }
        if files.contains(where: { $0.ancestry != nil }) { state.sources = files.map(\.ancestry) }
        if hasRevisions { state.revisionOrigins = files.map { $0.folder == nil ? nil : $0.original } }
        return state
    }

    func saveSession() {
        guard trackingSession, !restoring else { return }
        if files.isEmpty {
            UserDefaults.standard.removeObject(forKey: SessionState.key)
            return
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(sessionState()), forKey: SessionState.key)
    }

    func resumeSession() {
        let saved = UserDefaults.standard.data(forKey: SessionState.key)
        trackingSession = true
        guard let saved, let state = try? JSONDecoder().decode(SessionState.self, from: saved) else {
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
        Task { await restoreSession(state) }
    }

    func restoreSession(_ state: SessionState) async {
        restoring = true
        defer {
            restoring = false
            saveSession()
        }
        await task?.value
        busy = "正在恢复工作副本…"
        let (inputs, errors) = await state.prepare()
        busy = ""
        load(inputs.map(\.url))
        await task?.value
        if !errors.isEmpty { notice = ([notice] + errors).filter { !$0.isEmpty }.joined(separator: "\n") }
        let common = (try? state.recipe.compile()) != nil ? state.recipe : Recipe()
        design = DesignState(common: common, independent: state.variants != nil)
        var selection: Source?
        for i in files.indices {
            guard let input = inputs.first(where: { $0.url == files[i].original }) else { continue }
            let j = input.index
            if let folder = input.folder {
                files[i].folder = folder
                files[i].origin = input.origin
            }
            if let variants = state.variants, variants.indices.contains(j), (try? variants[j].compile()) != nil {
                design.items[files[i].id] = variants[j]
            }
            if let sources = state.sources, sources.indices.contains(j), let pages = sources[j],
                pages.count == files[i].pages.count
            {
                files[i].ancestry = pages
            }
            if j == state.index { selection = files[i] }
        }
        split = state.split
        sections = state.sections
        splitMode = state.splitMode == 2 ? .chapters : state.splitMode == 1 ? .ranges : .fixed
        mode = Mode(rawValue: state.mode) ?? .separate
        if mode == .merge && files.count < 2 { mode = .separate }
        if let selection {
            select(selection)
            page = min(max(0, state.page), selection.pages.count - 1)
            go(page)
        }
    }
}
