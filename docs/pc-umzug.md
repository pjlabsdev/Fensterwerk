# Eigenen PC umziehen

Fensterwerk kann einer Windows-VM die Kennungen des eigenen alten PCs geben: Hersteller, Modell, Seriennummer, UUID, Seriennummer der Systemplatte, MAC-Adresse, CPU-Modell und die Felder von CPUID Leaf 1.

## Platte übernehmen

1. Vom alten PC ein Abbild der **ganzen Platte** erstellen, zum Beispiel mit Disk2vhd von Microsoft. Alle Partitionen auswählen, auch die kleine Startpartition. Ist BitLocker aktiv, den Wiederherstellungsschlüssel bereithalten.
2. In Fensterwerk im Menü „Ablage“ „Windows-Platte importieren…“ wählen. Möglich sind VHDX, VHD, VMDK, QCOW2 und Rohabbilder (IMG, RAW, DD).
3. Windows-Version und Anschluss der alten Platte angeben. Den Anschluss nennt `pc-kennungen.ps1` als Hinweis. Passt er nicht, findet Windows beim Start seine Platte nicht.

Fensterwerk erkennt BIOS oder UEFI selbst, prüft den freien Platz, kopiert und vergleicht die Kopie mit dem Abbild. Das Abbild bleibt unverändert. Die neue VM startet nicht von allein.

## Kennungen übernehmen

1. [`pc-kennungen.ps1`](../Source/pjlabs/pc-kennungen.ps1) auf den alten PC kopieren (Windows 8 oder neuer) und dort ausführen:
   `powershell -ExecutionPolicy Bypass -File pc-kennungen.ps1`
   Das Skript liest nur und schreibt `pc-kennungen.json`. Platzhalter des Herstellers lässt es weg und nennt sie als Hinweis. CPUID Leaf 1 liest es in 64-Bit-PowerShell direkt vom Prozessor. Sonst liefert Windows nur EAX und EDX, dann fehlen EBX und ECX mit Hinweis.
2. Die VM herunterfahren. In ihren Einstellungen auf der Seite „Umzug und Sicherung“ unter „Hardwarekennungen“ auf „Bearbeiten …“ klicken, „Aus Datei laden …“ wählen, Werte prüfen und mit „OK“ sichern. Alternativ setzt Claude die Werte über `vm_set_config`, mit Rückfrage am Mac.
   Steht der alte PC als VM in UTM oder VMware auf diesem Mac, liest „Aus anderer VM lesen…“ die Kennungen aus deren Konfiguration: eine `.utm`-VM (`config.plist`) oder eine `.vmwarevm`-VM beziehungsweise `.vmx`-Datei. Die VM muss nicht laufen, ihre Platte bleibt unberührt. Danach „Übernehmen“ (die Werte stehen zum Prüfen in den Feldern) oder „Als Datei sichern…“ (schreibt eine `pc-kennungen.json`, die „Aus Datei laden…“ in jeder VM versteht).
   - UTM: UUID und MAC-Adresse stehen in der Konfiguration. Hersteller und Modell nur, wenn sie als `-smbios` eingetragen sind. Sonst setzt Fensterwerk die Vorgabe von QEMU („QEMU“, „Standard PC (Q35 + ICH9, 2009)“ oder „Standard PC (i440FX + PIIX, 1996)“) und sagt das im Hinweis.
   - VMware: UUID und Seriennummer folgen aus `uuid.bios`, die MAC-Adresse aus `ethernet0`. Den Hersteller setzt Fensterwerk auf „VMware, Inc.“. Das Modell hängt von der Hardwareversion ab und bleibt leer. Eine CPUID-Maske übernimmt es nur, wenn alle 32 Bit festgelegt sind.
   - Seriennummer der Platte steht in keiner der beiden Konfigurationen. Das CPU-Modell nur, wenn die VM eines vorgibt.
3. Den alten PC nicht mehr im selben Netz betreiben, wenn die VM im Modus „bridged“ läuft. Zwei Geräte mit derselben MAC-Adresse stören sich.

Leere Felder behalten den Standard der VM. Änderungen stehen im Änderungsprotokoll.

## Grenzen

- Windows und lizenzierte Programme können nach dem Umzug eine neue Aktivierung verlangen. Die läuft über den Hersteller. Die Kennungen sind kein Ersatz für eine Lizenzübertragung.
- „Aus laufender VM lesen…“: führt `pc-kennungen.ps1` mit `-Anzeigen` über den Gast-Agent im Windows einer laufenden Fensterwerk-VM aus (nur lesend) und zeigt CPU-Name, CPUID Leaf 1, UUID, Seriennummer, Platte und MAC zur Kontrolle. Danach „Übernehmen“ oder „Als Datei sichern…“. Die VM muss laufen und der Gast-Agent in Windows antworten. Für VMware-VMs gilt weiter der Weg über das Skript im Gast und „Aus Datei laden…“.
- CPU-Vorlage: ein QEMU-CPU-Modell wie in UTM (zum Beispiel `Skylake-Client`, `Haswell`, `Westmere`; die Liste steht in `VIMFWCPUTemplateValid`). Die VM startet dann mit diesem Modell: Name („Intel Core Processor (Skylake)“), Family, Model, Stepping und Befehlssätze folgen ihm. Nur die Hyper-V-Angaben und `+invtsc` der Vorgabe bleiben. „Aus anderer VM lesen…“ setzt sie aus „System > CPU“ einer UTM-VM. Die folgenden Felder überschreiben einzelne Werte der Vorlage.
- Vom Prozessor übernimmt die VM den Markennamen (Anzeige in Windows), Family, Model und Stepping aus EAX von CPUID Leaf 1 sowie die Befehlssatz-Bits aus ECX und EDX (SSE3, SSSE3, SSE4.1/4.2, AES, AVX, FMA, POPCNT, RDRAND und weitere; Bit gesetzt = an, nicht gesetzt = aus). Plattform-Bits wie APIC, MONITOR, VMX, Hyperthreading und das Hypervisor-Bit bleiben bei der VM, ebenso EBX mit Kernzahl und APIC-Nummer, sonst startet Windows nicht. Was der Beschleuniger nicht kann, schaltet QEMU nicht ein und warnt im Protokoll. Befehlssätze, die der Mac nicht hat, entstehen dadurch nicht.
- Mainboard, BIOS und TPM werden nicht übernommen. Volume-IDs ziehen mit der Platte um.
- Nicht importieren lassen sich Platten mit 4096-Byte-Sektoren, Snapshots, verschlüsselte Abbilder und einzelne Partitionen.
