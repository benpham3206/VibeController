# VibeController

Minimal macOS menu bar app for using an Apple TV Siri Remote as a pointer device on macOS.

## Design

- `HIDRemoteMonitor`: monitors Siri Remote button events through IOKit HID
- `RemoteSurfaceMonitor`: reads track surface frames through the private `MultitouchSupport` framework
- `RemoteInputCoordinator`: turns button and touch input into cursor, click, scroll, and system actions
- `MenuBarController`: exposes connection state and button mapping controls

## Build

```bash
cd /Users/mike/Developer/test-projects/VibeController
swift build
```

## Run

```bash
swift run
```

Grant Accessibility permission when prompted. Pair the remote in macOS Bluetooth settings first.

## Build App Bundle

```bash
/Users/mike/Developer/test-projects/VibeController/build_app.sh
open /Users/mike/Developer/test-projects/VibeController/VibeController.app
```

## Install Stable App

```bash
/Users/mike/Developer/test-projects/VibeController/install_app.sh
```

This installs the app to `~/Applications/VibeController.app`, re-registers it with Launch Services, and opens the installed copy.
