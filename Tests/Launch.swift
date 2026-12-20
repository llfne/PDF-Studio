import AppKit

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let app = work.appendingPathComponent("PDF Studio.app")
let process = Process()
process.currentDirectoryURL = work
process.executableURL = app.appendingPathComponent("Contents/MacOS/PDFStudio")
process.environment = [
    "HOME": work.path, "CFFIXED_USER_HOME": work.path, "TMPDIR": work.path, "PATH": "/usr/bin:/bin",
]
try process.run()
let deadline = Date().addingTimeInterval(18)
var started = false
while Date() < deadline && process.isRunning {
    if let running = NSRunningApplication(processIdentifier: process.processIdentifier),
        running.isFinishedLaunching
    {
        started = true
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        if process.isRunning { running.terminate() } else { started = false }
        break
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
}
let quit = Date().addingTimeInterval(6)
while process.isRunning && Date() < quit { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
if process.isRunning {
    process.terminate()
    exit(2)
}
guard started, process.terminationStatus == 0 else { exit(1) }
print("PASS: copied macOS application finished launching and exited normally")
