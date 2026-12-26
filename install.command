#!/bin/bash
# MacAssistant macOS 12 port - one-click install / unquarantine / verify / launch
# Pure ASCII on purpose: the previous Chinese-text version got mangled in
# transfer ("line 17: APP?: unbound variable"). The app is found dynamically.
#
# Usage: double-click this file, either inside the mounted .dmg (next to the
# .app) or in the same folder as the .dmg / .tar.gz / .zip / extracted .app.
# If double-click does nothing, run in Terminal:
#   bash ~/Downloads/install.command
set -o pipefail
cd "$(dirname "$0")" || exit 1

DEST_DIR="$HOME/Applications"
TMP_DIR="$(mktemp -d /tmp/ma-install.XXXXXX)"
MOUNT=""
CRASH_DIR="$HOME/Library/Logs/DiagnosticReports"

say()  { printf "\033[1;36m==> %s\033[0m\n" "$*"; }
ok()   { printf "\033[1;32m  OK: %s\033[0m\n" "$*"; }
warn() { printf "\033[1;33m[!] %s\033[0m\n" "$*"; }
cleanup() {
  [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet 2>/dev/null
  rm -rf "$TMP_DIR" 2>/dev/null
}
pause_exit() { read -r -p "Press Enter to close this window... " _; cleanup; exit "${1:-0}"; }
die()  { printf "\033[1;31m[FAIL] %s\033[0m\n" "$*"; pause_exit 1; }
trap cleanup EXIT

STAGE="$TMP_DIR/app"
mkdir -p "$STAGE"
FOUND=""

# 1a. app already next to this script (inside dmg or extracted folder)
SRC_APP="$(find . -maxdepth 2 -type d -name '*.app' 2>/dev/null | head -n 1)"
if [ -n "$SRC_APP" ]; then
  say "Found app next to script: $SRC_APP"
  cp -R "$SRC_APP" "$STAGE/" && FOUND="$STAGE/$(basename "$SRC_APP")"
fi

# 1b. .dmg in the same folder (preferred)
if [ -z "$FOUND" ]; then
  DMG="$(ls -1t *.dmg 2>/dev/null | head -n 1)"
  if [ -n "$DMG" ]; then
    say "Mounting $DMG"
    MOUNT="$TMP_DIR/mnt"; mkdir -p "$MOUNT"
    if hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT" -quiet; then
      A="$(find "$MOUNT" -maxdepth 2 -type d -name '*.app' 2>/dev/null | head -n 1)"
      if [ -n "$A" ]; then
        cp -R "$A" "$STAGE/" && FOUND="$STAGE/$(basename "$A")"
        ok "Extracted app from dmg"
      fi
    else
      warn "dmg mount failed, trying other archives"
      MOUNT=""
    fi
  fi
fi

# 1c. .tar.gz
if [ -z "$FOUND" ]; then
  TGZ="$(ls -1t *.tar.gz 2>/dev/null | head -n 1)"
  if [ -n "$TGZ" ]; then
    say "Extracting $TGZ"
    tar -xzf "$TGZ" -C "$STAGE" 2>/dev/null
    A="$(find "$STAGE" -maxdepth 2 -type d -name '*.app' 2>/dev/null | head -n 1)"
    [ -n "$A" ] && FOUND="$A"
  fi
fi

# 1d. .zip (last resort)
if [ -z "$FOUND" ]; then
  ZIP="$(ls -1t *.zip 2>/dev/null | head -n 1)"
  if [ -n "$ZIP" ]; then
    say "Extracting $ZIP"
    unzip -oq "$ZIP" -d "$STAGE" 2>/dev/null
    A="$(find "$STAGE" -maxdepth 3 -type d -name '*.app' 2>/dev/null | head -n 1)"
    [ -n "$A" ] && FOUND="$A"
  fi
fi

[ -n "$FOUND" ] || die "No .app / .dmg / .tar.gz / .zip found next to this script. Put them in the same folder (e.g. Downloads) and try again."

APP_BASE="$(basename "$FOUND")"
DEST_APP="$DEST_DIR/$APP_BASE"

# 2) install into ~/Applications (escapes App Translocation)
mkdir -p "$DEST_DIR"
if [ -d "$DEST_APP" ]; then
  say "Removing old copy: $DEST_APP"
  rm -rf "$DEST_APP"
fi
say "Installing to: $DEST_APP"
cp -R "$FOUND" "$DEST_APP" || die "Copy failed"

# 3) remove quarantine (the Gatekeeper block)
say "Removing com.apple.quarantine"
xattr -cr "$DEST_APP" 2>/dev/null
ok "Quarantine cleared"

# 4) re-sign only if verification fails
if ! codesign --verify --deep --strict "$DEST_APP" >/dev/null 2>&1; then
  warn "Signature check failed, re-signing ad-hoc locally"
  codesign --force --deep --sign - --preserve-metadata=identifier,entitlements,flags "$DEST_APP" 2>/dev/null \
    || codesign --force --deep --sign - "$DEST_APP" 2>/dev/null \
    || warn "Re-sign failed (app can still launch after quarantine removal)"
fi

# 5) self-check
say "Self-check"
EXE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo MacAssistant)"
EXE="$DEST_APP/Contents/MacOS/$EXE_NAME"
[ -x "$EXE" ] || die "Main executable missing - archive is incomplete"
ok "Executable: $EXE_NAME ($(lipo -archs "$EXE" 2>/dev/null || echo '?'))"
printf "    Min OS required: %s\n" "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo '?')"
printf "    This Mac:        %s\n" "$(sw_vers -productVersion)"

RES="$DEST_APP/Contents/Resources"
BUNDLE_BAD=0
for name in MacAssistant_MacAssistant MacAssistant_MacAssistantKit; do
  B="$RES/$name.bundle"
  if [ -d "$B" ]; then
    N="$(find "$B" -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "$N" -gt 0 ]; then ok "$name.bundle present ($N files)"; else warn "$name.bundle is EMPTY"; BUNDLE_BAD=1; fi
  else
    warn "MISSING: $name.bundle"; BUNDLE_BAD=1
  fi
done
[ "$BUNDLE_BAD" = "0" ] || warn "Resource bundles incomplete. This build no longer crashes on that, but reinstalling from the .dmg is recommended."

# 6) launch + liveness check
STAMP_FILE="$TMP_DIR/launch.stamp"
touch "$STAMP_FILE"
say "Launching"
open "$DEST_APP"
sleep 6
if pgrep -f "$EXE" >/dev/null 2>&1; then
  ok "App is running (process alive after 6s)"
  printf "    Look for the menu-bar icon. For Finder right-click menus enable\n"
  printf "    System Preferences > Extensions > Finder Extensions > MacAssistantFinderSync.\n"
  pause_exit 0
fi

warn "Process not alive - it may have crashed. Looking for a crash report..."
NEWEST="$(find "$CRASH_DIR" -name 'MacAssistant*.ips' -newer "$STAMP_FILE" 2>/dev/null | head -n 1)"
if [ -n "$NEWEST" ]; then
  printf "\nCrash report: %s\n" "$NEWEST"
  printf "Key lines:\n"
  grep -E 'exception|termination|"reason"|unable to find bundle|fatal|Assertion' "$NEWEST" 2>/dev/null | head -n 12 | sed 's/^/    /'
  printf "\nSend me this file: %s\n" "$NEWEST"
else
  printf "No fresh crash report found. Check Console.app > Crash Reports.\n"
fi
pause_exit 1
