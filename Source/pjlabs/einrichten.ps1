# Fensterwerk (PJ Labs): richtet Windows einmal fuer Ordner, Zwischenablage, Ablegen und einzelne Fenster ein. Wiederholbar, ohne Neustart.
# Gestartet vom Gast-Agenten, vom MCP-Server oder von der CD "Fensterwerk" (Einrichten.cmd). Braucht Administratorrechte.
# -Von: Anfang der Pfade, unter denen pjaustausch.cs und pjfenster.cs liegen, sonst der Ordner dieses Skripts. -Aufraeumen: die Quelltexte danach loeschen.
param([string]$Von = "$PSScriptRoot\", [switch]$Aufraeumen)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Console]::OutputEncoding = [Text.Encoding]::UTF8
try {
    $ziel = "$env:ProgramFiles\Fensterwerk"; New-Item -ItemType Directory $ziel -Force | Out-Null
    $netz = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"; if (-not (Test-Path "$netz\csc.exe")) { $netz = "$env:SystemRoot\Microsoft.NET\Framework\v4.0.30319" }
    # pjfenster braucht Administratorrechte, um Fenster zu bewegen, die als Administrator laufen. pjaustausch braucht keine: Laufwerke gelten nur fuer die normalen Rechte des Benutzers.
    foreach ($h in @(@('pjfenster', 'Fensterwerk Fenster', 'Highest', '/r:Microsoft.CSharp.dll'), @('pjaustausch', 'Fensterwerk Austausch', 'Limited', '/r:System.Core.dll'))) {
        $name, $aufgabe, $rechte, $extra = $h
        # Erst uebersetzen: Schlaegt das fehl, bleibt der bisherige Helfer in Betrieb.
        $neu = "$ziel\$name.neu.exe"
        $meldung = & "$netz\csc.exe" /nologo /optimize /target:winexe /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll $extra "/out:$neu" "$Von$name.cs"
        if ($LASTEXITCODE -ne 0) { throw ($meldung -join "`n") }
        Stop-ScheduledTask $aufgabe -ErrorAction SilentlyContinue; Get-Process $name -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 700
        Move-Item $neu "$ziel\$name.exe" -Force
        $wer = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel $rechte
        $wie = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -Priority 4
        Register-ScheduledTask $aufgabe -Action (New-ScheduledTaskAction -Execute "$ziel\$name.exe") -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $wer -Settings $wie -Force | Out-Null
    }
    # Der WebDAV-Zugriff ist Teil von Windows: Dateien bis 4 GB statt 50 MB, bis zu zehn Minuten je Datei, Start mit Windows.
    $dav = 'HKLM:\SYSTEM\CurrentControlSet\Services\WebClient\Parameters'
    $vorher = Get-ItemProperty $dav; $gross = [BitConverter]::ToInt32([byte[]](255, 255, 255, 255), 0)
    New-ItemProperty $dav -Name FileSizeLimitInBytes -PropertyType DWord -Value $gross -Force | Out-Null
    New-ItemProperty $dav -Name SendReceiveTimeoutInSec -PropertyType DWord -Value 600 -Force | Out-Null
    Set-Service WebClient -StartupType Automatic
    if ($vorher.FileSizeLimitInBytes -ne $gross -or $vorher.SendReceiveTimeoutInSec -ne 600) { Restart-Service WebClient -Force -ErrorAction SilentlyContinue } else { Start-Service WebClient }
    # Mit dem Schnellstart kaeme Windows mit den alten Verbindungen zurueck.
    Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' HiberbootEnabled 0
    # Die Vorgaenger: eigenes Programm pjclip und das Autostart-Skript der UTM-Gasttools.
    Get-Process pjclip -ErrorAction SilentlyContinue | Stop-Process -Force
    Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name PJClipboard -ErrorAction SilentlyContinue
    Remove-Item "$env:ProgramFiles\PJ-Clipboard\pjclip.exe" -Force -ErrorAction SilentlyContinue
    $alt = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup\UTM-Ordnerfreigabe.bat'
    if (Test-Path $alt) { $s = "$env:ProgramData\PJ-Sicherung"; New-Item -ItemType Directory $s -Force | Out-Null; Move-Item $alt "$s\UTM-Ordnerfreigabe.bat.gesichert" -Force }
    # spice-webdavd belegt den Anschluss 9843. Nur wo der eigene Weg offen ist, wird der Dienst abgeschaltet. Er bleibt installiert.
    if (Get-Service spice-webdavd -ErrorAction SilentlyContinue) {
        $c = New-Object Net.Sockets.TcpClient
        try { $offen = $c.ConnectAsync('10.0.2.100', 9843).Wait(3000) } catch { $offen = $false } finally { $c.Close() }
        if ($offen) { Set-Service spice-webdavd -StartupType Disabled; Stop-Service spice-webdavd -Force -ErrorAction SilentlyContinue }
    }
    foreach ($aufgabe in 'Fensterwerk Austausch', 'Fensterwerk Fenster') { Start-ScheduledTask $aufgabe }
    Write-Output 'EINGERICHTET'
} catch { Write-Output "FEHLER: $_"; exit 4 }
finally { if ($Aufraeumen) { foreach ($n in 'pjfenster.cs', 'pjaustausch.cs', 'einrichten.ps1') { Remove-Item "$Von$n" -Force -ErrorAction SilentlyContinue } } }
