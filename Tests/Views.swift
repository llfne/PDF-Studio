import AppKit
import SwiftUI

// Render our own view hierarchy in process. No .app or release resources required.
@main struct ViewTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        if CommandLine.arguments.dropFirst().first == "--mcp-window" {
            try windowHost()
            return
        }
        if CommandLine.arguments.count > 1 {
            try Studio16.run(URL(fileURLWithPath: CommandLine.arguments[1]))
            if CommandLine.arguments.count > 2 { return }
        }
        let src = URL(fileURLWithPath: "Resources/山海手记.pdf")
        let r = try Engine.read(src, "")
        let file = Source(
            url: src, password: "", pages: r.pages!, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(src), details: r.details!)
        let model = Studio()
        model.files = [file]
        model.select(file)
        @MainActor func render<V: View>(_ name: String, _ view: V, _ width: Int, _ height: Int) throws {
            let frame = NSRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(
                rootView: view.frame(width: Double(width), height: Double(height)).background(
                    Color(nsColor: .windowBackgroundColor)))
            window.contentView = host
            host.frame = frame
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(name == "review" ? 1.0 : 0.35))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Problem("视图初始化失败") }
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = rep.representation(using: .png, properties: [:])!
            precondition(data.count > 5000)
            try data.write(to: URL(fileURLWithPath: "build/view-" + name + ".png"))
            window.close()
        }
        try render("welcome", Welcome(model: Studio()), 920, 600)
        try render("main", Content(model: model), 996, 640)
        model.recipe = Recipe(
            edges: ["0", "0", "80", "0"],
            note: NotePaper(pattern: .squares, stock: .cotton, gap: 6, base: Stock.cotton.tint))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        model.copyPageImage(to: board)
        let deadline = Date().addingTimeInterval(20)
        while !model.busy.isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        guard let data = board.data(forType: .png), let image = NSBitmapImageRep(data: data),
            image.pixelsHigh == 2400, abs(image.pixelsWide - 2343) <= 2 else {
            throw Problem("本页成品复制失败 " + model.notice)
        }
        print("PASS: copy designed page as PNG to an isolated pasteboard, correct 290 × 297 ratio")
        model.viewMode = .final
        try render("paper", Content(model: model), 1240, 816)
        model.showPaper = true
        try render("styles", Content(model: model), 1240, 816)
        model.showPaper = false
        try render("dark", Content(model: model).preferredColorScheme(.dark), 996, 640)
        model.viewMode = .compare
        try render("compare", Content(model: model), 1240, 800)
        model.viewMode = .guides
        try render("guide", Guide(model: model), 780, 525)
        for index in 0..<6 {
            try render("settings" + String(index), SettingsPanel(model: model, tab: index), 620, 535)
        }
        model.recipe.note = NotePaper(
            pattern: .dots, stock: .kraft, gap: 6, base: Stock.kraft.tint, ink: 0x76552f, strength: 80)
        try render("kraft", Content(model: model), 1240, 816)
        for tool in Tool.allCases {
            let panel = Toolbox(
                file: file, initialPage: 1, all: [file], importCopy: { _ in }, applyRevision: { _, _ in },
                tool: tool)
            try render(tool.rawValue, panel, 940, 634)
        }
        try render(
            "review",
            RevisionReview(original: file, next: file, message: "已生成工作副本", initialPage: 1, apply: {}, save: {}),
            900, 600)
        print(
            "PASS: main minimum size, \(Tool.allCases.count) native SwiftUI tool panels and review instantiated and rendered"
        )
    }

    // Two processes exercise the same bridge as the menu. Never publish in a user's actual home.
    @MainActor static func windowHost() throws {
        let home = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard library.path.hasPrefix(home.path + "/"), home.lastPathComponent.hasPrefix("mcp-test.") else {
            throw Problem("Window test requires an isolated home")
        }
        // Give the GUI a nonzero default inside this temporary home. Removing
        // the last file must not bring this preference into a stdio workspace.
        var defaults = Preferences()
        defaults.initial.edges[2] = "44"
        UserDefaults.standard.set(try JSONEncoder().encode(defaults), forKey: Preferences.key)
        let isolated = Studio(isolated: true)
        isolated.configure()
        precondition(isolated.recipe == Recipe() && Preferences.read() == defaults)
        isolated.prefs.initial.edges[2] = "12"
        precondition(Preferences.read() == defaults)
        let model = Studio()
        precondition(model.prefs == defaults)
        let bridge = WindowBridge.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 650), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        model.mainWindow = window
        window.contentView = NSHostingView(rootView: Content(model: model))
        defer {
            bridge.stop()
            window.close()
        }
        try bridge.start { data in await MCPWorkspace.windowRequest(data, model: model) }
        let deadline = Date().addingTimeInterval(90)
        func waitFor(_ name: String) throws {
            while !FileManager.default.fileExists(atPath: home.appendingPathComponent(name).path) {
                guard Date() < deadline else { throw Problem("Window test timed out") }
                RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            }
        }
        try waitFor("stop")
        precondition(model.count == 3 && model.current?.name == "山海手记")
        precondition(model.rule?.edges[2] == 24 && !model.past.isEmpty)
        bridge.stop()
        try bridge.start { data in await MCPWorkspace.windowRequest(data, model: model) }
        try Data().write(to: home.appendingPathComponent("restarted"))
        try waitFor("finish")
        precondition(model.rule?.edges[2] == 0)
    }
}
