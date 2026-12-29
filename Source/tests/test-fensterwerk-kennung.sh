#!/bin/bash
# Nur auf dem Mac: uebersetzt und startet die Tests ohne App und ohne VM.
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for t in kennung vmimport sicherung programme tippen; do
    xcrun clang -fobjc-arc -Wall -Werror -I "$S/VirtualIntelMac" "$S/tests/test-fensterwerk-$t.m" -framework Foundation -o "$T/$t"
    "$T/$t"
done
xcrun clang -Wall -Werror -I "$S/VirtualIntelMac" "$S/tests/test-fensterwerk-paket.c" -o "$T/paket"; mkdir "$T/pakete"
"$T/paket" "$T/pakete"
xcrun clang -O2 -Wall -Wno-deprecated-declarations "$S/tests/test-fensterwerk-archiv.c" "$S"/VirtualIntelMac/lzma/*.c -o "$T/archiv"
"$T/archiv"
