import AppKit
import GrabCore

// Started by Mantel, which tells it what to do through its input and closes that when it should end.
if CommandLine.arguments.contains("--may-see-the-screen") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let folder = ProcessInfo.processInfo.environment["GRAB_FOLDER"].map { URL(filePath: $0, directoryHint: .isDirectory) }
guard let folder else {
    FileHandle.standardError.write(Data("Grab is part of Mantel and doesn’t run by itself.\n".utf8))
    exit(2)
}
let grab = GrabHelper(folder: folder)
Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated { grab.hear(line) } } }
    // Mantel is gone or wants it gone. Nothing here needs saving.
    exit(0)
}
Task { await grab.launch() }
app.run()
