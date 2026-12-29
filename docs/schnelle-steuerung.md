# Schnelle Steuerung durch Claude

Claude steuert Windows über den MCP-Server von Fensterwerk. Ein Helfer in Windows (`pjagent`) liest Fenster als Text, füllt Felder aus und führt ganze Abläufe in einem Aufruf aus. Verfügbar für Windows-Gäste mit QEMU-Gast-Agent.

## Einrichten

`guest_setup_agent` richtet den Helfer ein, einmal je VM und ohne Neustart. Ohne dauerhaftes Recht fragt der Mac vorher. Danach startet der Helfer bei jeder Anmeldung von selbst. Der Anschluss kommt beim ersten Aufruf nach dem Start in die laufende VM.

## Anleitung für den KI-Agenten

Beim Verbinden schickt der MCP-Server eine kurze Anleitung mit (`GUIDE` in `fensterwerk_mcp.py`): welches Werkzeug für welche Aufgabe, in welcher Reihenfolge und mit welchen Regeln. Neue Werkzeuge gehören dort und in ihre eigene Beschreibung.

## Werkzeuge

| Werkzeug | Zweck | Recht |
| --- | --- | --- |
| `vm_fenster_lesen` | Knöpfe, Felder und Werte des vordersten Fensters als Liste | lesen |
| `vm_ablauf` | bis zu 2.000 Schritte in einem Aufruf, mit Bedingungen und Schleifen, auch als gespeichertes Rezept | bedienen, für Befehle zusätzlich PowerShell |
| `eplan_daten` | in einer Kopie des Projekts auf dem Mac nachschlagen | Dateien lesen, zum Ausgeben zusätzlich PowerShell |
| `eplan_befehle` | EPLAN-Befehle ohne Maus über EPLAN Remoting | PowerShell |
| `guest_powershell` mit `als: benutzer` | offene PowerShell in der Sitzung des angemeldeten Benutzers | PowerShell |
| `vm_screenshot` mit `ausschnitt` | nur einen Teil des Bildes | lesen |

## Was ein Ablauf absichert

- Gesetzte Felder werden zurückgelesen. Stimmt der Wert nicht, hält der Ablauf an.
- Bewegt jemand die Maus, hält er sofort an.
- Beim Anhalten kommen Schritt, Grund und Bild zurück. Bereits erledigte Schritte bleiben bestehen.
- Text und Tasten gehen nur an das Programm aus dem letzten Schritt `fenster`.
- Rezepte liegen auf dem Mac unter `~/Library/Application Support/Fensterwerk/rezepte.json`. Sie enthalten keine Rechte. Kennwörter gehören nicht hinein.

## Bedingungen, Schleifen und gelesene Werte

```json
[{"fenster": "Eigenschaften"},
 {"lies": "Funktionstext", "als": "alt"},
 {"wenn": {"wert": "{alt}", "gleich": ""}, "dann": [{"setze": "Funktionstext", "wert": "{neu}"}]},
 {"wiederhole": [{"tasten": "tab"}], "solange": {"nicht": {"element": "Übernehmen"}}, "hoechstens": 20},
 {"wiederhole": [{"setze": "{feld}", "wert": "{wert}"}], "zeilen": [{"feld": "Ort", "wert": "S1"}, {"feld": "Anlage", "wert": "A"}]}]
```

- Schleifen über `zeilen` rechnet der Mac aus, bevor in Windows etwas geschieht. Ändert ein Ablauf insgesamt mehr als 20 Werte in EPLAN, wird das Projekt vorher gesichert, auch wenn die Änderungen auf viele Schritte verteilt sind.
- `solange` endet spätestens nach `hoechstens` Runden (Standard 100), der ganze Ablauf nach 5.000 Schritten oder 30 Minuten.
- In `powershell`-Schritten steht ein gelesener Wert als `$werte['alt']` bereit und ist dort immer nur Text. `{alt}` geht auch, aber nur für Werte ohne Zeichen, die in PowerShell eine Bedeutung haben. Sonst hält der Ablauf an.
- Nach einem Halt geht es mit `ab_schritt` weiter. Die Antwort nennt die Stelle und die bis dahin gelesenen Werte.

## Abläufe ohne Claude

Gespeicherte Abläufe stehen in Fensterwerk im Menü „VM“ unter „Abläufe“. Fehlende Werte fragt ein Dialog ab. Es gelten dieselben Rechte und Rückfragen wie für Claude. Hält ein Ablauf an, steht der Grund im Dialog und im Änderungsprotokoll der VM.

## Projektkopie zum Nachschlagen

`eplan_daten` lässt EPLAN das Projekt einmal als Austauschdatei (`.epj`) ausgeben und legt sie als SQLite-Datei auf dem Mac ab, unter `~/Library/Application Support/Fensterwerk/projekte`, nur für den eigenen Benutzer lesbar. Danach beantwortet der Mac die Fragen selbst.

- Vor jeder Antwort vergleicht der Helfer Größe und Änderungszeit der Projektdateien. Hat sich etwas geändert, wird neu gelesen. Geht das nicht, steht „VERALTET“ oder „UNGEPRÜFT“ in der Antwort.
- Die Kopie lässt nur Abfragen zu. Änderungen laufen über EPLAN.
- Löschen: die Dateien im Ordner entfernen.

## EPLAN

- EPLAN muss laufen. Der Helfer startet und beendet es nicht und nutzt nur die Schnittstelle, die EPLAN mitbringt.
- Mit `projekt` läuft ein Befehl nur für dieses Projekt. Nennt der Befehl es nicht selbst (`PROJECTNAME`), muss es in EPLAN gewählt sein.
- Sind mehrere Projekte offen, fragt EPLAN bei Befehlen ohne `PROJECTNAME` in einem Dialog nach.
- Ab 21 ändernden Befehlen in einem Aufruf und vor Befehlen, die allein viele Geräte ändern (zum Beispiel `renumber`), entsteht eine Projektsicherung (`…_vor-Claude_….zw1`) neben dem Projekt.
- Nach Ablauf der Zeitgrenze rechnet EPLAN weiter. Neue Befehle nimmt der Helfer erst wieder an, wenn der alte fertig ist.

## Grenzen

- Das Menüband von EPLAN gibt seine Knöpfe nicht an Windows weiter. Dort helfen `eplan_befehle` oder ein Klick nach Bild.
- Sperrbildschirm und Sicherheitsabfragen von Windows bedient der Helfer nicht.

## Entfernen

PowerShell als Administrator in Windows:

```
Unregister-ScheduledTask 'Fensterwerk Agent' -Confirm:$false
Stop-Process -Name pjagent -Force -ErrorAction SilentlyContinue; Start-Sleep 1; Remove-Item "$env:ProgramFiles\Fensterwerk\pjagent.exe"
```
