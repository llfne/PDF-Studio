import SwiftUI
import UniformTypeIdentifiers

struct Response: Decodable {
    var pages: [PageSpec]?
    var encrypted, restricted, signedForm, warning: Bool?
    var details: DocumentDetails?
    var streamData: Data?
    var objects: [ObjectInfo]?
    var error: String?
    var settings: [LegacyPage]?
    var faces: [String]?
    var message: String?
    var changedImages, keptImages: Int?
}
struct Source: Identifiable {
    // Reopening a changed path keeps its design ID but must invalidate every content cache.
    let contentID = UUID()
    var id = UUID()
    let url: URL, password: String, pages: [PageSpec], encrypted: Bool, signed: Bool, warning: Bool
    let stamp: FileStamp?
    var details = DocumentDetails()
    var importFolder: RevisionFolder?
    var importStamp: FileStamp?
    var origin: URL?
    var folder: RevisionFolder?
    var ancestry: [PageOrigin]?
    var original: URL { origin ?? url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var input: [String: String] { ["path": url.path, "password": password] }
    func check() throws {
        guard try FileStamp(url) == stamp
        else { throw Problem("原文件已改变，请重新导入「\(name)」") }
    }
}
enum Engine {
    static func call(_ request: [String: Any]) throws -> Response {
        guard let engine = Bundle.main.url(forAuxiliaryExecutable: "PDFEngine") else {
            throw Problem("未找到内置 PDF 引擎")
        }
        let p = Process()
        let input = Pipe()
        let output = Pipe()
        p.executableURL = engine
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        let data = try JSONSerialization.data(withJSONObject: request)
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, let response = try? JSONDecoder().decode(Response.self, from: result)
        else { throw Problem("PDF 引擎无法处理此文件，请检查文件是否完整") }
        return response
    }
    static func read(_ url: URL, _ password: String) throws -> Response {
        try call(["inputs": [["path": url.path, "password": password]]])
    }
}
enum SplitMode { case fixed, ranges, chapters }
func chapterGroups(_ file: Source, depth: Int) throws -> [Range<Int>] {
    guard !file.details.outlineFailed else { throw Problem("原件的书签解析失败") }
    let starts = Set(
        file.details.marks.filter {
            $0.level < depth && $0.page > 0 && $0.page <= file.pages.count
        }.map { $0.page - 1 })
    guard !starts.isEmpty else { throw Problem("所选层级没有指向文稿内页面的书签") }
    let cuts = starts.union([0, file.pages.count]).sorted()
    return zip(cuts, cuts.dropFirst()).map { $0..<$1 }
}
enum Mode: String, CaseIterable {
    case separate = "分别导出"
    case merge = "合并"
    case split = "拆分"
}
struct Job {
    var files: [Source]
    var range: Range<Int>?
    var name: String
    var chapters = false
    var chapterNames = [UUID: String]()
    var chapterStyle = 1
    var rules = [UUID: Rule]()
    var policy = Preferences()
    func write(to target: URL, rule: Rule) throws -> Bool {
        var sheets = [(PageSpec, Margins)]()
        var notes = [NotePaper?]()
        var boxes = [[Double]]()
        var inputs = [[String: String]]()
        for source in files {
            try source.check()
            let rule = rules[source.id] ?? rule
            var input = source.input
            if let range { input["range"] = "\(range.lowerBound+1)-\(range.upperBound)" }
            inputs.append(input)
            for i in range ?? source.pages.indices {
                let page = source.pages[i]
                let margins = rule.margins(page, i + 1)
                notes.append(rule.note)
                sheets.append((page, margins))
                boxes.append(page.box(margins))
            }
        }
        if !policy.stripping, files.count == 1, range == nil, files[0].folder != nil,
            boxes.allSatisfy({ $0.isEmpty })
        {
            // Preserve the exact verified bytes, especially for target-size compression.
            let tmp = target.deletingLastPathComponent().appendingPathComponent(".studio-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: tmp) }
            try FileManager.default.copyItem(at: files[0].url, to: tmp)
            try files[0].check()
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: tmp, to: target)
            return files[0].warning
        }
        let paperFolder = notes.contains(where: { $0?.active == true }) ? try RevisionFolder() : nil
        defer { withExtendedLifetime(paperFolder) {} }
        var options = [String: Any]()
        if let paperFolder { options = try NotePaper().layer(sheets, paperFolder, styles: notes) }
        if !policy.keepNotes { options["omitNotes"] = true }
        if !policy.keepLinks { options["omitLinks"] = true }
        if !policy.keepMarks { options["omitMarks"] = true }
        if files.count > 1 || range != nil {
            var marks = [Mark]()
            var offset = 0
            for file in files {
                let order = (range ?? file.pages.indices).map { $0 + 1 }
                if chapters {
                    marks.append(
                        Mark(
                            title: chapterNames[file.id] ?? file.name, page: offset + 1, bold: chapterStyle == 1,
                            italic: chapterStyle == 2))
                }
                marks += mappedMarks(file.details.marks, order: order, offset: offset, indent: chapters ? 1 : 0)
                offset += order.count
            }
            options["marks"] = try marks.jsonObject()
        }
        return try Engine.write(inputs: inputs, boxes: boxes, options: options, files: files, target: target)
    }
}
struct Preset: Codable, Identifiable {
    let name: String, recipe: Recipe
    var id: String { name }
}
enum ViewMode: String, CaseIterable {
    case guides = "编辑"
    case final = "成品"
    case original = "原稿"
    case compare = "对比"
}
struct Jump: Equatable {
    let id = UUID()
    let index: Int
}

@MainActor final class Studio: ObservableObject {
    static let shared = Studio()
    let isolated: Bool
    init(isolated: Bool = false) {
        self.isolated = isolated
        self.prefs = isolated ? Preferences() : Preferences.read()
    }
    var trackingSession = false
    var helpWindow: NSPanel?
    weak var mainWindow: NSWindow?
    var lastTarget: Paper?
    @Published var files = [Source]() { didSet { saveSession() } }
    @Published var selected: UUID? { didSet { saveSession() } }
    @Published var past = [HistoryStep]()
    @Published var future = [HistoryStep]()
    @Published var searching = false
    var restoring = false
    @Published var prefs: Preferences {
        didSet {
            guard !isolated else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(prefs), forKey: Preferences.key)
        }
    }
    @Published var events = [String]()
    @Published var cacheEpoch = 0
    @Published var linkage = 0
    @Published var comparePosition = 0.50
    @Published var sideBySide = false
    @Published var peeking = false
    @Published var showSize = false
    @Published var showPaper = false
    @Published var thumbnailMode = false
    @Published var showGuide = false
    @Published var helpSubject = "快速入门"
    @Published var settingsVisible = false
    var savedRevisions = Set<URL>()
    var cleanDesign = DesignState()
    private var dragStart: DesignState?
    func editingSlider(_ editing: Bool) {
        if editing {
            dragStart = design
        } else if let original = dragStart {
            dragStart = nil
            if original != design { record(HistoryStep(name: "页面设计", snapshot: original)) }
            saveSession()
        }
    }
    var recipe: Recipe {
        get { design.value(current?.id) }
        set {
            if design.independent, let id = current?.id {
                design.items[id] = newValue
            } else {
                design.common = newValue
            }
        }
    }
    @Published var design = DesignState() {
        didSet {
            if dragStart == nil { saveSession() }
            if dragStart == nil && oldValue != design && !files.isEmpty {
                record(HistoryStep(name: "页面设置", snapshot: oldValue))
            }
        }
    }
    @Published var mode = Mode.separate { didSet { saveSession() } }
    @Published var split = "1" { didSet { saveSession() } }
    @Published var chapters = true
    @Published var chapterStyle = 1
    @Published var chapterNames = [UUID: String]()
    var startTool = ""
    @Published var tools = false
    @Published var splitMode = SplitMode.fixed { didSet { saveSession() } }
    @Published var chapterDepth = 1
    @Published var splitTitle = false
    @Published var sections = "" { didSet { saveSession() } }
    @Published var page = 0 { didSet { saveSession() } }
    @Published var jump = Jump(index: 0)
    @Published var zoom = 1.0
    @Published var fitWidth = false
    @Published var viewMode = ViewMode.guides
    @Published var busy = ""
    @Published var notice = ""
    @Published var result: URL?
    @Published var presets: [Preset] =
        ((try? JSONDecoder().decode([Preset].self, from: UserDefaults.standard.data(forKey: "recipes") ?? Data()))
        ?? []).filter { (try? $0.recipe.compile()) != nil }
    {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "recipes") }
    }
    var task: Task<Void, Never>?
    var pending = [URL]()
    var current: Source? { files.first { $0.id == selected } ?? files.first }
    var number: Int { min(max(0, page), max(0, (current?.pages.count ?? 1) - 1)) }
    var spec: PageSpec? { current?.pages[number] }
    var count: Int { files.reduce(0) { $0 + $1.pages.count } }
    var rule: Rule? { try? recipe.compile() }
    func select(_ file: Source?) {
        if dragStart != nil { editingSlider(false) }
        selected = file?.id
        page = 0
        jump = Jump(index: 0)
    }
    func remove(_ file: Source) {
        if !isolated && prefs.confirm
            && (file.folder != nil || (files.count == 1 && hasPending) || design.items[file.id] != nil)
            && !confirmDiscard("从列表移除这份工作副本？")
        {
            return
        }
        forget(file.id)
        cleanDesign.items[file.id] = nil
        chapterNames[file.id] = nil
        files.removeAll { $0.id == file.id }
        if files.isEmpty {
            past = []
            future = []
            searching = false
            configure()
            mode = .separate
            zoom = 1
            fitWidth = prefs.widthFit
            viewMode = .guides
        }
        if design.items[file.id] != nil {
            restoring = true
            design.items[file.id] = nil
            restoring = false
        }
        if file.id == selected { select(files.first) }
        if files.count < 2 && mode == .merge { mode = .separate }
    }
    func go(_ index: Int) { jump = Jump(index: min(max(index, 0), (current?.pages.count ?? 1) - 1)) }
    func open() {
        guard busy.isEmpty, !tools else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .tiff, .heic, .bmp] + OfficeImport.types
        panel.allowsMultipleSelection = true
        panel.prompt = "导入"
        if panel.runModal() == .OK { load(panel.urls) }
    }
    func prompt(_ title: String, _ detail: String, secret: Bool = false) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        let field: NSTextField = secret ? NSSecureTextField() : NSTextField()
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 25)
        a.accessoryView = field
        a.window.initialFirstResponder = field
        a.addButton(withTitle: secret ? "解锁" : "保存")
        a.addButton(withTitle: "取消")
        return a.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
    func savePreset() {
        guard let name = prompt("保存页面预设", "包含四边、单位、页码和镜像设置。同名预设会更新。")?.trimmingCharacters(in: .whitespaces),
            !name.isEmpty
        else { return }
        presets.removeAll { $0.name == name }
        presets.append(Preset(name: name, recipe: recipe))
    }
    func finish() {
        busy = ""
        task = nil
        if !pending.isEmpty && notice.isEmpty {
            let urls = pending
            pending = []
            load(urls)
        }
    }
    func selectLoaded(_ original: URL) -> Bool {
        guard let saved = files.first(where: { $0.original == original }),
            saved.folder != nil || saved.importFolder == nil || (try? FileStamp(original)) == saved.importStamp,
            (try? saved.check()) != nil
        else { return false }
        select(saved)
        return true
    }

    func importSource(_ original: URL, office: URL?, interactive: Bool) async throws {
        try Task.checkCancellation()
        let image = UTType(filenameExtension: original.pathExtension)?.conforms(to: .image) == true
        let converted = office != nil || image ? try RevisionFolder() : nil
        let importStamp = converted == nil ? nil : try FileStamp(original)
        let name = original.deletingPathExtension().lastPathComponent + ".pdf"
        let url = converted?.url.appendingPathComponent(name) ?? original
        if let office {
            busy = "正在转为 PDF · " + original.lastPathComponent
            try await OfficeImport.convert(original, using: office, to: url)
        } else if image {
            try await Task.detached(priority: .userInitiated) {
                try imagePDF([original], widthMM: 210).write(to: url, options: .withoutOverwriting)
            }.value
        }
        try Task.checkCancellation()
        if let importStamp, try FileStamp(original) != importStamp {
            throw Problem("文件在导入时已更改，请重试。")
        }
        let stamp = try FileStamp(url)
        var password = ""
        var attempt = 0
        while true {
            let pw = password
            let r = try await Task.detached(priority: .userInitiated) { try Engine.read(url, pw) }
                .value
            try Task.checkCancellation()
            if r.error == "password" || r.restricted == true {
                guard interactive else { throw Problem("文稿需要密码，请先在窗口中手动解锁，再连接窗口。") }
                let message =
                    r.restricted == true
                    ? "文档限制修改，请输入所有者密码。" : (attempt == 0 ? "此文档已加密，请输入打开密码。" : "密码不正确，请重试。")
                guard let answer = prompt(url.lastPathComponent, message, secret: true) else { break }
                password = answer
                attempt += 1
                continue
            }
            guard let pages = r.pages, !pages.isEmpty else { throw Problem(r.error ?? "没有可用页面") }
            var source = Source(
                url: url, password: password, pages: pages, encrypted: r.encrypted == true,
                signed: r.signedForm == true, warning: r.warning == true, stamp: stamp,
                details: r.details ?? DocumentDetails(), importFolder: converted,
                importStamp: importStamp, origin: converted == nil ? nil : original)
            try source.check()
            if let i = files.firstIndex(where: { $0.original == original }) {
                let previous = files[i]
                if previous.folder != nil {
                    select(previous)
                    break
                }
                forget(previous.id, removing: false)
                source.id = previous.id
                files[i] = source
            } else {
                files.append(source)
            }
            select(source)
            break
        }
    }

    func load(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let firstOpen = files.isEmpty
        if !busy.isEmpty || tools {
            pending += urls
            return
        }
        busy = "正在导入文稿"
        notice = ""
        result = nil
        task = Task {
            defer { finish() }
            var errors = [String]()
            var office: URL?
            var requestedOffice = false
            for original in urls {
                if Task.isCancelled { break }
                if selectLoaded(original) { continue }
                busy = "正在读取 \(original.lastPathComponent)"
                let isOffice = OfficeImport.accepts(original)
                if isOffice && office == nil {
                    if requestedOffice { continue }
                    requestedOffice = true
                    guard OfficeImport.installed != nil || confirmOfficeInstall() else { continue }
                    do {
                        office = try await OfficeImport.prepare { self.busy = $0 }
                    } catch is CancellationError {
                        break
                    } catch {
                        errors.append("Office 转换组件 · " + error.localizedDescription)
                        continue
                    }
                }
                do {
                    try await importSource(original, office: isOffice ? office : nil, interactive: true)
                } catch is CancellationError {
                    break
                } catch {
                    errors.append(original.lastPathComponent + " · " + error.localizedDescription)
                }
            }
            if firstOpen, !files.isEmpty, errors.isEmpty, !prefs.startTool.isEmpty, !restoring, !Task.isCancelled {
                DispatchQueue.main.async { self.openTool(self.prefs.startTool) }
            }
            if !files.isEmpty { log("已载入，工作区共 \(count) 页") }
            if !errors.isEmpty { notice = errors.joined(separator: "\n") }
        }
    }
    func plan() throws -> ([Job], Rule) {
        let common = try recipe.compile()
        var rules = [UUID: Rule]()
        var jobs = [Job]()
        for file in files {
            let r = try design.value(file.id).compile()
            rules[file.id] = r
            func validate(_ indices: Range<Int>) throws {
                for i in indices {
                    if let msg = r.validate(file.pages[i], i + 1) { throw Problem(file.name + " · " + msg) }
                }
            }
            if mode != .split { try validate(file.pages.indices) }
            if r.scope == .range && !r.selection.contains(where: { $0.lowerBound <= file.pages.count }) {
                throw Problem("「\(file.name)」中没有符合条件的页码")
            }
            if mode == .split {
                let parts: [Range<Int>]
                do {
                    switch splitMode {
                    case .chapters: parts = try chapterGroups(file, depth: chapterDepth)
                    case .ranges: parts = try splitGroups(sections, count: file.pages.count, custom: true)
                    case .fixed: parts = try splitGroups(split, count: file.pages.count, custom: false)
                    }
                } catch { throw Problem(file.name + " · " + error.localizedDescription) }
                for part in parts {
                    try validate(part)
                    let start = part.lowerBound
                    let end = part.upperBound
                    let suffix =
                        String(format: "%04d", start + 1)
                        + (end == start + 1 ? "" : "-" + String(format: "%04d", end))
                    let name = file.name + "_" + suffix
                    jobs.append(
                        Job(
                            files: [file], range: start..<end, name: name, chapters: splitTitle,
                            chapterNames: [file.id: name]))
                }
            } else if mode == .separate {
                jobs.append(Job(files: [file], name: prefs.outputName(file.name)))
            }
        }
        if mode == .merge {
            guard files.count > 1 else { throw Problem("请至少导入两份 PDF 再合并") }
            jobs = [
                Job(
                    files: files, name: "合并文档", chapters: chapters, chapterNames: chapterNames,
                    chapterStyle: chapterStyle)
            ]
        }
        for i in jobs.indices {
            jobs[i].rules = rules
            jobs[i].policy = prefs
        }
        return (jobs, common)
    }
    func export() {
        guard busy.isEmpty, !tools, !files.isEmpty else { return }
        do {
            let (jobs, rule) = try plan()
            busy = "检查页面和导出选项…"
            result = nil
            let snapshot = design
            task = Task {
                let worker = Task.detached(priority: .userInitiated) { try Job.inspect(jobs) }
                do {
                    let risks = try await withTaskCancellationHandler(
                        operation: { try await worker.value }, onCancel: { worker.cancel() })
                    try Task.checkCancellation()
                    guard snapshot == design else { throw Problem("页面参数已更新，请重新导出") }
                    busy = ""
                    task = nil
                    try chooseTargets(jobs, rule, risks)
                } catch {
                    if !Task.isCancelled { notice = error.localizedDescription }
                    finish()
                }
            }
        } catch {
            notice = error.localizedDescription
            result = nil
        }
    }
    func chooseTargets(_ jobs: [Job], _ rule: Rule, _ risks: [String]) throws {
        defer { if busy.isEmpty { finish() } }
        var cautions = risks
        if files.contains(where: { $0.signed }) { cautions.append("文件可能含数字签名。导出的副本将无法保留原签名的有效性。") }
        if mode == .merge && files.contains(where: { $0.encrypted }) { cautions.append("合并后的新文件不会加密。") }
        if mode != .separate && files.contains(where: { $0.details.outlineFailed }) {
            cautions.append("有文档的书签解析失败，无法完整保留。")
        }
        if jobs.count > 50 { cautions.append("这次会生成 \(jobs.count) 份 PDF。") }
        if !cautions.isEmpty {
            let a = NSAlert()
            a.messageText = "确认导出"
            a.informativeText = cautions.joined(separator: "\n")
            a.addButton(withTitle: "继续导出")
            a.addButton(withTitle: "取消")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        let directory =
            prefs.destination.isEmpty ? nil : URL(fileURLWithPath: prefs.destination, isDirectory: true)
        var targets = [URL]()
        if jobs.count == 1 {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.directoryURL = directory
            panel.nameFieldStringValue = jobs[0].name + ".pdf"
            panel.prompt = "导出"
            panel.message = "请使用新的文件名，原文件和已有文件都会保留。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard !FileManager.default.fileExists(atPath: url.path),
                !files.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL })
            else { throw Problem("文件已存在，请换一个文件名") }
            targets = [url]
        } else {
            let panel = NSOpenPanel()
            panel.directoryURL = directory
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "导出 \(jobs.count) 份"
            panel.message = prefs.collision == 0 ? "选择目标文件夹，同名文件自动编号。" : "重名时停止，保留全部原文件。"
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            var used = Set<String>()
            for job in jobs {
                var url = folder.appendingPathComponent(job.name + ".pdf")
                var n = 2
                while used.contains(url.path.lowercased()) || FileManager.default.fileExists(atPath: url.path) {
                    if prefs.collision == 1 { throw Problem("存在同名文件，请换一个目录或修改命名方式") }
                    url = folder.appendingPathComponent("\(job.name) (\(n)).pdf")
                    n += 1
                }
                used.insert(url.path.lowercased())
                targets.append(url)
            }
        }
        busy = "准备导出"
        notice = ""
        result = nil
        task = Task {
            defer { finish() }
            var done = 0
            var warnings = 0
            var errors = [String]()
            let limit = prefs.economical ? 1 : prefs.parallel
            let paths = targets
            var submitted = 0
            let total = jobs.reduce(0) { $0 + ($1.range?.count ?? $1.files.reduce(0) { $0 + $1.pages.count }) }
            busy = "正在导出 \(jobs.count) 份文稿 · \(total) 页"
            await withTaskGroup(of: (Int, Bool, String?).self) { group in
                while submitted < jobs.count || !group.isEmpty {
                    while !Task.isCancelled && submitted < jobs.count && submitted - done - errors.count < limit {
                        let i = submitted
                        submitted += 1
                        group.addTask {
                            do {
                                try Task.checkCancellation()
                                return (i, try jobs[i].write(to: paths[i], rule: rule), nil)
                            } catch { return (i, false, error.localizedDescription) }
                        }
                    }
                    guard let (i, warning, failure) = await group.next() else { break }
                    if let failure {
                        errors.append(jobs[i].name + " · " + failure)
                    } else {
                        done += 1
                        if warning { warnings += 1 }
                        result = paths[i]
                    }
                    busy = "已处理 \(done+errors.count) / \(jobs.count) 份 · 共 \(total) 页"
                }
            }
            if !Task.isCancelled && done == jobs.count {
                if mode != .split { logExport(done) }
                result = paths.last
                if let result {
                    if prefs.postExport == 1 { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                    if prefs.postExport == 2 { NSWorkspace.shared.open(result) }
                }
            }
            notice =
                (Task.isCancelled ? "已停止，" : "") + "已导出 \(done) 份 PDF"
                + (warnings > 0 ? "，\(warnings) 份含修复警告，请检查。" : "")
            if !errors.isEmpty { notice += "\n" + errors.joined(separator: "\n") }
        }
    }
}
