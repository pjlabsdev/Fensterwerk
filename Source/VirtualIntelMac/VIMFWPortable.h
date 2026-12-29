// Fensterwerk (PJ Labs): VMs als eigenstaendige .fewe-Pakete, die auf jedem Mac mit Fensterwerk laufen.
// Platte, Einstellungen, Hardwarekennungen und Protokoll liegen im Paket. Pakete der Ursprungsprojekte (.vintelmac) haben denselben Aufbau.
// Nur Foundation, damit Source/tests/test-fensterwerk-sicherung.m die Regeln ohne App und ohne VM prueft.
#pragma once
#import <Foundation/Foundation.h>
#include <sys/xattr.h>

static NSString *const VIMPackageExtension = @"fewe";
static NSString *const VIMLegacyPackageExtension = @"vintelmac";
static inline BOOL VIMIsPackageExtension(NSString *extension) {
    return [@[VIMPackageExtension, VIMLegacyPackageExtension] containsObject:extension.lowercaseString ?: @""];
}

/// VMs, die auf diesem Mac entstanden, umgewandelt oder beim ersten Oeffnen bestaetigt sind. Bewusst ausserhalb des Pakets:
/// Eine fremde Datei darf sich den Zugriff auf Ordner dieses Macs nicht selbst geben.
static NSString *const VIMFWKnownKey = @"VIMFWKnownMachines";
static inline BOOL VIMFWIsKnown(NSString *identifier) {
    return identifier && [[NSUserDefaults.standardUserDefaults arrayForKey:VIMFWKnownKey] containsObject:identifier.uppercaseString];
}
static inline void VIMFWRemember(NSString *identifier) {
    if (!identifier || VIMFWIsKnown(identifier)) return;
    NSArray *known = [NSUserDefaults.standardUserDefaults arrayForKey:VIMFWKnownKey] ?: @[];
    [NSUserDefaults.standardUserDefaults setObject:[known arrayByAddingObject:identifier.uppercaseString] forKey:VIMFWKnownKey];
}

/// macOS kennzeichnet Dateien aus dem Internet, aus Mail und AirDrop. Die Kennzeichnung bleibt beim Kopieren und Entpacken im Finder erhalten.
static const char *const VIMFWDownloadMark = "com.apple.quarantine";
static inline BOOL VIMFWIsDownloaded(NSURL *url) { return getxattr(url.fileSystemRepresentation, VIMFWDownloadMark, NULL, 0, 0, 0) >= 0; }
static inline void VIMFWClearDownloaded(NSURL *url) { removexattr(url.fileSystemRepresentation, VIMFWDownloadMark, 0); }
/// Eine Sicherung aus dem Internet ergibt eine VM, die ebenso gekennzeichnet ist.
static inline BOOL VIMFWCopyDownloaded(NSURL *from, NSURL *to) {
    char mark[1024]; ssize_t n = getxattr(from.fileSystemRepresentation, VIMFWDownloadMark, mark, sizeof mark, 0, 0);
    if (n < 0) return errno == ENOATTR || errno == ENOTSUP;
    return !setxattr(to.fileSystemRepresentation, VIMFWDownloadMark, mark, (size_t)n, 0, 0);
}
/// Zwischenspeicher in State, die nur auf dem eigenen Mac entstehen sollen.
static inline BOOL VIMFWIsCache(NSString *name) {
    for (NSString *end in @[@".aot", @"-priority-pages.bin", @"-pipelines.cache"]) if ([name.lowercaseString hasSuffix:end]) return YES;
    return NO;
}

/// Das Mikrofon ist noch nicht entschieden, weil macOS es der App beim ersten Oeffnen nicht erlaubt hatte.
static inline NSString *VIMFWMicrophoneOpen(NSString *identifier) { return [identifier stringByAppendingString:@"/MICROPHONE"]; }
static inline void VIMFWForget(NSString *entry) {
    NSMutableArray *known = [[NSUserDefaults.standardUserDefaults arrayForKey:VIMFWKnownKey] mutableCopy];
    [known removeObject:entry.uppercaseString]; if (known) [NSUserDefaults.standardUserDefaults setObject:known forKey:VIMFWKnownKey];
}

/// Ein Ordner aus dem Benutzerordner eines anderen Macs, hier am selben Platz im eigenen. nil, wenn es ihn nicht gibt.
static inline NSString *VIMFWLocalPath(NSString *path, NSString *home, BOOL (^exists)(NSString *path)) {
    if (exists(path)) return path;
    NSArray *parts = path.pathComponents;
    if (parts.count < 4 || ![parts[1] isEqual:@"Users"]) return nil;
    NSString *local = [home stringByAppendingPathComponent:[NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(3, parts.count - 3)]]];
    return exists(local) ? local : nil;
}
/// Freigaben mit den Pfaden dieses Macs, oder nil, wenn nichts anzupassen ist. Ordner ohne Entsprechung bleiben stehen, damit die VM auf dem alten Mac weiter passt.
static inline NSArray *VIMFWLocalFolders(NSDictionary *c, NSString *home, BOOL (^exists)(NSString *path)) {
    NSMutableArray *out = [NSMutableArray array]; BOOL changed = NO;
    for (NSDictionary *f in c[@"SharedFolders"]) {
        NSString *local = VIMFWLocalPath(f[@"Path"], home, exists);
        if (!local || [local isEqual:f[@"Path"]]) { [out addObject:f]; continue; }
        NSMutableDictionary *n = [f mutableCopy]; n[@"Path"] = local; [out addObject:n]; changed = YES;
    }
    return changed ? out : nil;
}
/// Was eine VM von diesem Mac verwenden wuerde: Ordner (mit Pfaden dieses Macs), Abbilder ausserhalb des Pakets und das Mikrofon.
static inline NSDictionary *VIMFWHostAccess(NSDictionary *c, NSString *home, BOOL (^exists)(NSString *path)) {
    NSMutableArray *folders = [NSMutableArray array], *images = [NSMutableArray array];
    NSNumber *sharing = c[@"SharedFoldersEnabled"];
    if (sharing ? sharing.boolValue : YES)
        for (NSDictionary *f in c[@"SharedFolders"]) {
            NSString *local = VIMFWLocalPath(f[@"Path"], home, exists);
            if (local) [folders addObject:@{@"Path": local, @"ReadOnly": @([f[@"ReadOnly"] boolValue])}];
        }
    NSMutableArray *paths = [NSMutableArray arrayWithObject:c[@"OpticalMedia"] ?: @""]; [paths addObjectsFromArray:c[@"AdditionalMedia"] ?: @[]];
    for (NSString *p in paths) if (p.length && exists(p)) [images addObject:p];
    // Ohne Eintrag verwendet die VM das Mikrofon von macOS, siehe VIMAudioSelection.
    BOOL microphone = ![c[@"AudioInputDevice"] isEqual:@"disabled"] && (!c[@"AudioEnabled"] || [c[@"AudioEnabled"] boolValue]);
    return @{@"Folders": folders, @"Images": images, @"Microphone": @(microphone)};
}
static inline BOOL VIMFWUsesHost(NSDictionary *access) { return [access[@"Folders"] count] || [access[@"Images"] count] || [access[@"Microphone"] boolValue]; }
/// Einstellungen, mit denen die VM nichts von diesem Mac verwendet.
static inline NSDictionary *VIMFWWithoutHost(NSDictionary *c) {
    NSMutableDictionary *off = [@{@"SharedFoldersEnabled": @NO, @"ClipboardSyncEnabled": @NO, @"OpticalMedia": @"", @"AudioInputDevice": @"disabled"} mutableCopy];
    if ([c[@"AdditionalMedia"] count]) off[@"AdditionalMedia"] = @[];
    return off;
}
