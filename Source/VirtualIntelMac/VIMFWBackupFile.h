// Fensterwerk (PJ Labs): Aufbau der Datei .fensterwerk mit gesicherten Einstellungen.
// Nur Foundation, damit Source/tests/test-fensterwerk-sicherung.m das Lesen und Schreiben ohne App und ohne VM prueft.
// Die Werte selbst prueft VIMMachine mit den Regeln der Einstellungen. Ein null steht fuer „nicht gesetzt, es gilt der Standard“.
#pragma once
#import <Foundation/Foundation.h>
#import "VIMFWIdentity.h"
#import "VIMGuestFamilies.h"
#import "VIMLocalizedString.h"
#import "VIMWindowsPreferences.h"

static NSString *const VIMFWBackupFormat = @"fensterwerk-configuration";
static const NSInteger VIMFWBackupVersion = 1;
static const NSUInteger VIMFWBackupLimit = 4u << 20;

/// Weiterleitungen gelten nur auf einem Mac einmal je Port und entstehen beim Start von selbst. Sie fehlen in der Datei, wenn die VM keine hat.
static inline NSArray<NSString *> *VIMFWBackupForwardingKeys(void) { return @[@"SSHEnabled", @"SSHPort", @"FileSharingEnabled", @"FileSharingPort"]; }
/// Kennungen nur, wenn sie beim Sichern angekreuzt sind. CPU-Vorlage, CPU-Modell und CPUID gehoeren nie in die Datei.
static inline NSArray<NSString *> *VIMFWBackupIdentityKeys(void) { return @[@"SystemManufacturer", @"SystemProduct", @"SystemSerial", @"SystemUUID", @"DiskSerial", @"MACAddress"]; }
/// Beim Import zunaechst nicht angekreuzt: Windows startet nach einem Wechsel womoeglich nicht, oder der Port gehoert einer anderen VM.
static inline NSSet<NSString *> *VIMFWBackupOptionalKeys(void) {
    return [NSSet setWithArray:[@[@"DiskBus", @"WindowsFirmware"] arrayByAddingObjectsFromArray:VIMFWBackupForwardingKeys()]];
}
/// Reihenfolge wie auf den Seiten der Einstellungen.
static inline NSArray<NSString *> *VIMFWBackupKeys(void) {
    return [[@[@"Description", @"CPUCount", @"MemoryMiB", @"CPUBackend", @"X87Mode", @"PriorityExecutables", @"PassPowerStatus", @"WindowsFirmware",
        @"WindowsGPU", @"DisplayMode", @"RetinaEnabled", @"AutoDisplayScalingEnabled", @"AutoFitEnabled", @"DisplayResolution", @"DisplayRefreshRate", @"DisplayScalingFilter", @"ProgramWindowsEnabled", @"DetachRoomEnabled", @"PassthroughOpenGLEnabled",
        @"DiskBus", @"NetworkMode", @"BridgeInterface", @"NetworkAdapter", @"NetworkConnected", @"NetworkIsolated"]
        arrayByAddingObjectsFromArray:VIMFWBackupForwardingKeys()] arrayByAddingObjectsFromArray:@[@"AudioEnabled", @"AudioOutputDevice", @"AudioInputDevice", @"InputReleaseShortcut", @"MouseRegionAccommodation",
        @"SharedFoldersEnabled", @"SharedFolders", @"DriveShareEnabled", @"DriveFolderName", @"TextClipboardEnabled", @"ClipboardSyncEnabled", @"ClipboardEnabled"]];
}
static inline BOOL VIMFWBackupKeyFits(NSString *key, NSString *guest) {
    BOOL windows = VIMIsWindowsGuest(guest);
    if ([key isEqual:@"PassthroughOpenGLEnabled"]) return [guest isEqual:@"mojave"];
    if ([key isEqual:@"ProgramWindowsEnabled"] || [key isEqual:@"DetachRoomEnabled"]) return [@[@"win10", @"win11"] containsObject:guest ?: @""];
    if ([key isEqual:@"ClipboardEnabled"]) return !windows;
    // Diese Schalter liest nur die Windows-Seite.
    NSSet *only = [NSSet setWithArray:@[@"PassPowerStatus", @"WindowsFirmware", @"WindowsGPU", @"DiskBus", @"AutoFitEnabled", @"AutoDisplayScalingEnabled", @"DisplayResolution", @"NetworkIsolated",
        @"SharedFoldersEnabled", @"SharedFolders", @"DriveShareEnabled", @"DriveFolderName", @"TextClipboardEnabled", @"ClipboardSyncEnabled"]];
    if ([only containsObject:key] || [VIMFWIdentityKeys() containsObject:key]) return windows;
    return YES;
}
/// Ein Wert, wie er in der Datei steht. NSNull: nicht gesetzt.
static inline id VIMFWBackupValue(NSDictionary *c, NSString *key) {
    if ([key isEqual:@"WindowsFirmware"]) return VIMWindowsFirmwareMode(c, c[@"Guest"]);
    id value = c[key];
    if (!value && VIMIsWindowsGuest(c[@"Guest"]) && WindowsSettingPairs()[key]) value = c[WindowsSettingPairs()[key]];
    return value ?: NSNull.null;
}

static inline NSError *VIMFWBackupError(NSString *text) {
    return [NSError errorWithDomain:@"Fensterwerk.Backup" code:1 userInfo:@{NSLocalizedDescriptionKey: text}];
}
/// Eintrag einer VM fuer die Datei. Laeuft nichts, was nicht auch in den Einstellungen steht.
static inline NSDictionary *VIMFWBackupEntry(NSString *name, NSDictionary *configuration, BOOL identity) {
    NSString *guest = configuration[@"Guest"] ?: @"";
    NSMutableDictionary *settings = [NSMutableDictionary dictionary];
    NSArray *keys = identity ? [VIMFWBackupKeys() arrayByAddingObjectsFromArray:VIMFWBackupIdentityKeys()] : VIMFWBackupKeys();
    for (NSString *key in keys) {
        if (!VIMFWBackupKeyFits(key, guest)) continue;
        id value = VIMFWBackupValue(configuration, key);
        if (value == NSNull.null && [VIMFWBackupForwardingKeys() containsObject:key]) continue;
        settings[key] = value;
    }
    return @{@"Name": name, @"Guest": guest, @"Settings": settings};
}

/// Ordner im Benutzerordner stehen als ~/… in der Datei, damit sie auf einem Mac mit anderem Benutzernamen passen.
static inline NSArray *VIMFWBackupFolders(NSArray *folders, BOOL reading) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *f in folders) {
        if (![f isKindOfClass:NSDictionary.class] || ![f[@"Path"] isKindOfClass:NSString.class] || ![f[@"Name"] isKindOfClass:NSString.class]) return nil;
        NSString *path = f[@"Path"];
        NSMutableDictionary *n = [@{@"Name": f[@"Name"], @"Path": reading ? path.stringByExpandingTildeInPath : path.stringByAbbreviatingWithTildeInPath} mutableCopy];
        if (f[@"ReadOnly"]) n[@"ReadOnly"] = f[@"ReadOnly"];
        [out addObject:n];
    }
    return out;
}
static inline NSArray *VIMFWBackupPrograms(NSArray *programs) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *p in programs) {
        if (![p isKindOfClass:NSDictionary.class]) return nil;
        NSMutableDictionary *n = [NSMutableDictionary dictionary];
        for (NSString *key in @[@"Name", @"Enabled", @"Level"]) if (p[key]) n[key] = p[key];
        [out addObject:n];
    }
    return out;
}
static inline NSDictionary *VIMFWBackupMapped(NSDictionary *entry, BOOL reading) {
    NSMutableDictionary *settings = [entry[@"Settings"] mutableCopy];
    if ([settings[@"SharedFolders"] isKindOfClass:NSArray.class]) settings[@"SharedFolders"] = VIMFWBackupFolders(settings[@"SharedFolders"], reading);
    if ([settings[@"PriorityExecutables"] isKindOfClass:NSArray.class]) settings[@"PriorityExecutables"] = VIMFWBackupPrograms(settings[@"PriorityExecutables"]);
    return @{@"Name": entry[@"Name"], @"Guest": entry[@"Guest"], @"Settings": settings};
}

static inline NSData *VIMFWBackupWrite(NSArray<NSDictionary *> *machines, NSDictionary *app, NSError **error) {
    NSMutableArray *entries = [NSMutableArray array];
    for (NSDictionary *m in machines) [entries addObject:VIMFWBackupMapped(m, NO)];
    NSMutableDictionary *file = [@{@"Format": VIMFWBackupFormat, @"Version": @(VIMFWBackupVersion), @"Machines": entries} mutableCopy];
    if (app) file[@"App"] = app;
    if (![NSJSONSerialization isValidJSONObject:file]) { if (error) *error = VIMFWBackupError(VIMLocalized(@"fw.backup.unwritable", @"The settings contain a value that can’t be saved.")); return nil; }
    return [NSJSONSerialization dataWithJSONObject:file options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:error];
}

static inline BOOL VIMFWBackupFlag(id v) { return [v isKindOfClass:NSNumber.class] && ([v doubleValue] == 0 || [v doubleValue] == 1); }
static inline NSArray<NSString *> *VIMFWBackupAppFlags(void) { return @[@"CompactLibrary", @"CompactToolbar", @"KeepInstallers", @"UseGuestInstaller"]; }

static inline NSDictionary *VIMFWBackupFail(NSError **error, NSString *text) { if (error) *error = VIMFWBackupError(text); return nil; }
typedef BOOL (^VIMFWBackupCheck)(NSDictionary *settings, NSString *guest, NSError **error);
/// Liest und prueft die ganze Datei. Ein einziger ungueltiger Wert weist sie ab. check prueft die gesetzten Werte einer VM.
/// Ergebnis: Machines (Eintraege wie bei VIMFWBackupEntry) und, falls gesichert, App.
static inline NSDictionary *VIMFWBackupRead(NSData *data, VIMFWBackupCheck check, NSError **error) {
    if (!data.length || data.length > VIMFWBackupLimit) return VIMFWBackupFail(error, VIMLocalized(@"fw.backup.size", @"The file is empty or larger than 4 MB."));
    NSDictionary *file = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![file isKindOfClass:NSDictionary.class] || ![file[@"Format"] isEqual:VIMFWBackupFormat] || ![file[@"Version"] isKindOfClass:NSNumber.class])
        return VIMFWBackupFail(error, VIMLocalized(@"fw.backup.foreign", @"This is not a Fensterwerk configuration file."));
    if ([file[@"Version"] integerValue] != VIMFWBackupVersion) return VIMFWBackupFail(error, VIMLocalized(@"fw.backup.version", @"The file comes from another version of Fensterwerk. Update the app and try again."));
    NSString *damaged = VIMLocalized(@"fw.backup.damaged", @"The file is damaged. Nothing was changed.");
    NSArray *machines = file[@"Machines"]; NSDictionary *app = file[@"App"];
    if (![machines isKindOfClass:NSArray.class] || machines.count > 500 || (!machines.count && !app)) return VIMFWBackupFail(error, damaged);
    if (app) {
        if (![app isKindOfClass:NSDictionary.class]) return VIMFWBackupFail(error, damaged);
        for (NSString *key in app)
            if ([key isEqual:@"Language"] ? ![@[@"", @"de", @"en"] containsObject:app[key]] : ![VIMFWBackupAppFlags() containsObject:key] || !VIMFWBackupFlag(app[key])) return VIMFWBackupFail(error, damaged);
    }
    NSSet *known = [NSSet setWithArray:[VIMFWBackupKeys() arrayByAddingObjectsFromArray:VIMFWBackupIdentityKeys()]];
    NSMutableArray *entries = [NSMutableArray array];
    for (NSDictionary *raw in machines) {
        if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"Name"] isKindOfClass:NSString.class] || ![raw[@"Name"] length] || [raw[@"Name"] length] > 255 ||
            ![raw[@"Guest"] isKindOfClass:NSString.class] || ![raw[@"Settings"] isKindOfClass:NSDictionary.class]) return VIMFWBackupFail(error, damaged);
        NSDictionary *entry = VIMFWBackupMapped(raw, YES), *settings = entry[@"Settings"]; NSString *guest = entry[@"Guest"];
        NSMutableDictionary *set = [NSMutableDictionary dictionary];
        for (NSString *key in raw[@"Settings"]) {
            if (![known containsObject:key] || !VIMFWBackupKeyFits(key, guest))
                return VIMFWBackupFail(error, [NSString stringWithFormat:VIMLocalized(@"fw.backup.unknown-key", @"The entry “%@” contains a setting this version does not import: %@. Nothing was changed."), entry[@"Name"], key]);
            id value = settings[key];
            if (!value) return VIMFWBackupFail(error, damaged);
            if (value != NSNull.null) set[key] = value;
            else if ([@[@"CPUCount", @"MemoryMiB", @"WindowsFirmware"] containsObject:key]) return VIMFWBackupFail(error, damaged);
        }
        NSError *invalid = nil;
        if (!check(set, guest, &invalid))
            return VIMFWBackupFail(error, [NSString stringWithFormat:VIMLocalized(@"fw.backup.invalid", @"The entry “%@” contains an invalid value. Nothing was changed. %@"), entry[@"Name"], invalid.localizedDescription ?: @""]);
        [entries addObject:entry];
    }
    return app ? @{@"Machines": entries, @"App": app} : @{@"Machines": entries};
}

/// Unterschiede zwischen dem Stand einer VM und einem Eintrag, in der Reihenfolge der Seiten.
/// Key, Old, New, Fits (gilt fuer dieses System) und On (vorausgewaehlt).
static inline NSArray<NSDictionary *> *VIMFWBackupDifferences(NSDictionary *entry, NSDictionary *current) {
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *settings = entry[@"Settings"];
    for (NSString *key in [VIMFWBackupKeys() arrayByAddingObjectsFromArray:VIMFWBackupIdentityKeys()]) {
        id value = settings[key]; if (!value) continue;
        id old = VIMFWBackupValue(current, key);
        if ([key isEqual:@"SharedFolders"] && [old isKindOfClass:NSArray.class]) old = VIMFWBackupFolders(old, YES) ?: old;
        if ([old isEqual:value]) continue;
        BOOL fits = VIMFWBackupKeyFits(key, current[@"Guest"]);
        [rows addObject:@{@"Key": key, @"Old": old, @"New": value, @"Fits": @(fits), @"On": @(fits && ![VIMFWBackupOptionalKeys() containsObject:key])}];
    }
    return rows;
}
/// Fehlende Mac-Ordner: replaced ordnet einem alten Pfad einen neuen zu. Ohne Ersatz faellt der Ordner weg.
/// Zeigt das Laufwerk Z: auf einen weggefallenen Ordner, bleibt es bei der VM, wie es ist.
static inline NSDictionary *VIMFWBackupPlaceFolders(NSDictionary *changes, NSDictionary<NSString *, NSString *> *replaced, BOOL (^exists)(NSString *path)) {
    NSArray *folders = changes[@"SharedFolders"];
    if (![folders isKindOfClass:NSArray.class]) return changes;
    NSMutableDictionary *out = [changes mutableCopy]; NSMutableArray *kept = [NSMutableArray array]; NSMutableSet *names = [NSMutableSet set];
    for (NSDictionary *f in folders) {
        NSString *path = replaced[f[@"Path"]] ?: f[@"Path"];
        if (!exists(path)) continue;
        NSMutableDictionary *n = [f mutableCopy]; n[@"Path"] = path; [kept addObject:n]; [names addObject:n[@"Name"]];
    }
    out[@"SharedFolders"] = kept;
    NSString *drive = changes[@"DriveFolderName"];
    if ((!kept.count && folders.count) || ([drive isKindOfClass:NSString.class] && drive.length && ![names containsObject:drive])) {
        [out removeObjectForKey:@"DriveFolderName"]; [out removeObjectForKey:@"DriveShareEnabled"];
    }
    return out;
}
