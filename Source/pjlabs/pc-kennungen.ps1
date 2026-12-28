#requires -Version 3
<#
Fensterwerk (PJ Labs): liest auf dem eigenen alten PC die Hardwarekennungen fuer den Umzug in eine VM.
Aendert nichts am PC und sendet nichts. Schreibt nur die Ausgabedatei. Ab Windows 8.
Aufruf:  powershell -ExecutionPolicy Bypass -File pc-kennungen.ps1 [-Ausgabe D:\pc-kennungen.json]
Danach in Fensterwerk: Einstellungen der VM, Seite "Fensterwerk", "Hardwarekennungen...", "Aus Datei laden...".
#>
param([string]$Ausgabe = (Join-Path (Get-Location).Path 'pc-kennungen.json'), [switch]$Anzeigen)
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

# Prozessor: Markenname und CPUID Leaf 1. Windows nennt ueber WMI nur EDX:EAX (ProcessorId). EBX und ECX liest ein
# kleiner CPUID-Aufruf direkt vom Prozessor, nur in 64-Bit-PowerShell auf x64. Ohne den bleiben sie leer.
if (-not (Get-Command Get-CpuidLeaf1 -ErrorAction SilentlyContinue)) {
    function Get-CpuidLeaf1 {
        if (-not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { return $null }
        Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PjCpuid {
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] public delegate void Aufruf(uint blatt, uint[] aus);
    [DllImport("kernel32.dll")] static extern IntPtr VirtualAlloc(IntPtr ort, UIntPtr laenge, uint art, uint schutz);
    public static uint[] Lies() {
        // push rbx; mov eax,ecx; xor ecx,ecx; cpuid; vier Register nach [rdx]; pop rbx; ret
        byte[] code = { 0x53, 0x89, 0xC8, 0x31, 0xC9, 0x0F, 0xA2, 0x89, 0x02, 0x89, 0x5A, 0x04, 0x89, 0x4A, 0x08, 0x89, 0x52, 0x0C, 0x5B, 0xC3 };
        IntPtr p = VirtualAlloc(IntPtr.Zero, (UIntPtr)code.Length, 0x3000, 0x40);
        if (p == IntPtr.Zero) return null;
        Marshal.Copy(code, 0, p, code.Length);
        uint[] r = new uint[4];
        ((Aufruf)Marshal.GetDelegateForFunctionPointer(p, typeof(Aufruf)))(1, r);
        return r;
    }
}
'@
        [PjCpuid]::Lies()
    }
}
try {
    $cpu = @(Get-CimInstance Win32_Processor)[0]
    Merken 'CPUModel' (([string]$cpu.Name) -replace '\s+', ' ') 48
    $r = $null; try { $r = Get-CpuidLeaf1 } catch { $hinweise += "CPUID: nicht lesbar ($($_.Exception.Message))" }
    if ($r -and $r.Count -eq 4) {
        $r = @($r | ForEach-Object { [uint32]$_ })
        foreach ($i in 0..3) { $werte[@('CPUID1EAX', 'CPUID1EBX', 'CPUID1ECX', 'CPUID1EDX')[$i]] = '{0:X8}' -f $r[$i] }
    } elseif ($cpu.ProcessorId -match '^[0-9A-Fa-f]{16}$') {
        $werte['CPUID1EAX'] = $cpu.ProcessorId.Substring(8, 8).ToUpper(); $werte['CPUID1EDX'] = $cpu.ProcessorId.Substring(0, 8).ToUpper()
        $hinweise += 'CPUID1EBX, CPUID1ECX: nur in 64-Bit-PowerShell auf x64 lesbar, hier nicht angegeben'
    } else { $hinweise += 'CPUID Leaf 1: nicht lesbar' }
} catch { $hinweise += "CPU: nicht lesbar ($($_.Exception.Message))" }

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
# -Anzeigen: nur ein JSON-Objekt auf die Standardausgabe, keine Datei (Fensterwerk liest so aus einer laufenden VM).
if ($Anzeigen) { [pscustomobject]@{ Werte = $werte; Hinweise = @($hinweise) } | ConvertTo-Json -Depth 4 -Compress; return }
[IO.File]::WriteAllText($Ausgabe, ($werte | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
$werte.GetEnumerator() | ForEach-Object { '{0,-20} {1}' -f $_.Key, $_.Value }
$hinweise | ForEach-Object { "Hinweis: $_" }
"Gespeichert: $Ausgabe"
