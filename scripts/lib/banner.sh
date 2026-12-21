#!/bin/bash
# Shared startup banner for the scripts in this directory. Source this file.

kancerbero_banner() {
    local description="${1:-}"
    local line="======================================================================"
    printf '\n%s\n' "$line"
    printf '  Kancerbero · %s\n' "$(basename "$0")"
    if [[ -n "$description" ]]; then
        printf '  %s\n' "$description"
    fi
    printf '%s\n\n' "$line"
}
