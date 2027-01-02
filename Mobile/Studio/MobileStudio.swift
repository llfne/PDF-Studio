import SwiftUI
import PDFKit
import Vision
import PencilKit

struct ProjectRecord: Identifiable {
    let id: URL
    let title: String
    let count: Int
    let date: Date
    let isPinned: Bool

    static func normalizedTitle(_ raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
        guard !title.isEmpty, title.count <= 80,
              title != ".", title != "..", title.rangeOfCharacter(from: forbidden) == nil else { return nil }
        return title
    }
}

private struct Manifest: Codable {
    struct Item: Codable {
        let folder: UUID
        let filename: String
        let number: Int
        let rotation: Int
        let ink: Data?
        let bookmark: String?
    }
    var pages: [Item]
    var recipe: Recipe
    var index: Int
    var title: String?
    var isPinned: Bool?

    func write(to directory: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: directory.appendingPathComponent("project.json"), options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

// Only decode the fields needed for the library. In particular, do not
// unarchive every project's page-sized pencil drawings on app launch.
private struct LibrarySummary: Decodable {
    struct Item: Decodable { let filename: String }
    let pages: [Item]
    let title: String?
    let isPinned: Bool?
}

enum Panel: Identifiable {
    case result(URL), saveCopy(ExportFile), text(String), info, tools, delivery, bookmarks, redact, notebook
    var id: Int {
        switch self {case .result: return 1; case .text: return 2; case .info: return 3
        case .tools: return 4; case .delivery: return 5; case .bookmarks: return 6; case .redact: return 7; case .saveCopy: return 8; case .notebook: return 9
        }
    }
}

@MainActor final class MobileStudio: ObservableObject {
    @Published private(set) var pages: [MobilePage] = []
    @Published private(set) var recipe = Recipe()
    @Published private(set) var projects = [ProjectRecord]()
    @Published var index = 0
    @Published var busy = ""
    @Published var fraction: Double?
    @Published var cancelOperation: (() -> Void)?
    func updateProgress(_ progress: Double, message: String) {
        guard !busy.isEmpty else { return }
        fraction = min(1, max(0, progress))
        busy = message
    }
    @Published var error: String?
    @Published private(set) var protectedName: String?
    private var permission: CheckedContinuation<String?, Never>?

    private func requestOwnerPassword(for name: String) async -> String? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { reply in
            permission = reply
            protectedName = name
        }
    }

    func answerPassword(_ password: String?) {
        let reply = permission
        permission = nil
        protectedName = nil
        reply?.resume(returning: password)
    }

    /// Progress and cancellation belong to one job only. Main-actor updates
    /// queued by a previous copy must never overwrite a later export or open.
    private var operationToken: UUID?

    private func beginOperation(_ message: String) -> (id: UUID, progress: LargeImport.Progress) {
        let id = UUID()
        operationToken = id
        fraction = nil
        busy = message
        let report: LargeImport.Progress = { [weak self] value, description in
            Task { @MainActor [weak self] in
                guard let self, self.operationToken == id, value >= (self.fraction ?? 0) else { return }
                self.updateProgress(value, message: description)
            }
        }
        return (id, report)
    }

    private func allowCancelling<T>(_ job: Task<T, Error>, id: UUID) {
        cancelOperation = { [weak self] in
            guard let self, self.operationToken == id else { return }
            self.operationToken = nil
            self.cancelOperation = nil
            self.busy = "正在取消…"
            job.cancel()
            self.answerPassword(nil)
        }
    }

    private func finishOperation() {
        operationToken = nil
        cancelOperation = nil
        fraction = nil
        busy = ""
    }

    // Keep only the encrypted input on disk. Reopening a project asks again.
    nonisolated private func readDocument(_ url: URL, progress: (Double) -> Void) async throws -> [MobilePage] {
        try Task.checkCancellation()
        do { return try MobileEngine.importFile(url, progress: progress) }
        catch is MobileEngine.NeedsOwnerPassword {
            guard let password = await requestOwnerPassword(for: url.lastPathComponent) else { throw CancellationError() }
            try Task.checkCancellation()
            return try MobileEngine.importFile(url, ownerPassword: password, progress: progress)
        }
    }

    @Published var panel: Panel?
    @Published var files = false
    @Published var camera = false
    @Published var handwriting = false
    @Published var photos = false
    @Published var adding = false
    @Published var toast = ""
    var hasInk: Bool { pages.contains { $0.ink != nil } }
    var current: MobilePage? { pages.indices.contains(index) ? pages[index] : nil }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    private struct Snapshot {
        let pages: [MobilePage]
        let recipe: Recipe
        let index: Int
    }
    private var snapshot: Snapshot { Snapshot(pages:pages, recipe:recipe, index:index) }
    private var past = [Snapshot]()
    private var future = [Snapshot]()
    private var project: URL?
    private var savedTitle: String?
    private var savedPin = false
    var projectTitle: String { savedTitle ?? pages.first?.name ?? "页边屿" }
    private let library: URL

    init(folder: URL? = nil) {
        library = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Documents",isDirectory:true)
        PendingFiles.recover(library: library, temporary: FileManager.default.temporaryDirectory)
        refresh()
    }

    private func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys:nil)) ?? []
        projects = urls.compactMap { dir in
            let url = dir.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let doc = try? JSONDecoder().decode(LibrarySummary.self, from: data),
                  let first = doc.pages.first else { return nil }
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return ProjectRecord(id: dir, title: doc.title ?? (first.filename as NSString).deletingPathExtension,
                                 count: doc.pages.count, date: date, isPinned: doc.isPinned ?? false)
        }.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.date == $1.date ? $0.id.path < $1.id.path : $0.date > $1.date
        }
    }

    private func unusedTitle(_ base: String) -> String {
        let names = Set(projects.map(\.title))
        guard names.contains(base) else { return base }
        var n = 2
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    private func update(_ entry: ProjectRecord, change: (inout Manifest) -> Void) {
        guard busy.isEmpty, project == nil, projects.contains(where: { $0.id == entry.id }) else { return }
        do {
            let data = try Data(contentsOf: entry.id.appendingPathComponent("project.json"))
            var manifest = try JSONDecoder().decode(Manifest.self, from: data)
            change(&manifest)
            try manifest.write(to: entry.id)
            refresh()
        } catch { self.error = "无法更新文稿，请检查本机储存空间。" + error.localizedDescription }
    }

    func rename(_ entry: ProjectRecord, to raw: String) {
        guard let name = ProjectRecord.normalizedTitle(raw) else {
            error = "请输入有效的文稿名称，最多 80 个字符，不能包含斜杠、冒号或换行。"
            return
        }
        update(entry) { $0.title = name }
    }

    func togglePin(_ entry: ProjectRecord) {
        update(entry) { $0.isPinned = !($0.isPinned ?? false) }
    }

    func delete(_ entry: ProjectRecord) {
        guard busy.isEmpty, projects.contains(where: { $0.id == entry.id }), project != entry.id else { return }
        do { try FileManager.default.removeItem(at: entry.id); refresh() }
        catch { self.error = error.localizedDescription }
    }

    private func persist() throws {
        guard let project, !pages.isEmpty else { return }
        let items = try pages.map { page -> Manifest.Item in
            let file = page.sourceURL
            guard let dir = UUID(uuidString:file.deletingLastPathComponent().lastPathComponent) else { throw Problem("无法定位原稿副本") }
            return .init(folder:dir,filename:file.lastPathComponent,number:page.number,rotation:page.rotation,ink:page.ink,bookmark:page.bookmark)
        }
        try Manifest(pages: items, recipe: recipe, index: index, title: projectTitle, isPinned: savedPin)
            .write(to: project)
    }

    func save() {
        do { try persist() } catch { self.error = "无法保存工作区，请先导出副本。"+error.localizedDescription }
    }

    // Opening from Files must never append a new source to a private document.
    // Appending is explicit via the editor's Add command.
    func openExternal(_ url: URL) {
        guard url.isFileURL, busy.isEmpty, panel == nil, !handwriting, !files, !photos, !camera else {
            error = "请先完成当前操作，再重新打开文件。"
            return
        }
        if !pages.isEmpty { home() }
        guard pages.isEmpty else { return }
        load([url])
    }

    func open(_ item: ProjectRecord) {
        guard busy.isEmpty, pages.isEmpty else { return }
        let operation = beginOperation("正在打开文稿…")
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let data = try Data(contentsOf: item.id.appendingPathComponent("project.json"), options: .mappedIfSafe)
            let doc = try JSONDecoder().decode(Manifest.self, from: data)
            guard !doc.pages.isEmpty else { throw Problem("本机文稿缺少页面") }
            let count = Set(doc.pages.map(\.folder)).count
            var sources = [URL:[MobilePage]]()
            var loaded = [MobilePage]()
            loaded.reserveCapacity(doc.pages.count)
            for record in doc.pages {
                try Task.checkCancellation()
                let url = item.id.appendingPathComponent(record.folder.uuidString).appendingPathComponent(record.filename)
                guard record.filename == url.lastPathComponent else { throw Problem("文稿路径无效") }
                if sources[url] == nil {
                    let index = sources.count
                    let pages = try await self.readDocument(url) { value in
                        if doc.pages.count >= 64 {
                            operation.progress((Double(index) + value) / Double(count), "正在打开文稿…")
                        }
                    }
                    sources[url] = pages
                }
                guard let pages = sources[url], (1...pages.count).contains(record.number) else { throw Problem("工作副本缺页") }
                var page = pages[record.number - 1]
                page.id = UUID()
                page.rotation = record.rotation
                page.ink = record.ink
                page.bookmark = record.bookmark
                loaded.append(page)
            }
            _ = try doc.recipe.compile()
            return (loaded, doc.recipe, doc.index, doc.title, doc.isPinned)
        }
        allowCancelling(work, id: operation.id)
        Task {
            defer { finishOperation() }
            do {
                let restored = try await work.value
                guard operationToken == operation.id else { return }
                project = item.id
                savedTitle = restored.3 ?? restored.0.first?.name
                savedPin = restored.4 ?? false
                recipe = restored.1
                index = min(max(restored.2, 0), max(0, restored.0.count - 1))
                pages = restored.0
            } catch is CancellationError {} catch {
                if operationToken == operation.id { self.error = error.localizedDescription }
            }
        }
    }

    func home() {
        guard busy.isEmpty else {return}
        do {try persist()} catch {self.error=error.localizedDescription; return}
        releaseProject()
    }

    private func releaseProject() {
        // Only reclaim discarded inputs once the manifest is durable and undo
        // history is about to be cleared. Never touch the original document.
        if let project, let folders = try? FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: nil) {
            let retained = Set(pages.map { $0.sourceURL.deletingLastPathComponent().lastPathComponent })
            for dir in folders where UUID(uuidString: dir.lastPathComponent) != nil && !retained.contains(dir.lastPathComponent) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        savedTitle = nil
        savedPin = false
        project=nil;past=[];future=[];pages=[];index=0;recipe=Recipe();refresh()
    }

    // Do not dismiss the result or replace the active document until both the
    // new source and its project manifest have been durably written.
    func adoptCopy(_ url: URL) async throws {
        guard busy.isEmpty else { throw Problem("请先完成当前操作。") }
        try persist()
        let operation = beginOperation("正在保存副本…")
        defer { finishOperation() }
        let dir = library.appendingPathComponent(UUID().uuidString)
        let source = UUID()
        let title = unusedTitle(url.deletingPathExtension().lastPathComponent)
        do {
            let work = Task.detached(priority: .userInitiated) {
                let input = dir.appendingPathComponent(source.uuidString)
                let marker = try PendingFiles.start(dir, inputs: [input])
                defer { PendingFiles.finish(marker) }
                try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
                let file = input.appendingPathComponent(url.lastPathComponent)
                let bytes = try LargeImport.copy(url, to: file, progress: { done, total in
                    if total >= LargeImport.showProgressAt {
                        operation.progress(0.75 * Double(done) / Double(total), "正在保存副本…")
                    }
                })
                let pages = try MobileEngine.importFile(file, progress: { value in
                    if bytes >= LargeImport.showProgressAt {
                        operation.progress(0.75 + value * 0.25, "正在核对副本…")
                    }
                })
                let records = try pages.map { page in
                    try Task.checkCancellation()
                    return Manifest.Item(folder: source, filename: file.lastPathComponent, number: page.number,
                                         rotation: 0, ink: nil, bookmark: page.bookmark)
                }
                try Manifest(pages: records, recipe: Recipe(), index: 0, title: title, isPinned: false).write(to: dir)
                return pages
            }
            allowCancelling(work, id: operation.id)
            let imported = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                 onCancel: { work.cancel() })
            try Task.checkCancellation()
            guard operationToken == operation.id else { throw CancellationError() }
            releaseProject()
            project = dir
            savedTitle = title
            pages = imported
            panel = nil
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    func makeNotebook(_ settings: Notebook) {
        guard busy.isEmpty else { return }
        panel = nil
        busy = "正在准备笔记纸…"
        let dir = project ?? library.appendingPathComponent(UUID().uuidString)
        let source = dir.appendingPathComponent(UUID().uuidString)
        Task {
            defer { busy = "" }
            do {
                let sheets = try await Task.detached(priority: .userInitiated) {
                    try settings.makePages(in: source)
                }.value
                if pages.isEmpty {
                    guard let first = sheets.first else { throw Problem("笔记纸生成失败") }
                    project = dir
                    savedTitle = unusedTitle(first.name)
                    pages = sheets
                    index = 0
                    save()
                } else {
                    let at = index + 1
                    var updated = pages
                    updated.insert(contentsOf: sheets, at: at)
                    edit(updated, focus: at, settings: recipe)
                    if !pages.contains(where: { $0.sourceURL == sheets.first?.sourceURL }) {
                        try? FileManager.default.removeItem(at: source)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: source)
                self.error = error.localizedDescription
            }
        }
    }

    func addFiles() { adding=true }
    func sample() {
        guard let url=Bundle.main.url(forResource:"山海手记",withExtension:"pdf") else {error="未找到示例文稿";return}
        load([url],sample:true)
    }

    // Copy once while access is granted. Never write to a Files provider or rely
    // on the temporary URL after returning to the editor.
    nonisolated private func stage(_ url: URL, in dir: URL, progress: @escaping LargeImport.Progress) async throws -> [MobilePage] {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(url.lastPathComponent)
        let coordinator = NSFileCoordinator()
        let bytes: Int64 = try await withTaskCancellationHandler(operation: {
            var failure: NSError?, result: Result<Int64, Error>?
            try Task.checkCancellation()
            coordinator.coordinate(readingItemAt: url, options: [], error: &failure) { readable in
                result = Result {
                    try LargeImport.copy(readable, to: target, progress: { done, total in
                        if total >= LargeImport.showProgressAt {
                            progress(0.75 * Double(done) / Double(total), "正在复制文稿…")
                        }
                    })
                }
            }
            try Task.checkCancellation()
            if let failure { throw failure }
            guard let result else { throw Problem("无法访问文稿，请先下载到本机。") }
            return try result.get()
        }, onCancel: { coordinator.cancel() })
        let ext = target.pathExtension.lowercased()
        if ["docx","pptx"].contains(ext) {
            let converted = target.deletingPathExtension().appendingPathExtension("pdf")
            if ext == "docx" { try WordImport.convert(target, to: converted) }
            else { try SlideImport.convert(target, to: converted) }
            let result = try MobileEngine.importFile(converted)
            try fm.removeItem(at: target)
            return result
        }
        if ["doc","ppt"].contains(ext) { throw Problem("旧版 Office 二进制文稿请先在 Mac 版转成 PDF，或另存为 DOCX、PPTX。") }
        return try await readDocument(target) { value in
            if bytes >= LargeImport.showProgressAt {
                progress(0.75 + 0.25 * value, "正在读取页面…")
            }
        }
    }

    func load(_ urls:[URL], sample:Bool=false, temporary:URL?=nil) {
        guard !urls.isEmpty, busy.isEmpty, panel == nil, !handwriting else { return }
        let isNew = project == nil
        let dir = project ?? library.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folders = urls.map { _ in dir.appendingPathComponent(UUID().uuidString, isDirectory: true) }
        let start = pages.count
        let settings = sample && start == 0
            ? Recipe(edges: ["0","0","80","0"], note: NotePaper(pattern: .squares, stock: .cream))
            : recipe
        let marker: URL
        do { marker = try PendingFiles.start(dir, inputs: folders) }
        catch {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            self.error = "无法准备工作副本。" + error.localizedDescription
            return
        }
        let operation = beginOperation("正在导入…")
        let work = Task.detached(priority: .userInitiated) {
            var imports = [MobilePage]()
            for (i, url) in urls.enumerated() {
                try Task.checkCancellation()
                let suffix = urls.count > 1 ? " \(i+1)/\(urls.count)" : ""
                if urls.count > 1 {
                    operation.progress(Double(i) / Double(urls.count), "正在导入" + suffix)
                }
                let batch = try await self.stage(url, in: folders[i]) { value, label in
                    operation.progress((Double(i) + value) / Double(urls.count), label + suffix)
                }
                // Validate inherited crops before changing the document or undo history.
                for page in batch {
                    try Task.checkCancellation()
                    _ = try MobileEngine.size(page, recipe: settings, index: start + imports.count)
                    imports.append(page)
                }
            }
            guard !imports.isEmpty else { throw Problem("文稿没有可导入的页面") }
            return imports
        }
        allowCancelling(work, id: operation.id)
        Task {
            defer {
                PendingFiles.finish(marker)
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                finishOperation()
            }
            do {
                let added = try await work.value
                guard operationToken == operation.id else { throw CancellationError() }
                let old = snapshot
                let oldTitle = savedTitle
                if start == 0 { savedTitle = unusedTitle(added[0].name) }
                project = dir
                recipe = settings
                pages += added
                index = start
                do {
                    try persist()
                } catch {
                    pages = old.pages
                    recipe = old.recipe
                    index = old.index
                    savedTitle = oldTitle
                    if isNew { project = nil }
                    throw error
                }
                if start > 0 { record(old) }
                if urls.contains(where: { ["docx","pptx"].contains($0.pathExtension.lowercased()) }) {
                    inform("已转成 PDF，请核对分页、字体和图表")
                }
            } catch {
                let obsolete = isNew ? [dir] : folders
                await Task.detached {
                    for folder in obsolete { try? FileManager.default.removeItem(at: folder) }
                }.value
                if !(error is CancellationError), operationToken == operation.id {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func inform(_ message:String) {
        toast=message
        Task {
            try? await Task.sleep(nanoseconds:3_000_000_000)
            if toast == message {toast=""}
        }
    }

    private func record(_ before: Snapshot? = nil) {
        past.append(before ?? snapshot);future=[]
        if past.count>24 {past.removeFirst()}
    }
    private func restore(_ state:Snapshot) {
        pages=state.pages;index=state.index;recipe=state.recipe;save()
    }
    func undo() { if let prev=past.popLast(){future.append(snapshot);restore(prev)} }
    func redo() { if let next=future.popLast(){past.append(snapshot);restore(next)} }
    private func edit(_ updated:[MobilePage],focus:Int,settings:Recipe) {
        do {
            _ = try settings.compile()
            let old=Dictionary(uniqueKeysWithValues:pages.enumerated().map{($1.id,$0)})
            for (i,page) in updated.enumerated() {
                let size=try MobileEngine.size(page,recipe:settings,index:i)
                if page.ink != nil, let j=old[page.id] {
                    var sameStock=settings
                    sameStock.note=recipe.note
                    guard sameStock==recipe, page.rotation==pages[j].rotation,
                          (i==j || (!recipe.mirror && recipe.scope == .all)),
                          try MobileEngine.size(pages[j],recipe:recipe,index:j)==size
                    else {throw Problem("请先清除相关页的手写，或导出后重新导入，以免笔迹错位。")}
                }
            }
            record(); pages=updated;recipe=settings;index=focus;save()
        }catch{self.error=error.localizedDescription}
    }
    func setRecipe(_ settings:Recipe) { if settings != recipe { edit(pages,focus:index,settings:settings) } }
    func rotate(_ i:Int) {
        guard pages.indices.contains(i) else{return}
        var update=pages;update[i].rotation=(update[i].rotation+90)%360;edit(update,focus:i,settings:recipe)
    }
    func duplicate(_ i:Int) {
        guard pages.indices.contains(i) else{return}
        if pages[i].ink != nil && (recipe.mirror || recipe.scope != .all) {
            error = "奇偶页或指定页的布局可能不同。请先清除本页手写，或导出后重新导入，再复制页面。"
            return
        }
        var update=pages, copy=pages[i];copy.id=UUID()
        update.insert(copy,at:i+1);edit(update,focus:i+1,settings:recipe)
    }
    func remove(_ i:Int) {
        guard pages.count>1,pages.indices.contains(i) else{return}
        var update=pages;update.remove(at:i)
        edit(update,focus:update.firstIndex(where:{$0.id==current?.id}) ?? min(i,update.count-1),settings:recipe)
    }
    func move(from:IndexSet,to:Int) {
        guard from.allSatisfy(pages.indices.contains), (0...pages.count).contains(to) else{return}
        var update=pages;update.move(fromOffsets:from,toOffset:to)
        edit(update,focus:update.firstIndex(where:{$0.id==current?.id}) ?? 0,settings:recipe)
    }
    func setBookmark(_ i: Int, title: String) {
        guard pages.indices.contains(i) else { return }
        let text = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        let label = text.isEmpty ? nil : text
        guard pages[i].bookmark != label else { return }
        record()
        pages[i].bookmark = label
        save()
    }
    func draw() { if current != nil { handwriting = true } }
    @discardableResult func applyInk(_ ink: Data?) -> Bool {
        guard let page = current else { return false }
        guard page.ink != ink else { return true }
        let before = snapshot
        pages[index].ink = ink
        do {
            try persist()
            record(before)
            return true
        } catch {
            pages[index].ink = page.ink
            self.error = "笔迹尚未保存，请检查可用空间后重试。" + error.localizedDescription
            return false
        }
    }
    func export(_ indices:[Int]?=nil, saveToFiles: Bool = false) {
        guard !pages.isEmpty, busy.isEmpty else { return }
        let snapshot=self.snapshot, selected=indices ?? Array(pages.indices)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url=folder.appendingPathComponent(FileOutput.stem(projectTitle)+"-笔记版.pdf")
        let operation = beginOperation("正在生成 PDF…")
        let work = Task.detached(priority: .userInitiated) {
            let marker = try PendingFiles.start(folder)
            defer { PendingFiles.finish(marker) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try MobileEngine.export(snapshot.pages, recipe: snapshot.recipe, indices: selected, to: url) {
                operation.progress($0, "正在生成 PDF · 共 \(selected.count) 页")
            }
        }
        allowCancelling(work, id: operation.id)
        Task {
            defer { finishOperation() }
            do {
                try await work.value
                guard operationToken == operation.id else { throw CancellationError() }
                panel = saveToFiles ? .saveCopy(ExportFile(url)) : .result(url)
            } catch {
                FileOutput.discard(url)
                if !(error is CancellationError), operationToken == operation.id {
                    self.error = error.localizedDescription
                }
            }
        }
    }
    func recognize() { processPage(ocr:true) }
    func copyPage() { processPage(ocr:false) }
    private func processPage(ocr:Bool) {
        guard let page=current,busy.isEmpty else{return}
        let number=index, settings=recipe
        busy=ocr ? "正在本机识别…" : "正在生成图片…"
        Task {
            defer {busy=""}
            do {
                let image=try await Task.detached(priority:.userInitiated) {
                    try MobileEngine.preview(page,recipe:settings,index:number,maxPixel:2400)
                }.value
                if !ocr {
                    UIPasteboard.general.image=image
                    inform("本页图片已复制")
                    return
                }
                let text=try await Task.detached(priority:.userInitiated) {
                    guard let raw=image.cgImage else {throw Problem("无法读取图像")}
                    let request=VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["zh-Hans","en-US"]
                    try VNImageRequestHandler(cgImage:raw).perform([request])
                    return request.results?.compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n") ?? ""
                }.value
                if text.isEmpty { self.error="本页未识别到文字" } else {panel = .text(text)}
            }catch{self.error=error.localizedDescription}
        }
    }
}
