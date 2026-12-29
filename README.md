<img src="docs/bilder/symbol.png" width="128" alt="Fensterwerk-Symbol">

# Fensterwerk

Windows-Programme für Intel-PCs auf Macs mit Apple-Chip. Eine native macOS-App von PJ Labs.

*Run x86 and x86-64 Windows on Apple Silicon Macs. A PJ Labs fork, documentation in German.*

## Herkunft

Fensterwerk ist ein Fork von [ChimeraVM (AotianNeo)](https://github.com/AotianNeo/VirtualIntelMacOnAppleSilicon), das auf [Virtual Intel Mac (nfzerox)](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon) aufbaut. Die technische Grundlage stammt von dort. Fensterwerk steht in keiner Verbindung zu den Ursprungsprojekten; Fehler bitte hier melden, nicht dort.

Eigene Ergänzungen, einstellbar je VM in ihren Einstellungen:

- Plattenanschluss (SATA, NVMe, VirtIO) unter „Speicher“, Grafikkarte und feste Auflösung unter „Anzeige“
- Netz abschotten unter „Netzwerk“
- Hardwarekennungen je VM für den [Umzug eines eigenen PCs](docs/pc-umzug.md)
- Mac-Ordner als Laufwerk und Text-Zwischenablage über den SPICE-WebDAV-Dienst unter „Freigabe“
- Zugriff für Claude über einen mitgelieferten MCP-Server in drei Stufen, mit dauerhaften Rechten je VM unter „MCP“
- [Schnelle Steuerung](docs/schnelle-steuerung.md): Claude liest Windows-Fenster als Text, führt ganze Abläufe in einem Aufruf aus und spricht EPLAN direkt an
- Ganze VM als stark komprimierte [`.fewx`-Datei](docs/fewx.md) sichern und daraus wiederherstellen
- Einstellungen als kleine `.fensterwerk`-Datei sichern und importieren, mit Vergleich vor dem Übernehmen und „Import rückgängig“ (Menü „Ablage“ oder „Sicherung“)
- [Nur Windows-Programme](docs/programmfenster.md): jedes Windows-Fenster als eigenes Mac-Fenster, ohne Desktop und Taskleiste (Windows 10 und 11)
- [Einzelne Windows-Fenster abkoppeln](docs/programmfenster.md#einzelne-fenster-abkoppeln), der Desktop bleibt daneben offen
- Jede neue VM ist eine eigenständige [`.fewe`-Datei](docs/fewe.md) mit Windows-Platte, Einstellungen, Hardwarekennungen und Protokoll. Sie öffnet sich auf jedem Mac mit Fensterwerk per Doppelklick
- Änderungsprotokoll und Export unter „Sicherung“; das Protokoll liegt in der VM
- Sicherungspunkte bei ausgeschalteter VM (Menü „Ablage“): Stand der Windows-Platte merken und später zurückspringen. Übernommen aus ChimeraVM
- Trackpad des Macs als Windows-Präzisions-Touchpad mit Gesten (Windows 10 und 11, ohne Treiber in Windows). Übernommen aus ChimeraVM; braucht die selbst gebaute Laufzeit dieses Zweigs

Ordner, Zwischenablage und MCP brauchen die Xcode-Befehlszeilentools. Bundle-ID: `dev.pjlabs.fensterwerk`. VMs im Format `.vintelmac` laufen weiter und bleiben mit den Ursprungsprojekten kompatibel. `.fewe` öffnet nur Fensterwerk ab dieser Fassung. Eine VM darf immer nur in einer App laufen.

## Bauen

Nötig sind ein Mac mit Apple-Chip, Xcode 26 oder neuer und ein unverändertes ChimeraVM-Paket vom Stand `267b7c7e`, aus dem die QEMU-Laufzeit übernommen wird:

```
Source/scripts/pjlabs/app-bauen.sh ChimeraVM-arm64.zip /Applications
```

## Zweige

- `fensterwerk`: unsere Fassung
- `main`: unveränderter Stand des Ursprungsprojekts

Nach einer Übernahme aus dem Ursprungsprojekt `Source/scripts/pjlabs/umbenennen.py` ausführen.

## Lizenz

[MIT](LICENSE) für den App-Code, Copyright (c) 2026 nfzerox und Mitwirkende. Mitgelieferte Teile wie QEMU (GPL-2.0) haben eigene Lizenzen, siehe `Source/vendor/licenses`. Die ursprüngliche Beschreibung steht in [docs/README-ursprung.md](docs/README-ursprung.md).
