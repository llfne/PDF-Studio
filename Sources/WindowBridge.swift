import Combine
import Foundation

// Only the address and a per-session credential live on disk. Keep the credential
// separate from the Mach service name, which may appear in system diagnostics.
private struct WindowEndpoint: Codable {
    let name: String
    let token: Data
    static let requestLimit = 1 << 20
    static let replyLimit = 8 << 20
    static let tokenSize = 36
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PDF Studio/MCP/window.json")

    func publish() throws {
        let dir = Self.file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = dir.appendingPathComponent(UUID().uuidString)
        let fd = open(temp.path, O_CREAT | O_WRONLY | O_EXCL, 0o600)
        guard fd >= 0 else { throw Problem("无法创建 MCP 窗口连接文件") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try file.write(contentsOf: JSONEncoder().encode(self))
        try file.close()
        guard rename(temp.path, Self.file.path) == 0 else { throw Problem("无法发布 MCP 窗口连接") }
    }

    static func read() -> Self? {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG,
            info.st_mode & 0o077 == 0, info.st_size < 1024,
            let data = try? Data(contentsOf: file),
            let endpoint = try? JSONDecoder().decode(Self.self, from: data),
            endpoint.token.count == tokenSize, endpoint.name.hasPrefix("app.local.pdfstudio.mcp.")
        else { return nil }
        return endpoint
    }
}

// CFMessagePort calls back synchronously on a private serial queue. Only that
// queue waits. AppKit and the cooperative Swift executor must remain runnable.
private final class WindowReply: @unchecked Sendable {
    let ready = DispatchSemaphore(value: 0)
    var data = Data([1])

    static func receive(_ request: Data) -> Unmanaged<CFData>? {
        let reply = WindowReply()
        let task = Task { @MainActor in
            reply.data = await WindowBridge.shared.handle(request)
            reply.ready.signal()
        }
        guard reply.ready.wait(timeout: .now() + 300) == .success else {
            task.cancel()
            return nil
        }
        return .passRetained(reply.data as CFData)
    }
}

@MainActor final class WindowBridge: ObservableObject {
    static let shared = WindowBridge()
    @Published private(set) var enabled = false
    private var port: CFMessagePort?
    private var endpoint: WindowEndpoint?
    private var handler: (@MainActor (Data) async -> Data)?
    private var operation: Task<Data, Never>?
    private let queue = DispatchQueue(label: "app.local.pdfstudio.window")
    private init() {}

    func start(handler: @escaping @MainActor (Data) async -> Data) throws {
        guard !enabled else { return }
        let endpoint = WindowEndpoint(
            name: "app.local.pdfstudio.mcp." + UUID().uuidString, token: Data(UUID().uuidString.utf8))
        let callback: CFMessagePortCallBack = { _, message, body, _ in
            guard message == 1, let body,
                CFDataGetLength(body) <= WindowEndpoint.requestLimit + WindowEndpoint.tokenSize
            else { return nil }
            return WindowReply.receive(body as Data)
        }
        guard let port = CFMessagePortCreateLocal(nil, endpoint.name as CFString, callback, nil, nil) else {
            throw Problem("无法创建本机 MCP 窗口连接")
        }
        do { try endpoint.publish() } catch {
            CFMessagePortInvalidate(port)
            throw error
        }
        self.port = port
        self.handler = handler
        self.endpoint = endpoint
        enabled = true
        CFMessagePortSetDispatchQueue(port, queue)
    }

    fileprivate func handle(_ request: Data) async -> Data {
        guard let endpoint, let handler, request.starts(with: endpoint.token), !Task.isCancelled else {
            return Data([1])
        }
        let task = Task { await handler(Data(request.dropFirst(endpoint.token.count))) }
        operation = task
        let result = await withTaskCancellationHandler(
            operation: { await task.value }, onCancel: { task.cancel() })
        operation = nil
        guard self.endpoint?.name == endpoint.name else { return Data([1]) }
        guard result.count <= WindowEndpoint.replyLimit else { return Data([2]) }
        return Data([0]) + result
    }

    func stop() {
        if let endpoint, WindowEndpoint.read()?.name == endpoint.name {
            try? FileManager.default.removeItem(at: WindowEndpoint.file)
        }
        handler = nil
        endpoint = nil
        operation?.cancel()
        // Invalidating during a callback would drop its reply and leave the client waiting.
        if let port { queue.async(execute: DispatchWorkItem { CFMessagePortInvalidate(port) }) }
        port = nil
        enabled = false
    }
}

struct WindowClient {
    private let endpoint: WindowEndpoint
    init() throws {
        guard let endpoint = WindowEndpoint.read(),
            CFMessagePortCreateRemote(nil, endpoint.name as CFString) != nil
        else { throw Problem("请在 PDF Studio 中开启 MCP 窗口控制后再连接") }
        self.endpoint = endpoint
    }

    func send(_ data: Data) async throws -> Data {
        guard data.count <= WindowEndpoint.requestLimit else { throw Problem("MCP 窗口请求超过 1 MB") }
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var output: Unmanaged<CFData>?
                guard WindowEndpoint.read()?.name == endpoint.name,
                    let port = CFMessagePortCreateRemote(nil, endpoint.name as CFString),
                    CFMessagePortSendRequest(
                        port, 1, (endpoint.token + data) as CFData, 5, 305,
                        CFRunLoopMode.defaultMode.rawValue, &output) == kCFMessagePortSuccess,
                    let output
                else {
                    continuation.resume(throwing: Problem("窗口控制已断开或超时。请检查工作区状态后重新连接。"))
                    return
                }
                let reply = output.takeRetainedValue() as Data
                switch reply.first {
                case 0: continuation.resume(returning: Data(reply.dropFirst()))
                case 2: continuation.resume(throwing: Problem("MCP 窗口响应超过 8 MB，请减少请求内容"))
                default: continuation.resume(throwing: Problem("本次窗口授权已失效，请重新连接"))
                }
            }
        }
    }
}
