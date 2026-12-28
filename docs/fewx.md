# VM-Sicherung als `.fewx`

Eine `.fewx` ist eine ganze VM in einer einzelnen, stark komprimierten Datei: Windows-Platte, Einstellungen, Hardwarekennungen und Änderungsprotokoll. Zum Arbeiten ist die [`.fewe`](fewe.md) da, eine `.fewx` lässt sich nicht starten, nur wiederherstellen.

## Sichern

„Ablage“ → „Ganze VM sichern …“ oder VM-Einstellungen, Seite „Sicherung“. Die VM muss heruntergefahren sein. Fensterwerk schätzt vorher die Größe und warnt, wenn der Platz am Ziel knapp ist. Es schreibt direkt ans Ziel, ein externes Laufwerk geht auch. Danach liest es die Datei vollständig zurück und vergleicht jedes Byte mit der VM. Erst dann bekommt sie ihren endgültigen Namen. Nach Abbruch, Fehler oder Beenden der App bleibt keine halbe Datei liegen.

Während des Sicherns belegt die App viel Arbeitsspeicher, auf einem Mac mit 16 GB bis etwa 7 GB. Ist weniger frei, nimmt sie weniger und braucht länger.

## Wiederherstellen

Doppelklick auf die `.fewx`, „Ablage“ → „VM wiederherstellen …“ oder die Datei in die Bibliothek ziehen. Es entsteht eine neue `.fewe`, eine vorhandene VM wird nie ersetzt. Die wiederhergestellte VM hat dieselben Kennungen wie das Original, deshalb nicht beide gleichzeitig betreiben. Auf einem anderen Mac gelten danach die Regeln aus [fewe.md](fewe.md).

## Verfahren

1. Leere Seiten der Platte (4 KB) entfallen, gleiche Seiten kommen nur einmal in die Datei. Das findet doppelte Windows-Dateien über die ganze Platte.
2. Programmcode läuft durch den x86-Filter von 7-Zip, erkannt je 64 KB.
3. Blöcke von 128 MB gehen durch LZMA mit einem Wörterbuch über den ganzen Block, mehrere gleichzeitig.

## Messung

838,9 MB echte Dateien aus Windows Server in einem Plattenabbild, gemessen in der Cloud unter Linux mit 4 Kernen, 2 Blöcke gleichzeitig. Eine ganze VM ist noch nicht gemessen.

| Verfahren | Größe |
|---|---|
| ZIP-Verfahren (gzip -6) | 355,8 MB |
| zstd -19 | 268,9 MB |
| xz -9 | 238,7 MB |
| `.fewx` | 233,0 MB |

Sichern dauerte 150 s, Prüfen und Wiederherstellen je etwa 7 s. Der Inhalt war danach gleich.

## Aufbau der Datei

Alle Zahlen Little Endian. `FEWX`, drei Nullen, Version 1. Danach Abschnitte, jeder mit einem Kopf von 64 Byte: Art (`HEAD`, `BLCK`, `ENDS`), Länge der Karte (4), Länge der Seiten (8), gepackte Länge (8), LZMA-Eigenschaften (5), ungepackt gespeichert (1), frei (2), SHA-256 des entpackten Inhalts (32).

- `HEAD`: Belegte Bytes (8), Name und Kennung der VM, dann je Datei Art, Pfad, Größe, Rechte und Änderungszeit, nach Pfad sortiert.
- `BLCK`: neue Seiten, dahinter die Karte, dahinter ein Bit je 64 KB für den Filter. Die Karte zählt Läufe als Zahlen variabler Länge: Anzahl mal 4 plus Art (0 leer, 1 neu, 2 Kopie, dann folgt der Abstand in Seiten zurück). Die Seiten aller Dateien sind fortlaufend gezählt.
- `ENDS`: Anzahl aller Seiten und die Prüfsumme über alle Köpfe. Fehlt er, ist die Datei unvollständig.

Quelltext: `Source/VirtualIntelMac/VIMFWArchive.c`, Prüfungen: `Source/tests/test-fensterwerk-archiv.c`. LZMA stammt aus dem LZMA SDK (gemeinfrei).
