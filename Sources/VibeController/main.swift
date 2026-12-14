import AppKit

AppLogger.shared.log("process", "main entered")

let application = NSApplication.shared
let delegate = RemoteAppDelegate()

application.delegate = delegate
application.setActivationPolicy(.regular)
AppLogger.shared.log("process", "starting NSApplication run loop")
application.run()
