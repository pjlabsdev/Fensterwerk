#!/bin/bash
# Baut den ARM-Motor (qemu-system-aarch64 mit Apples Hypervisor) auf einem Apple-Silicon-Mac.
# Aufruf: arm-motor-bauen.sh <Zielordner> [Bauordner]
# Braucht ninja, glib, pixman, libslirp, dtc, swtpm (Homebrew) und Python ab 3.12.
# Umgebung: BREW (brew-Programm), PYTHON, JOBS
set -euo pipefail
S=$(cd "$(dirname "$0")/../.." && pwd); Q="$S/vendor/qemu"
Z=${1:?Zielordner fehlt}; B=${2:-$Z.bau}
BREW=${BREW:-brew}; P=$("$BREW" --prefix); JOBS=${JOBS:-4}
PYTHON=${PYTHON:-$(command -v python3.12 || command -v python3)}
"$PYTHON" -c 'import sys; sys.exit(sys.version_info < (3,12))' || { echo "Python ab 3.12 noetig (PYTHON=...)" >&2; exit 1; }
[ ! -e "$Z" ] || { echo "$Z gibt es schon" >&2; exit 1; }
[ -x "$P/bin/swtpm" ] || { echo "swtpm fehlt (brew install swtpm)" >&2; exit 1; }
mkdir -p "$B" "$Z"; Z=$(cd "$Z" && pwd); B=$(cd "$B" && pwd)
export PATH="$P/bin:$PATH" PKG_CONFIG_PATH="$P/lib/pkgconfig:$P/share/pkgconfig"
export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-$(sw_vers -productVersion | cut -d. -f1).0}
cd "$B"
[ -f build.ninja ] || "$Q/configure" --target-list=aarch64-softmmu --without-default-features \
  --enable-hvf --enable-tcg --enable-pixman --enable-slirp --enable-fdt=system \
  --enable-coreaudio --audio-drv-list=coreaudio --enable-tools --enable-hmp --enable-tpm \
  --disable-docs --disable-guest-agent --disable-werror --disable-rust --disable-plugins \
  --python="$PYTHON" --extra-cflags="-I$P/include" --extra-ldflags="-L$P/lib" > configure.log 2>&1 \
  || { tail -20 configure.log >&2; exit 1; }
ninja -j "$JOBS" qemu-system-aarch64 qemu-img > ninja.log 2>&1 || { grep -m20 -A3 -E 'error:|FAILED' ninja.log >&2; exit 1; }

# Programme und ihre Homebrew-Bibliotheken zusammenlegen, damit der Ordner ohne Homebrew laeuft.
mkdir -p "$Z/bin" "$Z/lib" "$Z/share"
cp qemu-system-aarch64 qemu-img "$Z/bin/"
cp -L "$P/bin/swtpm" "$Z/bin/"; chmod u+w "$Z/bin/swtpm"   # virtueller Sicherheitschip fuer Windows 11
bibliotheken() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/)' || true; }
offen=("$Z"/bin/*)
while [ ${#offen[@]} -gt 0 ]; do
  datei=${offen[0]}; offen=("${offen[@]:1}")
  for alt in $(bibliotheken "$datei"); do
    name=$(basename "$alt")
    case "$alt" in
      @executable_path/*) continue;;
      @loader_path/*|@rpath/*) quelle=$(find -L "$P/lib" "$P/opt" -name "$name" -print -quit);;
      *) quelle=$alt;;
    esac
    [ -f "$quelle" ] || { echo "Bibliothek fehlt: $alt" >&2; exit 1; }
    if [ ! -e "$Z/lib/$name" ]; then
      cp -L "$quelle" "$Z/lib/$name"; chmod u+w "$Z/lib/$name"
      install_name_tool -id "@executable_path/../lib/$name" "$Z/lib/$name"
      offen+=("$Z/lib/$name")
    fi
    [ "$(basename "$datei")" = "$name" ] || install_name_tool -change "$alt" "@executable_path/../lib/$name" "$datei"
  done
done
for f in edk2-aarch64-code.fd edk2-aarch64-vars.fd; do
  [ ! -f "$Q/pc-bios/$f.bz2" ] || bunzip2 -c "$Q/pc-bios/$f.bz2" > "$Z/share/$f"
done
cp "$Q/pc-bios/efi-virtio.rom" "$Q/pc-bios/vgabios-ramfb.bin" "$Z/share/"
cp -R "$Q/pc-bios/keymaps" "$Z/share/" 2>/dev/null || true
[ -s "$Z/share/edk2-aarch64-code.fd" ] || { echo "Firmware fehlt" >&2; exit 1; }
for f in "$Z"/lib/*; do [ ! -f "$f" ] || codesign -f -s - "$f"; done
codesign -f -s - "$Z/bin/qemu-img"
codesign -f -s - "$Z/bin/swtpm"
codesign -f -s - --entitlements "$Q/accel/hvf/entitlements.plist" "$Z/bin/qemu-system-aarch64"
"$Z/bin/qemu-system-aarch64" -accel help | grep -qx hvf || { echo "Apples Hypervisor fehlt im Motor" >&2; exit 1; }
echo "$Z"
