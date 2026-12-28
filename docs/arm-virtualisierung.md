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

## Stand Schritt 3 (2026-12-28)

Geprüft mit einer Kopie einer Windows-11-ARM-Platte aus Parallels Desktop (4 Kerne, 4 GB, NVMe, ramfb, ohne Netz und ohne TPM). Das Original wurde nur gelesen.

- Umwandeln: `qemu-img convert --image-opts` mit `driver=parallels` und `file.locking=off` (Quelle auf einem Netzlaufwerk).
- Unverändert endet der Start mit `KERNEL_SECURITY_CHECK_FAILURE (0x139)`. Danach startet Windows: in der Reparatur-Eingabeaufforderung beim Datenträger-Klassenfilter `LowerFilters` den Eintrag `prl_strg` entfernen und die Dienste `prl_*` auf `Start=4` setzen.
- `ich9-ahci` taugt nicht als Systemplatte (die Firmware hat keinen Treiber). `kernel-irqchip=on` bleibt auch beim Start von NVMe stehen.
- Neustart bis zum Desktop mit automatischer Anmeldung: rund 27 s (Ziel 10 s).
- Leerlauf wenige Minuten nach dem Start: rund 7 % eines Kerns (Ziel 3 %).
- TPM: `swtpm` liegt beim Motor, Gerät `tpm-tis-device,ppi=off` (mit PPI lehnt der Hypervisor den Speicherbereich ab). `tpmtool` meldet TPM 2.0, bereit zum Speichern.
- Netz: VirtIO-Treiber (NetKVM) aus virtio-win 0.1.302 per `pnputil` installiert, Adapter verbunden (Test ohne Internet). Dazu vioserial, viogpudo, viorng und Balloon.
- Die TPM-Anbindung in der App (`VIMSession.m`) ist übersetzt, aber noch nicht in der App selbst gestartet.
- Ohne VM-Test eingebaut: `Autounattend.xml` für arm64 (zweites USB-Laufwerk beim Installieren), Ordnerfreigabe und Zwischenablage über dieselben Anschlüsse wie beim x86-Windows. Die VMware-Freigabe ist bei ARM ausgeblendet.
- Offen: all das in Windows prüfen (Freigabe braucht dort den SPICE-WebDAV-Dienst), Treiber-CD in der App, Grafikauflösung (ramfb bleibt bei 800x600, deshalb noch keine Programmfenster), Startzeit und Leerlauf.
