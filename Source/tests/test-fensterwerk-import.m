// Prueft den Plattenimport mit kleinen kuenstlichen Abbildern: Erkennung, Umwandlung und Anlegen der VM. Startet nichts.
// Aufruf ueber test-fensterwerk-import.sh. Argumente: qemu-img, leerer Arbeitsordner.
#import <Cocoa/Cocoa.h>
#import "VIMFWDiskImport.h"
#import "VIMFensterwerk.h"
#import "VIMMachine.h"

// Ersatz fuer die beiden App-Teile, die VIMMachine.m aus VIMFensterwerk.m braucht.
NSSize VIMFWResolution(id value) { return NSZeroSize; }
@implementation VIMFWProtocol
+ (void)machine:(NSURL *)p before:(NSDictionary *)b changes:(NSDictionary *)c source:(NSString *)s {}
+ (void)machine:(NSURL *)p note:(NSString *)n {}
+ (NSArray *)entriesForMachine:(NSURL *)p { return @[]; }
+ (void)performAs:(NSString *)s block:(void (NS_NOESCAPE ^)(void))b { b(); }
@end

static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
static NSMutableData *Disk(NSUInteger mib) {
    NSMutableData *d = [NSMutableData dataWithLength:mib << 20]; uint8_t *b = d.mutableBytes; b[510] = 0x55; b[511] = 0xaa;
    for (NSUInteger i = 5 << 20; i < (5 << 20) + 300000; i++) b[i] = (uint8_t)(i * 2654435761u >> 24);
    return d;
}
static NSData *MBR(BOOL active) { NSMutableData *d = Disk(24); uint8_t *b = d.mutableBytes; b[446] = active ? 0x80 : 0; b[450] = 7; return d; }
static NSData *GPT(BOOL efi, NSUInteger sector) {
    static const uint8_t esp[16] = {0x28, 0x73, 0x2a, 0xc1, 0x1f, 0xf8, 0xd2, 0x11, 0xba, 0x4b, 0x00, 0xa0, 0xc9, 0x3e, 0xc9, 0x3b};
    NSMutableData *d = Disk(24); uint8_t *b = d.mutableBytes, *h = b + sector; b[450] = 0xee;
    memcpy(h, "EFI PART", 8); h[72] = 2; h[80] = 128; h[84] = 128;
    memset(b + 2 * sector, 0x11, 16); if (efi) memcpy(b + 2 * sector + 128, esp, 16);
    return d;
}
int main(int argc, char **argv) { @autoreleasepool {
    NSURL *tool = [NSURL fileURLWithPath:@(argv[1])], *dir = [NSURL fileURLWithPath:@(argv[2])]; NSFileManager *fm = NSFileManager.defaultManager; NSError *e = nil;
    NSURL *(^file)(NSString *, NSData *) = ^(NSString *name, NSData *d) { NSURL *u = [dir URLByAppendingPathComponent:name]; [d writeToURL:u atomically:NO]; return u; };
    NSData *efi = GPT(YES, 512), *bios = MBR(YES);
    NSArray *layouts = @[@[efi, @(VIMFWDiskLayoutUEFI)], @[GPT(NO, 512), @(VIMFWDiskLayoutNoBoot)], @[GPT(YES, 4096), @(VIMFWDiskLayout4K)], @[bios, @(VIMFWDiskLayoutBIOS)],
        @[MBR(NO), @(VIMFWDiskLayoutNoBoot)], @[[NSMutableData dataWithLength:1 << 20], @(VIMFWDiskLayoutUnknown)], @[NSData.data, @(VIMFWDiskLayoutUnknown)]];
    for (NSArray *l in layouts) Is(@(VIMFWReadLayout([l[0] bytes], MIN((NSUInteger)20480, [l[0] length]))), l[1], [@"Aufteilung " stringByAppendingString:[l[1] description]]);
    NSMutableData *part = Disk(8); memcpy((uint8_t *)part.mutableBytes + 3, "NTFS    ", 8); Is(@(VIMFWReadLayout(part.bytes, 20480)), @(VIMFWDiskLayoutPartition), @"Einzelne Partition");
    NSMutableData *wild = [efi mutableCopy]; memset((uint8_t *)wild.mutableBytes + 512 + 72, 0xff, 16); Is(@(VIMFWReadLayout(wild.bytes, 20480)), @(VIMFWDiskLayoutUnknown), @"Kaputte GPT");
    Is(@(VIMFWMissingSpace(10, 2ULL << 30)), @10, @"Platz fehlt"); Is(@(VIMFWMissingSpace(10, (2ULL << 30) + 10)), @0, @"Platz reicht");

    // Ein Abbild darf keine anderen Dateien dieses Macs hereinholen.
    NSURL *disk = [NSURL fileURLWithPath:@"/tmp/gibt es nicht/pc.vmdk"];
    NSDictionary *(^parts)(NSArray *) = ^(NSArray *names) { NSMutableArray *l = [NSMutableArray array]; for (NSString *n in names) [l addObject:@{@"filename": n}]; return @{@"format-specific": @{@"data": @{@"extents": l}}}; };
    for (NSArray *ok in @[@[disk.path], @[@"/tmp/gibt es nicht/pc-s001.vmdk", @"/tmp/gibt es nicht/pc-s002.vmdk"], @[]]) Is(@(VIMFWOnlyOwnParts(parts(ok), disk)), @YES, ok.description);
    for (NSString *no in @[@"/tmp/anders/a.vmdk", @"/tmp/gibt es nicht/../a.vmdk", @"/tmp/gibt es nicht/geheim.txt", @"/dev/rdisk0", @"nbd://x/a.vmdk", @"json:{}"]) Is(@(VIMFWOnlyOwnParts(parts(@[disk.path, no]), disk)), @NO, no);
    Is(@(VIMFWOnlyOwnParts(@{@"format-specific": @{@"data": @{@"data-file": @"/tmp/x"}}}, disk)), @NO, @"Daten in anderer Datei"); Is(@(VIMFWOnlyOwnParts(@{}, disk)), @YES, @"Rohabbild");

    NSURL *raw = file(@"quelle, mit Komma.img", efi), *library = [dir URLByAppendingPathComponent:@"Bibliothek"]; int n = 0;
    for (NSArray *f in @[@[@"img", @"raw"], @[@"vhdx", @"vhdx"], @[@"vhd", @"vpc"], @[@"vmdk", @"vmdk"], @[@"qcow2", @"qcow2"]]) {
        NSURL *u = [f[0] isEqual:@"img"] ? raw : [dir URLByAppendingPathComponent:[@"alter PC." stringByAppendingString:f[0]]]; e = nil;
        if (u != raw && !VIMFWRunTool(tool, @[@"convert", @"-f", @"raw", @"-O", f[1], raw.path, u.path], nil, nil, nil, &e)) { Is(e, nil, @"Testabbild"); continue; }
        NSData *before = [NSData dataWithContentsOfURL:u]; NSDictionary *d = VIMFWInspectDisk(u, tool, &e);
        Is(d[@"WindowsFirmware"], @"uefi64", [f[0] stringByAppendingString:@" erkannt"]); if (!d) { fprintf(stderr, "%s\n", e.localizedDescription.UTF8String); continue; }
        NSProgress *p = [NSProgress progressWithTotalUnitCount:1]; NSString *bus = n++ % 2 ? @"nvme" : @"ahci";
        VIMMachine *m = [VIMMachine importWindowsDisk:u inspected:d guest:@"win10" name:@"Alter PC" diskBus:bus library:library qemuImage:tool progress:p error:&e];
        Is(@(m != nil), @YES, [NSString stringWithFormat:@"%@ angelegt (%@)", f[0], e.localizedDescription]); if (!m) continue;
        Is(m.configuration[@"DiskBus"], bus, @"Anschluss"); Is(m.configuration[@"WindowsFirmware"], @"uefi64", @"Firmware"); Is(@(p.fractionCompleted), @1.0, @"Fortschritt");
        Is(m.configuration[@"OpticalMedia"], nil, @"Kein Installationsmedium"); Is([NSData dataWithContentsOfURL:u], before, @"Quelle unveraendert");
        NSURL *back = [dir URLByAppendingPathComponent:@"zurueck.raw"];
        VIMFWRunTool(tool, @[@"convert", @"-f", @"qcow2", @"-O", @"raw", [m.URL URLByAppendingPathComponent:@"Disks/System.qcow2"].path, back.path], nil, nil, nil, &e);
        NSData *result = [NSData dataWithContentsOfURL:back]; // VHD rundet auf ganze Zylinder auf
        Is(@(result.length >= efi.length && [[result subdataWithRange:NSMakeRange(0, efi.length)] isEqual:efi]), @YES, [f[0] stringByAppendingString:@" bytegleich"]);
    }
    NSUInteger (^packages)(void) = ^{ return [fm contentsOfDirectoryAtPath:[library URLByAppendingPathComponent:@"Machines"].path error:nil].count ?: [fm contentsOfDirectoryAtPath:library.path error:nil].count; };
    NSUInteger count = packages(); Is(@(count), @5, @"Fuenf VMs");
    NSDictionary *d = VIMFWInspectDisk(raw, tool, &e); NSProgress *stopped = [NSProgress progressWithTotalUnitCount:1]; [stopped cancel]; e = nil;
    Is([VIMMachine importWindowsDisk:raw inspected:d guest:@"win10" name:@"Abbruch" diskBus:@"ahci" library:library qemuImage:tool progress:stopped error:&e], nil, @"Abbruch"); Is(@(e.code), @(NSUserCancelledError), @"Abbruch gemeldet");
    Is([VIMMachine importWindowsDisk:raw inspected:d guest:@"winxp" name:@"XP" diskBus:@"ide" library:library qemuImage:tool progress:nil error:&e], nil, @"XP mit UEFI");
    NSMutableDictionary *huge = [d mutableCopy]; huge[@"Required"] = @(1ULL << 60);
    Is([VIMMachine importWindowsDisk:raw inspected:huge guest:@"win10" name:@"Voll" diskBus:@"ahci" library:library qemuImage:tool progress:nil error:&e], nil, @"Zu wenig Platz");
    Is(@(packages()), @(count), @"Nach Fehlern bleibt nichts liegen");
    d = VIMFWInspectDisk(file(@"bios.raw", bios), tool, &e); Is(d[@"WindowsFirmware"], @"bios", @"BIOS-Platte");
    NSURL *child = [dir URLByAppendingPathComponent:@"kind.qcow2"]; VIMFWRunTool(tool, @[@"create", @"-f", @"qcow2", @"-b", raw.path, @"-F", @"raw", child.path], nil, nil, nil, &e);
    for (NSURL *u in @[child, file(@"kaputt.vhdx", [@"kein Abbild" dataUsingEncoding:NSUTF8StringEncoding]), file(@"text.txt", bios), file(@"leer.img", [NSMutableData dataWithLength:1 << 20]), file(@"partition.img", part)]) {
        e = nil; Is(VIMFWInspectDisk(u, tool, &e), nil, u.lastPathComponent); Is(@(e.localizedDescription.length > 0), @YES, @"Meldung");
    }
    // Ein Rohabbild mit QCOW2-Kopf darf nicht als QCOW2 gelesen werden, sonst koennte es fremde Dateien einbinden.
    NSURL *disguised = [dir URLByAppendingPathComponent:@"getarnt.img"]; [fm copyItemAtURL:child toURL:disguised error:nil]; Is(VIMFWInspectDisk(disguised, tool, &e), nil, @"Getarntes QCOW2");
    printf("%d von %d Pruefungen bestanden\n", checks - failed, checks); return failed != 0;
} }
