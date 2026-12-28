// Fensterwerk (PJ Labs): liest Hardwarekennungen aus der Konfiguration einer UTM- oder VMware-VM.
// Nur Foundation, damit Source/tests/test-fensterwerk-vmimport.m die Regeln ohne App und ohne VM prueft.
// Gelesen wird nur die Konfigurationsdatei (config.plist oder .vmx), nie eine Platte, und nichts wird veraendert.
#pragma once
#import "VIMFWIdentity.h"
#import "VIMLocalizedString.h"

/// Ergebnis: "Werte" mit den Schluesseln aus VIMFWIdentityKeys() und MACAddress (nur gueltige Werte),
/// "Hinweise" (Array von Text), "Name" (Anzeigename der VM), "Art" ("UTM" oder "VMware").
/// Bei einem Fehler nil und `error` gesetzt.

static inline NSError *VIMFWImportError(NSString *text) {
    return [NSError errorWithDomain:@"VIMFWVMImport" code:1 userInfo:@{NSLocalizedDescriptionKey: text}];
}

/// "a=1,b=x,,y" -> {a: 1, b: "x,y"}. QEMU verdoppelt Kommas innerhalb eines Werts.
static inline NSDictionary<NSString *, NSString *> *VIMFWQEMUOptions(NSString *spec) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array]; NSMutableString *cur = [NSMutableString string];
    for (NSUInteger i = 0; i < spec.length; i++) {
        unichar c = [spec characterAtIndex:i];
        if (c == ',') {
            if (i + 1 < spec.length && [spec characterAtIndex:i + 1] == ',') { [cur appendString:@","]; i++; }
            else { [parts addObject:[cur copy]]; [cur setString:@""]; }
        } else [cur appendFormat:@"%C", c];
    }
    [parts addObject:[cur copy]];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *p in parts) {
        NSRange eq = [p rangeOfString:@"="]; if (eq.location == NSNotFound || !eq.location) continue;
        out[[p substringToIndex:eq.location]] = [p substringFromIndex:eq.location + 1];
    }
    return out;
}

/// Wert zu einer QEMU-Option aus einer Liste von Argumenten: ["-smbios", "type=1,..."] oder ["-smbios type=1,..."].
static inline NSArray<NSString *> *VIMFWQEMUArgumentValues(NSArray *arguments, NSString *option) {
    NSMutableArray *out = [NSMutableArray array]; NSString *prefix = [option stringByAppendingString:@" "];
    for (NSUInteger i = 0; i < arguments.count; i++) {
        NSString *a = [arguments[i] isKindOfClass:NSString.class] ? arguments[i] : nil; if (!a) continue;
        if ([a isEqual:option]) { if (i + 1 < arguments.count && [arguments[i + 1] isKindOfClass:NSString.class]) { [out addObject:arguments[i + 1]]; i++; } }
        else if ([a hasPrefix:prefix]) [out addObject:[[a substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
    }
    return out;
}

static inline NSString *VIMFWNormalMAC(NSString *s) {
    if (![s isKindOfClass:NSString.class]) return nil;
    NSString *m = [[s stringByReplacingOccurrencesOfString:@"-" withString:@":"] uppercaseString];
    NSArray *o = [m componentsSeparatedByString:@":"]; if (o.count != 6) return nil;
    for (NSString *x in o) if (x.length != 2 || !VIMFWIsHex32([@"000000" stringByAppendingString:x])) return nil;
    if ((VIMFWHexValue(o[0]) & 1) || [m isEqual:@"00:00:00:00:00:00"]) return nil;
    return m;
}

/// 32 Hexziffern -> UUID mit Strichen. Nil bei lauter Nullen oder Einsen.
static inline NSString *VIMFWUUIDFromHex(NSString *hex) {
    if (hex.length != 32) return nil;
    for (NSUInteger i = 0; i < 32; i += 8) if (!VIMFWIsHex32([hex substringWithRange:NSMakeRange(i, 8)])) return nil;
    NSString *u = [hex uppercaseString];
    NSString *s = [NSString stringWithFormat:@"%@-%@-%@-%@-%@", [u substringWithRange:NSMakeRange(0, 8)], [u substringWithRange:NSMakeRange(8, 4)],
        [u substringWithRange:NSMakeRange(12, 4)], [u substringWithRange:NSMakeRange(16, 4)], [u substringWithRange:NSMakeRange(20, 12)]];
    return VIMFWIdentityValid(@"SystemUUID", s) ? s : nil;
}

static inline NSDictionary *VIMFWImportResult(NSString *kind, NSString *name, NSMutableDictionary *values, NSMutableArray *notes) {
    // Nur Gueltiges bleibt. Alles andere faellt weg, mit Hinweis.
    for (NSString *key in values.allKeys) {
        if ([key isEqual:@"MACAddress"] ? !VIMFWNormalMAC(values[key]) : !VIMFWIdentityValid(key, values[key]) || ![values[key] length]) {
            [notes addObject:[NSString stringWithFormat:VIMLocalized(@"fw.source.unusable", @"%@: the VM’s value can’t be used"), key]]; [values removeObjectForKey:key];
        }
    }
    return @{@"Art": kind, @"Name": name ?: @"", @"Werte": values, @"Hinweise": notes};
}

#pragma mark - UTM

/// config.plist einer UTM-VM. UTM schreibt SMBIOS, CPU-Namen und Platten-Seriennummern nur dann, wenn sie in
/// "QEMU > AdditionalArguments" stehen. Sonst gelten die Vorgaben von QEMU, die Windows tatsaechlich sieht.
static inline NSDictionary *VIMFWImportUTM(NSDictionary *plist, NSError **error) {
    NSDictionary *info = [plist[@"Information"] isKindOfClass:NSDictionary.class] ? plist[@"Information"] : nil;
    NSDictionary *system = [plist[@"System"] isKindOfClass:NSDictionary.class] ? plist[@"System"] : @{};
    if (!info && !plist[@"QEMU"]) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.not-utm", @"This is not a UTM configuration.")); return nil; }
    NSMutableDictionary *v = [NSMutableDictionary dictionary]; NSMutableArray *notes = [NSMutableArray array];
    NSString *uuid = [info[@"UUID"] isKindOfClass:NSString.class] ? [info[@"UUID"] uppercaseString] : nil;
    NSArray *networks = [plist[@"Network"] isKindOfClass:NSArray.class] ? plist[@"Network"] : @[];
    NSString *mac = networks.count && [networks[0] isKindOfClass:NSDictionary.class] ? VIMFWNormalMAC(networks[0][@"MacAddress"]) : nil;
    if (mac) v[@"MACAddress"] = mac; else [notes addObject:VIMLocalized(@"fw.source.no-mac", @"MACAddress: no network card with its own MAC address found")];
    NSDictionary *qemu = [plist[@"QEMU"] isKindOfClass:NSDictionary.class] ? plist[@"QEMU"] : @{};
    NSArray *args = [qemu[@"AdditionalArguments"] isKindOfClass:NSArray.class] ? qemu[@"AdditionalArguments"] : @[];
    NSDictionary *smbios = nil;
    for (NSString *spec in VIMFWQEMUArgumentValues(args, @"-smbios")) { NSDictionary *o = VIMFWQEMUOptions(spec); if ([o[@"type"] isEqual:@"1"]) { smbios = o; break; } }
    NSString *target = [system[@"Target"] isKindOfClass:NSString.class] ? system[@"Target"] : @"";
    if (smbios[@"manufacturer"]) v[@"SystemManufacturer"] = smbios[@"manufacturer"];
    if (smbios[@"product"]) v[@"SystemProduct"] = smbios[@"product"];
    if (smbios[@"serial"]) v[@"SystemSerial"] = smbios[@"serial"];
    if (!smbios[@"manufacturer"] && !smbios[@"product"]) {
        NSString *product = [target hasPrefix:@"q35"] ? @"Standard PC (Q35 + ICH9, 2009)" : [target isEqual:@"pc"] || [target hasPrefix:@"pc-i440fx"] ? @"Standard PC (i440FX + PIIX, 1996)" : nil;
        if (product) { v[@"SystemManufacturer"] = @"QEMU"; v[@"SystemProduct"] = product; [notes addObject:VIMLocalized(@"fw.source.qemu-default", @"Manufacturer and model: QEMU default, not set in the configuration")]; }
        else [notes addObject:VIMLocalized(@"fw.source.no-model", @"Manufacturer and model: not set in the configuration")];
    }
    // Eine eigene UUID im SMBIOS-Argument geht der UUID der VM vor.
    NSString *own = smbios[@"uuid"] ? [smbios[@"uuid"] uppercaseString] : nil;
    for (NSString *a in VIMFWQEMUArgumentValues(args, @"-uuid")) own = own ?: a.uppercaseString;
    if (own || uuid) v[@"SystemUUID"] = own ?: uuid;
    for (NSString *spec in VIMFWQEMUArgumentValues(args, @"-cpu")) { NSString *m = VIMFWQEMUOptions(spec)[@"model-id"]; if (m) { v[@"CPUModel"] = m; break; } }
    // System > CPU ist das QEMU-CPU-Modell ("Skylake-Client"). "default" und "host" sind keine Vorlage.
    NSString *model = [system[@"CPU"] isKindOfClass:NSString.class] ? system[@"CPU"] : @"";
    if (VIMFWCPUTemplateValid(model)) v[@"CPUTemplate"] = model;
    else if (model.length && ![@[@"default", @"host", @"max"] containsObject:model]) [notes addObject:[NSString stringWithFormat:VIMLocalized(@"fw.source.template-unknown", @"CPU template: Fensterwerk’s QEMU runtime does not know “%@”"), model]];
    else [notes addObject:VIMLocalized(@"fw.source.template-none", @"CPU template: UTM does not use a fixed CPU model here")];
    [notes addObject:VIMLocalized(@"fw.source.utm-missing", @"Disk serial number and CPUID leaf 1: not in the configuration")];
    return VIMFWImportResult(@"UTM", [info[@"Name"] isKindOfClass:NSString.class] ? info[@"Name"] : @"", v, notes);
}

#pragma mark - VMware

/// Zeilen "schluessel = \"wert\"" einer .vmx-Datei. VMware unterscheidet bei Schluesseln nicht nach Gross- und Kleinschreibung.
static inline NSDictionary<NSString *, NSString *> *VIMFWParseVMX(NSString *text) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *l = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!l.length || [l hasPrefix:@"#"] || [l hasPrefix:@"."]) continue;
        NSRange eq = [l rangeOfString:@"="]; if (eq.location == NSNotFound) continue;
        NSString *k = [[[l substringToIndex:eq.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
        NSString *val = [[l substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (val.length >= 2 && [val hasPrefix:@"\""] && [val hasSuffix:@"\""]) val = [val substringWithRange:NSMakeRange(1, val.length - 2)];
        if (k.length) out[k] = val;
    }
    return out;
}

/// .vmx einer VMware-VM (Fusion oder Workstation). "uuid.bios" ist die UUID, die der Gast im SMBIOS sieht.
/// Die Seriennummer bildet VMware daraus ("VMware-" und die 16 Byte). Hersteller ist "VMware, Inc.".
static inline NSDictionary *VIMFWImportVMware(NSString *vmx, NSError **error) {
    NSDictionary *c = VIMFWParseVMX(vmx);
    if (!c[@"displayname"] && !c[@"uuid.bios"] && !c[@"guestos"]) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.not-vmware", @"This is not a VMware configuration.")); return nil; }
    NSMutableDictionary *v = [NSMutableDictionary dictionary]; NSMutableArray *notes = [NSMutableArray array];
    NSString *bios = c[@"uuid.bios"];
    NSString *hex = [[[bios stringByReplacingOccurrencesOfString:@" " withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""] uppercaseString];
    NSString *uuid = VIMFWUUIDFromHex(hex);
    if (uuid) { v[@"SystemUUID"] = uuid; v[@"SystemSerial"] = [@"VMware-" stringByAppendingString:bios]; }
    else [notes addObject:VIMLocalized(@"fw.source.no-uuid", @"SystemUUID, SystemSerial: no uuid.bios in the configuration (VMware assigns it at the first start)")];
    v[@"SystemManufacturer"] = @"VMware, Inc.";
    [notes addObject:VIMLocalized(@"fw.source.vmware-model", @"Model: not in the configuration, it depends on the hardware version. Enter it by hand if needed")];
    NSString *mac = nil;
    for (NSString *key in @[@"ethernet0.address", @"ethernet0.generatedaddress"]) if (!mac) mac = VIMFWNormalMAC(c[key]);
    if (mac) v[@"MACAddress"] = mac; else [notes addObject:VIMLocalized(@"fw.source.no-mac", @"MACAddress: no network card with its own MAC address found")];
    if (c[@"cpuid.brandstring"]) v[@"CPUModel"] = c[@"cpuid.brandstring"];
    NSArray *regs = @[@"eax", @"ebx", @"ecx", @"edx"]; NSUInteger fixed = 0;
    for (NSString *r in regs) {
        // Maske aus 32 Ziffern 0 und 1, mit oder ohne Doppelpunkte. Eine Maske mit "-", "T" oder "F" legt nicht jedes Bit fest.
        NSString *bits = [c[[@"cpuid.1." stringByAppendingString:r]] stringByReplacingOccurrencesOfString:@":" withString:@""];
        if (bits.length != 32) continue;
        unsigned x = 0; BOOL ok = YES;
        for (NSUInteger i = 0; i < 32 && ok; i++) { unichar ch = [bits characterAtIndex:i]; if (ch != '0' && ch != '1') ok = NO; else x = (x << 1) | (ch == '1' ? 1u : 0u); }
        if (ok) { v[[@"CPUID1" stringByAppendingString:r.uppercaseString]] = [NSString stringWithFormat:@"%08X", x]; fixed++; }
    }
    if (!fixed) [notes addObject:VIMLocalized(@"fw.source.vmware-cpuid", @"CPUID leaf 1: not set, VMware passes on the Mac’s processor")];
    if (!v[@"CPUModel"]) [notes addObject:VIMLocalized(@"fw.source.vmware-cpu", @"CPU model: not set")];
    [notes addObject:VIMLocalized(@"fw.source.vmware-disk", @"Disk serial number: not in the configuration")];
    return VIMFWImportResult(@"VMware", c[@"displayname"] ?: @"", v, notes);
}

#pragma mark - Datei oder Paket

/// Waehlt aus einer UTM-VM (.utm), einer VMware-VM (.vmwarevm), einer config.plist oder einer .vmx die Konfiguration und liest sie.
static inline NSDictionary *VIMFWImportVM(NSURL *url, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager; BOOL dir = NO;
    if (![fm fileExistsAtPath:url.path isDirectory:&dir]) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.no-file", @"The file does not exist.")); return nil; }
    NSURL *file = url;
    if (dir) {
        NSURL *plist = [url URLByAppendingPathComponent:@"config.plist"]; file = nil;
        if ([fm fileExistsAtPath:plist.path]) file = plist;
        else for (NSString *n in [fm contentsOfDirectoryAtPath:url.path error:nil] ?: @[]) if ([n.pathExtension.lowercaseString isEqual:@"vmx"]) { file = [url URLByAppendingPathComponent:n]; break; }
        if (!file) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.no-config", @"The folder contains neither a config.plist (UTM) nor a .vmx file (VMware).")); return nil; }
    }
    NSNumber *size = nil; [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (!size || size.unsignedLongLongValue > 4u << 20) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.size", @"The configuration is empty or larger than 4 MB.")); return nil; }
    NSData *d = [NSData dataWithContentsOfURL:file]; if (!d) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.unreadable", @"The configuration can’t be read.")); return nil; }
    if ([file.pathExtension.lowercaseString isEqual:@"vmx"]) {
        NSString *t = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        return t ? VIMFWImportVMware(t, error) : nil;
    }
    id p = [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:nil error:nil];
    if (![p isKindOfClass:NSDictionary.class]) { if (error) *error = VIMFWImportError(VIMLocalized(@"fw.source.neither", @"This is neither a UTM config.plist nor a .vmx file.")); return nil; }
    return VIMFWImportUTM(p, error);
}
