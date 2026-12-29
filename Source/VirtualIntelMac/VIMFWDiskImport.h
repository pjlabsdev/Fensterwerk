// Fensterwerk (PJ Labs): Plattenabbild eines eigenen PCs pruefen und als QCOW2 uebernehmen.
// Die Quelle wird nur gelesen. Nur Foundation, damit Source/tests/test-fensterwerk-import.m ohne App laeuft.
#pragma once
#import <Foundation/Foundation.h>
#import "VIMLocalizedString.h"
#include <string.h>

typedef NS_ENUM(NSInteger, VIMFWDiskLayout) {
    VIMFWDiskLayoutUnknown, VIMFWDiskLayoutPartition, VIMFWDiskLayout4K,
    VIMFWDiskLayoutNoBoot, VIMFWDiskLayoutBIOS, VIMFWDiskLayoutUEFI,
};
enum { VIMFWDiskHeadSectors = 40 };

static inline uint32_t VIMFWLittle32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }

/// Liest aus den ersten 40 Sektoren, wie der alte PC gestartet hat.
static inline VIMFWDiskLayout VIMFWReadLayout(const uint8_t *b, size_t length) {
    static const uint8_t esp[16] = {0x28, 0x73, 0x2a, 0xc1, 0x1f, 0xf8, 0xd2, 0x11, 0xba, 0x4b, 0x00, 0xa0, 0xc9, 0x3e, 0xc9, 0x3b};
    if (length < 1024) return VIMFWDiskLayoutUnknown;
    // Startsektor einer einzelnen Partition: endet auch auf 55AA, enthaelt aber keine Partitionstabelle.
    if (!memcmp(b + 3, "NTFS    ", 8) || !memcmp(b + 3, "-FVE-FS-", 8) || !memcmp(b + 3, "MSDOS5.0", 8)) return VIMFWDiskLayoutPartition;
    if (b[510] != 0x55 || b[511] != 0xaa) return VIMFWDiskLayoutUnknown;
    BOOL gpt = NO, active = NO;
    for (int i = 0; i < 4; i++) { const uint8_t *e = b + 446 + 16 * i; gpt |= e[4] == 0xee; active |= e[0] == 0x80 && e[4]; }
    if (!gpt) return active ? VIMFWDiskLayoutBIOS : VIMFWDiskLayoutNoBoot;
    if (memcmp(b + 512, "EFI PART", 8)) return length >= 4104 && !memcmp(b + 4096, "EFI PART", 8) ? VIMFWDiskLayout4K : VIMFWDiskLayoutUnknown;
    uint64_t start = VIMFWLittle32(b + 512 + 72) | (uint64_t)VIMFWLittle32(b + 512 + 76) << 32;
    uint32_t count = VIMFWLittle32(b + 512 + 80), size = VIMFWLittle32(b + 512 + 84);
    if (size < 128 || size > 4096 || start < 2 || start >= length / 512) return VIMFWDiskLayoutUnknown;
    for (uint64_t at = start * 512, i = 0; i < count && at + 16 <= length; i++, at += size) if (!memcmp(b + at, esp, 16)) return VIMFWDiskLayoutUEFI;
    return VIMFWDiskLayoutNoBoot;
}

static inline BOOL VIMFWImportFail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"Fensterwerk.Import" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}

/// Startet qemu-img. Bricht ab, sobald progress abgebrochen wird. each laeuft etwa zweimal je Sekunde.
static inline BOOL VIMFWRunTool(NSURL *tool, NSArray<NSString *> *arguments, NSData **output, NSProgress *progress, void (^each)(void), NSError **error) {
    NSURL *folder = [NSURL fileURLWithPath:NSTemporaryDirectory()], *out = [folder URLByAppendingPathComponent:NSUUID.UUID.UUIDString], *err = [folder URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createFileAtPath:out.path contents:nil attributes:@{NSFilePosixPermissions: @0600}]; [fm createFileAtPath:err.path contents:nil attributes:@{NSFilePosixPermissions: @0600}];
    NSTask *task = [NSTask new]; task.executableURL = tool; task.arguments = arguments; task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = [NSFileHandle fileHandleForWritingAtPath:out.path]; task.standardError = [NSFileHandle fileHandleForWritingAtPath:err.path];
    BOOL ok = task.standardOutput && task.standardError && [task launchAndReturnError:error];
    if (ok) {
        while (task.running) { if (progress.cancelled) [task terminate]; if (each) each(); [NSThread sleepForTimeInterval:each ? 0.5 : 0.02]; }
        [task waitUntilExit];
        if (progress.cancelled) { ok = NO; if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]; }
        else if (task.terminationStatus) {
            NSString *text = [[NSString alloc] initWithData:[NSData dataWithContentsOfURL:err] ?: NSData.data encoding:NSUTF8StringEncoding];
            ok = VIMFWImportFail(error, [VIMLocalized(@"fw.image.convert", @"The image can’t be read or converted. ") stringByAppendingString:text.length > 600 ? [text substringFromIndex:text.length - 600] : text ?: @""]);
        } else if (output) *output = [NSData dataWithContentsOfURL:out];
    } else if (error && !*error) VIMFWImportFail(error, VIMLocalized(@"fw.image.tool", @"qemu-img does not start."));
    [fm removeItemAtURL:out error:nil]; [fm removeItemAtURL:err error:nil];
    return ok;
}

static inline NSDictionary<NSString *, NSString *> *VIMFWDiskFormats(void) {
    return @{@"vhdx": @"vhdx", @"vhd": @"vpc", @"vmdk": @"vmdk", @"qcow2": @"qcow2", @"img": @"raw", @"raw": @"raw", @"dd": @"raw"};
}

/// Ein Abbild darf nur aus der Datei selbst und, bei VMDK, aus weiteren .vmdk-Teilen im selben Ordner bestehen.
static inline BOOL VIMFWOnlyOwnParts(NSDictionary *info, NSURL *source) {
    NSDictionary *special = info[@"format-specific"], *data = [special isKindOfClass:NSDictionary.class] ? special[@"data"] : nil;
    if (![data isKindOfClass:NSDictionary.class]) return YES;
    if (data[@"data-file"]) return NO;
    NSString *own = source.URLByResolvingSymlinksInPath.path;
    for (NSDictionary *part in [data[@"extents"] isKindOfClass:NSArray.class] ? data[@"extents"] : @[]) {
        NSString *name = [part isKindOfClass:NSDictionary.class] ? part[@"filename"] : nil; if (![name isKindOfClass:NSString.class] || !name.isAbsolutePath) return NO;
        NSString *path = [NSURL fileURLWithPath:name].URLByResolvingSymlinksInPath.path;
        if (![path isEqual:own] && !([path.pathExtension.lowercaseString isEqual:@"vmdk"] && [path.stringByDeletingLastPathComponent isEqual:own.stringByDeletingLastPathComponent])) return NO;
    }
    return YES;
}

/// Prueft das Abbild. Liefert Format, Größe in Bytes, Platzbedarf und WindowsFirmware ("bios" oder "uefi64").
/// Das Format folgt aus der Endung und wird nie erraten: Ein Rohabbild koennte sonst Verweise auf fremde Dateien einschleusen.
static inline NSDictionary *VIMFWInspectDisk(NSURL *source, NSURL *tool, NSError **error) {
    NSString *format = VIMFWDiskFormats()[source.pathExtension.lowercaseString];
    if (!format) { VIMFWImportFail(error, VIMLocalized(@"fw.image.formats", @"VHDX, VHD, VMDK, QCOW2 and raw images (IMG, RAW, DD) are supported.")); return nil; }
    NSData *data = nil;
    if (!VIMFWRunTool(tool, @[@"info", @"-f", format, @"--output=json", source.path], &data, nil, nil, error)) return nil;
    NSDictionary *info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![info isKindOfClass:NSDictionary.class] || ![info[@"virtual-size"] isKindOfClass:NSNumber.class]) { VIMFWImportFail(error, VIMLocalized(@"fw.image.unreadable", @"The image is unreadable.")); return nil; }
    if (info[@"backing-filename"] || info[@"full-backing-filename"]) { VIMFWImportFail(error, VIMLocalized(@"fw.image.snapshot", @"The image depends on another one (snapshot). Create a complete image.")); return nil; }
    if (!VIMFWOnlyOwnParts(info, source)) { VIMFWImportFail(error, VIMLocalized(@"fw.image.parts", @"The image refers to files elsewhere on this Mac. All parts must be .vmdk files in the same folder.")); return nil; }
    if ([info[@"encrypted"] boolValue]) { VIMFWImportFail(error, VIMLocalized(@"fw.image.encrypted", @"The image is encrypted.")); return nil; }
    if (!VIMFWRunTool(tool, @[@"measure", @"-f", format, @"-O", @"qcow2", @"--output=json", source.path], &data, nil, nil, error)) return nil;
    NSDictionary *measured = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![measured isKindOfClass:NSDictionary.class] || ![measured[@"required"] isKindOfClass:NSNumber.class]) { VIMFWImportFail(error, VIMLocalized(@"fw.image.space", @"The space needed can’t be determined.")); return nil; }
    NSURL *head = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    BOOL read = VIMFWRunTool(tool, @[@"dd", @"-f", format, @"-O", @"raw", @"bs=512", [NSString stringWithFormat:@"count=%d", VIMFWDiskHeadSectors],
        [@"if=" stringByAppendingString:source.path], [@"of=" stringByAppendingString:head.path]], nil, nil, nil, error);
    NSData *bytes = read ? [NSData dataWithContentsOfURL:head] : nil;
    [NSFileManager.defaultManager removeItemAtURL:head error:nil];
    if (!read) return nil;
    NSString *mode = nil, *problem = nil;
    switch (VIMFWReadLayout(bytes.bytes, bytes.length)) {
        case VIMFWDiskLayoutUEFI: mode = @"uefi64"; break;
        case VIMFWDiskLayoutBIOS: mode = @"bios"; break;
        case VIMFWDiskLayoutPartition: problem = VIMLocalized(@"fw.image.partition", @"This is an image of a single partition. The whole disk including its boot partition is needed."); break;
        case VIMFWDiskLayoutNoBoot: problem = VIMLocalized(@"fw.image.no-boot", @"The boot partition is missing from the image. Capture the whole disk, not just drive C:."); break;
        case VIMFWDiskLayout4K: problem = VIMLocalized(@"fw.image.4k", @"The disk has 4096-byte sectors, which the import does not support."); break;
        case VIMFWDiskLayoutUnknown: problem = VIMLocalized(@"fw.image.no-table", @"No partition table was found in the image."); break;
    }
    if (problem) { VIMFWImportFail(error, problem); return nil; }
    return @{@"Format": format, @"Size": info[@"virtual-size"], @"Required": measured[@"required"], @"WindowsFirmware": mode};
}

/// Bytes, die am Ziel noch fehlen. Lässt 2 GiB Reserve. 0, wenn der Platz reicht.
static inline uint64_t VIMFWMissingSpace(uint64_t required, uint64_t available) {
    uint64_t need = required + (2ULL << 30); return need > available ? need - available : 0;
}

/// Wandelt um und vergleicht danach Quelle und Ziel vollstaendig.
static inline BOOL VIMFWConvertDisk(NSURL *source, NSDictionary *inspected, NSURL *tool, NSURL *target, NSProgress *progress, NSError **error) {
    NSString *format = inspected[@"Format"]; uint64_t required = MAX(1ULL, [inspected[@"Required"] unsignedLongLongValue]);
    progress.totalUnitCount = 1000;
    if (!VIMFWRunTool(tool, @[@"convert", @"-f", format, @"-O", @"qcow2", source.path, target.path], nil, progress, ^{
        uint64_t size = [[NSFileManager.defaultManager attributesOfItemAtPath:target.path error:nil] fileSize];
        progress.completedUnitCount = MIN(990, (int64_t)(size * 990.0 / required));
    }, error)) return NO;
    progress.completedUnitCount = 995;
    if (!VIMFWRunTool(tool, @[@"compare", @"-f", format, @"-F", @"qcow2", source.path, target.path], nil, progress, ^{}, error)) {
        if (!progress.cancelled) VIMFWImportFail(error, VIMLocalized(@"fw.image.mismatch", @"The copy does not match the image. Was it changed during the import?"));
        return NO;
    }
    progress.completedUnitCount = 1000; return YES;
}
