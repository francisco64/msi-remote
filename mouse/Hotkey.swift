import AppKit
import Carbon
import CoreBluetooth

let script = Bundle.main.resourceURL!.appendingPathComponent("run-handoff")
let worker = DispatchQueue(label: "mouse.handoff")
var busy = false

final class BluetoothPermission: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var completion: ((Bool) -> Void)?

    func request(_ completion: @escaping (Bool) -> Void) {
        if CBManager.authorization == .notDetermined {
            self.completion = completion
            manager = CBCentralManager(delegate: self, queue: nil)
        } else {
            completion(CBManager.authorization == .allowedAlways)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard CBManager.authorization != .notDetermined, let completion else { return }
        self.completion = nil
        manager = nil
        completion(CBManager.authorization == .allowedAlways)
    }
}

let bluetooth = BluetoothPermission()

func showAlert(_ message: String, _ instructions: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = instructions
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
}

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
    bluetooth.request { allowed in
        guard allowed else {
            busy = false
            showAlert("Bluetooth access is required",
                      "Allow Magic Mouse Handoff in System Settings → Privacy & Security → Bluetooth, then try again.")
            return
        }
        worker.async {
            let ok = run(destination)
            DispatchQueue.main.async {
                busy = false
                if !ok && destination == "mac" {
                    showAlert("Magic Mouse did not connect",
                              "Turn the mouse off and on, then press Control–Option–Shift–M again.")
                }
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
