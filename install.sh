#!/bin/bash
#
# install.sh — one-time sudoers setup, then build and install SleepToggle.app.
# Safe to re-run.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Preflight: we need swiftc (from the Xcode Command Line Tools) to build the app.
if ! command -v swiftc >/dev/null 2>&1; then
  echo "error: 'swiftc' not found. Install the Xcode Command Line Tools first:" >&2
  echo "         xcode-select --install" >&2
  exit 1
fi

# Scope the passwordless rule to whoever is installing, so this works on any
# machine that clones the repo (not just the original author's username).
INSTALL_USER="$(id -un)"
SUDOERS_RULE="$INSTALL_USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep *"
SUDOERS_DEST="/etc/sudoers.d/sleeptoggle"

echo "== Step 1: passwordless sudo rule for pmset =="

TMP_SUDOERS="$(mktemp /tmp/sleeptoggle-sudoers.XXXXXX)"
trap 'rm -f "$TMP_SUDOERS"' EXIT

printf '%s\n' "$SUDOERS_RULE" > "$TMP_SUDOERS"

echo "Validating sudoers syntax with visudo..."
if ! visudo -cf "$TMP_SUDOERS"; then
  echo "error: generated sudoers rule failed validation; aborting." >&2
  exit 1
fi

if [[ -f "$SUDOERS_DEST" ]] && cmp -s "$TMP_SUDOERS" "$SUDOERS_DEST"; then
  echo "Sudoers rule already installed at $SUDOERS_DEST; skipping."
else
  echo
  echo ">>> About to install $SUDOERS_DEST — this is the ONE-TIME password prompt. <<<"
  echo
  sudo install -m 0440 -o root -g wheel "$TMP_SUDOERS" "$SUDOERS_DEST"
  echo "Installed $SUDOERS_DEST."
fi

echo
echo "== Step 2: build and install the app =="

./build.sh

APP_SRC="build/SleepToggle.app"
APP_DEST="/Applications/SleepToggle.app"

if [[ -d "$APP_DEST" ]]; then
  echo "Removing previous $APP_DEST..."
  rm -rf "$APP_DEST"
fi

echo "Copying $APP_SRC to $APP_DEST..."
cp -R "$APP_SRC" "$APP_DEST"

echo "Launching SleepToggle..."
open "$APP_DEST"

echo
echo "Done. SleepToggle is installed and running from $APP_DEST."
