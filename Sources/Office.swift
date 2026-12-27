import AppKit
import CryptoKit
import UniformTypeIdentifiers

enum OfficeImport {
    static let extensions = ["doc", "docx", "ppt", "pptx"]
    static let types = extensions.compactMap { UTType(filenameExtension: $0) }
    static func accepts(_ url: URL) -> Bool {
        url.isFileURL && extensions.contains(url.pathExtension.lowercased())
    }

    // Keep the optional renderer outside the signed PDF Studio bundle.
    static let version = "26.8.4"
    private static let checksum = "f12ba7fd6704a3c18b0db57aeccdb6b2e7f5dd324226450866ac2c5ceaf0c5ae"
    private static let plugin = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PDF Studio/PlugIns/LibreOffice-\(version).app")
    private static func binary(_ app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/soffice") }
    static var installed: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            plugin, URL(fileURLWithPath: "/Applications/LibreOffice.app"),
            home.appendingPathComponent("Applications/LibreOffice.app"),
        ].first {
            FileManager.default.isExecutableFile(atPath: binary($0).path)
        }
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
        _ executable: URL, _ args: [String], seconds: Int, fonts: URL? = nil,
        progress: (() async -> Void)? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        let process = try launch(executable, args, fonts: fonts)
        let deadline = ContinuousClock.now + .seconds(seconds)
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                stop(process)
                try Task.checkCancellation()
                throw Problem("操作超时，请检查网络或文件内容后重试。")
            }
            await progress?()
            try? await Task.sleep(for: .milliseconds(150))
        }
        try Task.checkCancellation()
        return process.terminationStatus == 0
    }

    private static func verify(_ app: URL) async throws {
        let requirement =
            #"anchor apple generic and identifier "org.libreoffice.script" and certificate leaf[subject.OU] = "7P5S3ZLCN7""#
        guard
            try await run(
                URL(fileURLWithPath: "/usr/bin/codesign"),
                ["--verify", "--strict", "--deep", "-R=" + requirement, app.path], seconds: 90)
        else { throw Problem("LibreOffice 签名验证失败。请移除损坏的组件，重新安装官方版本。") }
    }

    typealias Status = @MainActor (String) -> Void
    static func prepare(allowInstall: Bool = true, status: @escaping Status) async throws -> URL {
        if let app = installed {
            await status("正在验证 Office 转换组件…")
            try await verify(app)
            return app
        }
        guard allowInstall else {
            throw Problem("请先在 PDF Studio 的「帮助 → Office 转换组件」中安装 LibreOffice。")
        }
        let temp = try RevisionFolder()
        defer { withExtendedLifetime(temp) {} }
        let disk = temp.url.appendingPathComponent("LibreOffice.dmg")
        let path = "\(version)/mac/aarch64/LibreOffice_\(version)_MacOS_aarch64.dmg"
        // The preferred mirror can be unreachable even when the release is still available.
        let mirrors = [
            "https://download.documentfoundation.org/libreoffice/stable/",
            "https://mirrors.tuna.tsinghua.edu.cn/libreoffice/libreoffice/stable/",
            "https://ftp.osuosl.org/pub/tdf/libreoffice/stable/",
            "https://downloadarchive.documentfoundation.org/libreoffice/old/",
        ]
        for (index, base) in mirrors.enumerated() {
            try? FileManager.default.removeItem(at: disk)
            let label = index == 0 ? "正在下载 Office 转换组件" : "正在从备用站点下载组件"
            var lastMB: Int64 = -1
            let args = [
                "-q", "--fail", "--location", "--proto", "=https", "--connect-timeout", "25",
                "--max-filesize", "301000000", "--speed-limit", "1024", "--speed-time", "60",
                "--output", disk.path, base + path,
            ]
            if try await run(
                URL(fileURLWithPath: "/usr/bin/curl"), args, seconds: 1800,
                progress: {
                    let mb = ((try? FileStamp(disk).size) ?? 0) / 1_000_000
                    if lastMB != mb {
                        lastMB = mb
                        await status("\(label) · \(mb) / 301 MB")
                    }
                }), (try? FileStamp(disk).size) == 300_784_028
            {
                await status("正在校验并安装 LibreOffice…")
                return try await install(disk)
            }
        }
        throw Problem("下载失败，请检查网络重试，或将官网的 LibreOffice 安装到「应用程序」后重新导入。")
    }

    static func install(_ disk: URL) async throws -> URL {
        let file = try FileHandle(forReadingFrom: disk)
        defer { try? file.close() }
        var digest = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == checksum else {
            throw Problem("安装包校验失败，未安装。请重新下载。")
        }
        let fm = FileManager.default
        let parent = plugin.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".install-\(UUID()).noindex")
        let mount = stage.appendingPathComponent("volume")
        let copy = stage.appendingPathComponent("LibreOffice.app")
        try fm.createDirectory(
            at: mount, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tool = URL(fileURLWithPath: "/usr/bin/hdiutil")
        // Finish mounting before responding to cancellation so the volume can always be detached.
        var mounted = false
        defer {
            if mounted, let detach = try? launch(tool, ["detach", mount.path]) {
                detach.waitUntilExit()
                mounted = detach.terminationStatus != 0
            }
            if !mounted { try? fm.removeItem(at: stage) }
        }
        let attach = try launch(tool, ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, disk.path])
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else { throw Problem("无法挂载 LibreOffice 安装包。") }
        mounted = true
        try Task.checkCancellation()
        try fm.copyItem(at: mount.appendingPathComponent("LibreOffice.app"), to: copy)
        try await verify(copy)
        try Task.checkCancellation()
        try fm.moveItem(at: copy, to: plugin)
        return plugin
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

extension Studio {
    func confirmOfficeInstall() -> Bool {
        let alert = NSAlert()
        alert.messageText = "安装 Word 和 PPT 转换组件？"
        alert.informativeText =
            "从 LibreOffice 官方镜像下载约 301 MB，安装后占用约 850 MB。仅首次安装需要联网，文档在本机转成 PDF。缺少字体或复杂版式可能影响分页与位置，请预览核对。"
        alert.addButton(withTitle: "下载并安装")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func manageOffice() {
        guard busy.isEmpty, !tools else { return }
        if let app = OfficeImport.installed {
            let alert = NSAlert()
            alert.messageText = "已找到 LibreOffice 转换组件"
            alert.informativeText = "拖入 DOC、DOCX、PPT 或 PPTX 即可自动转成 PDF。\n\n" + app.path
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "在访达中显示")
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([app])
            }
            return
        }
        guard confirmOfficeInstall() else { return }
        result = nil
        busy = "正在准备下载…"
        task = Task {
            defer { finish() }
            do {
                _ = try await OfficeImport.prepare { self.busy = $0 }
                notice = "转换组件已安装，可以导入 Word 和 PPT 了。"
            } catch is CancellationError {
                return
            } catch { notice = error.localizedDescription }
        }
    }
}
