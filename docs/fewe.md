# VM als `.fewe`-Datei

Eine `.fewe` enthält die ganze VM: Windows-Platte, Firmware-Zustand, alle Einstellungen, Hardwarekennungen und Änderungsprotokoll. Auf einem anderen Mac mit Fensterwerk genügt ein Doppelklick. Das VM-Fenster öffnet sich, gestartet wird mit seinem Startknopf. Technisch ist sie ein Ordner, den der Finder als eine Datei zeigt, mit demselben Aufbau wie `.vintelmac`. Für Übertragungswege ohne Ordner vorher im Finder komprimieren.

## Auf einem anderen Mac

- Hat der Mac weniger Kerne oder Speicher, startet die VM mit dem, was da ist. Die Einstellung bleibt stehen.
- Freigegebene Ordner aus dem Benutzerordner sucht Fensterwerk am selben Platz im eigenen Benutzerordner. Fehlende Ordner und Abbilder lässt es aus.
- Ist ein weitergeleiteter Port belegt, startet eine Windows-VM ohne diese Weiterleitung. Gibt es die Netzwerkschnittstelle für „bridged“ nicht, nimmt sie die Standardschnittstelle.
- Will die VM Ordner, Abbilder oder das Mikrofon dieses Macs verwenden, fragt Fensterwerk beim ersten Start einmal. „Ohne Zugriff öffnen“ schaltet diese Einstellungen aus.
- Dieselbe Frage kommt bei `.vintelmac`-VMs, die dieser Mac noch nicht kennt, und bei jeder VM, die aus dem Internet, aus einer Mail oder über AirDrop kam, auch wenn eine frühere Fassung hier schon lief. Danach legt die VM ihre Zwischenspeicher neu an, der erste Start dauert deshalb etwas länger.
- Fensterwerk startet nur VMs, die für sich allein stehen: ohne Links im Paket und mit einer vollständigen eigenen Platte.
- Rechte für Claude ziehen nicht mit um. Sie gelten nur auf dem Mac, auf dem sie erteilt wurden.

Dieselbe VM nicht auf zwei Macs gleichzeitig im selben Netz „bridged“ betreiben. Beide hätten dieselbe MAC-Adresse.

## Vorhandene VMs umwandeln

Vorhandene `.vintelmac`-VMs laufen weiter, Fensterwerk ändert keine von selbst. „In .fewe umwandeln …“ steht im Menü „Ablage“ und auf der Seite „Sicherung“. Dabei ändert sich nur die Dateiendung, kopiert wird nichts. Die VM muss heruntergefahren sein, und ihre Platte muss im Paket liegen. Fensterwerk 0.4.0 und älter sowie die Ursprungsprojekte öffnen sie danach nicht mehr. Der Weg zurück: bei beendeter App die Endung im Finder wieder in `.vintelmac` ändern.

Der Export schreibt immer eine `.fewe` und lässt das Original unverändert.
