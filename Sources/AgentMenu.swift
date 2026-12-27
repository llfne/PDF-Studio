import SwiftUI

struct AgentMenu: View {
    @ObservedObject var model: Studio
    @ObservedObject private var bridge = WindowBridge.shared
    var body: some View {
        Button(bridge.enabled ? "关闭 MCP 窗口控制" : "开启 MCP 窗口控制…") {
            if bridge.enabled {
                bridge.stop()
            } else {
                let alert = NSAlert()
                alert.messageText = "允许本机智能体控制当前窗口？"
                alert.informativeText =
                    "本次开启期间，同一用户下的本机客户端可以读取文稿内容、导入文件、编辑工作副本并导出新 PDF。内容可能会传给智能体使用的模型。请只连接可信客户端。退出应用后自动关闭。"
                alert.addButton(withTitle: "开启")
                alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                do {
                    try bridge.start { data in await MCPWorkspace.windowRequest(data, model: model) }
                } catch { model.notice = error.localizedDescription }
            }
        }
        Divider()
        Button("复制 MCP 客户端配置") {
            Self.copyConfiguration()
        }
        Button("智能体接入指南") { model.help("智能体与 MCP") }
    }

    static func copyConfiguration() {
        guard let path = Bundle.main.executableURL?.path else { return }
        let config = ["mcpServers": ["pdf_studio": ["command": path, "args": ["--mcp"]] as JSONObject]]
        if let data = try? JSONSerialization.data(
            withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
        {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
    }
}
