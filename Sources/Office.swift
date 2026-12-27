import AppKit
import UniformTypeIdentifiers

enum OfficeImport {
    static let extensions = ["doc", "docx", "ppt", "pptx"]
    static let types = extensions.compactMap { UTType(filenameExtension: $0) }
    static func accepts(_ url: URL) -> Bool {
        url.isFileURL && extensions.contains(url.pathExtension.lowercased())
    }

    // Never search a user's Applications directory or an older external
    // plug-in. Development binaries mirror Contents/Helpers beside the binary.
    private static func binary(_ app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/soffice") }
    static var renderer: URL? {
        let bundle = Bundle.main.bundleURL
        let root = bundle.pathExtension == "app" ? bundle.appendingPathComponent("Contents") : bundle
        let app = root.appendingPathComponent("Helpers/LibreOffice.app")
        guard FileManager.default.isExecutableFile(atPath: binary(app).path) else { return nil }
        if bundle.pathExtension == "app"
            && app.resolvingSymlinksInPath().path
                != root.resolvingSymlinksInPath().appendingPathComponent("Helpers/LibreOffice.app").path
        {
            return nil
        }
        return app
    }

    private static func launch(_ executable: URL, _ args: [String], fonts: URL? = nil) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        if let fonts {
            var environment = ProcessInfo.processInfo.environment
            environment["FONTCONFIG_FILE"] = fonts.path
            process.environment = environment
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private static func stop(_ process: Process) {
        process.terminate()
        for _ in 0..<10 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    private static func run(
        _ executable: URL, _ args: [String], seconds: Int, fonts: URL? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        let process = try launch(executable, args, fonts: fonts)
        let deadline = ContinuousClock.now + .seconds(seconds)
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                stop(process)
                try Task.checkCancellation()
                throw Problem("操作超时，请检查文件内容后重试。")
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        try Task.checkCancellation()
        return process.terminationStatus == 0
    }

    static func prepare(status: @escaping @MainActor (String) -> Void) async throws -> URL {
        guard let app = renderer else { throw Problem("应用缺少内置 Office 转换引擎，请重新复制完整的 PDF Studio。") }
        await status("正在验证内置 Office 转换引擎…")
        let requirement =
            #"anchor apple generic and identifier "org.libreoffice.script" and certificate leaf[subject.OU] = "7P5S3ZLCN7""#
        guard
            try await run(
                URL(fileURLWithPath: "/usr/bin/codesign"),
                ["--verify", "--strict", "--deep", "-R=" + requirement, app.path], seconds: 90)
        else { throw Problem("内置 Office 转换引擎签名验证失败，请重新复制完整的 PDF Studio。") }
        return app
    }

    // Headless LibreOffice uses Fontconfig, which on macOS may only see its bundled fonts.
    // Point it at local fonts for this process only, including downloaded macOS language packs.
    private static func fontConfig(in work: URL) throws -> URL {
        let fm = FileManager.default
        var paths = [
            "/System/Library/Fonts", "/Library/Fonts", fm.homeDirectoryForCurrentUser.path + "/Library/Fonts",
        ]
        let fonts = CTFontManagerCopyAvailableFontURLs() as? [URL] ?? []
        let assets = fonts.filter { $0.path.hasPrefix("/System/Library/Assets") }
        paths += Set(assets.map { $0.deletingLastPathComponent().path }).sorted()
        if let office = ["Word", "PowerPoint", "Excel"].map({
            "/Applications/Microsoft \($0).app/Contents/Resources/DFonts"
        }).first(where: { fm.fileExists(atPath: $0) }) {
            paths.append(office)
        }
        let config = XMLElement(name: "fontconfig")
        for path in paths { config.addChild(XMLElement(name: "dir", stringValue: path)) }
        let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDF Studio/Fontconfig")
        config.addChild(XMLElement(name: "cachedir", stringValue: cache.path))
        let target = work.appendingPathComponent("fonts.conf")
        try XMLDocument(rootElement: config).xmlData.write(to: target)
        return target
    }

    static func convert(_ original: URL, using app: URL, to target: URL) async throws {
        let stamp = try FileStamp(original)
        let input = try FileHandle(forReadingFrom: original)
        defer { try? input.close() }
        let header = try input.read(upToCount: 8) ?? Data()
        let ext = original.pathExtension.lowercased()
        let inputFilter: String
        if header.starts(with: [0x50, 0x4b, 3, 4]) {
            inputFilter = ext.hasPrefix("ppt") ? "MS PowerPoint 2007 XML" : "MS Word 2007 XML"
        } else if header == Data([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]) {
            // Auto-detection can import a damaged OLE file as plain text and report success.
            inputFilter = ext.hasPrefix("ppt") ? "MS PowerPoint 97" : "MS Word 97"
        } else if ext == "doc", header.starts(with: Data(#"{\rtf"#.utf8)) {
            inputFilter = "Rich Text Format"
        } else {
            throw Problem("不是有效的 Word 或 PowerPoint 文件，请检查文件内容。")
        }
        let work = try RevisionFolder()
        defer { withExtendedLifetime(work) {} }
        let fm = FileManager.default
        let profile = work.url.appendingPathComponent("profile")
        let user = profile.appendingPathComponent("user")
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        let config = """
            <oor:items xmlns:oor="http://openoffice.org/2001/registry">
              <item oor:path="/org.openoffice.Office.Common/Security/Scripting">
                <prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop>
                <prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop>
              </item>
              <item oor:path="/org.openoffice.Office.Writer/Content/Update">
                <prop oor:name="Link" oor:op="fuse"><value>2</value></prop>
              </item>
            </oor:items>
            """
        try Data(config.utf8).write(to: user.appendingPathComponent("registrymodifications.xcu"))
        let source = work.url.appendingPathComponent(original.lastPathComponent)
        try fm.copyItem(at: original.resolvingSymlinksInPath(), to: source)
        guard try FileStamp(original) == stamp else { throw Problem("文件在导入时已更改，请重试。") }
        let filter = ext.hasPrefix("ppt") ? "impress_pdf_Export" : "writer_pdf_Export"
        let options =
            #"{"UseLosslessCompression":{"type":"boolean","value":"true"},"ReduceImageResolution":{"type":"boolean","value":"false"},"ExportBookmarks":{"type":"boolean","value":"true"}}"#
        let args = [
            "-env:UserInstallation=" + profile.absoluteString, "--headless", "--norestore", "--nologo",
            "--infilter=" + inputFilter,
            "--convert-to", "pdf:" + filter + ":" + options, "--outdir", work.url.path, source.path,
        ]
        let result = source.deletingPathExtension().appendingPathExtension("pdf")
        let fonts = try fontConfig(in: work.url)
        guard try await run(binary(app), args, seconds: 240, fonts: fonts), let size = try? FileStamp(result).size,
            size > 0
        else { throw Problem("无法转换。请检查文档是否损坏或受密码保护，或从原应用导出 PDF。") }
        try Task.checkCancellation()
        try fm.moveItem(at: result, to: target)
    }
}
