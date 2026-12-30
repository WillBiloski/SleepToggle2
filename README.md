# SleepToggle

A tiny macOS **menu bar app** and terminal command that keep your Mac awake, even
with the lid closed. Set a timer, or let it stay awake until your Claude Code
sessions finish. It protects the screen and the battery while you're away.

<sub>☕ = staying awake &nbsp;·&nbsp; 🌙 = normal sleep</sub>

This is a fork of [loganprosser/SleepToggle](https://github.com/loganprosser/SleepToggle).
It adds the timer question in the terminal, the idle screen saver, the Claude Code
features, and sleep at 5% battery.

## Features

- **One-click toggle** from the menu bar to prevent / allow sleep.
- **Lid-close safe** — uses `pmset -a disablesleep`, so the Mac stays awake even
  when the lid is shut.
- **Stops display sleep too** — turns off macOS's own screensaver timer and holds a
  `caffeinate -d -i` display/idle assertion while awake, then restores your
  previous screensaver setting when you allow sleep again.
- **Auto-revert timer** — "Stay awake for" 15m / 30m / 1h / 2h / custom, then it
  re-allows sleep automatically. The menu bar shows the countdown. Typing
  `sleeptoggle` in a terminal asks for the time too.
- **Allow Sleep When Claude Finishes** *(opt-in)* — stays awake while any Claude
  Code session is working, then re-allows sleep. See below.
- **Notify When Claude Needs You** — a notification when a Claude Code session is
  waiting for your answer or finishes a longer task. See below.
- **Screen Saver When Idle** — while staying awake, starts the screen saver after
  5 minutes without input to protect the display. The Mac keeps running.
- **Battery floor** — optionally allow sleep automatically when the battery
  drops below a threshold (on battery only), so you don't drain it flat.
- **Sleep at 5% battery when idle** — on battery at 5% or below, puts the Mac to
  sleep once nobody has touched it for 5 minutes. See below.
- **Global hotkey** — toggle from anywhere; default `⌃⌥⌘S`, changeable in
  Preferences (no Accessibility permission needed).
- **Keep Screen Active** *(opt-in)* — simulates real user input every 30s so
  macOS never crosses the idle threshold. See below.
- **Launch at Login** toggle.
- **No password prompts** after a one-time setup (see below).

## Requirements

- macOS 13 or later. This version was built and tested on macOS 27.
- Xcode Command Line Tools (`xcode-select --install`) — provides `swiftc` to
  build the app. Nothing else; no third-party dependencies.

## Install

```sh
git clone https://github.com/WillBiloski/SleepToggle2.git
cd SleepToggle2
./install.sh
```

`install.sh` will:

1. Install a **passwordless sudo rule** for `pmset` (this is the *only* time it
   asks for your password — see [Security](#security-the-sudo-rule)).
2. Build `SleepToggle.app` and copy it to `/Applications`.
3. Install the `sleeptoggle` command as `~/.commands/sleep-toggle.sh`, and show
   the alias to add to `~/.zshrc` if you don't have it yet.
4. Launch the app — the coffee-cup / moon icon appears in your menu bar.

> **First launch (Gatekeeper):** the app isn't signed with an Apple developer
> certificate, so macOS may block it the first time. If so, right-click
> `SleepToggle.app` in `/Applications` → **Open** → **Open**. You only need to do
> this once.

> **Can't see the icon?** If your menu bar is full, macOS hides it. On recent
> versions, click `«` in the menu bar, then hold ⌘ and drag the icon to the right.

To **update** after `git pull`, just run `./install.sh` again.

## Usage

### In the terminal

```sh
sleeptoggle                # toggle; asks how long to stay awake (Enter = no limit)
sleeptoggle off            # prevent sleep
sleeptoggle off 1h30m      # prevent sleep for a set time
sleeptoggle on             # allow sleep
sleeptoggle claude on      # allow sleep once Claude Code finishes (or: off)
sleeptoggle status         # show current state (no sudo)
```

"On" and "off" refer to sleep, so `off` keeps the Mac awake. Times can be written as
`45`, `30m`, `2h` or `1h30m`, up to 24 hours. A timer set here and one set in the
menu are the same timer.

The menu bar app is what acts on the timer, the idle screen saver and the Claude
check, so the command opens it if it isn't running.

### In the menu bar

Click the icon:

- **Prevent Sleep / Allow Sleep** — toggle (or press your global hotkey).
- **Stay awake for ▸** — pick a duration; sleep is re-allowed automatically when
  it expires. "Until I turn it off" keeps it awake with no timer.
- **Allow Sleep When Claude Finishes**, **Notify When Claude Needs You**,
  **Sleep at 5% Battery When Idle**, **Screen Saver When Idle** and **Keep Screen
  Active** — turn each one on or off; details below.
- **Preferences…** (`⌘,`) — set the global hotkey and the battery floor.
- **Launch at Login** — start SleepToggle automatically. Without it, the timer,
  screen saver, alerts and battery rules only work once you've opened the app.

### Screen Saver When Idle

On by default. It holds off while another app is keeping the display on, such as
a video or a call, unless that app has done so for over 4 hours (a sign it forgot
to let go). It never starts while **Keep Screen Active** is on. If your Mac asks
for a password when the screen saver starts, it will here too.

To change the 5 minutes, set a number of seconds and relaunch the app:

```sh
defaults write local.logan.SleepToggle screenSaverIdleSeconds -float 600
```

### Allow Sleep When Claude Finishes

Covers every Claude Code session on the Mac, whichever terminal it runs in. Sleep
is allowed 2 minutes after the last one stops working. If a timer is also set,
SleepToggle waits for both: the timer is a minimum, and Claude can extend it.

- A session waiting for your permission or answer keeps the Mac awake for up to 30
  minutes, so you can still answer from your phone, then counts as finished.
- A session that has finished but left a background command running (such as a
  dev server) counts as working for 30 minutes, then as finished.
- A session that is idle between scheduled runs (`/loop`, for example) counts as
  finished.
- If no session has worked since you turned sleep off, it keeps waiting.

It reads the status files Claude Code keeps in `~/.claude/sessions`. Those aren't
a documented format, so if a future version changes them the Mac may stay awake
longer than it should; the timer and battery floor still apply.

### Notify When Claude Needs You

On by default; macOS asks you to allow notifications the first time the app runs.
You get one when a Claude Code session:

- has been waiting for your permission or answer for 10 seconds, or
- finishes after working for a minute or more.

If nothing shows up, check System Settings → Notifications → SleepToggle, and
whether a Focus mode is on; you can add SleepToggle to a Focus's allowed apps.

Clicking it brings forward the app that session runs in, such as VS Code or
Terminal. The notification shows the session's name, and nothing leaves your Mac.

For alerts on your phone, use Claude Code's own: install the Claude mobile app,
turn on "Push when actions required" in Claude Code's `/config`, and connect the
session with `/remote-control`. See the
[Remote Control docs](https://code.claude.com/docs/en/remote-control).

### Sleep at 5% Battery When Idle

On by default. It wins over everything else that keeps the Mac awake, including a
timer and a Claude session that is still working, and applies even when sleep is
allowed. Plugging in stops it.

Only a real keyboard, mouse or trackpad counts as someone being there. Input made
by software, such as Claude controlling the screen or **Keep Screen Active**, does
not, and neither does someone controlling the Mac remotely. No permission is
needed and nothing you type is read: pointer events say whether a program sent
them, and for keyboards only the number of events is checked.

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

Allow sleep first (`sleeptoggle on`), or the Mac will stay awake with nothing left
to turn that off. Quit the app, then:

```sh
sudo rm /etc/sudoers.d/sleeptoggle     # remove the passwordless rule
rm -rf /Applications/SleepToggle.app   # remove the app
rm ~/.commands/sleep-toggle.sh         # remove the terminal command
```

Also delete the `alias sleeptoggle=` line from `~/.zshrc`.

(To also disable Launch at Login, toggle it off in the menu first, or remove it
from System Settings → General → Login Items.)

## How it works

- **`Resources/sleep-toggle.sh`** is the engine. On *prevent* it runs
  `sudo pmset -a disablesleep 1`, disables the screensaver, and starts a
  detached `caffeinate -d -i`. On *allow* it reverses all of that. This same
  script is bundled inside the app and can be used standalone from the CLI.
- **`Sources/*.swift`** is the menu bar app (AppKit, no Xcode project): status
  item + menu, timer, battery monitor, Carbon global hotkey, and a Preferences
  window. It shells out to the bundled script to prevent or allow sleep.
  - `AwakeSession` decides when the timer and Claude are both done.
  - `ClaudeMonitor` reads what each Claude Code session is doing;
    `ClaudeAlerts` and `Notifier` turn that into notifications.
  - `IdleScreenSaver` starts the screen saver.
  - `BatteryMonitor` and `HardwareInput` handle the battery rules and tell real
    input from software input.
- **`~/.commands/.sleep-toggle-expiry`** holds the timer's end time, shared by the
  script and the app.
- **`build.sh`** compiles the Swift sources with `swiftc`, generates the app
  icon (`Resources/make-icon.swift` → `iconutil`), and assembles and ad-hoc signs
  `build/SleepToggle.app`. The signature is what lets it show notifications.

## Building without installing

```sh
./build.sh
open build/SleepToggle.app
```

(Toggling still needs the sudo rule from `install.sh`, or it'll prompt / fail.)

## License

MIT — see [LICENSE](LICENSE).
