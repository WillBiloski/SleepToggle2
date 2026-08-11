# SleepToggle

A tiny macOS **menu bar app** that keeps your Mac awake — even with the lid
closed — in one click. It's a friendly front end for a `pmset`-based shell
script, with an auto-revert timer, a battery safety floor, and a global hotkey.

<sub>☕ = staying awake &nbsp;·&nbsp; 🌙 = normal sleep</sub>

## Features

- **One-click toggle** from the menu bar to prevent / allow sleep.
- **Lid-close safe** — uses `pmset -a disablesleep`, so the Mac stays awake even
  when the lid is shut.
- **Stops the screensaver too** — disables the screensaver and holds a
  `caffeinate -d -i` display/idle assertion while awake, then restores your
  previous screensaver setting when you allow sleep again.
- **Auto-revert timer** — "Stay awake for" 15m / 30m / 1h / 2h / custom, then it
  re-allows sleep automatically. The menu bar shows the countdown.
- **Battery floor** — optionally allow sleep automatically when the battery
  drops below a threshold (on battery only), so you don't drain it flat.
- **Global hotkey** — toggle from anywhere; default `⌃⌥⌘S`, changeable in
  Preferences (no Accessibility permission needed).
- **Keep Screen Active** *(opt-in)* — simulates real user input every 30s so
  macOS never crosses the idle threshold. See below.
- **Launch at Login** toggle.
- **No password prompts** after a one-time setup (see below).

## Requirements

- macOS 13 or later (built and tested on macOS 26).
- Xcode Command Line Tools (`xcode-select --install`) — provides `swiftc` to
  build the app. Nothing else; no third-party dependencies.

## Install

```sh
git clone https://github.com/loganprosser/SleepToggle.git
cd SleepToggle
./install.sh
```

`install.sh` will:

1. Install a **passwordless sudo rule** for `pmset` (this is the *only* time it
   asks for your password — see [Security](#security-the-sudo-rule)).
2. Build `SleepToggle.app` and copy it to `/Applications`.
3. Launch it — the coffee-cup / moon icon appears in your menu bar.

> **First launch (Gatekeeper):** the app is not code-signed, so macOS may block
> it the first time. If so, right-click `SleepToggle.app` in `/Applications` →
> **Open** → **Open**. You only need to do this once.

To **update** after `git pull`, just run `./install.sh` again.

## Usage

Click the menu bar icon:

- **Prevent Sleep / Allow Sleep** — toggle (or press your global hotkey).
- **Stay awake for ▸** — pick a duration; sleep is re-allowed automatically when
  it expires. "Until I turn it off" keeps it awake with no timer.
- **Preferences…** (`⌘,`) — set the global hotkey and the battery floor.
- **Launch at Login** — start SleepToggle automatically.

### Keep Screen Active

Some Macs are MDM-managed with a configuration profile that force-enables the
screensaver/auto-lock at a fixed idle time (e.g. 600s) and silently overrides
any user-level `defaults`/`pmset` idle-time change — neither that nor
`caffeinate` reliably stops it. **Keep Screen Active** is an opt-in checkbox
item in the menu that works around this the only reliable way: it posts a
tiny, effectively invisible synthetic mouse-moved event (net-zero position
change) every 30 seconds, which macOS treats as genuine user activity and
uses to reset its idle timer.

- **Requires Accessibility permission.** The first time you enable it,
  SleepToggle opens System Settings → Privacy & Security → Accessibility and
  prompts you to grant access. Until granted, the synthetic events are
  silently dropped and idle time keeps advancing normally; once granted, it
  starts working immediately — no relaunch needed.
- **It overrides your Mac's auto-lock while it's on** — including an
  IBM-enforced screensaver policy. That's the point, but it means the Mac
  will *not* lock or start its screensaver on idle as long as this is
  enabled. Turn it off (uncheck the menu item) when you no longer need the
  screen kept active.

There's also a command-line equivalent (the same engine the app runs):

```sh
sleeptoggle            # toggle
sleeptoggle off        # prevent sleep
sleeptoggle on         # allow sleep
sleeptoggle status     # show current state (no sudo)
```

## Security: the sudo rule

`pmset -a disablesleep` requires root. To avoid a password prompt on every
toggle, `install.sh` adds a **narrowly scoped** rule at
`/etc/sudoers.d/sleeptoggle`:

```
<your-username> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep *
```

This allows *only* `pmset -a disablesleep` to run without a password — nothing
else. The rule is validated with `visudo -cf` before it's installed. Screensaver
and `caffeinate` changes run as your normal user and need no elevated rights.

## Uninstall

```sh
sudo rm /etc/sudoers.d/sleeptoggle     # remove the passwordless rule
rm -rf /Applications/SleepToggle.app   # remove the app
```

(To also disable Launch at Login, toggle it off in the menu first, or remove it
from System Settings → General → Login Items.)

## How it works

- **`Resources/sleep-toggle.sh`** is the engine. On *prevent* it runs
  `sudo pmset -a disablesleep 1`, disables the screensaver, and starts a
  detached `caffeinate -d -i`. On *allow* it reverses all of that. This same
  script is bundled inside the app and can be used standalone from the CLI.
- **`Sources/*.swift`** is the menu bar app (AppKit, no Xcode project): status
  item + menu, timer, battery monitor, Carbon global hotkey, and a Preferences
  window. It shells out to the bundled script — the sleep/screensaver logic
  lives in one place.
- **`build.sh`** compiles the Swift sources with `swiftc`, generates the app
  icon (`Resources/make-icon.swift` → `iconutil`), and assembles
  `build/SleepToggle.app`.

## Building without installing

```sh
./build.sh
open build/SleepToggle.app
```

(Toggling still needs the sudo rule from `install.sh`, or it'll prompt / fail.)

## License

MIT — see [LICENSE](LICENSE).
