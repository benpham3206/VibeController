import AppKit

AppLogger.shared.log("process", "main entered")

let application = NSApplication.shared
let delegate = RemoteAppDelegate()

application.delegate = delegate
// TMUX test mode runs as .accessory so VibeController doesn't steal focus
// from the target terminal when launching. Regular mode keeps the standard
// .regular policy so the settings window can be interacted with.
if ProcessInfo.processInfo.environment["VIBECTL_AUTORUN_TMUX_TEST"] != nil {
    application.setActivationPolicy(.accessory)
} else {
    application.setActivationPolicy(.regular)
}
AppLogger.shared.log("process", "starting NSApplication run loop")
application.run()
