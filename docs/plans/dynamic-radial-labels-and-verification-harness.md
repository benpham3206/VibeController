# Plan: dynamic radial labels via Claude Code Stop hook + programmatic verification harness

## Context

Two linked workstreams:

1. **Feature**: radial overlay labels can be driven at runtime by a Claude Code Stop hook
   that writes `~/.vibecontroller/radial_labels.json`. VibeController reads it live and
   overrides its manual config at overlay-show time. Settings shows a live preview with a
   source indicator. A global "Press Return after paste" toggle (default ON) can be
   overridden per-load from the JSON.
2. **Verification**: the entire feature is driven and asserted from inside VibeController
   with zero Siri Remote involvement. A Developer sidebar section + a dedicated Paste
   Sink window + a "Run full loop" button lets us write test JSON, programmatically spawn
   the overlay, programmatically select a direction, observe the paste land in the Paste
   Sink, distinguish paste vs Return keystroke via `NSTextDidChangeNotification`, and
   report green/red assertions — all before touching the remote.

**Verified contract (from Claude Code docs):**

- Stop hook receives stdin JSON with `session_id`, `cwd`, `hook_event_name`,
  `transcript_path`.
- Last assistant message is NOT in stdin. Hook reads `transcript_path` (JSONL) and walks
  to the last assistant entry.
- Global config: `~/.claude/settings.json` with `hooks.Stop[].hooks[]` of
  `{type: "command", command}`.
- Stop hook is fire-and-forget; exit 0 is enough; no recursion risk since the hook only
  writes a file.

**Relevant existing code:**

- `RadialLabels` / `RadialEntry` in `Models.swift:184-285` — already Codable, already has
  `pressReturnAfterPaste: Bool` global field. Reuse.
- `RemoteInputCoordinator.spawnRadialOverlayAtCursor()` at `RemoteInputCoordinator.swift:150`
  and the HID long-press spawn around line 478 — both pass `configuration.radialLabels`.
  These are the two override injection points.
- `RadialOverlayController.show(at:labels:size:)` — label entry point for both real and
  test flows.
- `SystemActionDispatcher.pasteText(_:thenPressReturn:)` — already honors the bool. No
  change needed.
- `RadialOverlayPlaygroundViewController` — owns the settings preview, already updates
  `overlayView.labels` on edit.

## Fixed decisions

- JSON path: `~/.vibecontroller/radial_labels.json` (fixed, no per-project).
- Prompt format: user primes Claude up front to emit a fenced ```radial-labels``` block in
  the final message.
- Hook scope: global in `~/.claude/settings.json`, silent no-op when block missing.
- Live preview + live file watch enabled.
- "Press Return after paste": single global toggle, default ON.
- Debug panel: always visible as a Developer sidebar section (not gated behind build flag).
- Paste Sink: dedicated VibeController NSWindow with NSTextView.
- Return assertion: observe `NSTextDidChangeNotification` to distinguish paste vs Return
  keystroke.
- Keep Debug section after verification (regression harness for future changes).
- Check `AXIsProcessTrusted()` up front in the debug flow and bail with a clear error if
  not granted.

## Default flip

`RadialLabels.default` at `Models.swift:229` has `pressReturnAfterPaste: false`. Flip to
`true`. Affects fresh installs only; existing stored configs keep their value via
`ConfigurationStore`.

## Changes

### 1. JSON schema

Fixed path: `~/.vibecontroller/radial_labels.json`.

```json
{
  "version": 1,
  "updatedAt": "2026-04-11T14:23:00Z",
  "source": "claude-code-stop-hook",
  "sessionId": "abc-123",
  "cwd": "/Users/mike/Developer/...",
  "pressReturnAfterPaste": true,
  "options": {
    "up":    { "shortLabel": "Approve",  "content": "LGTM, shipping." },
    "right": { "shortLabel": "Nit",      "content": "nit: rename X to Y" },
    "down":  { "shortLabel": "Question", "content": "why do we ..." },
    "left":  { "shortLabel": "Block",    "content": "blocking: ..." }
  }
}
```

- `version: 1` for forward-compat (provider rejects unknown versions).
- Metadata fields (`updatedAt`, `source`, `sessionId`, `cwd`) drive the Settings indicator.
- `pressReturnAfterPaste` optional; if missing, provider inherits stored default.

### 2. Shared prompt format

You ask Claude up front: "end your final message with a fenced block tagged
`radial-labels` in this exact format":

````
```radial-labels
up | Approve | LGTM, shipping.
right | Nit | nit: rename X to Y
down | Question | why do we ...
left | Block | blocking: ...
```
````

- Pipe-delimited: `direction | shortLabel | content`.
- Must have all four directions.
- No literal newlines in `content` (V1).
- Optional line inside the fence: `press-return: false` — overrides the Settings
  checkbox for this load.
- If the block is absent or malformed, hook exits 0 silently — no JSON written, no error
  surfaced.

### 3. Stop hook script

New file `~/.vibecontroller/hooks/save-radial-labels.py` (python3 shebang, chmod +x):

1. Read stdin JSON: `transcript_path`, `session_id`, `cwd`, `hook_event_name`.
2. If `hook_event_name != "Stop"`, exit 0.
3. Open `transcript_path` JSONL, find last entry with `message.role == "assistant"`,
   join text content blocks.
4. Regex-extract ```radial-labels ...``` block.
5. Parse 4 lines into direction/label/content; parse optional `press-return:` line.
6. Build JSON payload (schema above), atomic write: `.tmp` → `os.replace`.
7. On any parse failure, print to stderr and exit 0 (silent no-op).

### 4. Hook installation

One-time manual edit to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "Stop": [
      { "matcher": "", "hooks": [
        { "type": "command", "command": "/Users/mike/.vibecontroller/hooks/save-radial-labels.py" }
      ]}
    ]
  }
}
```

Empty `matcher` = every Stop. Hook's silent-no-op-on-malformed behavior makes global
install safe. Document in README.

### 5. `RadialLabelsOverrideProvider` (new file)

`Sources/VibeController/RadialLabelsOverrideProvider.swift`, `@MainActor`:

- Fixed path: `~/.vibecontroller/radial_labels.json` via `NSHomeDirectory()`.
- Creates `~/.vibecontroller/` on init if missing.
- `func currentOverride(inheritedPressReturn: Bool) -> Override?` — stat + decode on
  demand, nil if missing/malformed/wrong version.
- `struct Override`: `labels: RadialLabels`, `updatedAt: Date`, `source: String`,
  `sessionId: String?`, `cwd: String?`, `pressReturnExplicit: Bool?`.
- File watch via `DispatchSourceFileSystemObject` on the parent directory (not the file —
  fs watchers detach on rename replace; dir watch catches `os.replace`).
- 150ms debounce, then re-read, then call `onOverrideChanged: ((Override?) -> Void)?`.
- Closure callback style, matches the rest of VibeController.

### 6. Coordinator read-through

In `RemoteInputCoordinator`:

- New init param: `overrideProvider: RadialLabelsOverrideProvider`.
- At both spawn sites (`spawnRadialOverlayAtCursor` line 150, HID long-press line 478):
  - `let effective = overrideProvider.currentOverride(inheritedPressReturn: configuration.radialLabels.pressReturnAfterPaste)?.labels ?? configuration.radialLabels`
  - Pass `effective` to `radialOverlayController.show`.
- Read-through only. Never writes to `ConfigurationStore` from the override. Manual config
  stays as fallback.

### 7. Settings UI: live preview + source indicator + press-return checkbox

In `RadialOverlayPlaygroundViewController`:

- Accept `RadialLabelsOverrideProvider` from `SettingsWindowController`.
- Subscribe to `onOverrideChanged`:
  - Update `overlayView.labels` to `override?.labels ?? manualLabels`.
  - Update source indicator label: "Source: Manual" or "Source: Claude Code session
    (2m ago) · *cwd*".
  - When override is active: disable the 4 text fields (read-only) and show a "Revert to
    manual" button that deletes the JSON (file watch flips it back).
- New "Press Return after paste" checkbox:
  - Bound to `configuration.radialLabels.pressReturnAfterPaste`.
  - Default ON (enforced in `RadialLabels.default`).
  - Persists via existing `onRadialLabelsChanged` callback.
  - When override has `pressReturnExplicit != nil`, show info dot: "(overridden by
    current session)".

### 8. RemoteAppDelegate wiring

In `applicationDidFinishLaunching`:

- Instantiate `RadialLabelsOverrideProvider()` before the coordinator.
- Pass to `RemoteInputCoordinator.init` and `SettingsWindowController.init`.
- Start file watch immediately so any existing JSON is picked up at launch.

## 9. Debug automation harness

### Paste Sink window

New file `Sources/VibeController/PasteSinkWindow.swift`:

- Borderless-titled `NSWindow`, ~500×240, positioned bottom-right of main screen.
- Content: single `NSTextView` (editable, focusable, monospace).
- Hidden by default; shown only while a debug flow runs; auto-hides on pass.
- Owned by `RemoteAppDelegate`.
- `func reset()` clears text, clears change log, becomes key + first responder.
- `func capturedText() -> String` returns `textView.string`.
- Change-notification logging: registers for `NSText.didChangeNotification` on the text
  view, records `(timestamp, snapshotString)` into a buffer on each fire. `func
  changeLog() -> [(Date, String)]` exposes it.
  - Distinguishes paste vs Return:
    - Paste = ONE notification where the string jumps from empty to the full content.
    - Return keystroke = SECOND notification where the string grows by exactly one
      trailing `\n`.
  - If `pressReturnAfterPaste: true`, assertion expects 2 notifications.
  - If `pressReturnAfterPaste: false`, assertion expects 1 notification, no trailing
    newline.

### Developer sidebar section

Add to `SettingsSection` (or whichever enum drives the sidebar). New
`DebugPanelViewController` (new file).

Panel contents:

**Section A: JSON override controls**

- "Write sample override (press-return ON)" — writes known-good JSON with sentinel
  strings.
- "Write sample override (press-return OFF)" — same, `pressReturnAfterPaste: false`.
- "Delete override" — removes the JSON.
- Live status line: shows what `overrideProvider.currentOverride` reports now (updates on
  file-watch callback).

**Section B: Manual simulation**

- "Spawn overlay at cursor" — calls `coordinator.spawnRadialOverlayAtCursor()`.
- Four buttons: "Simulate ring: up / down / left / right" — each calls
  `radialOverlayController.selectDirection(.ringUp)` etc.
- "Simulate center click" — invokes the `onCenterClicked` path wired in the previous
  turn.
- "Dismiss overlay" — `radialOverlayController.dismiss()`.

**Section C: Automated end-to-end**

- "Run full loop" (async button):
  1. Check `AXIsProcessTrusted()`. If false, show red error with "Grant Accessibility"
     button wired to the existing `onRequestAccessibilityAccess` callback, bail.
  2. Generate a sentinel UUID for this run.
  3. Write JSON override with content strings containing the UUID.
  4. `await Task.sleep(.milliseconds(200))` for file-watch debounce + provider reload.
  5. Show Paste Sink, `reset()`, `makeKeyAndOrderFront`, `NSApp.activate`.
  6. `await Task.sleep(.milliseconds(100))` for focus settle.
  7. `coordinator.spawnRadialOverlayAtCursor()`.
  8. `await Task.sleep(.milliseconds(100))` for overlay show animation.
  9. `radialOverlayController.selectDirection(.ringUp)` — paste fires into focused Paste
     Sink.
  10. `await Task.sleep(.milliseconds(400))` — covers paste CGEvent + Return CGEvent
      round-trip.
  11. Read `pasteSink.changeLog()` and `pasteSink.capturedText()`.
  12. Assert:
      - Captured text contains the sentinel UUID substring (proves the override was
        honored, not stale manual config).
      - If press-return ON: `changeLog.count == 2`, last entry ends with `\n`, delta
        between entries is "single trailing `\n`".
      - If press-return OFF: `changeLog.count == 1`, no trailing `\n`.
  13. Render green ✓ or red ✗ in the panel with the captured string and change log shown
      verbatim.
  14. Auto-hide Paste Sink on pass; leave it visible on fail so the actual text is
      inspectable.
- "Run all four directions" — runs steps 1-14 for each ring direction.
- "Run full suite" — combines "all four" × {press-return ON, press-return OFF} = 8
  assertions.

### What the harness verifies

- JSON write → file watch → provider live reload.
- Override takes precedence over manual config at show time.
- Overlay renders with correct labels.
- `selectDirection` looks up the right entry in the effective labels.
- `SystemActionDispatcher.pasteText(_:thenPressReturn:)` actually pastes into a focused
  surface.
- `pressReturnAfterPaste` toggle changes behavior.
- All of this with zero remote involvement.

### What the harness does NOT verify

- HID → coordinator wiring (long-press spawn, ring button dispatch).
- Bluetooth/connection state merge.
- Physical Siri Remote button plumbing.

## Implementation order

1. `RadialLabelsOverrideProvider` + JSON schema + coordinator read-through.
2. Paste Sink window + `DebugPanelViewController` skeleton with Sections A & B.
3. Developer sidebar section wired into `SettingsWindowController`.
4. "Run full loop" automated button with AX check + change-log assertions.
5. Default flip (`pressReturnAfterPaste: true`) + "Press Return after paste" checkbox in
   Radial Overlay settings.
6. Live preview + source indicator + revert button in
   `RadialOverlayPlaygroundViewController`.
7. Run the harness, all 8 assertions green, before writing a single line of the hook.
8. Stop hook script + install snippet.
9. Real Claude Code session test.
10. README section.

## Critical files

- `Sources/VibeController/Models.swift` — default flip at line 229.
- `Sources/VibeController/RadialLabelsOverrideProvider.swift` (new).
- `Sources/VibeController/PasteSinkWindow.swift` (new).
- `Sources/VibeController/DebugPanelViewController.swift` (new).
- `Sources/VibeController/SidebarViewController.swift` — add `.developer` section.
- `Sources/VibeController/SettingsWindowController.swift` — register developer section,
  pass override provider + paste sink to debug panel.
- `Sources/VibeController/RemoteInputCoordinator.swift` — override provider param,
  read-through at spawn sites (lines ~150, ~478).
- `Sources/VibeController/RemoteAppDelegate.swift` — instantiate provider + paste sink,
  wire into coordinator + settings.
- `Sources/VibeController/RadialOverlayPlaygroundViewController.swift` — subscribe to
  override, source indicator, press-return checkbox, revert button.
- `~/.vibecontroller/hooks/save-radial-labels.py` (new, outside repo).
- `README.md`.

## Tradeoffs

- File watch granularity: watching parent dir re-fires on any write there. Fine for V1.
- Paste Sink focus stealing is visible each test run. Auto-hides on pass.
- 200ms/400ms sleeps are heuristic; bump if flaky under load.
- Security: once JSON is in place, overlay pastes whatever Claude wrote into whatever app
  has focus. Settings preview is the review surface.
- `press-return:` inline override is a small scope bump kept per decision.
- Schema `version: 1` reserved for future bumps.

## Verification

- `swift build` clean.
- `./build_app.sh` + pkill + open.
- Harness-only verification (before any hook work):
  - All 8 automated assertions green in "Run full suite".
  - Edit JSON with a text editor while Settings is open, preview updates within ~200ms,
    source indicator flips to "Claude Code session".
  - Click "Revert to manual", JSON deleted, preview flips back.
- After hook install:
  - Prime a real Claude Code session with the format request.
  - Let session end.
  - `cat ~/.vibecontroller/radial_labels.json` — confirm written.
  - Run "Run full suite" again — confirm still green with Claude's actual content.
