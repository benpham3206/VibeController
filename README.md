# VibeController for an already paired remote

Use macOS Bluetooth settings for pairing. Run `swift test` and `./install_app.sh` to install without launching. Launch manually when ready. The local build uses ad hoc signing by default. Accessibility lets the app send clicks and shortcuts to the focused app.

This fork disables Bluetooth discovery, diagnostic logging, script actions, snippet pasting, and the developer harness. It checks Apple vendor and product metadata before attaching button and touch callbacks. Missing or unfamiliar metadata disables that input. This filter cannot authenticate a device. USB-C remote compatibility still needs hardware verification.

The app starts listening when it opens; choose Pause Listening in the menu bar to ignore the remote. It uses a private multitouch framework and runs outside App Sandbox, but a process sandbox profile denies all IP networking before the app starts (`scripts/check-network.c` tests this). Existing preferences and earlier logs remain on disk.

## Archived upstream documentation

The following describes the original project. Its features, permissions and setup instructions differ from this fork.

# VibeController

<img width="1100" height="672" alt="image" src="https://github.com/user-attachments/assets/35f3baa1-e93d-43eb-89fd-5a0fa7a9000b" />


Use the **Apple TV Siri Remote** as a pointer, trackpad, and macro pad for your Mac.

VibeController is a menu-bar app for macOS that turns a paired Siri Remote into
a Bluetooth input device for the desktop: the touch surface drives the cursor,
the buttons run configurable actions (clicks, media keys, keyboard shortcuts,
Mission Control, Dictation, custom shortcuts), and a radial paste overlay lets
you fire prewritten snippets into any focused text field.

> Status: hobby project. Tested with the 2nd-gen aluminium Siri Remote
> (A2540) on macOS 13+. Expect rough edges.

---

## Features

- **Cursor control** via the Siri Remote touch surface (normalized to macOS
  display coordinates, with per-frame spike gating and tunable cursor scale).
- **Button mapping UI** — assign short-press and long-press actions to every
  button on the remote. Supported actions:
  - Mouse: Left Click, Right Click, Scroll Up, Scroll Down
  - Media: Play/Pause, Next Track, Previous Track, Volume Up/Down
  - System: Mission Control, Dictation, Space, Escape
  - Keyboard: any custom shortcut (recorded by pressing keys)
  - Overlay: spawn the radial paste overlay
- **Radial paste overlay** — long-press a bound button to open a floating
  4-sector overlay (Up/Down/Left/Right), swipe the touch surface to select a
  sector, release to paste that sector's content into the focused field.
  Optionally press Return after paste to auto-submit.
- **Ring-zone actions** — map the four trackpad edges (Ring Up/Down/Left/Right)
  as discrete buttons, or let the touch surface stay a trackpad.
- **Bluetooth panel** — built-in scanner + connect/disconnect, so you don't
  have to bounce into System Settings every time the remote goes to sleep.
- **Live permissions status** — Accessibility trust state re-checks whenever
  you navigate to the Permissions panel.
- **Menu-bar presence** — status item shows connection state; clicking it
  opens the settings window.

---

## Requirements

- macOS 13 (Ventura) or later
- Apple TV Siri Remote (2nd gen recommended — the aluminium "A2540" with the
  clickpad). 1st-gen glass-trackpad remotes are not tested.
- An Apple Developer signing identity for a stable build (optional — see
  [Building](#building)).
- Xcode command-line tools (for `swift build` + `codesign`).

---

## Pairing the Siri Remote with your Mac

The Siri Remote talks Bluetooth LE. Pairing is slightly different from
pairing an AirPod or a Magic Mouse because the remote doesn't have a dedicated
"pairing" button — you have to put it into advertising mode manually.

### 1. Put the remote into pairing mode

Hold **TV/Home** + **Volume Up** simultaneously for **5 seconds**. Keep them
held until you see the remote appear in the Mac's Bluetooth list. On the
2nd-gen remote there is no LED, so just watch the Bluetooth scanner on your
Mac — the remote shows up as something like `Apple TV Remote` or
`Siri Remote`.

### 2. Pair from macOS

**Option A — System Settings (simplest):**

1. Open **System Settings > Bluetooth**.
2. With the remote in pairing mode, it appears under "Nearby Devices".
3. Click **Connect**. macOS pairs and the remote shows as "Connected".

**Option B — VibeController's built-in Bluetooth panel:**

1. Launch VibeController and open **Settings > Bluetooth**.
2. Click **Scan**. The panel lists nearby BLE peripherals and flags entries
   that look like a Siri Remote.
3. Click **Connect** next to the remote.

### 3. Grant Accessibility permission

VibeController needs Accessibility access to synthesize mouse clicks, keyboard
events, and trackpad scroll events. On first launch:

1. macOS prompts for Accessibility.
2. Open **System Settings > Privacy & Security > Accessibility**.
3. Toggle VibeController on.
4. Back in the app, open **Settings > Permissions**. The badge should flip to
   **Granted** (the panel re-checks every time you navigate to it).

### 4. Verify connection

The menu-bar icon turns active when both:

- **HID** (button events) is connected, and
- **Multitouch** (touch surface frames) is connected.

If one half doesn't come up, wake the remote by clicking any button — the
touch surface stream only starts when the remote is awake.

---

## Installing

### Pre-built bundle (from source)

```bash
git clone https://github.com/michaello/VibeController.git
cd VibeController
./build_app.sh
open ./VibeController.app
```

The build produces `VibeController.app` in the repo root. Drag it into
`/Applications` if you want it discoverable by Spotlight, or use the included
installer which copies it into `~/Applications`:

```bash
./install_app.sh
```

### Signing

`build_app.sh` tries to sign with an Apple Development certificate so macOS
remembers your Accessibility and Bluetooth grants across rebuilds. The default
signing identity baked into the script is a placeholder — override it with
your own:

```bash
# Use your own Developer ID:
VIBE_SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./build_app.sh

# Or ad-hoc sign (fine for trying it out, but macOS will re-prompt for TCC
# grants on every rebuild because the code hash changes):
VIBE_SIGN_IDENTITY="-" ./build_app.sh
```

List your available identities with:

```bash
security find-identity -v -p codesigning
```

---

## Building

### From source (SwiftPM)

```bash
swift build          # debug build into .build/debug/
swift run            # build + run as a raw binary (no .app bundle)
./build_app.sh       # rebuild the .app bundle with codesigning
```

VibeController links against the **private `MultitouchSupport` framework** at
`/System/Library/PrivateFrameworks/MultitouchSupport.framework`. This is how
it reads raw touch frames from the Siri Remote surface. `Package.swift`
already injects the `-F` path and `-framework` flag, so `swift build` Just
Works on Apple Silicon. If Apple removes or renames this framework in a
future macOS release, VibeController's cursor path will stop working.

---

## Usage

### The settings window

Open it from the menu-bar icon. Sidebar sections:

- **Buttons** — assign short-press and long-press actions per button. There
  is a live diagram of the Siri Remote pinned alongside that highlights which
  button you're editing.
- **Trackpad** — tune cursor scale, scroll scale, long-press duration, and
  Ring Behavior (Auto / Ring Actions / Trackpad / Disabled).
- **Radial Overlay** — edit the four direction labels and paste contents,
  toggle "press Return after paste", and live-preview the overlay that
  appears when you trigger it.
- **Permissions** — live Accessibility trust status + one-click re-prompt.
- **Bluetooth** — scan, connect, disconnect, and see which device is paired.

### Default bindings

| Button       | Short Press       | Long Press      |
|--------------|-------------------|-----------------|
| TV / Home    | Right Click       | —               |
| Menu         | Mission Control   | —               |
| Select       | Left Click        | Radial Overlay  |
| Play / Pause | Play / Pause      | —               |
| Volume Up    | Volume Up         | —               |
| Volume Down  | Volume Down       | —               |
| Siri         | Dictation (Fn×2)  | —               |
| Mute / Power | —                 | —               |

Every binding is editable in **Settings > Buttons**.

### Radial overlay

Long-press Select (or whichever button you bind to `Radial Overlay`) to spawn
a floating ring with four sectors. While holding, drag the touch surface
toward a sector and release to paste that sector's contents at the cursor.
Release near the center to cancel. Edit the sector labels and contents in
**Settings > Radial Overlay**.

### Dynamic radial labels from Claude Code

The four radial overlay sectors can be driven at runtime by a
**Claude Code Stop hook**. Claude ends each turn by including a fenced block
tagged `radial-labels` in its final message; a Python hook script reads the
block, writes `~/.vibecontroller/radial_labels.json`, and VibeController's
file watcher picks it up live. Next time you spawn the overlay it shows the
options Claude just proposed, and selecting one pastes that content into the
focused text field (and optionally presses Return to submit).

Typical use: ask Claude a question, let it answer with 4 canned responses
("Approve / Nit / Question / Block"), then long-press Select on the remote,
swipe toward the response you want, release — done. No typing.

**Wire format** — Claude's final assistant message must contain a fenced
block with four pipe-delimited lines, one per direction:

````
```radial-labels
up    | Approve  | LGTM, shipping.
right | Nit      | nit: rename X to Y
down  | Question | why do we ...
left  | Block    | blocking: ...
```
````

Optional additional line inside the fence overrides the "Press Return after
paste" toggle for this one load:

```
press-return: false
```

All four directions must be present. Content cannot contain literal newlines
(v1 schema). If the block is missing or malformed, the hook is a silent
no-op — Claude Code never fails because of it.

**Install the hook:**

1. The hook script ships with this repo at `hooks/save-radial-labels.py`.
   Copy it to `~/.vibecontroller/hooks/save-radial-labels.py` and `chmod +x`:

   ```bash
   mkdir -p ~/.vibecontroller/hooks
   cp hooks/save-radial-labels.py ~/.vibecontroller/hooks/save-radial-labels.py
   chmod +x ~/.vibecontroller/hooks/save-radial-labels.py
   ```

2. Register it as a Claude Code Stop hook in `~/.claude/settings.json`:

   ```json
   {
     "hooks": {
       "Stop": [
         { "matcher": "", "hooks": [
           { "type": "command",
             "command": "/Users/YOU/.vibecontroller/hooks/save-radial-labels.py" }
         ]}
       ]
     }
   }
   ```

   Empty `matcher` fires the hook on every Stop event. Because the hook is a
   silent no-op when no `radial-labels` fence is present, this is safe to
   install globally — it only writes when Claude actually produces a block.

3. Ask Claude to include a `radial-labels` fence in its final message. For
   example, as a project preamble: *"When you reach a decision point, end
   your message with a fenced block tagged `radial-labels` listing four
   short responses I can pick from."*

**Settings > Radial Overlay** shows a live source indicator. When no
override is active the indicator reads `source: manual`. When Claude's hook
has written an override it switches to
`source: override (claude-code-stop-hook, session=<id>)` in orange, and a
**Revert to manual** button appears — click it to delete the JSON and fall
back to your manual config.

**Developer verification harness.** The hidden **Developer** sidebar section
(only visible when `VIBECTL_AUTORUN_HARNESS=1` or when you scroll to the
bottom of the sidebar) runs an 8-assertion end-to-end test of the full flow:
write an override → re-read through the coordinator → show the overlay →
select each direction → assert the paste landed in a focused `NSTextView`
with the right change-notification pattern. Useful if you change any part of
the paste/override path and want to prove it still works without touching
the remote.

---

## Architecture (high level)

- **`HIDRemoteMonitor`** — IOKit HID callbacks for remote button events.
- **`RemoteSurfaceMonitor`** — `MultitouchSupport` frame callbacks for touch
  surface deltas. Runs the per-frame spike gate and dispatch clamp that stop
  the cursor from teleporting on driver glitches.
- **`CursorController`** — wraps `CGWarpMouseCursorPosition` and
  `CGEventPost` for cursor moves, clicks, and scroll.
- **`SystemActionDispatcher`** — turns a `ButtonActionKind` into a CGEvent
  (mouse click, media key, keyboard shortcut, Mission Control, etc).
- **`RemoteInputCoordinator`** — glues button + touch events into cursor
  moves, clicks, long-press detection, and radial overlay lifecycle.
- **`RadialOverlayController`** — owns the floating `NSPanel`, the spring
  animations (show/dismiss/bump), and the sector hit-testing while the
  overlay is active.
- **`ConfigurationStore`** — persists bindings, cursor scale, radial labels,
  etc., to `~/Library/Application Support/VibeController/config.json`.
- **`SettingsWindowController`** + the various `*PanelViewController` files —
  AppKit settings UI.

---

## Troubleshooting

**"Cursor doesn't move"** — open **Settings > Permissions** and confirm
Accessibility is Granted. The badge reflects live AX state. If it still says
Not Granted after toggling it on in System Settings, toggle it off and back
on; macOS sometimes needs the nudge.

**"Buttons work but the touch surface doesn't"** — the remote's multitouch
stream only starts when the remote is awake. Click any button to wake it.
If that doesn't fix it, disconnect and reconnect from **Settings > Bluetooth**.

**"macOS keeps re-prompting for Accessibility on every launch"** — you're
probably using ad-hoc signing. Pass a real Developer ID via
`VIBE_SIGN_IDENTITY=...` when you run `./build_app.sh`.

**"Remote won't pair"** — confirm you're holding TV/Home + Volume Up for a
full 5 seconds. If the remote was previously paired to an Apple TV, it can
stay silently bonded; unpair it from the Apple TV first, or hold the two
buttons for the full duration.

---

## License

Personal project — no license file, use at your own risk.
VibeController links against Apple's private `MultitouchSupport` framework,
which means this will never ship on the Mac App Store and may break on any
future macOS version.
