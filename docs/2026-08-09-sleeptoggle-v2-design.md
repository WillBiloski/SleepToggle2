# SleepToggle v2 — Design

Date: 2026-08-09
Builds on: `2026-08-08-sleeptoggle-menubar-design.md` (v1). v1 shipped a working
one-click toggle. v2 adds an app icon, a redesigned menu, timer, battery floor, and a
global hotkey. The bundled `sleep-toggle.sh` remains the engine — no pmset/screensaver
logic is reimplemented in Swift.

## Menu bar icon
- Normal sleep: SF Symbol `moon.zzz` (template).
- Staying awake: SF Symbol `cup.and.saucer.fill` (template) — replaces v1's `bolt.fill`
  (which looked like a charging indicator).
- When an auto-revert timer is active, the status button ALSO shows remaining time as
  text next to the cup, e.g. `59m` / `1h 3m` / `<1m`. No text when idle or "until off".

## App icon (.icns)
A rounded-square coffee cup on a warm gradient, generated programmatically at build time.
- `Resources/make-icon.swift`: renders PNGs at 16,32,64,128,256,512,1024 (+@2x variants
  as required by iconutil) using AppKit/CoreGraphics — rounded-rect gradient background +
  a coffee cup glyph (drawn, or an SF Symbol rendered into the bitmap).
- `build.sh` runs it, assembles `AppIcon.iconset/`, and `iconutil -c icns` → `AppIcon.icns`
  copied into `Contents/Resources/`.
- `Info.plist` gains `CFBundleIconFile = AppIcon`.
This fixes the blank white icon in /Applications, the Launch-at-Login list, and dialogs.

## Redesigned menu
```
<status line, disabled>            "Staying awake — 59m left" / "Staying awake" / "Normal sleep"
──────────────
Prevent Sleep / Allow Sleep   <hotkey>     toggle; key-equivalent shows the current global hotkey
Stay awake for            ▸                 submenu
    15 minutes
    30 minutes
    1 hour
    2 hours
    Until I turn it off        (checkmark when active with no timer)
    Custom…                    (prompt for minutes)
──────────────
Preferences…              ⌘,
Launch at Login           (checkmark)
──────────────
Quit
```
- `menuWillOpen` refreshes state, labels, remaining-time, and checkmarks.

## Preferences window
A small `NSWindow` (`PreferencesWindow`), non-resizable, shown via "Preferences…" / ⌘,.
- **Shortcut recorder**: a custom control that captures a keyDown, extracts virtual keyCode
  + modifier flags, displays the combo, and persists it. Registered globally via Carbon
  `RegisterEventHotKey` (no Accessibility permission needed). Default `⌃⌥⌘S`; user-changeable.
  A "Clear" affordance disables the hotkey.
- **Battery floor**: checkbox "Allow sleep when battery drops below [ NN ]%" with a numeric
  stepper/field (5–95). Enabled state + threshold persisted.
- Opening the window temporarily sets activation policy to `.regular` (so the window can key
  and focus), and reverts to `.accessory` when it closes so no permanent Dock icon appears.

## Behavior
### Timer (auto-revert)
- Selecting a duration: ensure sleep is prevented (run script `off` if not already), then
  schedule a one-shot to run script `on` at expiry. Track `expiryDate`.
- Menu shows remaining time; status-button text updates on the existing poll tick.
- Manually choosing "Allow Sleep", "Until I turn it off", or a new duration cancels/resets
  the pending timer. Toggling off cancels it.
- "Custom…" prompts for minutes via a small input (NSAlert with an accessory text field).

### Battery monitor
- Polls `pmset -g batt` on a timer (~30s) — parses percentage and charging/discharging state.
- If sleep is prevented AND source is battery (discharging) AND percent < threshold AND the
  battery floor is enabled → run script `on` (re-allow sleep), cancel any pending timer, and
  post a notification.
- Notification via `osascript -e 'display notification "…" with title "SleepToggle"'` — works
  for an unsigned local app (shows as from "Script Editor"). The auto-revert happens
  regardless of whether the notification is delivered.
- Never acts while charging/plugged in.

### Persistence (UserDefaults)
- `hotKeyCode` (Int), `hotKeyModifiers` (Int), `hotKeyEnabled` (Bool).
- `batteryFloorEnabled` (Bool), `batteryFloorPercent` (Int).

## Code structure
`swiftc -O Sources/*.swift -o …/SleepToggle`. Split into focused files:
- `AppDelegate.swift` — app lifecycle, status item, menu build/refresh, activation policy.
- `SleepController.swift` — shell-out to bundled `sleep-toggle.sh` (`on`/`off`), `pmset -g`
  state query (whitespace-tolerant `SleepDisabled` parse from v1), failure alert.
- `TimerManager.swift` — schedule/cancel auto-revert, remaining-time formatting.
- `BatteryMonitor.swift` — poll `pmset -g batt`, threshold check, notification.
- `Hotkey.swift` — Carbon `RegisterEventHotKey` register/unregister + callback.
- `PreferencesWindow.swift` — window, shortcut recorder control, battery controls.
- (build-time only) `Resources/make-icon.swift` — icon generation, NOT compiled into the app.

## Verification
- `build.sh` compiles all `Sources/*.swift` cleanly; produces arm64 binary; generates and
  bundles `AppIcon.icns`; `plutil -lint Info.plist` OK; `iconutil` produced a valid .icns
  (`file AppIcon.icns`).
- `Resources/sleep-toggle.sh` still byte-identical to `~/.commands/sleep-toggle.sh`.
- Parse/logic sanity (as v1): tab/space-tolerant SleepDisabled parse.
- Timer math: minutes→remaining-time formatting checked for boundary values (0, <1m, 59m, 60m, 125m).
- Battery parse: `pmset -g batt` sample string parses to correct percent + charging state.
- install.sh unchanged in intent (sudoers rule + build + copy to /Applications).
- Runtime behaviors (live hotkey, notification delivery, actual battery trip) are
  user-verified after install — documented in the handoff.

## Out of scope (YAGNI)
Code signing/notarization, iCloud sync of settings, multiple hotkeys, per-app awake rules,
menu bar countdown as a live ticking second-by-second timer (minute-resolution is enough).
