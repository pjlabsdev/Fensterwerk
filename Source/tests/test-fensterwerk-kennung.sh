#!/bin/bash
# Nur auf dem Mac: uebersetzt und startet test-fensterwerk-kennung.m.
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
xcrun clang -fobjc-arc -Wall -Werror -I "$S/VirtualIntelMac" "$S/tests/test-fensterwerk-kennung.m" -framework Foundation -o "$T/t"
"$T/t"
