#!/bin/bash
# Nur auf dem Mac. Aufruf: test-fensterwerk-import.sh [Pfad zu qemu-img], sonst das aus der installierten App.
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd); Q=${1:-/Applications/Fensterwerk.app/Contents/Resources/Runtime/bin/qemu-img}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
V="$S/VirtualIntelMac"; mkdir "$T/daten"
xcrun clang -w -fobjc-arc -fmodules -mmacosx-version-min=11.0 -I "$V" "$S/tests/test-fensterwerk-import.m" "$V"/VIM{Machine,InstallerAssembly,FirmwareBoot,LibraryLocation,Alerts,NetworkDefaults,AutomaticSetup,InstallerCatalog,InstallerSource}.m \
  "$V"/VIM{PackagePublication,HFSInstallerDisk,NTFSFormatter}.c -framework Cocoa -framework Security -o "$T/t"
"$T/t" "$Q" "$T/daten"
