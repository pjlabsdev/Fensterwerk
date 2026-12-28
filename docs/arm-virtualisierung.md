# ARM-Virtualisierung

Plan: https://claude.ai/artifact/4t8ucWiwnb5JPpyDASo4oR

## Motor bauen

`Source/scripts/pjlabs/arm-motor-bauen.sh <Zielordner>` baut `qemu-system-aarch64` mit Apples Hypervisor samt Bibliotheken und Firmware.

## Messung Schritt 1 (2026-12-28, M5, macOS 27.3)

Alpine 3.25.1 aarch64, 4 virtuelle Kerne, 2 GB, gegen denselben Test direkt in macOS. Währenddessen lief eine andere VM mit rund einem Kern Last.

| Test | VM im Verhältnis zum Mac (3 Läufe) |
|---|---|
| OpenSSL SHA-256 (gleicher Assemblercode) | 99, 109, 100 % |
| OpenSSL AES-256-GCM | 80, 83, 88 % |
| 7-Zip, 1 Thread | 82, 78, 82 % |
| 7-Zip, 4 Threads | 85, 87, 82 % |

Das Ziel aus dem Plan (7-Zip mindestens 90 %) ist noch nicht erreicht. Die 7-Zip-Programme sind verschieden übersetzt (Linux/macOS). Offen: ohne zweite VM nachmessen und die vCPU-Threads bevorzugt auf Leistungskerne legen (Schritt 5).

## Stand Schritt 2

- Gäste `win11arm` und `linuxarm` (eigene Guest-Werte, ältere Fassungen lehnen sie ab). Geräte: `VIMARMGuest.h`.
- `app-bauen.sh <Vorlage> <Ziel> <Motorordner>` legt den Motor unter `Runtime/arm` ab.
- UEFI startet von Datenträgern nur mit `kernel-irqchip=off`. Mit Apples eingebautem Interrupt-Controller bleibt die Firmware vor dem Kernel stehen (unter TCG nicht).
- Geprüft am 2026-12-28: Alpine 3.25 startet mit den Argumenten der App von der ISO bis zur grafischen Anmeldung (virtio-gpu und ramfb). In der App selbst noch nicht angeklickt.
- Tempo mit nachgebildetem Interrupt-Controller: Messung zu unruhig (Mac in Benutzung, 4 Threads 70 bis 96 %), nachholen.

Tests auf dem Mac: `test-arm-gast.m`, `test-arm-vm.sh`.
