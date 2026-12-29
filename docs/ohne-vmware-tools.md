# Ohne VMware Tools und fremde Treiber

Fensterwerk bringt ab 0.6.4 selbst mit, was Windows 7 bis 11 für den Austausch mit dem Mac braucht. Netzwerk, Festplatte, Ton und Eingabe laufen mit den Treibern, die in Windows enthalten sind.

## Was geht

| Funktion | Ohne VMware Tools |
|---|---|
| Gemeinsame Ordner | ja, jeder Ordner als eigenes Laufwerk, von Z: abwärts |
| Zwischenablage | ja, Text und Bilder. Kopierte Dateien nicht |
| Dateien auf das VM-Fenster ziehen | ja, sie landen im Explorer-Ordner unter dem Zeiger, sonst auf dem Desktop. In andere Programme lässt sich nicht ziehen |
| Einzelne Fenster abkoppeln, nur Programme zeigen | ja, Windows 10 und 11, siehe `programmfenster.md` |
| Auflösung passt sich dem Fenster an | nein, ohne Grafiktreiber bleibt sie fest |
| 3D-Grafik | nein, dafür braucht es den Treiber von VMware |

Fensterwerk startet eine VM weiterhin mit „VMware SVGA“. Ohne VMware Tools nimmt Windows dafür seinen Basistreiber mit 1280 × 800. Die Grafikkarte „Standard-VGA“ erlaubt eine gewählte Auflösung.

## Einschalten

In den VM-Einstellungen auf der Seite „Freigabe“: „Ordner mit Windows teilen“ und „Kopierten Text und Bilder mit diesem Mac teilen“. Beides gilt sofort, auch in der laufenden VM. „Windows einrichten …“ installiert einmal die Helfer. Antwortet der QEMU-Gast-Agent nicht, legt Fensterwerk eine CD ein, darauf „Einrichten“ doppelt anklicken.

## Was in Windows eingerichtet wird

- `C:\Program Files\Fensterwerk\pjaustausch.exe`, Aufgabe „Fensterwerk Austausch“: Ordner, Zwischenablage, abgelegte Dateien. Läuft ohne Administratorrechte.
- `C:\Program Files\Fensterwerk\pjfenster.exe`, Aufgabe „Fensterwerk Fenster“: einzelne Fenster.
- Windows übersetzt beide aus dem mitgelieferten Quelltext mit seinem eigenen Compiler (`Source/pjlabs/einrichten.ps1`).
- WebDAV von Windows (Dienst `WebClient`): Dateien bis 4 GB, Start mit Windows. Der Schnellstart von Windows wird ausgeschaltet.
- Ein vorhandener Dienst `spice-webdavd` und das alte Programm `pjclip` werden abgelöst.

## Weg zum Mac

Die Helfer sprechen 10.0.2.100 an (Port 9843 Ordner und Zwischenablage, 9844 Fenster). Diese Adresse gibt es nur im Netz, das QEMU der VM stellt. QEMU reicht jede Verbindung an ein lokales Socket von Fensterwerk weiter; auf dem Mac ist dafür kein Port offen, und es geht auch bei abgeschottetem Netz. Die Helfer prüfen die Hardwareadresse der Gegenstelle, damit sie in einem anderen Netz nicht an einen fremden Rechner geraten. In überbrückten und Host-only-Netzen bleibt nur der VirtIO-Anschluss, der Treiber in Windows braucht.

## Nicht ersetzt

Die Steuerung durch Claude nutzt weiter den QEMU-Gast-Agenten. Er ist nur dafür und für das Einrichten ohne CD nötig.

## Stand der Prüfung

Netzweg und Server sind mit einem kleinen Linux-Gast geprüft, die Übertragung des Helfers außerhalb von Windows. In Windows selbst ist 0.6.4 noch nicht getestet.
