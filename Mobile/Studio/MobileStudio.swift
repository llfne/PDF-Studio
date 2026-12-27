import SwiftUI
import PDFKit
import Vision
import PencilKit

struct ProjectRecord: Identifiable {
    let id: URL
    let title: String
    let count: Int
    let date: Date
}

private struct Manifest: Codable {
    struct Item: Codable {
        let folder: UUID
        let filename: String
        let number: Int
        let rotation: Int
        let ink: Data?
    }
    var pages: [Item]
    var recipe: Recipe
    var index: Int
}

enum Panel: Identifiable {
    case ink, result(URL), text(String), info
    var id: Int {
        switch self {case .ink: return 0; case .result: return 1; case .text: return 2; case .info: return 3}
    }
}

@MainActor final class MobileStudio: ObservableObject {
    @Published private(set) var pages: [MobilePage] = []
    @Published private(set) var recipe = Recipe()
    @Published private(set) var projects = [ProjectRecord]()
    @Published var index = 0
    @Published var busy = ""
    @Published var error: String?
    @Published var panel: Panel?
    @Published var files = false
    @Published var camera = false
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
    private let library: URL

    init(folder: URL? = nil) {
        library = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Documents",isDirectory:true)
        refresh()
    }

    private func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys:nil)) ?? []
        projects = urls.compactMap { dir in
            let url = dir.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf:url), let doc = try? JSONDecoder().decode(Manifest.self,from:data), let first = doc.pages.first else { return nil }
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return ProjectRecord(id: dir, title: (first.filename as NSString).deletingPathExtension, count: doc.pages.count, date: date)
        }.sorted { $0.date > $1.date }
    }

    func delete(_ entry: ProjectRecord) {
        guard projects.contains(where: { $0.id == entry.id }), project != entry.id else { return }
        do { try FileManager.default.removeItem(at: entry.id); refresh() }
        catch { self.error = error.localizedDescription }
    }

    private func persist() throws {
        guard let project, !pages.isEmpty else { return }
        let items = try pages.map { page -> Manifest.Item in
            let file = page.sourceURL
            guard let dir = UUID(uuidString:file.deletingLastPathComponent().lastPathComponent) else { throw Problem("无法定位原稿副本") }
            return .init(folder:dir,filename:file.lastPathComponent,number:page.number,rotation:page.rotation,ink:page.ink)
        }
        let data = try JSONEncoder().encode(Manifest(pages:items,recipe:recipe,index:index))
        try data.write(to:project.appendingPathComponent("project.json"),options:[.atomic,.completeFileProtectionUnlessOpen])
    }

    func save() {
        do { try persist() } catch { self.error = "无法保存工作区，请先导出副本。"+error.localizedDescription }
    }

    func open(_ item: ProjectRecord) {
        guard busy.isEmpty, pages.isEmpty else { return }
        busy="正在打开文稿…"
        Task {
            defer { busy="" }
            do {
                let restored = try await Task.detached(priority:.userInitiated) {
                    let data = try Data(contentsOf:item.id.appendingPathComponent("project.json"))
                    let doc = try JSONDecoder().decode(Manifest.self,from:data)
                    var sources = [URL:[MobilePage]]()
                    var loaded = [MobilePage]()
                    for record in doc.pages {
                        let url = item.id.appendingPathComponent(record.folder.uuidString).appendingPathComponent(record.filename)
                        guard record.filename == url.lastPathComponent else {throw Problem("文稿路径无效")}
                        if sources[url] == nil { sources[url] = try MobileEngine.importFile(url) }
                        guard let pages=sources[url], (1...pages.count).contains(record.number) else {throw Problem("工作副本缺页")}
                        var page=pages[record.number-1]
                        page.id=UUID();page.rotation=record.rotation;page.ink=record.ink
                        loaded.append(page)
                    }
                    _ = try doc.recipe.compile()
                    return (loaded,doc.recipe,doc.index)
                }.value
                project=item.id
                recipe=restored.1
                index=min(max(restored.2,0),max(0,restored.0.count-1))
                pages=restored.0
            }catch {self.error=error.localizedDescription}
        }
    }

    func home() {
        guard busy.isEmpty else {return}
        do {try persist()} catch {self.error=error.localizedDescription; return}
        // Only reclaim discarded inputs once the manifest is durable and undo
        // history is about to be cleared. Never touch the original document.
        if let project, let folders = try? FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: nil) {
            let retained = Set(pages.map { $0.sourceURL.deletingLastPathComponent().lastPathComponent })
            for dir in folders where UUID(uuidString: dir.lastPathComponent) != nil && !retained.contains(dir.lastPathComponent) {
                try? FileManager.default.removeItem(at: dir)
            }
        }
        project=nil;past=[];future=[];pages=[];index=0;recipe=Recipe();refresh()
    }

    func addFiles() { adding=true }
    func sample() {
        guard let url=Bundle.main.url(forResource:"山海手记",withExtension:"pdf") else {error="未找到示例文稿";return}
        load([url],sample:true)
    }

    // Copy once while access is granted. Never write to a Files provider or rely
    // on the temporary URL after returning to the editor.
    nonisolated private static func stage(_ url: URL, in dir: URL) throws -> [MobilePage] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access {url.stopAccessingSecurityScopedResource()} }
        let fm=FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let target=dir.appendingPathComponent(url.lastPathComponent)
        var failure:NSError?, copyError:Error?
        NSFileCoordinator().coordinate(readingItemAt:url,options:[],error:&failure) { readable in
            do {
                guard try readable.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {throw Problem("请选择文稿文件")}
                try fm.copyItem(at:readable,to:target)
            } catch {copyError=error}
        }
        if let failure { throw failure }
        if let copyError { throw copyError }
        let ext=target.pathExtension.lowercased()
        if ["docx","pptx"].contains(ext) {
            let converted=target.deletingPathExtension().appendingPathExtension("pdf")
            if ext=="docx" { try WordImport.convert(target,to:converted) }
            else { try SlideImport.convert(target,to:converted) }
            let result=try MobileEngine.importFile(converted)
            try fm.removeItem(at:target)
            return result
        }
        if ["doc","ppt"].contains(ext) {throw Problem("旧版 Office 二进制文稿请先在 Mac 版转成 PDF，或另存为 DOCX、PPTX。")}
        return try MobileEngine.importFile(target)
    }

    func load(_ urls:[URL], sample:Bool=false, temporary:URL?=nil) {
        guard !urls.isEmpty, busy.isEmpty, panel == nil else {return}
        let dir=project ?? library.appendingPathComponent(UUID().uuidString,isDirectory:true)
        busy="正在导入…"
        Task {
            defer { busy=""; if let temporary { try? FileManager.default.removeItem(at:temporary) } }
            do {
                let added=try await Task.detached(priority:.userInitiated) {
                    var imports=[MobilePage](), created=[URL]()
                    do {
                        for url in urls {
                            let folder=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
                            created.append(folder)
                            imports += try Self.stage(url,in:folder)
                        }
                        return imports
                    } catch {
                        for folder in created {try? FileManager.default.removeItem(at:folder)}
                        throw error
                    }
                }.value
                // Validate inherited crops before changing the document or undo history.
                do {
                    for (offset, page) in added.enumerated() {
                        _ = try MobileEngine.size(page, recipe: recipe, index: pages.count + offset)
                    }
                } catch {
                    for folder in Set(added.map({ $0.sourceURL.deletingLastPathComponent() })) {
                        try? FileManager.default.removeItem(at: folder)
                    }
                    throw error
                }
                let start=pages.count
                if start>0 {record()}
                project=dir
                if sample && start==0 {recipe=Recipe(edges:["0","0","80","0"],note:NotePaper(pattern:.squares,stock:.cream))}
                pages+=added;index=start;save()
                if urls.contains(where:{["docx","pptx"].contains($0.pathExtension.lowercased())}) {
                    inform("已转成 PDF，请核对分页、字体和图表")
                }
            }catch{self.error=error.localizedDescription}
        }
    }

    func inform(_ message:String) {
        toast=message
        Task {
            try? await Task.sleep(nanoseconds:3_000_000_000)
            if toast == message {toast=""}
        }
    }

    private func record() {
        past.append(snapshot);future=[]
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
    func draw() { panel = .ink }
    func applyInk(_ ink:Data?) {
        guard let page=current,page.ink != ink else {return}
        record();pages[index].ink=ink;save()
    }
    func export(_ indices:[Int]?=nil) {
        guard let first=pages.first,busy.isEmpty else{return}
        let snapshot=self.snapshot, selected=indices ?? Array(pages.indices)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url=folder.appendingPathComponent(first.name+"-笔记版.pdf")
        busy="正在生成 PDF…"
        Task {
            defer {busy=""}
            do {
                try await Task.detached(priority:.userInitiated) {
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    try MobileEngine.export(snapshot.pages,recipe:snapshot.recipe,indices:selected,to:url)
                }.value
                panel = .result(url)
            }catch{self.error=error.localizedDescription}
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
