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
    var id = UUID()
    let url: URL, password: String, pages: [PageSpec], encrypted: Bool, signed: Bool, warning: Bool
    let stamp: FileStamp?
    var details = DocumentDetails()
    var imageSource: URL?
    var importedPDF: URL?
    var origin: URL?
    var folder: RevisionFolder?
    var original: URL { origin ?? imageSource ?? url }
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
    func write(to target: URL, rule: Rule) throws -> Bool {
        var sheets = [(PageSpec, Margins)]()
        var boxes = [[Double]]()
        var inputs = [[String: String]]()
        for source in files {
            try source.check()
            var input = source.input
            if let range { input["range"] = "\(range.lowerBound+1)-\(range.upperBound)" }
            inputs.append(input)
            for i in range ?? source.pages.indices {
                let page = source.pages[i]
                let margins = rule.margins(page, i + 1)
                if rule.note?.active == true { sheets.append((page, margins)) }
                boxes.append(page.box(margins))
            }
        }
        if files.count == 1, range == nil, files[0].folder != nil, boxes.allSatisfy({ $0.isEmpty }) {
            // Preserve the exact verified bytes, especially for target-size compression.
            let tmp = target.deletingLastPathComponent().appendingPathComponent(".studio-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: tmp) }
            try FileManager.default.copyItem(at: files[0].url, to: tmp)
            try files[0].check()
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: tmp, to: target)
            return files[0].warning
        }
        let paperFolder = sheets.isEmpty ? nil : try RevisionFolder()
        defer { withExtendedLifetime(paperFolder) {} }
        var options = [String: Any]()
        if let paperFolder, let note = rule.note { options = try note.layer(sheets, paperFolder) }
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
}
struct Jump: Equatable {
    let id = UUID()
    let index: Int
}

@MainActor final class Studio: ObservableObject {
    static let shared = Studio()
    var trackingSession = false
    @Published var files = [Source]() { didSet { saveSession() } }
    @Published var selected: UUID? { didSet { saveSession() } }
    @Published var past = [HistoryStep]()
    @Published var future = [HistoryStep]()
    @Published var searching = false
    var restoring = false
    private var dragStart: Recipe?
    func editingSlider(_ editing: Bool) {
        if editing {
            dragStart = recipe
        } else if let original = dragStart {
            dragStart = nil
            if original != recipe { record(HistoryStep(name: "页面设计", settings: original)) }
            saveSession()
        }
    }
    @Published var recipe = Recipe() {
        didSet {
            if dragStart == nil { saveSession() }
            if dragStart == nil && oldValue != recipe && !files.isEmpty {
                record(HistoryStep(name: "页面设置", settings: oldValue))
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
        (try? JSONDecoder().decode([Preset].self, from: UserDefaults.standard.data(forKey: "recipes") ?? Data()))
        ?? []
    {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "recipes") }
    }
    var task: Task<Void, Never>?
    var pending = [URL]()
    private var scratch = [URL]()
    func releaseImports() {
        for temp in scratch { try? FileManager.default.removeItem(at: temp) }
        scratch.removeAll()
    }
    func prepareImage(_ image: URL) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        scratch.append(folder)
        return try await Task.detached(priority: .userInitiated) {
            let url = folder.appendingPathComponent(image.deletingPathExtension().lastPathComponent + ".pdf")
            try imagePDF([image], widthMM: 210).write(to: url, options: .withoutOverwriting)
            return url
        }.value
    }
    var current: Source? { files.first { $0.id == selected } ?? files.first }
    var number: Int { min(max(0, page), max(0, (current?.pages.count ?? 1) - 1)) }
    var spec: PageSpec? { current?.pages[number] }
    var count: Int { files.reduce(0) { $0 + $1.pages.count } }
    var rule: Rule? { try? recipe.compile() }
    func select(_ file: Source?) {
        selected = file?.id
        page = 0
        jump = Jump(index: 0)
    }
    func remove(_ file: Source) {
        if file.folder != nil && !confirmDiscard("从列表移除这份工作副本？") { return }
        forget(file.id)
        files.removeAll { $0.id == file.id }
        if files.isEmpty {
            past = []
            future = []
            searching = false
            recipe = Recipe()
            mode = .separate
            zoom = 1
            fitWidth = false
            viewMode = .guides
        }
        if file.imageSource != nil,
            let i = scratch.firstIndex(of: (file.importedPDF ?? file.url).deletingLastPathComponent())
        {
            try? FileManager.default.removeItem(at: scratch.remove(at: i))
        }
        if file.id == selected { select(files.first) }
        if files.count < 2 && mode == .merge { mode = .separate }
    }
    func go(_ index: Int) { jump = Jump(index: min(max(index, 0), (current?.pages.count ?? 1) - 1)) }
    func open() {
        guard busy.isEmpty, !tools else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .tiff, .heic, .bmp]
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
    func load(_ urls: [URL]) {
        if !busy.isEmpty || tools {
            pending += urls
            return
        }
        busy = "正在读取 PDF"
        notice = ""
        result = nil
        task = Task {
            defer { finish() }
            var errors = [String]()
            for original in urls {
                if Task.isCancelled { break }
                if let saved = files.first(where: { $0.original == original && $0.imageSource == nil }),
                    (try? saved.check()) != nil
                {
                    select(saved)
                    continue
                }
                busy = "正在读取 \(original.lastPathComponent)"
                do {
                    let image = UTType(filenameExtension: original.pathExtension)?.conforms(to: .image) == true
                    let url = image ? try await prepareImage(original) : original
                    let stamp = try FileStamp(url)
                    var password = ""
                    var attempt = 0
                    while !Task.isCancelled {
                        let pw = password
                        let r = try await Task.detached(priority: .userInitiated) { try Engine.read(url, pw) }
                            .value
                        if Task.isCancelled { break }
                        if r.error == "password" || r.restricted == true {
                            let message =
                                r.restricted == true
                                ? "文档限制修改，请输入所有者密码。" : (attempt == 0 ? "此文档已加密，请输入打开密码。" : "密码不正确，请重试。")
                            guard let answer = prompt(url.lastPathComponent, message, secret: true) else { break }
                            password = answer
                            attempt += 1
                            continue
                        }
                        guard let pages = r.pages, !pages.isEmpty else { throw Problem(r.error ?? "没有可用页面") }
                        let source = Source(
                            url: url, password: password, pages: pages, encrypted: r.encrypted == true,
                            signed: r.signedForm == true, warning: r.warning == true, stamp: stamp,
                            details: r.details ?? DocumentDetails(), imageSource: image ? original : nil)
                        try source.check()
                        if let previous = files.first(where: { $0.original == original }) {
                            if previous.folder != nil {
                                select(previous)
                                break
                            }
                            forget(previous.id)
                        }
                        files.removeAll { $0.original == original }
                        files.append(source)
                        select(source)
                        break
                    }
                } catch { errors.append(original.lastPathComponent + " · " + error.localizedDescription) }
            }
            if !errors.isEmpty { notice = errors.joined(separator: "\n") }
        }
    }
    func plan() throws -> ([Job], Rule) {
        let r = try recipe.compile()
        var jobs = [Job]()
        for file in files {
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
                jobs.append(Job(files: [file], name: file.name + "_已调整"))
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
        return (jobs, r)
    }
    func export() {
        guard busy.isEmpty, !tools, !files.isEmpty else { return }
        do {
            let (jobs, rule) = try plan()
            var cautions = [String]()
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
            var targets = [URL]()
            if jobs.count == 1 {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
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
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.prompt = "导出 \(jobs.count) 份"
                panel.message = "选择目标文件夹，同名文件自动编号。"
                guard panel.runModal() == .OK, let folder = panel.url else { return }
                var used = Set<String>()
                for job in jobs {
                    var url = folder.appendingPathComponent(job.name + ".pdf")
                    var n = 2
                    while used.contains(url.path.lowercased()) || FileManager.default.fileExists(atPath: url.path)
                    {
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
                for (job, url) in zip(jobs, targets) {
                    if Task.isCancelled { break }
                    busy = "正在导出 \(done+errors.count+1) / \(jobs.count)   \(url.lastPathComponent)"
                    do {
                        if try await Task.detached(
                            priority: .userInitiated, operation: { try job.write(to: url, rule: rule) }
                        ).value {
                            warnings += 1
                        }
                        done += 1
                        result = url
                    } catch { errors.append(job.name + " · " + error.localizedDescription) }
                }
                notice =
                    (Task.isCancelled ? "已停止，" : "") + "已导出 \(done) 份 PDF"
                    + (warnings > 0 ? "，\(warnings) 份含修复警告，请检查。" : "")
                if !errors.isEmpty { notice += "\n" + errors.joined(separator: "\n") }
            }
        } catch {
            notice = error.localizedDescription
            result = nil
        }
    }
}
