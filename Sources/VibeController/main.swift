import AppKit
import MultitouchSupportShim

guard restrictDirectNetworking() == 0 else {
    fputs("Cannot restrict IP networking. VibeController will not start.\n", stderr)
    exit(1)
}


AppLogger.shared.log("process", "main entered")

let application = NSApplication.shared
let delegate = RemoteAppDelegate()

application.delegate = delegate
application.setActivationPolicy(.regular)
AppLogger.shared.log("process", "starting NSApplication run loop")
application.run()
