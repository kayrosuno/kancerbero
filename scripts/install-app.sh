#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Build/Products/Release/Kancerbero.app"

CLEAN=0
if [[ "${1:-}" == "--clean" ]]; then
    CLEAN=1
    shift
fi
DEST="${1:-/Applications/Kancerbero.app}"

if [[ ! -d "$APP" ]]; then
    echo "missing Release app: $APP" >&2
    echo "run scripts/build-release.sh first" >&2
    exit 1
fi

# Never replace the bundle underneath the running app.
pkill -x Kancerbero >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Kancerbero >/dev/null 2>&1 || break
    sleep 0.3
done

if [[ "$CLEAN" == "1" || ! -d "$DEST" ]]; then
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
else
    # Update in place so BackgroundTaskManagement keeps the app container.
    ditto "$APP" "$DEST"
    # Keep only the current daemon plist; drop files from older layouts.
    find "$DEST/Contents/Library/LaunchDaemons" -type f \
        ! -name 'uno.kayros.kancerbero.daemon.service.plist' -delete
fi

echo "installed: $DEST"
if [[ "$CLEAN" == "1" ]]; then
    echo "clean install: run 'sudo sfltool resetbtm', restart, then approve Kancerbero in Login Items"
fi
