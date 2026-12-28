# Schnelle Steuerung durch Claude

Claude steuert Windows über den MCP-Server von Fensterwerk. Ein Helfer in Windows (`pjagent`) liest Fenster als Text, füllt Felder aus und führt ganze Abläufe in einem Aufruf aus. Verfügbar für Windows-Gäste mit QEMU-Gast-Agent.

## Einrichten

`guest_setup_agent` richtet den Helfer ein, einmal je VM und ohne Neustart. Ohne dauerhaftes Recht fragt der Mac vorher. Danach startet der Helfer bei jeder Anmeldung von selbst. Der Anschluss kommt beim ersten Aufruf nach dem Start in die laufende VM.

## Werkzeuge

| Werkzeug | Zweck | Recht |
| --- | --- | --- |
| `vm_fenster_lesen` | Knöpfe, Felder und Werte des vordersten Fensters als Liste | lesen |
| `vm_ablauf` | bis zu 200 Schritte in einem Aufruf, auch als gespeichertes Rezept | bedienen, für Befehle zusätzlich PowerShell |
| `eplan_befehle` | EPLAN-Befehle ohne Maus über EPLAN Remoting | PowerShell |
| `guest_powershell` mit `als: benutzer` | offene PowerShell in der Sitzung des angemeldeten Benutzers | PowerShell |
| `vm_screenshot` mit `ausschnitt` | nur einen Teil des Bildes | lesen |

## Was ein Ablauf absichert

- Gesetzte Felder werden zurückgelesen. Stimmt der Wert nicht, hält der Ablauf an.
- Bewegt jemand die Maus, hält er sofort an.
- Beim Anhalten kommen Schritt, Grund und Bild zurück. Bereits erledigte Schritte bleiben bestehen.
- Text und Tasten gehen nur an das Programm aus dem letzten Schritt `fenster`.
- Rezepte liegen auf dem Mac unter `~/Library/Application Support/Fensterwerk/rezepte.json`. Sie enthalten keine Rechte. Kennwörter gehören nicht hinein.

## EPLAN

- EPLAN muss laufen. Der Helfer startet und beendet es nicht und nutzt nur die Schnittstelle, die EPLAN mitbringt.
- Mit `projekt` läuft ein Befehl nur für dieses Projekt. Nennt der Befehl es nicht selbst (`PROJECTNAME`), muss es in EPLAN gewählt sein.
- Sind mehrere Projekte offen, fragt EPLAN bei Befehlen ohne `PROJECTNAME` in einem Dialog nach.
- Ab 21 ändernden Befehlen in einem Aufruf entsteht vorher eine Projektsicherung (`…_vor-Claude_….zw1`) neben dem Projekt. Ein einzelner Befehl wie `renumber` kann ebenfalls viele Geräte ändern und braucht dafür ein eigenes `backup` davor.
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
