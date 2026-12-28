# Nur Windows-Programme

Jedes Windows-Fenster erscheint als eigenes Mac-Fenster, ohne Desktop und Taskleiste. Verfügbar für Windows 10 und 11.

## Einschalten

„Darstellung“ → „Nur Windows-Programme“, oder in den VM-Einstellungen auf der Seite „Anzeige“ bei „Anzeigen als“. Die Wahl bleibt gespeichert. Derselbe Menüpunkt zeigt wieder den Desktop, ebenso ein Klick auf die VM in der Bibliothek.

Beim ersten Mal fragt Fensterwerk, ob Windows eingerichtet werden darf. Antwortet der QEMU-Gast-Agent in Windows, richtet Fensterwerk alles selbst ein, sonst mit einer CD (siehe `ohne-vmware-tools.md`). Ein Neustart ist nicht nötig.

## Bedienen

- Verschieben, Größe ändern, minimieren und schließen wirkt auf das Fenster in Windows.
- Cmd+W schließt das Fenster, Cmd+M minimiert es, Cmd+H blendet aus. Cmd+Tab bleibt beim Mac.
- Das Symbol in der Menüleiste zeigt die offenen Fenster, öffnet Programme aus dem Startmenü und führt zu den VM-Einstellungen und zum Herunterfahren.
- „Als Mac-Programm sichern“ legt ein Startprogramm an, das sich im Dock behalten lässt. Es startet bei Bedarf auch die VM.

## Einzelne Fenster abkoppeln

„Darstellung“ → „Fenster abkoppeln“ listet die offenen Windows-Fenster. Ein Klick macht daraus ein eigenes Mac-Fenster, der Windows-Desktop bleibt im VM-Fenster daneben offen. Ein weiterer Klick auf denselben Eintrag dockt es wieder an, „Alle andocken“ holt alle zurück. Dialoge und Menüs des Programms kommen mit.

Beim ersten Mal steht dort „Windows dafür einrichten …“, eingerichtet wird derselbe Helfer wie unten beschrieben.

Windows bekommt dafür einen höheren Bildschirm. Mit den VMware Tools geschieht das beim Abkoppeln, ohne Grafiktreiber steht er schon beim Start fest (siehe unten). Das VM-Fenster zeigt nur den unteren Teil, die abgekoppelten Fenster liegen in den verborgenen Zeilen darüber. Daraus folgt:

- Mit den VMware Tools muss „Darstellung“ → „Auflösung“ → „Auflösung an das Fenster anpassen“ eingeschaltet sein.
- Ein abgekoppeltes Fenster wird höchstens so hoch wie der Desktop. Beide zusammen haben höchstens 2880 Pixel, bei einer VM im Vollbild auf einem Retina-Bildschirm wird es deshalb niedriger.
- Mehrere Fenster teilen sich die Breite des Desktops. Ist sie belegt, lässt sich kein weiteres abkoppeln.
- Maximieren vergrößert ein abgekoppeltes Fenster bis an diese Grenzen.
- Die Grafik der VM rechnet mit bis zu doppelt so vielen Bildpunkten.
- Beendet sich Fensterwerk unerwartet, dockt Windows die Fenster nach 15 Sekunden selbst an.

### Ohne Grafiktreiber

Ohne VMware Tools kennt Windows nur die Auflösung, mit der es startet. Deshalb gibt es in den VM-Einstellungen auf der Seite „Anzeige“ bei der Grafikkarte „Standard-VGA“ den Schalter „Platz für abgekoppelte Fenster freihalten“. Er wirkt ab dem nächsten Start:

- Der Desktop ist so groß wie das VM-Fenster beim Start (1280 × 800 bis 2560 × 1600), oder so groß wie die gewählte Auflösung. Er bleibt bis zum nächsten Start gleich, das Bild wird nur skaliert.
- Windows bekommt darüber gleich noch einmal so viele Zeilen (zusammen höchstens 2880).
- Beim Start und bei der Anmeldung ist der ganze Schirm zu sehen. Sobald der Helfer läuft, zeigt das VM-Fenster nur den Desktop.
- Nur mit UEFI und nicht zusammen mit „Nur Windows-Programme“.

Die Grafikkarte zu wechseln, ändert die Hardware der VM. Programme mit Lizenzbindung können das bemerken.

## Was in Windows eingerichtet wird

Der Helfer `C:\Program Files\Fensterwerk\pjfenster.exe` und die geplante Aufgabe „Fensterwerk Fenster“, die ihn bei jeder Anmeldung startet. Windows übersetzt ihn aus dem mitgelieferten Quelltext `Source/pjlabs/pjfenster.cs`. Er spricht nur mit Fensterwerk: über die Adresse 10.0.2.100, die es nur im Netz der VM gibt, oder über einen seriellen VirtIO-Anschluss, falls die VM an einem anderen Netz hängt und Windows den Treiber dafür hat. Er läuft mit den höchsten Rechten des angemeldeten Benutzers, weil er sonst Fenster von Administratorprogrammen nicht bewegen könnte.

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
