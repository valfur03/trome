#!/bin/sh
# The store pictures (store-screenshots.sh compose, from made-up captures) have a size and a format that App Store
# Connect accepts: 1320 x 2868, the 6.9-inch class, with no alpha channel. The size does not depend on the bezel.
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
# It compiles Swift, which loads the Mac as a build does, so it runs through the build gate, never next to a Simulator test run.
[ -n "${RATP_BUILD_GATE_HELD:-}" ] || exec "$scripts/build-gate.py" build "$0" "$@"
state=$(mktemp -d)
failures=0
trap 'rm -rf "$state"' EXIT

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

swiftc "$scripts/store-screenshots-compose/main.swift" "$scripts/../Packages/TROMECore/Sources/TROMEBadge/LineBadge/LabelInk.swift" \
    -o "$state/compose"
out="$state/out"
mkdir -p "$out/captures"
for language in en fr; do
    for name in app island-metro lock-metro island-fork lock-fork island-rer lock-rer; do
        "$tests/make-png.py" "$out/captures/$name-$language.png" 1206 2622 opaque
    done
    echo "1900 2000" > "$out/captures/app-help-row-$language.txt"
done

status=0
STORE_SCREENSHOTS_OUT=$out STORE_BEZEL="$state/no-bezel.png" "$scripts/store-screenshots.sh" compose "$state/compose" > "$state/output" 2>&1 \
    || status=$?
[ "$status" -eq 0 ] || cat "$state/output"
expect "it composes" "$status" "0"
expect "each is 1320 x 2868 with no alpha channel" \
    "$(sips -g pixelWidth -g pixelHeight -g hasAlpha "$out"/*-*.png | grep -c -E 'pixelWidth: 1320|pixelHeight: 2868|hasAlpha: no')" "24"

if [ "$failures" -gt 0 ]; then
    echo "$failures failure(s)"
    exit 1
fi
