// Fensterwerk (PJ Labs): Hardwarekennungen je Windows-VM, z. B. fuer den Umzug eines eigenen PCs.
// Dazu gehoeren CPU-Modell (Markenname) und die Felder von CPUID Leaf 1 des alten PCs.
// Nur Foundation, damit Source/tests/test-fensterwerk-kennung.m die Regeln ohne App und ohne VM prueft.
// Fehlt eine Kennung oder ist sie leer, bleibt der bisherige Wert der VM.
#pragma once
#import <Foundation/Foundation.h>

static inline NSArray<NSString *> *VIMFWIdentityKeys(void) {
    return @[@"SystemManufacturer", @"SystemProduct", @"SystemSerial", @"SystemUUID", @"DiskSerial",
             @"CPUTemplate", @"CPUModel", @"CPUID1EAX", @"CPUID1EBX", @"CPUID1ECX", @"CPUID1EDX"];
}

/// CPUID Leaf 1 (EAX, EBX, ECX, EDX) als genau 8 Hexziffern. Gross- oder Kleinschreibung gilt gleich.
static inline BOOL VIMFWIsCPUIDKey(NSString *key) { return [@[@"CPUID1EAX", @"CPUID1EBX", @"CPUID1ECX", @"CPUID1EDX"] containsObject:key]; }
static inline unsigned VIMFWHexValue(NSString *s) { return (unsigned)strtoul(s.UTF8String, NULL, 16); }
static inline BOOL VIMFWIsHex32(NSString *s) {
    if (s.length != 8) return NO;
    for (NSUInteger i = 0; i < 8; i++) { unichar c = [s characterAtIndex:i]; if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F') || (c >= 'a' && c <= 'f'))) return NO; }
    return YES;
}

/// QEMU-CPU-Modelle, die die mitgelieferte QEMU-Laufzeit kennt (qemu-system-x86_64 -cpu help). Ein unbekannter Name liesse die VM nicht starten.
/// Erlaubt sind diese Namen, auch mit Versionszusatz "-v1" bis "-v99".
static inline BOOL VIMFWCPUTemplateValid(NSString *s) {
    static NSSet *bases; static dispatch_once_t once;
    dispatch_once(&once, ^{ bases = [NSSet setWithArray:@[
        @"Broadwell", @"Broadwell-IBRS", @"Broadwell-noTSX", @"Broadwell-noTSX-IBRS", @"Cascadelake-Server", @"Cascadelake-Server-noTSX", @"ClearwaterForest", @"Conroe", @"Cooperlake",
        @"Denverton", @"Dhyana", @"DiamondRapids", @"EPYC", @"EPYC-Genoa", @"EPYC-IBPB", @"EPYC-Milan", @"EPYC-Rome", @"EPYC-Turin", @"GraniteRapids", @"Haswell", @"Haswell-IBRS",
        @"Haswell-noTSX", @"Haswell-noTSX-IBRS", @"Icelake-Server", @"Icelake-Server-noTSX", @"IvyBridge", @"IvyBridge-IBRS", @"KnightsMill", @"Nehalem", @"Nehalem-IBRS",
        @"Opteron_G1", @"Opteron_G2", @"Opteron_G3", @"Opteron_G4", @"Opteron_G5", @"Penryn", @"SandyBridge", @"SandyBridge-IBRS", @"SapphireRapids", @"SierraForest",
        @"Skylake-Client", @"Skylake-Client-IBRS", @"Skylake-Client-noTSX-IBRS", @"Skylake-Server", @"Skylake-Server-IBRS", @"Skylake-Server-noTSX-IBRS", @"Snowridge",
        @"Westmere", @"Westmere-IBRS", @"YongFeng", @"athlon", @"core2duo", @"coreduo", @"kvm32", @"kvm64", @"n270", @"pentium", @"pentium2", @"pentium3", @"phenom", @"qemu32", @"qemu64"]]; });
    NSString *base = s; NSRange v = [s rangeOfString:@"-v" options:NSBackwardsSearch];
    if (v.location != NSNotFound) {
        NSString *tail = [s substringFromIndex:NSMaxRange(v)]; BOOL digits = tail.length && tail.length <= 2;
        for (NSUInteger i = 0; digits && i < tail.length; i++) { unichar c = [tail characterAtIndex:i]; if (c < '0' || c > '9') digits = NO; }
        if (digits) base = [s substringToIndex:v.location];
    }
    return [bases containsObject:base];
}

/// Druckbares ASCII ohne Leerraum am Rand. SMBIOS kennt keine Umlaute.
/// Plattennummern: Das Feld ist bei ATA, NVMe und VirtIO 20 Byte lang. QEMU kuerzt laengere still oder startet nicht (NVMe).
/// CPU-Modell: Der Markenname von CPUID 0x80000002 bis 0x80000004 fasst hoechstens 48 Byte.
static inline BOOL VIMFWIdentityValid(NSString *key, id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *s = value;
    if (!s.length) return YES;
    if (VIMFWIsCPUIDKey(key)) return VIMFWIsHex32(s);
    if ([key isEqual:@"CPUTemplate"]) return VIMFWCPUTemplateValid(s);
    if ([key isEqual:@"SystemUUID"]) {
        NSUUID *u = s.length == 36 ? [[NSUUID alloc] initWithUUIDString:s] : nil;
        return u && ![@[@"00000000-0000-0000-0000-000000000000", @"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"] containsObject:u.UUIDString];
    }
    if (s.length > ([key isEqual:@"DiskSerial"] ? 20 : [key isEqual:@"CPUModel"] ? 48 : 64)) return NO;
    for (NSUInteger i = 0; i < s.length; i++) { unichar c = [s characterAtIndex:i]; if (c < 0x20 || c > 0x7e) return NO; }
    return [s characterAtIndex:0] != ' ' && [s characterAtIndex:s.length - 1] != ' ';
}

static inline NSString *VIMFWIdentityValue(NSDictionary *c, NSString *key) {
    id v = c[key]; return VIMFWIdentityValid(key, v) && [v length] ? v : nil;
}
static inline NSString *VIMFWOption(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"," withString:@",,"]; }

/// Wert fuer "-smbios". Ohne eigene Kennungen genau die bisherige Angabe.
static inline NSString *VIMFWSystemIdentity(NSDictionary *c) {
    NSString *uuid = VIMFWIdentityValue(c, @"SystemUUID").uppercaseString ?: c[@"Identifier"] ?: NSUUID.UUID.UUIDString;
    NSString *serial = VIMFWIdentityValue(c, @"SystemSerial");
    return [NSString stringWithFormat:@"type=1,manufacturer=%@,product=%@,uuid=%@%@",
        VIMFWOption(VIMFWIdentityValue(c, @"SystemManufacturer") ?: @"VMware"),
        VIMFWOption(VIMFWIdentityValue(c, @"SystemProduct") ?: @"VMware Virtual Platform"), uuid,
        serial ? [@",serial=" stringByAppendingString:VIMFWOption(serial)] : @""];
}

/// Seriennummer der NVMe-Platte: eigene Angabe, sonst aus der Kennung der VM (hoechstens 20 Zeichen).
static inline NSString *VIMFWDiskSerial(NSDictionary *c) {
    NSString *own = VIMFWIdentityValue(c, @"DiskSerial");
    if (own) return VIMFWOption(own);
    NSString *s = [c[@"Identifier"] isKindOfClass:NSString.class] ? [c[@"Identifier"] stringByReplacingOccurrencesOfString:@"-" withString:@""] : @"";
    return s.length >= 16 ? [@"FW" stringByAppendingString:[s substringToIndex:16]] : @"FW00000001";
}

/// Zusatz fuer IDE, SATA und VirtIO. Leer ohne eigene Angabe, damit bestehende VMs ihre Platte unveraendert sehen.
static inline NSString *VIMFWDiskSerialOption(NSDictionary *c) {
    NSString *own = VIMFWIdentityValue(c, @"DiskSerial");
    return own ? [@",serial=" stringByAppendingString:VIMFWOption(own)] : @"";
}

/// Family, Model und Stepping aus EAX von CPUID Leaf 1 (Intel SDM, Vol. 2, CPUID): erweiterte Felder zaehlen bei Family 6 und 15 (Model) beziehungsweise 15 (Family).
static inline void VIMFWDecodeCPUID1EAX(uint32_t eax, unsigned *family, unsigned *model, unsigned *stepping) {
    unsigned f = (eax >> 8) & 0xF, m = (eax >> 4) & 0xF;
    if (stepping) *stepping = eax & 0xF;
    if (family) *family = f == 0xF ? f + ((eax >> 20) & 0xFF) : f;
    if (model) *model = (f == 6 || f == 0xF) ? m | (((eax >> 16) & 0xF) << 4) : m;
}

/// EAX der eigenen Kennungen, falls gesetzt und gueltig.
static inline BOOL VIMFWCPUID1EAXValue(NSDictionary *c, uint32_t *eax) {
    NSString *v = VIMFWIdentityValue(c, @"CPUID1EAX"); if (!v) return NO;
    if (eax) *eax = VIMFWHexValue(v); return YES;
}

/// "Family 6, Model 0x9E (158), Stepping 9" fuer die Anzeige. Leer bei ungueltiger Eingabe.
static inline NSString *VIMFWCPUID1EAXSummary(NSString *hex) {
    unsigned f, m, st;
    if (!VIMFWIsHex32(hex)) return @"";
    VIMFWDecodeCPUID1EAX(VIMFWHexValue(hex), &f, &m, &st);
    return [NSString stringWithFormat:@"Family %u, Model 0x%X (%u), Stepping %u", f, m, m, st];
}

/// Befehlssatz-Bits aus ECX und EDX von CPUID Leaf 1, die die VM weitergibt: {Register, Bit, QEMU-Name}.
/// Nur Erweiterungen, die ein Gast an CPUID ablesen und selbst meiden kann. Plattform-Bits (APIC, MONITOR, VMX, HYPERVISOR,
/// Hyperthreading und aehnliche) bleiben bei der VM, weil sie zu deren Geraeten und Kernen gehoeren und Windows sonst nicht startet.
/// Fehlt dem Beschleuniger ein gesetztes Merkmal, meldet QEMU eine Warnung und laesst es weg.
static inline NSArray<NSArray *> *VIMFWCPUFeatureBits(void) {
    return @[@[@"ECX", @0, @"pni"], @[@"ECX", @1, @"pclmulqdq"], @[@"ECX", @9, @"ssse3"], @[@"ECX", @12, @"fma"], @[@"ECX", @13, @"cx16"], @[@"ECX", @17, @"pcid"],
             @[@"ECX", @19, @"sse4.1"], @[@"ECX", @20, @"sse4.2"], @[@"ECX", @22, @"movbe"], @[@"ECX", @23, @"popcnt"], @[@"ECX", @25, @"aes"], @[@"ECX", @26, @"xsave"],
             @[@"ECX", @28, @"avx"], @[@"ECX", @29, @"f16c"], @[@"ECX", @30, @"rdrand"],
             @[@"EDX", @8, @"cx8"], @[@"EDX", @15, @"cmov"], @[@"EDX", @19, @"clflush"], @[@"EDX", @23, @"mmx"], @[@"EDX", @24, @"fxsr"], @[@"EDX", @25, @"sse"], @[@"EDX", @26, @"sse2"]];
}

/// Mit CPU-Vorlage (QEMU-CPU-Modell wie in UTM) ersetzt sie das vorgegebene Modell samt dessen Merkmalen und Kennung.
/// Bleiben tun nur die Hyper-V-Angaben (hv_...) und +invtsc, die Windows in der VM fuer die Zeit braucht.
static inline NSString *VIMFWCPUBase(NSString *cpu, NSDictionary *c) {
    NSString *t = VIMFWIdentityValue(c, @"CPUTemplate"); if (!t) return cpu;
    NSMutableString *o = [t mutableCopy]; NSArray *parts = [cpu componentsSeparatedByString:@","];
    for (NSUInteger i = 1; i < parts.count; i++) if ([parts[i] hasPrefix:@"hv_"] || [parts[i] isEqual:@"+invtsc"]) [o appendFormat:@",%@", parts[i]];
    return o;
}

/// QEMU-Angabe fuer "-cpu": das vorgegebene Modell (oder die CPU-Vorlage), dazu Markenname, Family, Model und Stepping aus EAX sowie die
/// Befehlssatz-Bits aus ECX und EDX (+merkmal oder -merkmal), soweit eigene Kennungen gesetzt sind.
/// EBX bleibt bei der VM: Anzahl der Kerne und APIC-Nummer gehoeren zu ihr, die Zeilengroesse von CLFLUSH ist fest.
static inline NSString *VIMFWCPUOption(NSString *cpu, NSDictionary *c) {
    NSMutableString *o = [VIMFWCPUBase(cpu, c) mutableCopy];
    NSString *name = VIMFWIdentityValue(c, @"CPUModel");
    if (name) [o appendFormat:@",model-id=%@", VIMFWOption(name)];
    uint32_t eax; unsigned f, m, st;
    if (VIMFWCPUID1EAXValue(c, &eax)) { VIMFWDecodeCPUID1EAX(eax, &f, &m, &st); [o appendFormat:@",family=%u,model=%u,stepping=%u", f, m, st]; }
    NSString *ecx = VIMFWIdentityValue(c, @"CPUID1ECX"), *edx = VIMFWIdentityValue(c, @"CPUID1EDX");
    for (NSArray *b in VIMFWCPUFeatureBits()) {
        NSString *hex = [b[0] isEqual:@"ECX"] ? ecx : edx; if (!hex) continue;
        [o appendFormat:@",%@%@", ((VIMFWHexValue(hex) >> [b[1] unsignedIntValue]) & 1) ? @"+" : @"-", b[2]];
    }
    return o;
}
