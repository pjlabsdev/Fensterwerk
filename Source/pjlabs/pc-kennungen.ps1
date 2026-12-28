#requires -Version 3
<#
Fensterwerk (PJ Labs): liest auf dem eigenen alten PC die Hardwarekennungen fuer den Umzug in eine VM.
Aendert nichts am PC und sendet nichts. Schreibt nur die Ausgabedatei. Ab Windows 8.
Aufruf:  powershell -ExecutionPolicy Bypass -File pc-kennungen.ps1 [-Ausgabe D:\pc-kennungen.json]
Danach in Fensterwerk: Einstellungen der VM, Seite "Fensterwerk", "Hardwarekennungen...", "Aus Datei laden...".
#>
param([string]$Ausgabe = (Join-Path (Get-Location).Path 'pc-kennungen.json'))
$ErrorActionPreference = 'Stop'
$werte = [ordered]@{}; $hinweise = @()

# Viele Mainboards liefern Platzhalter statt echter Angaben. Die gehoeren nicht in die VM.
$platzhalter = '^(to be filled by o\.?e\.?m\.?|default string|system (manufacturer|product name|serial number)|o\.e\.m\.|oem|none|n/a|not (specified|applicable|available)|invalid|unknown|[0\s.-]+|123456789|1234567890)$'
function Merken([string]$name, $wert, [int]$laenge) {
    $w = ([string]$wert).Trim()
    if (-not $w -or $w -match $platzhalter) { $script:hinweise += "${name}: vom PC nicht angegeben"; return }
    if ($w -match '[^\x20-\x7e]') { $script:hinweise += "${name}: enthaelt Zeichen, die eine VM nicht uebernehmen kann"; return }
    if ($w.Length -gt $laenge) { $script:hinweise += "${name}: laenger als $laenge Zeichen"; return }
    $script:werte[$name] = $w
}

$system = Get-CimInstance Win32_ComputerSystemProduct
Merken 'SystemManufacturer' $system.Vendor 64
Merken 'SystemProduct' $system.Name 64
Merken 'SystemSerial' $system.IdentifyingNumber 64
if ($system.UUID -match '^(0{8}(-0{4}){3}-0{12}|F{8}(-F{4}){3}-F{12})$') { $hinweise += 'SystemUUID: vom PC nicht angegeben' }
else { Merken 'SystemUUID' $system.UUID 36 }

# Platte, auf der Windows liegt. Bei NVMe steht die echte Nummer in AdapterSerialNumber,
# SerialNumber enthaelt dort die EUI-64 in der Form 0025_38B1_0123_4567.
try {
    $nummer = (Get-Partition -DriveLetter $env:SystemDrive.Substring(0, 1)).DiskNumber
    $platte = Get-PhysicalDisk | Where-Object { [string]$_.DeviceId -eq [string]$nummer } | Select-Object -First 1
    if ($platte.BusType) { $hinweise += "Anschluss der Platte: $($platte.BusType) (beim Import in Fensterwerk angeben)" }
    $seriennummer = ([string]$platte.AdapterSerialNumber).Trim()
    if (-not $seriennummer) { $seriennummer = ([string]$platte.SerialNumber).Trim() }
    if ($seriennummer -match '^([0-9A-F]{4}_)+[0-9A-F]{4}\.?$') { $hinweise += 'DiskSerial: Windows nennt nur die EUI-64 der NVMe-Platte' }
    else { Merken 'DiskSerial' $seriennummer 20 }
} catch { $hinweise += "DiskSerial: nicht lesbar ($($_.Exception.Message))" }

# Verbundene echte Netzwerkkarte zuerst, Kabel vor WLAN.
$karten = @(Get-CimInstance Win32_NetworkAdapter | Where-Object { $_.PhysicalAdapter -and $_.MACAddress -and $_.PNPDeviceID -notmatch '^(ROOT|BTH|SWD)\\' } |
    Sort-Object @{ e = { -not $_.NetEnabled } }, @{ e = { $_.Name -match 'wi-?fi|wireless|wlan' } }, Index)
if ($karten.Count) {
    Merken 'MACAddress' ([string]$karten[0].MACAddress).ToUpper() 17
    foreach ($k in $karten | Select-Object -Skip 1) { $hinweise += "Weitere Netzwerkkarte: $($k.Name) $($k.MACAddress)" }
} else { $hinweise += 'MACAddress: keine Netzwerkkarte gefunden' }

if (-not $werte.Count) { Write-Error 'Keine Kennungen gefunden, keine Datei geschrieben.' }
[IO.File]::WriteAllText($Ausgabe, ($werte | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
$werte.GetEnumerator() | ForEach-Object { '{0,-20} {1}' -f $_.Key, $_.Value }
$hinweise | ForEach-Object { "Hinweis: $_" }
"Gespeichert: $Ausgabe"
