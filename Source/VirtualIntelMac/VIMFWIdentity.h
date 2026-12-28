// Fensterwerk (PJ Labs): Hardwarekennungen je Windows-VM, z. B. fuer den Umzug eines eigenen PCs.
// Nur Foundation, damit Source/tests/test-fensterwerk-kennung.m die Regeln ohne App und ohne VM prueft.
// Fehlt eine Kennung oder ist sie leer, bleibt der bisherige Wert der VM.
#pragma once
#import <Foundation/Foundation.h>

static inline NSArray<NSString *> *VIMFWIdentityKeys(void) {
    return @[@"SystemManufacturer", @"SystemProduct", @"SystemSerial", @"SystemUUID", @"DiskSerial"];
}

/// Druckbares ASCII ohne Leerraum am Rand. SMBIOS kennt keine Umlaute.
/// Plattennummern: Das Feld ist bei ATA, NVMe und VirtIO 20 Byte lang. QEMU kuerzt laengere still oder startet nicht (NVMe).
static inline BOOL VIMFWIdentityValid(NSString *key, id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *s = value;
    if (!s.length) return YES;
    if ([key isEqual:@"SystemUUID"]) {
        NSUUID *u = s.length == 36 ? [[NSUUID alloc] initWithUUIDString:s] : nil;
        return u && ![@[@"00000000-0000-0000-0000-000000000000", @"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"] containsObject:u.UUIDString];
    }
    if (s.length > ([key isEqual:@"DiskSerial"] ? 20 : 64)) return NO;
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
