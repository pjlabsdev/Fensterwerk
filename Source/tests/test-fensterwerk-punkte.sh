#!/bin/bash
# Nur auf dem Mac: Sicherungspunkte ohne App und ohne VM.
# Aufruf: test-fensterwerk-punkte.sh [qemu-img]   (Standard: aus der installierten App, nur gelesen)
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
Q=${1:-/Applications/Fensterwerk.app/Contents/Resources/Runtime/bin/qemu-img}
xcrun clang -fobjc-arc -I "$S/VirtualIntelMac" "$S/tests/test-fensterwerk-punkte.m" "$S/VirtualIntelMac/VIMSnapshotManager.m" \
    "$S/VirtualIntelMac/VIMLocalization.m" -framework Cocoa -o "$T/punkte"
"$T/punkte" "$Q"
