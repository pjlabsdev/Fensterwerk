#!/bin/bash
# Nur auf dem Mac: uebersetzt und startet test-fensterwerk-kennung.m und test-fensterwerk-vmimport.m.
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for t in kennung vmimport; do
    xcrun clang -fobjc-arc -Wall -Werror -I "$S/VirtualIntelMac" "$S/tests/test-fensterwerk-$t.m" -framework Foundation -o "$T/$t"
    "$T/$t"
done
