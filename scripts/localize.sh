#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/Kancerbero.xcodeproj"
SCHEME="${SCHEME:-Kancerbero}"
DERIVED="$ROOT/build"
LOCALIZATIONS="$DERIVED/Localizations"
CATALOG="$ROOT/Sources/KancerberoShared/Localizable.xcstrings"

usage() {
    cat >&2 <<'EOF'
usage: scripts/localize.sh <command>

  extract      build and merge newly extracted strings into Localizable.xcstrings
  export-es    export build/Localizations/es.xcloc for translation
  import-es    import translations from build/Localizations/es.xcloc
  audit        report missing/stale/untranslated entries and placeholder mismatches
  sync-core    insert String(localized:) keys from the sources as manual entries

Options: SCHEME=<scheme> (default Kancerbero), audit accepts --all/--fail-on-missing.
EOF
    exit 64
}

command="${1:-audit}"
shift || true
source "$ROOT/scripts/lib/banner.sh"
kancerbero_banner "Gestiona las cadenas localizadas ($command)"

case "$command" in
    extract|export-es)
        rm -rf "$LOCALIZATIONS"
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -derivedDataPath "$DERIVED" \
            -exportLocalizations -localizationPath "$LOCALIZATIONS" \
            -exportLanguage es
        echo "catálogo: $CATALOG"
        echo "exportado: $LOCALIZATIONS/es.xcloc"
        ;;
    import-es)
        if [[ ! -d "$LOCALIZATIONS/es.xcloc" ]]; then
            echo "falta $LOCALIZATIONS/es.xcloc; ejecuta antes export-es" >&2
            exit 1
        fi
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -derivedDataPath "$DERIVED" \
            -importLocalizations -localizationPath "$LOCALIZATIONS/es.xcloc"
        echo "catálogo actualizado: $CATALOG"
        ;;
    audit)
        /usr/bin/python3 "$ROOT/scripts/lib/localization_audit.py" \
            --catalog "$CATALOG" "$@"
        ;;
    sync-core)
        /usr/bin/python3 "$ROOT/scripts/lib/localization_audit.py" \
            --catalog "$CATALOG" --write
        ;;
    *)
        usage
        ;;
esac
