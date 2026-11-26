import AppKit
import Carbon

let script = Bundle.main.resourceURL!.appendingPathComponent("run-handoff")
let worker = DispatchQueue(label: "mouse.handoff")
var busy = false

func run(_ action: String) -> Bool {
    let task = Process()
    task.executableURL = script
    task.arguments = [action]
    do {
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    } catch {
        NSLog("Magic Mouse handoff: %@", error.localizedDescription)
        return false
    }
}

func take(_ destination: String) {
    guard !busy else { return }
    busy = true
    worker.async {
        let ok = run(destination)
        DispatchQueue.main.async {
            busy = false
            if !ok && destination == "mac" {
                let alert = NSAlert()
                alert.messageText = "Magic Mouse did not connect"
                alert.informativeText = "Turn the mouse off and on, then press Control–Option–Shift–M again."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
let handler: EventHandlerUPP = { _, _, _ in
    take("mac")
    return noErr
}
let installed = InstallEventHandler(GetApplicationEventTarget(), handler, 1, &event, nil, nil)
var reference: EventHotKeyRef?
let key = EventHotKeyID(signature: 0x4D4D5348, id: 1)
let registered = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey | shiftKey),
                                     key, GetApplicationEventTarget(), 0, &reference)
guard installed == noErr, registered == noErr else {
    NSLog("Magic Mouse shortcut registration failed: %d / %d", installed, registered)
    exit(1)
}
NSLog("Magic Mouse shortcut registered")

DispatchQueue.global(qos: .utility).async {
    while true {
        if run("wait") {
            DispatchQueue.main.async { take("ubuntu") }
        }
        Thread.sleep(forTimeInterval: 2)
    }
}
app.run()
