#!/bin/bash
#
# sleep-toggle.sh — turn macOS lid-close / idle sleep on or off.
#
# Usage:
#   sleeptoggle           toggle current state
#   sleeptoggle on        allow sleep (lid close sleeps the Mac)
#   sleeptoggle off       prevent sleep (stays awake, even with lid closed)
#   sleeptoggle status    show current state
#
# Needs sudo for `pmset -a disablesleep` (it'll prompt for your password).

set -euo pipefail

# Where we stash the screensaver idle time so we can restore it later.
SS_STATE_FILE="$HOME/.commands/.sleep-toggle-screensaver-idletime"
# Where we stash the PID of the caffeinate process we launch to hold a
# display/idle assertion (belt-and-suspenders alongside the screensaver key).
CAFFEINATE_PID_FILE="$HOME/.commands/.sleep-toggle-caffeinate-pid"

usage() {
  cat <<'EOF'
sleeptoggle — turn macOS lid-close / idle sleep on or off.

Usage:
  sleeptoggle            toggle current state (on->off / off->on)
  sleeptoggle on         allow sleep (lid close sleeps the Mac)
  sleeptoggle off        prevent sleep (stays awake, even with lid closed)
  sleeptoggle status     show current state (read-only, no sudo)
  sleeptoggle --help     show this help

Note: on/off/toggle need sudo for `pmset -a disablesleep` (prompts for password).
EOF
}

# Current state: SleepDisabled = 1 means sleep is OFF (prevented).
is_disabled() {
  pmset -g | awk '/SleepDisabled/ {print $2}' | grep -q '^1$'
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
  else
    echo "Sleep is currently: ON   (Mac sleeps normally on lid close / idle)"
  fi
  local ss
  ss=$(screensaver_idletime)
  if [[ "$ss" == "0" ]]; then
    echo "Screensaver is:      OFF  (will never start)"
  elif [[ -n "$ss" ]]; then
    echo "Screensaver is:      ON   (starts after ${ss}s idle)"
  else
    echo "Screensaver is:      ON   (system default idle time)"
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
  stop_caffeinate
  # Clear any other stray caffeinate processes holding an idle-sleep lock.
  if pgrep -x caffeinate >/dev/null 2>&1; then
    echo "Killing stray caffeinate process(es)..."
    pkill -x caffeinate || true
  fi
  enable_screensaver
  echo "Done. Sleep is ON."
}

disable_sleep() {
  echo "Disabling sleep (Mac will stay awake, even with lid closed)..."
  sudo pmset -a disablesleep 1
  disable_screensaver
  start_caffeinate
  echo "Done. Sleep is OFF."
}

case "${1:-toggle}" in
  on|enable)   enable_sleep ;;
  off|disable) disable_sleep ;;
  status)      print_status; exit 0 ;;
  -h|--help|help) usage; exit 0 ;;
  toggle)
    if is_disabled; then enable_sleep; else disable_sleep; fi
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
