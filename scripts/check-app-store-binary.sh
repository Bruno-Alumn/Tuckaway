#!/bin/bash
#
# Fails if the App Store build contains anything only the direct build may have:
# private API names, or the code that downloads and installs updates. App Review
# rejects private API found by scanning the binary, even if nothing calls it.
#
# Optimised builds keep strings of 15 bytes or fewer inside the code, where only
# a Debug build shows them, so check both.
#
#   scripts/check-app-store-binary.sh build/DerivedData/Build/Products/Debug/Tuckaway.app
set -euo pipefail
# Byte by byte: in a UTF-8 locale grep gives up on lines that aren't valid text.
export LC_ALL=C

app=${1:?usage: check-app-store-binary.sh <Tuckaway.app>}

forbidden=(
    # Private frameworks and calls.
    '/PrivateFrameworks/'
    'MenuBarClientCore'
    'MBAssessmentMode'
    'WithContainer'
    'AllowedSystemItems'
    # The updater and its tools.
    'api\.github\.com'
    'TuckawayUpdate-'
    '/usr/bin/(hdiutil|ditto|codesign|xattr|tccutil|open|pgrep)'
    '/usr/sbin/diskutil'
    '/bin/sh$'
    'relaunchScript'
    '(^|[^A-Za-z])7Updater'
    # The engine and clock behind the private calls.
    'NativeVisibilityEngineC'
    'NativeVisibilityBridgeC'
    'SystemMenuBarClockC'
    'HBNativeVisibility'
)
pattern=$(IFS='|'; echo "${forbidden[*]}")

status=0
checked=0
while IFS= read -r binary; do
    file -b "$binary" | grep 'Mach-O' >/dev/null || continue
    checked=$((checked + 1))
    # Every architecture's text and symbols; `strings -` reads the whole file.
    # nm fails on a binary without symbols, which is fine.
    text=$(strings -a - "$binary") || { echo "Can't read $binary" >&2; exit 2; }
    text+=$'\n'$(nm -arch all "$binary" 2>/dev/null || true)
    [ -n "$text" ] || { echo "Nothing readable in $binary" >&2; exit 2; }
    code=0
    found=$(grep -E -- "$pattern" <<< "$text") || code=$?
    [ "$code" -le 1 ] || exit 2
    if [ -n "$found" ]; then
        status=1
        echo "$binary contains what only the direct build may have:" >&2
        sort -u <<< "$found" | sed -n '1,40p' >&2
    fi
done < <(find "$app/Contents" -type f)

[ "$checked" -gt 0 ] || { echo "No Mach-O files in $app" >&2; exit 2; }
[ "$status" -eq 0 ] && echo "OK: $checked binaries in $app, none with private API or updater code"
exit "$status"
