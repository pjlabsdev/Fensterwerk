# Nur Windows-Programme

Jedes Windows-Fenster erscheint als eigenes Mac-Fenster, ohne Desktop und Taskleiste. Verfügbar für Windows 10 und 11.

## Einschalten

„Darstellung“ → „Nur Windows-Programme“, oder in den VM-Einstellungen auf der Seite „Anzeige“ bei „Anzeigen als“. Die Wahl bleibt gespeichert. Derselbe Menüpunkt zeigt wieder den Desktop, ebenso ein Klick auf die VM in der Bibliothek.

Beim ersten Mal fragt Fensterwerk, ob Windows eingerichtet werden darf. Voraussetzung ist der QEMU-Gast-Agent in Windows. Ein Neustart ist nicht nötig.

## Bedienen

- Verschieben, Größe ändern, minimieren und schließen wirkt auf das Fenster in Windows.
- Cmd+W schließt das Fenster, Cmd+M minimiert es, Cmd+H blendet aus. Cmd+Tab bleibt beim Mac.
- Das Symbol in der Menüleiste zeigt die offenen Fenster, öffnet Programme aus dem Startmenü und führt zu den VM-Einstellungen und zum Herunterfahren.
- „Als Mac-Programm sichern“ legt ein Startprogramm an, das sich im Dock behalten lässt. Es startet bei Bedarf auch die VM.

## Was in Windows eingerichtet wird

Der Helfer `C:\Program Files\Fensterwerk\pjfenster.exe` und die geplante Aufgabe „Fensterwerk Fenster“, die ihn bei jeder Anmeldung startet. Windows übersetzt ihn aus dem mitgelieferten Quelltext `Source/pjlabs/pjfenster.cs`. Er spricht nur über einen Anschluss der VM mit Fensterwerk, nicht über das Netzwerk. Er läuft mit den höchsten Rechten des angemeldeten Benutzers, weil er sonst Fenster von Administratorprogrammen nicht bewegen könnte.

Entfernen, in einer PowerShell als Administrator:

```powershell
Stop-ScheduledTask "Fensterwerk Fenster"; Unregister-ScheduledTask "Fensterwerk Fenster" -Confirm:$false
Stop-Process -Name pjfenster -Force -ErrorAction SilentlyContinue; Remove-Item "$env:ProgramFiles\Fensterwerk" -Recurse
```

## Grenzen

- Anmeldung, Sperrbildschirm und Sicherheitsabfragen zeigt Fensterwerk als ganzen Windows-Bildschirm.
- Startmenü und Benachrichtigungen von Windows sind nicht zu sehen.
- Die Fenster bleiben auf dem Bildschirm, auf dem das VM-Fenster zuletzt lag.
- Liegt in Windows ein Fenster über einem anderen, zeigt das Mac-Fenster dahinter an dieser Stelle das vordere Fenster.
