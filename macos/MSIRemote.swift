import AppKit
import AVFoundation

func retryDelay(_ failures: Int) -> TimeInterval { min(15, Double(max(1, failures)) * 3) }
func shouldRetry(_ exitCode: Int32) -> Bool { exitCode != 0 && exitCode != 78 }
if CommandLine.arguments.contains("--self-test") {
    precondition(!shouldRetry(0)); precondition(!shouldRetry(78))
    precondition(shouldRetry(75)); precondition(shouldRetry(255))
    precondition(retryDelay(1) == 3 && retryDelay(2) == 6 && retryDelay(99) == 15)
    print("Passed: retry transient failures indefinitely, cap delay, stop on explicit close or configuration errors")
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var connection: Process?
    var log: FileHandle?
    var retryTimer: Timer?
    var pollTimer: Timer?
    var window: NSWindow!
    var message: NSTextField!
    var retryButton: NSButton!
    var failures = 0
    var stopping = false
    var viewerSeen = false
    let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MSI Remote/connection.log")

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 190), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "MSI Remote"; window.delegate = self; window.isReleasedWhenClosed = false
        message = NSTextField(wrappingLabelWithString: "Connecting to your MSI laptop…")
        message.frame = NSRect(x: 28, y: 85, width: 444, height: 75)
        message.font = NSFont.systemFont(ofSize: 17)
        window.contentView!.addSubview(message)
        retryButton = NSButton(title: "Retry Now", target: self, action: #selector(retryNow))
        retryButton.frame = NSRect(x: 250, y: 25, width: 110, height: 32)
        window.contentView!.addSubview(retryButton)
        let stop = NSButton(title: "Stop", target: self, action: #selector(stopConnecting))
        stop.frame = NSRect(x: 370, y: 25, width: 100, height: 32)
        window.contentView!.addSubview(stop)
        window.center()
        showStatus("Connecting to your MSI laptop…")
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.startConnection() } }
        } else { startConnection() }
    }
    func showStatus(_ text: String) {
        message.stringValue = text
        retryButton.isEnabled = connection?.isRunning != true
        window.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let viewer = NSRunningApplication.runningApplications(withBundleIdentifier: "com.freerdp.client.sdl3").first {
            viewer.activate(options: [])
        } else { window.makeKeyAndOrderFront(nil) }
        return false
    }
    func startConnection() {
        guard !stopping, connection?.isRunning != true else { return }
        retryTimer?.invalidate(); retryTimer = nil
        viewerSeen = false
        showStatus(failures == 0 ? "Connecting to your MSI laptop…" : "Reconnecting to MSI…\nWaiting for the laptop and network to become available.")
        do {
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            try? log?.close()
            log = try FileHandle(forWritingTo: logURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [Bundle.main.resourceURL!.appendingPathComponent("connect.zsh").path]
            process.standardOutput = log; process.standardError = log
            process.terminationHandler = { ended in
                DispatchQueue.main.async { self.connectionEnded(ended) }
            }
            connection = process
            try process.run()
            retryButton.isEnabled = false
            pollTimer?.invalidate()
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                guard !self.stopping else { return }
                if let viewer = NSRunningApplication.runningApplications(withBundleIdentifier: "com.freerdp.client.sdl3").first {
                    if !self.viewerSeen {
                        self.viewerSeen = true
                        self.failures = 0
                        viewer.activate(options: [])
                        self.window.orderOut(nil)
                    }
                } else if self.viewerSeen {
                    self.showStatus("Connection interrupted.\nWaiting for MSI and collecting diagnostics…")
                }
            }
        } catch {
            connection = nil
            scheduleRetry("Could not reach MSI. Waiting to retry.")
        }
    }
    func connectionEnded(_ ended: Process) {
        guard connection === ended else { return }
        connection = nil; pollTimer?.invalidate(); pollTimer = nil
        guard !stopping else { return }
        if ended.terminationStatus == 0 { NSApp.terminate(nil); return }
        if shouldRetry(ended.terminationStatus) {
            scheduleRetry("Connection unavailable. Your Ubuntu applications are not closed by reconnecting.")
        } else {
            showStatus("MSI needs attention before connecting.\nCheck authentication or certificate details in the connection log, then choose Retry Now.")
        }
    }
    func scheduleRetry(_ detail: String) {
        guard !stopping else { return }
        failures += 1
        let delay = retryDelay(failures)
        showStatus("\(detail)\nRetrying automatically in \(Int(delay)) seconds…")
        retryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in self.startConnection() }
    }
    @objc func retryNow() { startConnection() }
    @objc func stopConnecting() { NSApp.terminate(nil) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApp.terminate(nil); return false }
    func applicationWillTerminate(_ notification: Notification) {
        stopping = true; retryTimer?.invalidate(); pollTimer?.invalidate()
        if connection?.isRunning == true { connection?.terminate() }
    }
}
let app = NSApplication.shared
let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.regular)
let menu = NSMenu(); let applicationMenu = NSMenu()
applicationMenu.addItem(withTitle: "Quit MSI Remote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let item = NSMenuItem(); item.submenu = applicationMenu; menu.addItem(item); app.mainMenu = menu
app.run()
