# Eigenen PC umziehen

Fensterwerk kann einer Windows-VM die Kennungen des eigenen alten PCs geben: Hersteller, Modell, Seriennummer, UUID, Seriennummer der Systemplatte und MAC-Adresse.

1. [`pc-kennungen.ps1`](../Source/pjlabs/pc-kennungen.ps1) auf den alten PC kopieren (Windows 8 oder neuer) und dort ausführen:
   `powershell -ExecutionPolicy Bypass -File pc-kennungen.ps1`
   Das Skript liest nur und schreibt `pc-kennungen.json`. Platzhalter des Herstellers lässt es weg und nennt sie als Hinweis.
2. Die VM herunterfahren. In ihren Einstellungen auf der Seite „Fensterwerk“ „Hardwarekennungen…“ öffnen, „Aus Datei laden…“ wählen, Werte prüfen und sichern. Alternativ setzt Claude die Werte über `vm_set_config`, mit Rückfrage am Mac.
3. Den alten PC nicht mehr im selben Netz betreiben, wenn die VM im Modus „bridged“ läuft. Zwei Geräte mit derselben MAC-Adresse stören sich.

Leere Felder behalten den Standard der VM. Änderungen stehen im Änderungsprotokoll.

## Grenzen

- Windows und lizenzierte Programme können nach dem Umzug eine neue Aktivierung verlangen. Die läuft über den Hersteller. Die Kennungen sind kein Ersatz für eine Lizenzübertragung.
- Mainboard, BIOS, Prozessor und Volume-ID werden nicht übernommen.
- Die Platte des PCs lässt sich in der App noch nicht als Windows-VM importieren.
