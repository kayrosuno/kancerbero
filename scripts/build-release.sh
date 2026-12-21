#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEAM="${DEVELOPMENT_TEAM:-AK37TK8X2Y}"

cd "$ROOT"
source "$ROOT/scripts/lib/version.sh"
source "$ROOT/scripts/lib/banner.sh"
kancerbero_banner "Compila y verifica la release Developer ID"

# Release artifacts must come from a committed tree: publish-release.sh tags
# HEAD and publish-appcast.sh publishes what was built. Fail here instead of
# after a full Release build.
if [[ -n "$(git status --porcelain)" ]]; then
    echo "working tree is not clean; commit or stash before releasing" >&2
    git status --short >&2
    exit 1
fi

SIGNING="$ROOT/Config/Signing.local.xcconfig"
if [[ ! -f "$SIGNING" ]]; then
    echo "missing $SIGNING" >&2
    echo "copy Config/Signing.local.xcconfig.example and fill in KANCERBERO_APP_PROFILE" >&2
    echo "and KANCERBERO_FILTER_PROFILE / KANCERBERO_MENUBAR_PROFILE with the Developer ID profile names/UUIDs" >&2
    exit 1
fi

for var in KANCERBERO_APP_PROFILE KANCERBERO_FILTER_PROFILE KANCERBERO_MENUBAR_PROFILE; do
    if ! grep -Eq "^[[:space:]]*${var}[[:space:]]*=[[:space:]]*[^[:space:]]+" "$SIGNING"; then
        echo "$var is empty in $SIGNING" >&2
        echo "release builds need Developer ID provisioning profiles (see docs/verification.md)" >&2
        exit 1
    fi
done

identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
if [[ "$identities" != *"Developer ID Application"* ]]; then
    echo "no Developer ID Application identity in the keychain" >&2
    echo "create one from Xcode > Settings > Accounts > Manage Certificates (+)," >&2
    echo "then regenerate the Developer ID provisioning profiles for it" >&2
    exit 1
fi

# Xcode rewrites CODE_SIGN_IDENTITY/CODE_SIGN_STYLE in the target settings when
# Signing & Capabilities is touched, which silently downgrades Release to Apple
# Development and makes notarization fail. Verify the resolved settings first.
target_settings() {
    xcodebuild -project Kancerbero.xcodeproj -target "$1" \
        -configuration Release -showBuildSettings 2>/dev/null || true
}

setting_value() {
    local settings="$1" key="$2"
    awk -v key="$key" '
        $1 == key { sub(/^[[:space:]]*[^=]*= /, ""); print; exit }
    ' <<<"$settings"
}

require_setting() {
    local target="$1" key="$2" expected="$3" value
    value="$(setting_value "$(target_settings "$target")" "$key")"
    if [[ "$value" != "$expected" ]]; then
        echo "$target Release: $key is '${value:-<unset>}', expected '$expected'" >&2
        echo "remove the Release overrides from project.pbxproj (Xcode re-adds them" >&2
        echo "when you edit Signing & Capabilities); see docs/verification.md" >&2
        exit 1
    fi
}

require_empty_setting() {
    local target="$1" key="$2" value
    value="$(setting_value "$(target_settings "$target")" "$key")"
    value="${value%\"}"
    value="${value#\"}"
    if [[ -n "$value" ]]; then
        echo "$target Release: $key is '$value', expected empty" >&2
        echo "the daemon must not have an App ID or provisioning profile; see docs/verification.md" >&2
        exit 1
    fi
}

# The identity may be the literal "Developer ID Application" or a certificate
# fingerprint pinned in Signing.local when several Developer ID identities exist.
require_developer_id_identity() {
    local target="$1" value
    value="$(setting_value "$(target_settings "$target")" CODE_SIGN_IDENTITY)"
    if [[ "$value" != "Developer ID Application" && ! "$value" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        echo "$target Release: CODE_SIGN_IDENTITY is '${value:-<unset>}', expected a Developer ID identity" >&2
        exit 1
    fi
}

require_developer_id_identity Kancerbero
require_developer_id_identity KancerberoFilter
require_developer_id_identity KancerberoDaemon
require_developer_id_identity KancerberoMenuBar
require_setting Kancerbero CODE_SIGN_STYLE Manual
require_setting KancerberoFilter CODE_SIGN_STYLE Manual
require_setting KancerberoMenuBar CODE_SIGN_STYLE Manual
require_setting Kancerbero DEVELOPMENT_TEAM "$TEAM"
require_setting KancerberoFilter DEVELOPMENT_TEAM "$TEAM"
require_setting KancerberoMenuBar DEVELOPMENT_TEAM "$TEAM"
require_empty_setting KancerberoDaemon PRODUCT_BUNDLE_IDENTIFIER

for target in Kancerbero KancerberoFilter KancerberoMenuBar; do
    value="$(setting_value "$(target_settings "$target")" PROVISIONING_PROFILE_SPECIFIER)"
    if [[ -z "$value" ]]; then
        echo "$target Release: no PROVISIONING_PROFILE_SPECIFIER resolved" >&2
        echo "check KANCERBERO_APP_PROFILE / KANCERBERO_FILTER_PROFILE / KANCERBERO_MENUBAR_PROFILE in $SIGNING" >&2
        exit 1
    fi
done

# Signing identity, style and hardened runtime come from the xcconfigs.
# Do not pass DEVELOPMENT_TEAM on the command line: command-line settings
# override every target and would make Xcode derive an App ID (and therefore a
# restricted application-identifier entitlement) for the daemon tool.
# Clean and build are separate so the generated version xcconfig survives the
# clean. The incremental build has also been observed to reuse a stale
# FilterCore.o for the system extension, so Release always recompiles it.
xcodebuild -project Kancerbero.xcodeproj -scheme Kancerbero \
    -configuration Release -derivedDataPath build clean

./scripts/prepare-build-version.sh
export KANCERBERO_VERSION_PREPARED=1

COMPONENTS="$ROOT/Config/ComponentVersions.xcconfig"

# Xcode writes literal MARKETING_VERSION / CURRENT_PROJECT_VERSION overrides
# into project.pbxproj when a target's version is edited in General > Identity.
# They shadow the component xcconfigs and only surface after a full build in
# the filter version check, so verify the resolved values before building.
require_setting KancerberoFilter MARKETING_VERSION \
    "$(kancerbero_component_value "$COMPONENTS" KANCERBERO_FILTER_MARKETING_VERSION)"
require_setting KancerberoFilter CURRENT_PROJECT_VERSION \
    "$(kancerbero_component_value "$COMPONENTS" KANCERBERO_FILTER_BUILD_VERSION)"

xcodebuild -project Kancerbero.xcodeproj -scheme Kancerbero \
    -configuration Release -derivedDataPath build build

APP="$ROOT/build/Build/Products/Release/Kancerbero.app"
EXT="$APP/Contents/Library/SystemExtensions/uno.kayros.kancerbero.filter.systemextension"
DAEMON="$APP/Contents/MacOS/KancerberoDaemon"
PRODUCT_DAEMON="$ROOT/build/Build/Products/Release/KancerberoDaemon"

# The launchd Label, the MachServices key, the BundleProgram path and
# KancerberoXPCNames.machService must stay in sync, or the app ships a daemon it
# cannot reach.
DAEMON_PLIST_DIR="$APP/Contents/Library/LaunchDaemons"
MAIN_DAEMON_PLIST="$DAEMON_PLIST_DIR/uno.kayros.kancerbero.daemon.service.plist"

require_daemon_plist() {
    if [[ ! -f "$1" ]]; then
        echo "missing embedded daemon plist: $1" >&2
        exit 1
    fi
    plutil -lint "$1" >/dev/null
}

require_daemon_plist "$MAIN_DAEMON_PLIST"

mach_matches="$(sed -n 's/^[[:space:]]*public static let machService = "\([^"]*\)".*/\1/p' \
    "$ROOT/Sources/KancerberoCore/Wire/KancerberoXPC.swift")"
if [[ "$(printf '%s\n' "$mach_matches" | grep -c . || true)" -ne 1 ]]; then
    echo "expected exactly one KancerberoXPCNames.machService in KancerberoXPC.swift" >&2
    exit 1
fi
plist_matches="$(sed -n 's/^[[:space:]]*private static let daemonServicePlist = "\([^"]*\)".*/\1/p' \
    "$ROOT/Sources/Kancerbero/AppModel.swift")"
if [[ "$(printf '%s\n' "$plist_matches" | grep -c . || true)" -ne 1 \
    || "$plist_matches" != "$(basename "$MAIN_DAEMON_PLIST")" ]]; then
    echo "AppModel.daemonServicePlist ('$plist_matches') does not name $MAIN_DAEMON_PLIST" >&2
    exit 1
fi

main_label="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$MAIN_DAEMON_PLIST")"
main_machs="$(python3 - "$MAIN_DAEMON_PLIST" <<'PY'
import json, plistlib, sys
with open(sys.argv[1], "rb") as handle:
    plist = plistlib.load(handle)
print(json.dumps(plist.get("MachServices", {}), separators=(",", ":")))
PY
)"
if [[ "$main_label" != "$mach_matches" || "$main_machs" != "{\"$mach_matches\":true}" ]]; then
    echo "daemon Label/MachServices do not match KancerberoXPCNames.machService '$mach_matches'" >&2
    exit 1
fi

main_bundle_program="$(/usr/libexec/PlistBuddy -c 'Print :BundleProgram' "$MAIN_DAEMON_PLIST")"
if [[ "$main_bundle_program" != "Contents/MacOS/KancerberoDaemon" ]]; then
    echo "daemon BundleProgram is '${main_bundle_program:-<unset>}', expected Contents/MacOS/KancerberoDaemon" >&2
    exit 1
fi
if [[ -e "$DAEMON_PLIST_DIR/KancerberoDaemon" ]]; then
    echo "the daemon executable must not live in Contents/Library/LaunchDaemons; move it to Contents/MacOS" >&2
    exit 1
fi

MENUBAR="$APP/Contents/Library/LoginItems/KancerberoMenuBar.app"
if [[ ! -d "$MENUBAR" ]]; then
    echo "missing embedded menu bar login item: $MENUBAR" >&2
    exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$MENUBAR/Contents/Info.plist" 2>/dev/null)" != "true" ]]; then
    echo "menu bar login item is not LSUIElement; it would show a Dock icon" >&2
    exit 1
fi
# Defense in depth: LaunchServices must not open a second copy. smd/launchd
# launches are handled by AppModel and the helper's file lock.
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMultipleInstancesProhibited' \
        "$MENUBAR/Contents/Info.plist" 2>/dev/null)" != "true" ]]; then
    echo "menu bar login item does not set LSMultipleInstancesProhibited" >&2
    exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MENUBAR/Contents/Info.plist" 2>/dev/null)" \
      != "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null)" ]]; then
    echo "menu bar login item version does not match the app" >&2
    exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$MENUBAR/Contents/Info.plist" 2>/dev/null)" \
      != "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null)" ]]; then
    echo "menu bar login item build does not match the app" >&2
    exit 1
fi
MENUBAR_ENTITLEMENTS="$(codesign -d --entitlements :- "$MENUBAR" 2>/dev/null || true)"
for entitlement in group.uno.kayros.kancerbero \
                   com.apple.developer.networking.networkextension \
                   content-filter-provider-systemextension; do
    if [[ "$MENUBAR_ENTITLEMENTS" != *"$entitlement"* ]]; then
        echo "menu bar login item is missing entitlement $entitlement" >&2
        echo "enable Content Filter on the login item app ID and regenerate its Developer ID profile" >&2
        exit 1
    fi
done

# The built app is authoritative: the generated xcconfig may already belong to
# a different build.
kancerbero_read_app_version "$APP"

FILTER_MARKETING="$(kancerbero_component_value "$COMPONENTS" KANCERBERO_FILTER_MARKETING_VERSION)"
FILTER_BUILD="$(kancerbero_component_value "$COMPONENTS" KANCERBERO_FILTER_BUILD_VERSION)"
DAEMON_MARKETING="$(kancerbero_component_value "$COMPONENTS" KANCERBERO_DAEMON_MARKETING_VERSION)"
DAEMON_BUILD="$(kancerbero_component_value "$COMPONENTS" KANCERBERO_DAEMON_BUILD_VERSION)"

kancerbero_require_filter_version "$APP" "$FILTER_MARKETING" "$FILTER_BUILD"

if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null \
    || git rev-parse -q --verify "refs/tags/v$BUILD" >/dev/null; then
    echo "tag v$VERSION already exists" >&2
    exit 1
fi
LAST_BUILD="$(kancerbero_last_tag_build "$ROOT")"
if [[ -n "$LAST_BUILD" && "$BUILD" -le "$LAST_BUILD" ]]; then
    echo "build $BUILD is not greater than the last release tag ($LAST_BUILD)" >&2
    exit 1
fi

# The daemon prints its compile-time app and component identities when it is
# not launched with --daemon.
daemon_out="$("$PRODUCT_DAEMON" 2>&1 | head -1 || true)"
if [[ "$daemon_out" != *"$VERSION"* || "$daemon_out" != *"$BUILD"* \
    || "$daemon_out" != *"$DAEMON_MARKETING"* || "$daemon_out" != *"$DAEMON_BUILD"* ]]; then
    echo "daemon reports '${daemon_out:-<no output>}'" >&2
    echo "expected app $VERSION ($BUILD) and daemon $DAEMON_MARKETING ($DAEMON_BUILD)" >&2
    exit 1
fi

# A component change detected during the release build must be recorded and
# committed before the artifact is published.
if [[ -n "$(git status --porcelain -- Config/ComponentVersions.xcconfig)" ]]; then
    echo "Config/ComponentVersions.xcconfig changed during the build." >&2
    echo "commit the component version bump and run the release again." >&2
    exit 1
fi

pubkey="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ ${#pubkey} -ne 44 || "$pubkey" == *"REPLACE"* ]]; then
    echo "SUPublicEDKey is missing or not a 44-character EdDSA key" >&2
    exit 1
fi
feed="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$feed" != https://* ]]; then
    echo "SUFeedURL must be an HTTPS URL (got '${feed:-<unset>}')" >&2
    exit 1
fi

codesign --verify --deep --strict --verbose=2 "$APP"

signature_info() { codesign -dvvv "$1" 2>&1 || true; }
entitlements_of() { codesign -d --entitlements - --xml "$1" 2>/dev/null || true; }

if [[ ! -d "$EXT" ]]; then
    echo "missing system extension at $EXT" >&2
    exit 1
fi

for binary in "$APP" "$EXT" "$DAEMON" "$MENUBAR"; do
    if [[ "$(signature_info "$binary")" != *"Authority=Developer ID Application"* ]]; then
        echo "$binary is not signed with a Developer ID Application certificate" >&2
        exit 1
    fi
done

# The daemon is a bare tool, so it cannot claim a restricted entitlement
# without an embedded provisioning profile (TN3125). If it does, AMFI kills the
# launchd job at spawn with "Launch Constraint Violation" while BTM/Login Items
# still reports the item as enabled. It must be signed with no entitlements at
# all: keep Resources/Daemon/KancerberoDaemon.entitlements empty and keep
# PRODUCT_BUNDLE_IDENTIFIER off the KancerberoDaemon target.
for daemon in "$PRODUCT_DAEMON" "$DAEMON"; do
    if [[ ! -f "$daemon" ]]; then
        echo "missing daemon binary at $daemon" >&2
        exit 1
    fi
    if [[ "$(signature_info "$daemon")" != *"runtime"* ]]; then
        echo "$daemon is not built with the hardened runtime" >&2
        exit 1
    fi
    daemon_entitlements="$(entitlements_of "$daemon")"
    daemon_entitlements_json=""
    if [[ -n "${daemon_entitlements//[[:space:]]/}" ]]; then
        daemon_entitlements_json="$(
            printf '%s' "$daemon_entitlements" | plutil -convert json -o - -- - 2>/dev/null || true
        )"
    fi
    if [[ -n "$daemon_entitlements_json" && "$daemon_entitlements_json" != "{}" ]]; then
        echo "$daemon has entitlements; the daemon must be signed with none:" >&2
        printf '%s\n' "$daemon_entitlements" >&2
        echo "keep Resources/Daemon/KancerberoDaemon.entitlements empty and remove" >&2
        echo "PRODUCT_BUNDLE_IDENTIFIER from the daemon target" >&2
        exit 1
    fi
    if [[ -f "$daemon/Contents/embedded.provisionprofile" ]]; then
        echo "$daemon carries a provisioning profile; a bare tool cannot use one" >&2
        exit 1
    fi
done

# The launch constraint that ServiceManagement attaches to the job comes from
# the host app's designated requirement. Sign the daemon with the app's signing
# identifier (Config/KancerberoDaemon.xcconfig sets -i), otherwise launchd
# kills it at spawn with "Launch Constraint Violation".
for daemon in "$PRODUCT_DAEMON" "$DAEMON"; do
    daemon_identifier="$(signature_info "$daemon" | sed -n 's/^Identifier=//p' | head -1)"
    if [[ "$daemon_identifier" != "uno.kayros.kancerbero" ]]; then
        echo "$daemon signing identifier is '${daemon_identifier:-<unset>}', expected 'uno.kayros.kancerbero'" >&2
        echo "check OTHER_CODE_SIGN_FLAGS = -i uno.kayros.kancerbero on the daemon target" >&2
        exit 1
    fi
done

if [[ "$(entitlements_of "$APP")" == *"get-task-allow"* ]]; then
    echo "release app still carries get-task-allow; it is a development build" >&2
    exit 1
fi

for key in com.apple.application-identifier \
           com.apple.developer.networking.networkextension \
           com.apple.developer.system-extension.install \
           com.apple.security.application-groups; do
    if [[ "$(entitlements_of "$APP")" != *"$key"* ]]; then
        echo "release app is missing expected entitlement $key" >&2
        exit 1
    fi
done

if [[ "$(entitlements_of "$APP")" != *"dns-proxy-systemextension"* ]]; then
    echo "release app is missing the dns-proxy-systemextension Network Extension value" >&2
    echo "enable DNS Proxy on the app ID and regenerate its Developer ID profile" >&2
    exit 1
fi

for key in content-filter-provider-systemextension \
           dns-proxy-systemextension \
           com.apple.security.app-sandbox \
           com.apple.security.network.client \
           com.apple.application-identifier; do
    if [[ "$(entitlements_of "$EXT")" != *"$key"* ]]; then
        echo "embedded filter extension is missing expected entitlement $key" >&2
        echo "check Resources/Filter/KancerberoFilter.entitlements and the Developer ID profile" >&2
        exit 1
    fi
done

if [[ "$(entitlements_of "$EXT")" == *"network.server"* ]]; then
    echo "the network extension must not carry network.server" >&2
    exit 1
fi

if [[ "$(entitlements_of "$EXT")" == *"get-task-allow"* ]]; then
    echo "release extension still carries get-task-allow; it is a development build" >&2
    exit 1
fi

for bundle in "$APP" "$EXT" "$MENUBAR"; do
    if [[ ! -f "$bundle/Contents/embedded.provisionprofile" ]]; then
        echo "missing embedded.provisionprofile in $bundle" >&2
        exit 1
    fi
done

echo "release app: $APP ($VERSION/$BUILD; daemon $DAEMON_MARKETING/$DAEMON_BUILD; filter $FILTER_MARKETING/$FILTER_BUILD)"
