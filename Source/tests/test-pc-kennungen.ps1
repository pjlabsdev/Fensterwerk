# Nachbauten liegen in $global:, weil $script: im geprueften Skript auf dessen eigene Werte zeigt.
# Prueft pc-kennungen.ps1 mit nachgestellten Geraeten, auf jedem System mit PowerShell: pwsh test-pc-kennungen.ps1
$ErrorActionPreference = 'Stop'; $script:fehler = 0; $env:SystemDrive = 'C:'
$skript = Join-Path $PSScriptRoot '../pjlabs/pc-kennungen.ps1'
function Get-CimInstance([string]$klasse) { if ($klasse -eq 'Win32_NetworkAdapter') { $global:karten } else { $global:system } }
function Get-Partition($DriveLetter) { if ($DriveLetter -ne 'C') { throw 'falsches Laufwerk' }; [pscustomobject]@{ DiskNumber = 1 } }
function Get-PhysicalDisk { [pscustomobject]@{ DeviceId = '0'; SerialNumber = 'FALSCH' }; $global:platte }
function Karte($name, $mac, $an, $index, $pnp = 'PCI\VEN_8086') { [pscustomobject]@{ Name = $name; MACAddress = $mac; NetEnabled = $an; Index = $index; PhysicalAdapter = $true; PNPDeviceID = $pnp } }
function Lauf {
    $datei = [IO.Path]::GetTempFileName()
    try { $text = & $skript -Ausgabe $datei | Out-String; $bytes = [IO.File]::ReadAllBytes($datei)
        [pscustomobject]@{ Werte = ([Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json); Text = $text; Bom = ($bytes[0] -eq 0xEF) } } finally { Remove-Item $datei }
}
function Ist($a, $b, $was) { if ("$a" -cne "$b") { $script:fehler++; "FEHLER ${was}: '$a' statt '$b'" } }

$global:system = [pscustomobject]@{ Vendor = 'Dell Inc. '; Name = 'OptiPlex 7050'; IdentifyingNumber = '5BT4N32'; UUID = '4C4C4544-0042-3510-8054-B7C04F4E3332' }
$global:platte = [pscustomobject]@{ DeviceId = '1'; SerialNumber = '0025_38B1_0123_4567.'; AdapterSerialNumber = ' S3Z8NB0K '; BusType = 'NVMe' }
$global:karten = @((Karte 'Intel Wi-Fi 6' 'aa:00:00:00:00:01' $true 1), (Karte 'VPN' 'aa:00:00:00:00:09' $true 0 'ROOT\NET'), (Karte 'Intel Ethernet' '18:66:da:12:34:56' $true 5), (Karte 'Alt' 'aa:00:00:00:00:02' $false 0))
$r = Lauf
Ist $r.Bom $false 'ohne BOM'; Ist $r.Werte.SystemManufacturer 'Dell Inc.' 'Hersteller'; Ist $r.Werte.SystemProduct 'OptiPlex 7050' 'Modell'; Ist $r.Werte.SystemSerial '5BT4N32' 'Seriennummer'
Ist $r.Werte.SystemUUID $system.UUID 'UUID'; Ist $r.Werte.DiskSerial 'S3Z8NB0K' 'NVMe-Nummer'; Ist $r.Werte.MACAddress '18:66:DA:12:34:56' 'Kabel vor WLAN'
Ist ($r.Text -match 'Weitere Netzwerkkarte: Intel Wi-Fi 6') $true 'Hinweis auf weitere Karten'; Ist ($r.Text -match 'Anschluss der Platte: NVMe') $true 'Anschluss'

$global:system = [pscustomobject]@{ Vendor = 'To Be Filled By O.E.M.'; Name = 'Gerät'; IdentifyingNumber = 'System Serial Number'; UUID = 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF' }
$global:platte = [pscustomobject]@{ DeviceId = '1'; SerialNumber = '0025_38B1_0123_4567.' }
$r = Lauf; Ist (($r.Werte.PSObject.Properties.Name) -join ',') 'MACAddress' 'Platzhalter weggelassen'
$global:platte = [pscustomobject]@{ DeviceId = '1'; SerialNumber = '     WD-WCC4N1234567' }; $r = Lauf; Ist $r.Werte.DiskSerial 'WD-WCC4N1234567' 'SATA-Nummer'
if ($fehler) { exit 1 }; 'Alle Pruefungen bestanden'
