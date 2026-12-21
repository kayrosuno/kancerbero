#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Build/Products/Release/Kancerbero.app"
DEST="/Applications/Kancerbero.app"
source "$ROOT/scripts/lib/banner.sh"
kancerbero_banner "Instala la app Release en /Applications"

if [[ ! -d "$APP" ]]; then
    echo "missing Release app: $APP" >&2
    echo "run scripts/build-release.sh first" >&2
    exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$APP/Contents/Info.plist" 2>/dev/null || true)"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
    "$APP/Contents/Info.plist" 2>/dev/null || true)"

echo "release app: $APP"
echo "version: ${version:-unknown} (${build:-unknown})"

echo "checking signature"
if codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
    echo "codesign: valid"
else
    echo "warning: the app does not pass codesign --verify --deep --strict" >&2
fi

if spctl_out="$(spctl -a -vvv "$APP" 2>&1)"; then
    source="$(printf '%s\n' "$spctl_out" | sed -n 's/^source=//p' | head -1)"
    echo "gatekeeper: ${source:-accepted}"
else
    echo "warning: Gatekeeper rejected the app:" >&2
    printf '%s\n' "$spctl_out" >&2
fi

if xcrun stapler validate "$APP" >/dev/null 2>&1; then
    echo "notarization: stapled"
else
    echo "warning: no stapled notarization ticket" >&2
fi

# Finder cannot replace the bundle while the app is running.
if pgrep -x Kancerbero >/dev/null 2>&1; then
    echo "closing Kancerbero"
    pkill -x Kancerbero >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x Kancerbero >/dev/null 2>&1 || break
        sleep 0.3
    done
fi

# The login item outlives Kancerbero.app. Stop both launch domains so the next
# launch starts the newly installed binary and stale helpers die. LaunchServices
# uses the executable path as argv[0]; the SMAppService job uses the bundle id.
HELPER_EXEC="$DEST/Contents/Library/LoginItems/KancerberoMenuBar.app/Contents/MacOS/KancerberoMenuBar"
if pgrep -f "$HELPER_EXEC" >/dev/null 2>&1 \
   || pgrep -f '^uno\.kayros\.kancerbero\.menubar$' >/dev/null 2>&1; then
    echo "closing KancerberoMenuBar"
    pkill -f "$HELPER_EXEC" >/dev/null 2>&1 || true
    pkill -f '^uno\.kayros\.kancerbero\.menubar$' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f "$HELPER_EXEC" >/dev/null 2>&1 \
            || pgrep -f '^uno\.kayros\.kancerbero\.menubar$' >/dev/null 2>&1 \
            || break
        sleep 0.3
    done
    pkill -9 -f "$HELPER_EXEC" >/dev/null 2>&1 || true
    pkill -9 -f '^uno\.kayros\.kancerbero\.menubar$' >/dev/null 2>&1 || true
fi

cat <<EOF

Install Kancerbero with Finder (no terminal copy needed):

  1. Finder opens with Kancerbero.app selected and /Applications.
  2. Drag Kancerbero.app to /Applications and confirm "Replace".
     Authenticate if macOS asks; Finder keeps the app owned by you.
  3. Open /Applications/Kancerbero.app. If macOS asks, approve Kancerbero in
     System Settings > General > Login Items & Extensions.

Verify after the drag:

  defaults read "$DEST/Contents/Info" CFBundleVersion
  find "$DEST/Contents" -maxdepth 3 \\( -name 'KancerberoDaemon' -o -name '*daemon*.plist' \\) | sort
  codesign --verify --deep --strict --verbose=2 "$DEST"
  spctl -a -vvv "$DEST"
  xcrun stapler validate "$DEST"

Expected layout: Contents/MacOS/KancerberoDaemon,
Contents/Library/LaunchDaemons/uno.kayros.kancerbero.daemon.service.plist and
Contents/Library/LoginItems/KancerberoMenuBar.app.

EOF

open -R "$APP"
