#!/bin/bash
#
# sleep-toggle.sh — turn macOS lid-close / idle sleep on or off.
#
# Usage:
#   sleeptoggle                 toggle; asks how long when turning sleep off
#   sleeptoggle on              allow sleep (lid close sleeps the Mac)
#   sleeptoggle off [time]      prevent sleep (stays awake, even with lid closed)
#   sleeptoggle claude on|off   allow sleep once Claude Code finishes
#   sleeptoggle status          show current state
#
# Needs sudo for `pmset -a disablesleep` (it'll prompt for your password).

set -euo pipefail

# Where we stash the screensaver idle time so we can restore it later.
SS_STATE_FILE="$HOME/.commands/.sleep-toggle-screensaver-idletime"
# Where we stash the PID of the caffeinate process we launch to hold a
# display/idle assertion (belt-and-suspenders alongside the screensaver key).
CAFFEINATE_PID_FILE="$HOME/.commands/.sleep-toggle-caffeinate-pid"
# When the stay-awake timer ends (epoch seconds); no file means no timer. The
# menu bar app reads this file and is what acts on it.
EXPIRY_FILE="$HOME/.commands/.sleep-toggle-expiry"
mkdir -p "$HOME/.commands"

APP_NAME="SleepToggle"
APP_PATH="/Applications/$APP_NAME.app"
APP_DEFAULTS="local.logan.SleepToggle"
MAX_MINUTES=1440  # 24h, same limit as the app

usage() {
  cat <<'EOF'
sleeptoggle — turn macOS lid-close / idle sleep on or off.

Usage:
  sleeptoggle                toggle current state (on->off / off->on); when
                             turning sleep off, asks how long to stay awake
  sleeptoggle on             allow sleep (lid close sleeps the Mac)
  sleeptoggle off [time]     prevent sleep (stays awake, even with lid closed),
                             for a set time if given: 45, 30m, 2h, 1h30m
  sleeptoggle claude on|off  allow sleep by itself once Claude Code finishes
  sleeptoggle status         show current state (read-only, no sudo)
  sleeptoggle --help         show this help

Note: on/off/toggle need sudo for `pmset -a disablesleep` (prompts for password).
EOF
}

# Current state: SleepDisabled = 1 means sleep is OFF (prevented).
is_disabled() {
  pmset -g | awk '/SleepDisabled/ {print $2}' | grep -q '^1$'
}

# Turn "45", "30m", "2h" or "1h30m" into minutes. Fails if it isn't a time
# between 1 minute and 24 hours.
parse_minutes() {
  local text minutes
  text=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]' |
    sed -E 's/hours?|hrs?/h/; s/minutes?|mins?/m/')
  if [[ "$text" =~ ^([0-9]{1,4})m?$ ]]; then
    minutes=$((10#${BASH_REMATCH[1]}))
  elif [[ "$text" =~ ^([0-9]{1,2})h(([0-9]{1,4})m?)?$ ]]; then
    minutes=$((10#${BASH_REMATCH[1]} * 60 + 10#${BASH_REMATCH[3]:-0}))
  else
    return 1
  fi
  (( minutes >= 1 && minutes <= MAX_MINUTES )) || return 1
  echo "$minutes"
}

# Ask how long to stay awake. Prints minutes, or nothing if skipped.
ask_minutes() {
  local answer
  while true; do
    read -r -p "How long should your Mac stay awake? (e.g. 45, 30m, 2h, 1h30m; Enter = until you turn it off) " answer || return 0
    [[ -z "${answer//[[:space:]]/}" ]] && return 0
    parse_minutes "$answer" && return 0
    echo "Sorry, '$answer' isn't a time I understand. Try 45, 30m, 2h or 1h30m (up to 24h)." >&2
  done
}

# The menu bar app runs the timer, the idle screen saver and the Claude Code
# check, so make sure it's there whenever sleep is turned off from a terminal.
ensure_app_running() {
  pgrep -x "$APP_NAME" >/dev/null 2>&1 && return
  if [[ -d "$APP_PATH" ]]; then
    open -g "$APP_PATH"
  else
    echo "Warning: $APP_PATH isn't installed (run install.sh), so the timer," >&2
    echo "idle screen saver and Claude Code check won't work." >&2
  fi
}

sleep_when_claude_done() {
  [[ "$(defaults read "$APP_DEFAULTS" sleepWhenClaudeDone 2>/dev/null || true)" == "1" ]]
}

set_sleep_when_claude_done() {
  case "$1" in
    on)  defaults write "$APP_DEFAULTS" sleepWhenClaudeDone -bool true
         echo "Will allow sleep once Claude Code finishes." ;;
    off) defaults write "$APP_DEFAULTS" sleepWhenClaudeDone -bool false
         echo "Won't watch Claude Code." ;;
    *)   echo "Usage: sleeptoggle claude on|off" >&2; exit 1 ;;
  esac
}

# Read the current screensaver idle time in seconds, or "" if unset (default).
screensaver_idletime() {
  defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null || true
}

# Prevent the screensaver from ever kicking in, saving the old value first.
disable_screensaver() {
  local current
  current=$(screensaver_idletime)
  # Only save if we're not already in the disabled state, so we don't
  # clobber the real value with a previously-written 0.
  if [[ "$current" != "0" ]]; then
    echo "${current:-unset}" > "$SS_STATE_FILE"
  fi
  echo "Disabling screensaver..."
  defaults -currentHost write com.apple.screensaver idleTime -int 0
}

# Restore the screensaver to whatever it was before we disabled it.
enable_screensaver() {
  echo "Restoring screensaver..."
  if [[ -f "$SS_STATE_FILE" ]]; then
    local saved
    saved=$(cat "$SS_STATE_FILE")
    if [[ "$saved" == "unset" || -z "$saved" ]]; then
      defaults -currentHost delete com.apple.screensaver idleTime 2>/dev/null || true
    else
      defaults -currentHost write com.apple.screensaver idleTime -int "$saved"
    fi
    rm -f "$SS_STATE_FILE"
  else
    # No saved state — fall back to the system default by removing our override.
    defaults -currentHost delete com.apple.screensaver idleTime 2>/dev/null || true
  fi
}

# Hold a display + idle sleep assertion via caffeinate so the display and
# screensaver never activate, even on macOS versions that ignore the
# screensaver `defaults` key above. Launched detached so it outlives this
# script; the PID file lets us stop exactly our own process (and avoids
# spawning duplicates).
start_caffeinate() {
  if [[ -f "$CAFFEINATE_PID_FILE" ]]; then
    local existing
    existing=$(cat "$CAFFEINATE_PID_FILE" 2>/dev/null || true)
    if [[ -n "$existing" ]] && kill -0 "$existing" 2>/dev/null; then
      return  # ours is already running
    fi
  fi
  echo "Starting caffeinate (display + idle assertion)..."
  nohup caffeinate -d -i >/dev/null 2>&1 &
  local pid=$!
  disown "$pid" 2>/dev/null || true
  echo "$pid" > "$CAFFEINATE_PID_FILE"
}

# Stop the caffeinate process we started (if any) and clear its PID file.
stop_caffeinate() {
  if [[ -f "$CAFFEINATE_PID_FILE" ]]; then
    local pid
    pid=$(cat "$CAFFEINATE_PID_FILE" 2>/dev/null || true)
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      echo "Stopping our caffeinate (pid $pid)..."
      kill "$pid" 2>/dev/null || true
    fi
    rm -f "$CAFFEINATE_PID_FILE"
  fi
}

print_status() {
  if is_disabled; then
    echo "Sleep is currently: OFF  (Mac will NOT sleep — even with the lid shut)"
    if [[ -s "$EXPIRY_FILE" ]]; then
      echo "Staying awake until: $(date -r "$(cat "$EXPIRY_FILE")" '+%a %-I:%M %p')"
    fi
  else
    echo "Sleep is currently: ON   (Mac sleeps normally on lid close / idle)"
  fi
  local ss
  ss=$(screensaver_idletime)
  if [[ "$ss" == "0" ]]; then
    echo "Screensaver is:      managed by the SleepToggle app"
  elif [[ -n "$ss" ]]; then
    echo "Screensaver is:      ON   (starts after ${ss}s idle)"
  else
    echo "Screensaver is:      ON   (system default idle time)"
  fi
  if sleep_when_claude_done; then
    echo "Claude Code:         sleep is allowed once it finishes"
  fi
  # Surface anything actively holding the Mac awake.
  local awake
  awake=$(pmset -g assertions | grep -E "PreventUserIdleSystemSleep|PreventSystemSleep|PreventUserIdleDisplaySleep" | grep "pid " || true)
  if [[ -n "$awake" ]]; then
    echo
    echo "Processes asserting wake locks:"
    echo "$awake" | sed 's/^/  /'
  fi
}

enable_sleep() {
  echo "Enabling sleep..."
  sudo pmset -a disablesleep 0
  rm -f "$EXPIRY_FILE"
  stop_caffeinate
  # Clear any other stray caffeinate processes holding an idle-sleep lock.
  if pgrep -x caffeinate >/dev/null 2>&1; then
    echo "Killing stray caffeinate process(es)..."
    pkill -x caffeinate || true
  fi
  enable_screensaver
  echo "Done. Sleep is ON."
}

# $1: minutes to stay awake, or empty for no timer.
disable_sleep() {
  local minutes="${1:-}"
  echo "Disabling sleep (Mac will stay awake, even with lid closed)..."
  sudo pmset -a disablesleep 1
  if [[ -n "$minutes" ]]; then
    echo "$(( $(date +%s) + minutes * 60 ))" > "$EXPIRY_FILE"
  else
    rm -f "$EXPIRY_FILE"
  fi
  disable_screensaver
  start_caffeinate
  # Skipped when the app itself is calling us (stdin isn't a terminal then).
  if [[ -t 0 ]]; then ensure_app_running; fi
  echo "Done. Sleep is OFF."
}

case "${1:-toggle}" in
  on|enable)   enable_sleep ;;
  off|disable)
    minutes=""
    if [[ $# -gt 1 ]]; then
      shift
      minutes=$(parse_minutes "$*") || {
        echo "Error: '$*' isn't a time. Try 45, 30m, 2h or 1h30m (up to 24h)." >&2
        exit 1
      }
    fi
    disable_sleep "$minutes"
    ;;
  claude)      set_sleep_when_claude_done "${2:-}"; exit 0 ;;
  status)      print_status; exit 0 ;;
  -h|--help|help) usage; exit 0 ;;
  toggle)
    if is_disabled; then
      enable_sleep
    else
      minutes=""
      if [[ -t 0 ]]; then minutes=$(ask_minutes); fi
      disable_sleep "$minutes"
    fi
    ;;
  *)
    echo "Error: unknown option '$1'" >&2
    echo >&2
    usage >&2
    exit 1
    ;;
esac

echo
print_status
