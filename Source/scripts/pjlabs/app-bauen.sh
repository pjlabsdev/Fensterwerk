#!/bin/bash
# Baut Fensterwerk.app (Apple Silicon) und fuegt die fertige QEMU-Laufzeit ein.
# Aufruf: app-bauen.sh <Original-Paket .zip oder .app> <Zielordner>
# Die Laufzeit muss zum Stand dieses Zweigs passen (derzeit 267b7c7e des Ursprungsprojekts).
set -euo pipefail
S=$(cd "$(dirname "$0")/../.." && pwd); Q=$1; Z=$2; V=$(cat "$S/scripts/pjlabs/VERSION"); T=$(mktemp -d /tmp/fensterwerk.XXXXXX); trap 'rm -rf "$T"' EXIT
case "$Q" in *.zip) ditto -xk "$Q" "$T/q"; Q=$(find "$T/q" -maxdepth 2 -name '*.app' | head -1);; esac
R="$Q/Contents/Resources/Runtime"; file "$R/bin/qemu-system-x86_64" | grep -q 'Mach-O' && [ "$(stat -f %z "$R/bin/qemu-system-x86_64")" -gt 5000000 ] || { echo "Keine unveraenderte Laufzeit in $Q" >&2; exit 1; }
xcodebuild -project "$S/VirtualIntelMac.xcodeproj" -target Fensterwerk -configuration Release ARCHS=arm64 SYMROOT="$T/b" OBJROOT="$T/o" CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$V" CURRENT_PROJECT_VERSION="$(date +%Y%m%d.%H%M)" build > "$T/log" 2>&1 || { grep -E 'error:' "$T/log" | head -20 >&2; exit 1; }
A="$T/b/Release/Fensterwerk.app"; ditto "$R" "$A/Contents/Resources/Runtime"
X="$A/Contents/Resources/Zusatz"; mkdir -p "$X"; cp "$S/pjlabs/freigabe.py" "$S/pjlabs/fensterwerk_mcp.py" "$S/pjlabs/eplan_kopie.py" "$S/pjlabs/pjaustausch.cs" "$S/pjlabs/einrichten.ps1" "$S/pjlabs/Einrichten.cmd" "$S/pjlabs/pjfenster.cs" "$S/pjlabs/pjagent.cs" "$S/pjlabs/pc-kennungen.ps1" "$X/"
xcrun swiftc -O -target arm64-apple-macos11.0 -o "$X/zwischenablage" "$S/pjlabs/zwischenablage.swift" 2> "$T/log" || { cat "$T/log" >&2; exit 1; }
codesign -s - -f -i dev.pjlabs.fensterwerk.zwischenablage "$X/zwischenablage"
mkdir -p "$A/Contents/Resources/Lizenzen"; cp "$S/../LICENSE" "$A/Contents/Resources/Lizenzen/"; cp -R "$S/vendor/licenses/" "$A/Contents/Resources/Lizenzen/vendor"
mkdir -p "$A/Contents/Resources/Lizenzen/QEMU"; cp "$S/vendor/qemu/COPYING" "$S/vendor/qemu/COPYING.LIB" "$S/vendor/qemu/LICENSE" "$A/Contents/Resources/Lizenzen/QEMU/"
codesign -s - -f "$A"; codesign --verify --strict "$A"
mkdir -p "$Z"; [ ! -e "$Z/Fensterwerk.app" ] || mv "$Z/Fensterwerk.app" "$T/alt.app"; ditto "$A" "$Z/Fensterwerk.app"; echo "$Z/Fensterwerk.app ($V)"
