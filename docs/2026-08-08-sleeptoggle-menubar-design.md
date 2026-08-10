# SleepToggle Menu Bar App — Design

Date: 2026-08-08

## Goal

A tiny, always-running macOS menu bar app that toggles the existing `sleep-toggle.sh`
sleep-prevention logic in one click, with **no password prompt** after a one-time setup.
Reuses the proven bash logic verbatim.

## Background

The user has `~/.commands/sleep-toggle.sh` (aliased `sleeptoggle`). When toggling sleep **off** it:
1. `sudo pmset -a disablesleep 1` — keeps the Mac awake even with the lid closed (**needs root**)
2. Disables the screensaver (`defaults -currentHost write com.apple.screensaver idleTime -int 0`)
3. On re-enable: restores the saved screensaver idle time and kills stray `caffeinate` processes

The only friction for a GUI is step 1 requiring root. We solve it with a tightly-scoped
passwordless sudoers rule.

## Architecture — three pieces

### 1. `sleep-toggle.sh` (copied into the bundle)
The existing script is the engine. A copy lives at `SleepToggle.app/Contents/Resources/sleep-toggle.sh`
so the app is self-contained. The user's `~/.commands/sleep-toggle.sh` is left untouched and keeps
working from the CLI. Logic preserved verbatim: `pmset -a disablesleep`, screensaver save/restore,
caffeinate cleanup. The Swift app shells out to it with `on` / `off`.

### 2. `SleepToggle.app` (new Swift menu bar app)
- `LSUIElement = true` (menu bar only, no Dock icon).
- Menu bar icon reflects state via SF Symbols:
  - Sleep **allowed** (normal): `moon.zzz`
  - Sleep **prevented** (staying awake): `bolt.fill`
- Menu contents:
  - Status line (disabled item): "Staying awake (lid-close safe)" / "Normal sleep"
  - Toggle item: "Prevent Sleep" ⇄ "Allow Sleep"
  - Separator
  - "Launch at Login" (checkbox, via `SMAppService.mainApp`)
  - "Quit"
- State detection: runs `pmset -g` and checks `SleepDisabled` (1 = prevented). Refreshed
  when the menu opens (`menuWillOpen`) and on a lightweight timer (~5s) so CLI toggles
  keep the icon in sync.
- Toggling: shells out to the bundled `sleep-toggle.sh` with `off` or `on` (async, off main thread),
  then refreshes state.

### 3. Setup / build: `install.sh`
- Writes `/etc/sudoers.d/sleeptoggle` with a tightly-scoped NOPASSWD rule:
  ```
  logan ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep *
  ```
  Written to a temp file, validated with `visudo -c -f <tmp>`, then installed with
  `install -m 0440 -o root -g wheel`. This is the single one-time password prompt.
- Builds the `.app` via `build.sh` and copies it to `/Applications`.

### Build system: `build.sh`
- Plain `swiftc` compile of `Sources/main.swift` (no Xcode project).
- Assembles the bundle layout:
  ```
  SleepToggle.app/Contents/
    Info.plist          (LSUIElement=true, bundle id, name, version)
    MacOS/SleepToggle   (compiled binary)
    Resources/sleep-toggle.sh
  ```
- Idempotent: rebuilds cleanly into `build/SleepToggle.app`.

## Project layout
```
~/Documents/dev/sleeptoggle/
  Sources/main.swift
  Resources/sleep-toggle.sh      (copy of the user's script)
  build.sh
  install.sh
  Info.plist                     (template)
  docs/2026-08-08-sleeptoggle-menubar-design.md
  build/SleepToggle.app          (build output; installed to /Applications)
```

## Verification
- `visudo -c -f` passes on the generated sudoers file.
- `build.sh` produces a launchable `.app`; icon appears in the menu bar; no Dock icon.
- Toggle **off** from the menu → `pmset -g | grep SleepDisabled` shows `1`, **no password prompt**;
  `defaults -currentHost read com.apple.screensaver idleTime` shows `0`.
- Toggle **on** → `SleepDisabled` back to `0`, screensaver idle time restored, no stray caffeinate.
- Running `sleeptoggle` from the CLI still works and the menu bar icon updates within the poll interval.

## Out of scope (YAGNI)
Notifications, a preferences window, custom icon artwork, code signing / notarization
(personal local app — right-click-open once to clear Gatekeeper).
