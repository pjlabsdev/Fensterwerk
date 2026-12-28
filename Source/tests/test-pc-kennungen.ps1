# Nachbauten liegen in $global:, weil $script: im geprueften Skript auf dessen eigene Werte zeigt.
# Prueft pc-kennungen.ps1 mit nachgestellten Geraeten, auf jedem System mit PowerShell: pwsh test-pc-kennungen.ps1
$ErrorActionPreference = 'Stop'; $script:fehler = 0; $env:SystemDrive = 'C:'
$skript = Join-Path $PSScriptRoot '../pjlabs/pc-kennungen.ps1'
function Get-CimInstance([string]$klasse) { if ($klasse -eq 'Win32_NetworkAdapter') { $global:karten } elseif ($klasse -eq 'Win32_Processor') { $global:prozessor } else { $global:system } }
function Get-CpuidLeaf1 { $global:cpuid }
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
$global:prozessor = [pscustomobject]@{ Name = 'Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz   '; ProcessorId = 'BFEBFBFF000906E9' }
$global:cpuid = [uint32[]]@(0x000906E9, 0x04100800, 0x7FFAFBBF, 0xBFEBFBFF)
$global:karten = @((Karte 'Intel Wi-Fi 6' 'aa:00:00:00:00:01' $true 1), (Karte 'VPN' 'aa:00:00:00:00:09' $true 0 'ROOT\NET'), (Karte 'Intel Ethernet' '18:66:da:12:34:56' $true 5), (Karte 'Alt' 'aa:00:00:00:00:02' $false 0))
$r = Lauf
Ist $r.Bom $false 'ohne BOM'; Ist $r.Werte.SystemManufacturer 'Dell Inc.' 'Hersteller'; Ist $r.Werte.SystemProduct 'OptiPlex 7050' 'Modell'; Ist $r.Werte.SystemSerial '5BT4N32' 'Seriennummer'
Ist $r.Werte.SystemUUID $system.UUID 'UUID'; Ist $r.Werte.DiskSerial 'S3Z8NB0K' 'NVMe-Nummer'; Ist $r.Werte.MACAddress '18:66:DA:12:34:56' 'Kabel vor WLAN'
Ist $r.Werte.CPUModel 'Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz' 'CPU-Modell'; Ist $r.Werte.CPUID1EAX '000906E9' 'EAX'; Ist $r.Werte.CPUID1EBX '04100800' 'EBX'; Ist $r.Werte.CPUID1ECX '7FFAFBBF' 'ECX'; Ist $r.Werte.CPUID1EDX 'BFEBFBFF' 'EDX'
Ist ($r.Text -match 'Weitere Netzwerkkarte: Intel Wi-Fi 6') $true 'Hinweis auf weitere Karten'; Ist ($r.Text -match 'Anschluss der Platte: NVMe') $true 'Anschluss'

$global:system = [pscustomobject]@{ Vendor = 'To Be Filled By O.E.M.'; Name = 'Gerät'; IdentifyingNumber = 'System Serial Number'; UUID = 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF' }
$global:platte = [pscustomobject]@{ DeviceId = '1'; SerialNumber = '0025_38B1_0123_4567.' }
$global:prozessor = [pscustomobject]@{ Name = ''; ProcessorId = '' }; $global:cpuid = $null
$r = Lauf; Ist (($r.Werte.PSObject.Properties.Name) -join ',') 'MACAddress' 'Platzhalter weggelassen'; Ist ($r.Text -match 'CPUID Leaf 1: nicht lesbar') $true 'CPUID nicht lesbar'
# Ohne direkten Aufruf (32 Bit, ARM) liefert Windows nur EDX:EAX.
$global:prozessor = [pscustomobject]@{ Name = 'AMD Ryzen 9 5950X 16-Core Processor            '; ProcessorId = '178BFBFF00A20F10' }
$r = Lauf; Ist $r.Werte.CPUModel 'AMD Ryzen 9 5950X 16-Core Processor' 'CPU-Modell AMD'; Ist $r.Werte.CPUID1EAX '00A20F10' 'EAX per WMI'; Ist $r.Werte.CPUID1EDX '178BFBFF' 'EDX per WMI'
Ist ($null -eq $r.Werte.CPUID1EBX) $true 'ohne EBX'; Ist ($r.Text -match 'CPUID1EBX, CPUID1ECX') $true 'Hinweis EBX'
$global:platte = [pscustomobject]@{ DeviceId = '1'; SerialNumber = '     WD-WCC4N1234567' }; $r = Lauf; Ist $r.Werte.DiskSerial 'WD-WCC4N1234567' 'SATA-Nummer'
if ($fehler) { exit 1 }; 'Alle Pruefungen bestanden'
