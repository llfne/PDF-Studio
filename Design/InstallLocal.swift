// Run only after the isolated DMG checks in Tests/standalone.sh.
import AppKit
import Darwin

let files = FileManager.default
let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
let target = applications.appendingPathComponent("页边屿.app")
let bundleID = "app.local.pdfstudio.arm64"

struct InstallError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func run(_ executable: String, _ args: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = args
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw InstallError("\(executable) 执行失败") }
}

struct Release: Equatable {
    let version: String
    let build: String

    init(_ app: URL) throws {
        let type = try files.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType
        guard type == .typeDirectory,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleExecutable"] as? String == "PDFStudio",
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String,
              [version, build].allSatisfy({ $0.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil })
        else { throw InstallError("无法确认 页边屿 身份或版本，已停止更新 \(app.path)") }
        self.version = version
        self.build = build
    }

    func isOlder(than other: Release) -> Bool {
        let order = version.compare(other.version, options: .numeric)
        if order != .orderedSame { return order == .orderedAscending }
        return build.compare(other.build, options: .numeric) == .orderedAscending
    }
}

func verify(_ app: URL, against source: URL) throws {
    try run("/usr/bin/codesign", "--verify", "--deep", "--strict", app.path)
    try run("/usr/bin/diff", "--no-dereference", "-qr", source.path, app.path)
}

func waitForQuit(_ app: URL = target) {
    var announced = false
    while NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
        $0.bundleURL?.standardizedFileURL.path == app.path && !$0.isTerminated
    }) {
        if !announced {
            print("\(app.lastPathComponent) 正在运行。请保存工作并正常退出，随后会自动更新。")
            fflush(stdout)
            announced = true
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
}

// Both paths are on the same volume. A failed rename leaves the old app in place.
func moveAtomically(_ from: URL, _ to: URL, swap: Bool) throws {
    guard renamex_np(from.path, to.path, UInt32(swap ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
        throw InstallError("无法更新 \(to.path) · \(String(cString: strerror(errno)))")
    }
}

let personalApps = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
let registry = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

func duplicates(of release: Release) throws -> [(URL, Release)] {
    var copies: [(URL, Release)] = []
    for folder in [applications, personalApps] {
        if folder == personalApps && !files.fileExists(atPath: folder.path) { continue }
        guard try files.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw InstallError("无法安全检查应用目录 \(folder.path)") }
        for app in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where app.pathExtension.lowercased() == "app" && app.path != target.path {
            guard (try? files.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType) == .typeDirectory,
                  let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == bundleID else { continue }
            let previous = try Release(app)
            guard !release.isOlder(than: previous) else {
                throw InstallError("发现更新的副本 \(app.path)，已阻止降级")
            }
            copies.append((app, previous))
        }
    }
    return copies
}

func cleanCopies(_ copies: [(URL, Release)], release: Release, source: URL) throws {
    guard !copies.isEmpty else { return }
    defer { try? run(registry, "-f", target.path) }
    for (app, previous) in copies {
        waitForQuit(app)
        guard try Release(target) == release, try Release(app) == previous else {
            throw InstallError("安装状态已变化，停止清理 \(app.path)")
        }
        try verify(target, against: source)
        try? run(registry, "-u", app.path)
        do {
            try files.trashItem(at: app, resultingItemURL: nil)
        } catch {
            try? run(registry, "-f", app.path)
            throw InstallError("新版已验证，旧副本未能移至废纸篓 \(app.path) · \(error)")
        }
        print("已移至废纸篓 \(app.path) · \(previous.version) (\(previous.build))")
    }
}

func install(_ source: URL) throws {
    let release = try Release(source)
    let copies = try duplicates(of: release)
    let scratch = applications.appendingPathComponent(".PDFStudio-\(UUID().uuidString).noindex")
    try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var keepScratch = false
    defer {
        if !keepScratch {
            do { try files.removeItem(at: scratch) }
            catch { fputs("清理临时目录失败 \(scratch.path) · \(error)\n", stderr) }
        }
    }

    let staged = scratch.appendingPathComponent(target.lastPathComponent)
    try run("/usr/bin/ditto", source.path, staged.path)
    try verify(staged, against: source)

    let replacing = files.fileExists(atPath: target.path)
    if replacing {
        let previous = try Release(target)
        guard !release.isOlder(than: previous) else { throw InstallError("已安装的版本更新，已阻止降级") }
        if files.contentsEqual(atPath: staged.path, andPath: target.path) {
            try cleanCopies(copies, release: release, source: source)
            print("页边屿 \(release.version) 与已安装的版本完全相同，已验证应用程序目录可写，保留现有安装。")
            return
        }
        waitForQuit()
        let archive = URL(fileURLWithPath: "dist/Archive.noindex", isDirectory: true)
        try files.createDirectory(at: archive, withIntermediateDirectories: true)
        let backup = archive.appendingPathComponent("MarginIsle-\(previous.version)-\(previous.build)-\(UUID().uuidString).zip")
        try run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", target.path, backup.path)
        let restored = scratch.appendingPathComponent("restore")
        try run("/usr/bin/ditto", "-x", "-k", backup.path, restored.path)
        print("旧版备份 \(backup.path)")
        waitForQuit()
        guard try Release(target) == previous else { throw InstallError("等待时已安装的版本发生变化，已暂停更新") }
        try run("/usr/bin/diff", "--no-dereference", "-qr", restored.appendingPathComponent(target.lastPathComponent).path, target.path)
    }

    try moveAtomically(staged, target, swap: replacing)
    do {
        try verify(target, against: source)
    } catch {
        do { try moveAtomically(target, staged, swap: replacing) }
        catch {
            keepScratch = true
            throw InstallError("自动回退失败，已保留 \(scratch.path) · \(error)")
        }
        throw InstallError("安装后验证失败，已回退 · \(error)")
    }
    try cleanCopies(copies, release: release, source: source)
    print("已安装 页边屿 \(release.version) (\(release.build)) · \(target.path)")
}

do {
    guard CommandLine.arguments.count == 2 else { throw InstallError("请通过 Tests/standalone.sh --install-local 安装") }
    try install(URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
    fputs("页边屿 · \(error)\n", stderr)
    exit(1)
}
