import Foundation

@main struct OfficeImportTests {
    @MainActor static func main() async throws {
        if CommandLine.arguments[1] == "--offline" {
            if OfficeImport.installed == nil {
                do {
                    _ = try await OfficeImport.prepare(allowInstall: false) { _ in
                        preconditionFailure("Unexpected installer activity")
                    }
                    preconditionFailure("Unexpected renderer in isolated user account")
                } catch {
                    precondition(error.localizedDescription.contains("请先在 PDF Studio"))
                }
                print("PASS: noninteractive Office import requires a preinstalled renderer")
            }
            return
        }
        guard let app = OfficeImport.installed else {
            throw Problem("先安装 Office 转换组件，再运行导入测试。")
        }
        if CommandLine.arguments[1] == "--renderer" {
            print(app.path)
            return
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let names = [
            "讲义 01.DOCX", "original.pdf", "slides.ppt", "broken.docx", "讲义 01.doc", "slides.PPTX", "image.png",
        ]
        let urls = names.map { root.appendingPathComponent($0) }
        precondition(OfficeImport.types.count == 4 && !OfficeImport.accepts(urls[1]))
        do {
            _ = try await OfficeImport.install(urls[3])
            preconditionFailure("Accepted an invalid installer")
        } catch {
            precondition(error.localizedDescription.contains("校验失败"))
        }
        let valid = urls.filter { $0.lastPathComponent != "broken.docx" }
        let before = try urls.map { (try FileStamp($0), try Data(contentsOf: $0)) }
        let model = Studio()
        model.load([urls[0]])
        let cancelled = model.task
        cancelled?.cancel()
        await cancelled?.value
        precondition(model.files.isEmpty && model.busy.isEmpty && model.notice.isEmpty)
        let edgeCases = Studio()
        edgeCases.load(["broken.doc", "legacy #1.doc", "hidden.pptx"].map { root.appendingPathComponent($0) })
        await edgeCases.task?.value
        guard edgeCases.files.map(\.name) == ["legacy #1", "hidden"], edgeCases.notice.contains("broken.doc"),
            edgeCases.files.map({ $0.pages.count }) == [1, 2]
        else {
            throw Problem("Unexpected Office files \(edgeCases.files.map(\.name)) · \(edgeCases.notice)")
        }
        try FileManager.default.copyItem(at: edgeCases.files[0].url, to: root.appendingPathComponent("legacy.pdf"))
        model.load(urls)
        await model.task?.value
        guard model.busy.isEmpty, model.files.map(\.original) == valid, model.notice.contains("broken.docx"),
            model.files.map({ $0.pages.count }) == [2, 1, 2, 2, 2, 1]
        else { throw Problem("Office import failed · " + model.notice) }
        for file in model.files {
            try file.check()
            precondition(file.name == file.original.deletingPathExtension().lastPathComponent)
            precondition(file.url.pathExtension == "pdf")
            if file.original.pathExtension != "pdf" {
                precondition(file.url.deletingLastPathComponent() != root)
            }
        }
        print("PASS: mixed Office, PDF, image and damaged document import in order, original names retained")

        let ids = model.files.map(\.id)
        model.load([urls[0]])
        await model.task?.value
        guard model.notice.isEmpty, model.files.map(\.id) == ids,
            model.files.map(\.original) == valid, model.current?.id == ids[0]
        else { throw Problem("Reopening a Word file changed the document list · " + model.notice) }

        model.mode = .merge
        model.recipe = Recipe(edges: ["0", "0", "25.4", "0"])
        let (jobs, rule) = try model.plan()
        precondition(jobs.count == 1)
        _ = try jobs[0].write(to: root.appendingPathComponent("merged.pdf"), rule: rule)

        model.mode = .separate
        let word = model.files[0]
        let folder = try RevisionFolder()
        _ = try Job(files: [word], name: word.name).write(
            to: folder.url.appendingPathComponent(word.url.lastPathComponent), rule: rule)
        model.apply(try word.revision(folder), named: "页边距", reset: true)
        precondition(model.current?.original == word.original && model.current?.url != word.url)
        model.travel(redo: false)
        precondition(model.current?.url == word.url)
        try model.current?.check()
        model.travel(redo: true)
        precondition(model.current?.original == word.original && model.current?.url != word.url)
        for (url, (stamp, data)) in zip(urls, before) {
            guard try FileStamp(url) == stamp, try Data(contentsOf: url) == data else {
                throw Problem("Modified original file · " + url.path)
            }
        }
        print("PASS: Office conversion, merge, margin revision, undo and redo preserve original files and paths")
    }
}
