import AppKit
import PlanetsCore

if CommandLine.arguments.contains("--check-spaces") {
    let app = NSApplication.shared
    let check = SpaceCheck()
    app.setActivationPolicy(.accessory)
    app.delegate = check
    withExtendedLifetime(check) { app.run() }
    exit(1)
}

guard Lifecycle.claimSingleInstance() else {
    FileHandle.standardError.write(Data("Planets is already running.\n".utf8))
    _ = IPC.request(["menubar"], timeout: 1)
    exit(0)
}
Lifecycle.watch()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
if let name = ProcessInfo.processInfo.environment["PLANETS_APPEARANCE"] {
    app.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
}
app.run()
