import SwiftUI

// Each working revision owns its directory. Discarding redo or evicting the
// last reference releases its files, including during a cancelled operation.
final class RevisionFolder {
    private static let lock = NSLock()
    private static var active = Set<URL>()
    static func cleanup() {
        lock.lock()
        let paths = active
        lock.unlock()
        for url in paths { try? FileManager.default.removeItem(at: url) }
    }
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        Self.lock.lock()
        Self.active.insert(url)
        Self.lock.unlock()
    }
    deinit {
        Self.lock.lock()
        Self.active.remove(url)
        Self.lock.unlock()
        try? FileManager.default.removeItem(at: url)
    }
}

extension Source {
    func revision(_ folder: RevisionFolder) throws -> Source {
        try check()
        let target = folder.url.appendingPathComponent(url.lastPathComponent)
        let stamp = try FileStamp(target)
        let info = try Engine.read(target, password)
        guard let pages = info.pages, !pages.isEmpty, info.restricted != true, info.encrypted == encrypted else {
            throw Problem(info.error ?? "无法验证工作副本的页面或加密状态")
        }
        var next = Source(
            url: target, password: password, pages: pages, encrypted: encrypted,
            signed: signed || info.signedForm == true, warning: info.warning == true, stamp: stamp,
            details: info.details ?? DocumentDetails(), importFolder: importFolder)
        next.id = id
        next.origin = original
        next.folder = folder
        next.ancestry =
            pages.count == self.pages.count
            ? pages.indices.map { provenance($0) }
            : pages.map { _ in PageOrigin(number: nil, spec: nil, label: "重组页") }
        try next.check()
        return next
    }
}

struct HistoryStep {
    let name: String
    var file: Source?
    var snapshot: DesignState?
    var page = 0
    var swap: (UUID, UUID)?
}

extension Studio {
    var hasRevisions: Bool { files.contains { $0.folder != nil } }
    func record(_ step: HistoryStep) {
        guard !restoring else { return }
        future.removeAll()
        past.append(step)
        while past.count > prefs.history { past.removeFirst() }
        // Cap disk-backed history independently of cheap parameter changes.
        while past.lazy.filter({ $0.file != nil }).count > 8 { past.removeFirst() }
    }
    func swapFiles(_ a: Int, _ b: Int) {
        record(HistoryStep(name: "文稿排序", swap: (files[a].id, files[b].id)))
        files.swapAt(a, b)
    }
    func forget(_ id: UUID, removing: Bool = true) {
        for list in [\Studio.past, \Studio.future] {
            // Snapshots cover every document. Walk in undo/redo order, pruning only
            // the departing document and changes which now have no effect.
            var current = design
            if removing { current.items[id] = nil }
            var kept = [HistoryStep]()
            for var step in self[keyPath: list].reversed() {
                if step.file?.id == id { continue }
                if removing, step.swap?.0 == id || step.swap?.1 == id { continue }
                if removing, var snapshot = step.snapshot {
                    snapshot.items[id] = nil
                    if snapshot == current && step.file == nil && step.swap == nil { continue }
                    step.snapshot = snapshot
                    current = snapshot
                }
                kept.append(step)
            }
            self[keyPath: list] = kept.reversed()
        }
    }
    func travel(redo: Bool) {
        guard !tools, busy.isEmpty, let step = redo ? future.last : past.last else { return }
        var reverse = HistoryStep(name: step.name)
        restoring = true
        defer {
            restoring = false
            saveSession()
        }
        if let file = step.file {
            guard let i = files.firstIndex(where: { $0.id == file.id }) else { return }
            do { try file.check() } catch {
                notice = error.localizedDescription
                return
            }
            reverse.file = files[i]
            reverse.page = selected == file.id ? number : 0
            files[i] = file
            selected = file.id
            page = step.page
            go(number)
        }
        if let pair = step.swap, let a = files.firstIndex(where: { $0.id == pair.0 }),
            let b = files.firstIndex(where: { $0.id == pair.1 })
        {
            reverse.swap = pair
            files.swapAt(a, b)
        }
        if let settings = step.snapshot {
            reverse.snapshot = design
            design = settings
        }
        result = nil
        if redo {
            future.removeLast()
            past.append(reverse)
        } else {
            past.removeLast()
            future.append(reverse)
        }
    }
    func apply(_ next: Source, named name: String, reset: Bool = false) {
        guard let i = files.firstIndex(where: { $0.id == next.id }) else { return }
        let oldPage = number
        record(HistoryStep(name: name, file: files[i], snapshot: reset ? design : nil, page: oldPage))
        files[i] = next
        selected = next.id
        page = min(oldPage, next.pages.count - 1)
        go(page)
        if reset {
            restoring = true
            recipe = Recipe()
            restoring = false
            saveSession()
        }
        result = nil
    }
    func bakeMargins() {
        guard let file = current, files.count == 1, busy.isEmpty, !tools else { return }
        busy = "正在应用页面设置…"
        let settings = recipe
        task = Task {
            defer { finish() }
            do {
                let next = try await Task.detached {
                    let rule = try settings.compile()
                    let boxes = try file.pages.enumerated().map { i, p in
                        if let error = rule.validate(p, i + 1) { throw Problem(error) }
                        return p.box(rule.margins(p, i + 1))
                    }
                    guard boxes.contains(where: { !$0.isEmpty }) else { throw Problem("没有页面需要调整") }
                    let dir = try RevisionFolder()
                    _ = try Job(files: [file], name: file.name).write(
                        to: dir.url.appendingPathComponent(file.url.lastPathComponent), rule: rule)
                    return try file.revision(dir)
                }.value
                if !Task.isCancelled { apply(next, named: "页面设置", reset: true) }
            } catch { notice = error.localizedDescription }
        }
    }
    func confirmDiscard(_ message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "未导出的调整、工作副本和编辑历史仅在本次会话有效。需要保留的修改请先导出。"
        alert.addButton(withTitle: "返回")
        alert.addButton(withTitle: "放弃修改")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
