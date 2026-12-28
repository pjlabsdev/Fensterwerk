#import "VIMFensterwerk.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"
#import "VIMNetworkDefaults.h"
#import "VIMSession.h"
#import "VIMQMPConnection.h"
#import "VIMFWDiskImport.h"
#import "VIMFWVMImport.h"
#import "VIMGuestFamilies.h"
#import "VIMLibraryLocation.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

NSSize VIMFWResolution(id value) {
    if (![value isKindOfClass:NSString.class]) return NSZeroSize;
    NSArray<NSString *> *p = [value componentsSeparatedByString:@"x"];
    if (p.count != 2) return NSZeroSize;
    NSInteger w = p[0].integerValue, h = p[1].integerValue;
    if (w < 1024 || h < 768 || w > 3840 || h > 2400 || w % 8 ||
        ![value isEqual:[NSString stringWithFormat:@"%ldx%ld", (long)w, (long)h]]) return NSZeroSize;
    return NSMakeSize(w, h);
}
static NSString *Text(NSDictionary *c, NSString *key, NSString *fallback) {
    id v = c[key]; return [v isKindOfClass:NSString.class] && [v length] ? v : fallback;
}
static NSDictionary *DriveFolder(NSDictionary *c) {
    NSArray *folders = [c[@"SharedFolders"] isKindOfClass:NSArray.class] ? c[@"SharedFolders"] : @[];
    for (NSDictionary *f in folders) if ([f[@"Name"] isEqual:c[@"DriveFolderName"]]) return f;
    return folders.firstObject;
}
NSDictionary *VIMFWSummary(NSDictionary *c) {
    NSDictionary *folder = DriveFolder(c);
    NSMutableDictionary *s = [@{@"CPUCount": c[@"CPUCount"] ?: @0, @"MemoryMiB": c[@"MemoryMiB"] ?: @0,
        @"DiskBus": Text(c, @"DiskBus", @"ahci"), @"WindowsGPU": Text(c, @"WindowsGPU", @"vmware-svga"),
        @"DisplayResolution": Text(c, @"DisplayResolution", @""), @"NetworkMode": Text(c, @"NetworkMode", @"shared"),
        @"NetworkIsolated": @([c[@"NetworkIsolated"] boolValue]), @"DriveShareEnabled": @([c[@"DriveShareEnabled"] boolValue]),
        @"DriveFolder": folder ? @{@"Name": folder[@"Name"] ?: @"", @"Path": folder[@"Path"] ?: @"", @"ReadOnly": @([folder[@"ReadOnly"] boolValue])} : @{},
        @"TextClipboardEnabled": @([c[@"TextClipboardEnabled"] boolValue]), @"MCPAccess": Text(c, @"MCPAccess", @"ask"),
        @"MACAddress": VIMNetworkMACAddress(c)} mutableCopy];
    for (NSString *key in VIMFWIdentityKeys()) s[key] = Text(c, key, @"");
    return s;
}
NSSet<NSString *> *VIMFWRemoteKeys(void) {
    // Bewusst ohne MCPAccess, DiskBus und Ordnerpfade.
    return [NSSet setWithArray:[VIMFWIdentityKeys() arrayByAddingObjectsFromArray:@[@"CPUCount", @"MemoryMiB", @"WindowsGPU", @"DisplayResolution", @"NetworkIsolated", @"DriveShareEnabled", @"TextClipboardEnabled", @"Description", @"MACAddress"]]];
}

#pragma mark - Protokoll
static NSString *currentSource;
@implementation VIMFWProtocol
+ (NSURL *)file:(NSURL *)package { return [package URLByAppendingPathComponent:@"Protokoll.jsonl"]; }
+ (void)append:(NSDictionary *)entry to:(NSURL *)package {
    NSMutableDictionary *e = [entry mutableCopy];
    e[@"zeit"] = [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.localTimeZone formatOptions:NSISO8601DateFormatWithInternetDateTime];
    if (![NSJSONSerialization isValidJSONObject:e]) return;
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:e options:NSJSONWritingSortedKeys error:nil] mutableCopy];
    [line appendBytes:"\n" length:1];
    @synchronized(self) {
        int fd = open([self file:package].fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) return;
        (void)!write(fd, line.bytes, line.length); close(fd);
    }
}
+ (void)machine:(NSURL *)package before:(NSDictionary *)before changes:(NSDictionary *)changes source:(NSString *)source {
    for (NSString *key in [changes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id old = before[key], new = changes[key];
        if ([old isEqual:new] || ([key isEqual:@"Description"] && ![new length] && !old)) continue;
        [self append:@{@"einstellung": key, @"vorher": old ?: NSNull.null, @"nachher": new, @"quelle": source ?: currentSource ?: @"Fensterwerk"} to:package];
    }
}
+ (void)machine:(NSURL *)package note:(NSString *)note { [self append:@{@"notiz": note, @"quelle": currentSource ?: @"Fensterwerk"} to:package]; }
+ (NSArray<NSDictionary *> *)entriesForMachine:(NSURL *)package {
    NSString *s = [NSString stringWithContentsOfURL:[self file:package] encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *l in [s componentsSeparatedByString:@"\n"]) {
        id o = l.length ? [NSJSONSerialization JSONObjectWithData:[l dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if ([o isKindOfClass:NSDictionary.class]) [out addObject:o];
    }
    return out;
}
+ (void)performAs:(NSString *)source block:(void (NS_NOESCAPE ^)(void))block { currentSource = source; block(); currentSource = nil; }
@end

#pragma mark - Austausch mit Windows
@implementation VIMFWExchange { NSString *_socket; NSTask *_task; }
+ (NSString *)resource:(NSString *)name { return [[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Zusatz"] stringByAppendingPathComponent:name]; }
+ (BOOL)wantedForConfiguration:(NSDictionary *)c { return [c[@"DriveShareEnabled"] boolValue] || [c[@"TextClipboardEnabled"] boolValue]; }
+ (BOOL)pythonAvailable {
    // /usr/bin/python3 ist ohne Befehlszeilentools nur ein Platzhalter, der einen Installationsdialog oeffnet.
    for (NSString *p in @[@"/Library/Developer/CommandLineTools/usr/bin/python3", @"/Applications/Xcode.app/Contents/Developer/usr/bin/python3"])
        if ([NSFileManager.defaultManager isExecutableFileAtPath:p]) return YES;
    return NO;
}
+ (NSString *)problemForConfiguration:(NSDictionary *)c {
    if (![self pythonAvailable]) return VIMLocalized(@"fw.problem.python", @"The Xcode command line tools are missing on this Mac. Run “xcode-select --install” in Terminal.");
    if ([c[@"DriveShareEnabled"] boolValue]) {
        NSDictionary *f = DriveFolder(c); BOOL dir = NO;
        if (!f) return VIMLocalized(@"fw.problem.no-folder", @"No folder is set. Add one under “Sharing”.");
        if (![NSFileManager.defaultManager fileExistsAtPath:f[@"Path"] isDirectory:&dir] || !dir)
            return [NSString stringWithFormat:VIMLocalized(@"fw.problem.folder-missing", @"The folder “%@” does not exist on this Mac. Choose another one under “Sharing”."), f[@"Path"]];
    }
    return nil;
}
- (instancetype)initWithSocketPath:(NSString *)path { if ((self = [super init])) _socket = [path copy]; return self; }
- (NSArray<NSString *> *)arguments {
    return @[@"-chardev", [NSString stringWithFormat:@"socket,id=fwdav,path=%@,server=on,wait=off", [_socket stringByReplacingOccurrencesOfString:@"," withString:@",,"]],
             @"-device", @"virtserialport,bus=guestserial.0,chardev=fwdav,id=fwdavport,name=org.spice-space.webdav.0"];
}
- (void)startWithConfiguration:(NSDictionary *)c log:(NSFileHandle *)log {
    NSString *problem = [VIMFWExchange problemForConfiguration:c];
    BOOL drive = [c[@"DriveShareEnabled"] boolValue], clip = [c[@"TextClipboardEnabled"] boolValue];
    if (problem) {
        [log writeData:[[NSString stringWithFormat:@"[Fensterwerk] Austausch: %@\n", problem] dataUsingEncoding:NSUTF8StringEncoding]];
        if (![VIMFWExchange pythonAvailable] || !clip) return;
        drive = NO;
    }
    NSDictionary *f = DriveFolder(c);
    NSMutableArray *a = [NSMutableArray arrayWithObjects:[VIMFWExchange resource:@"freigabe.py"], _socket, nil];
    if (drive) { [a addObjectsFromArray:@[@"--ordner", f[@"Path"]]]; if ([f[@"ReadOnly"] boolValue]) [a addObject:@"--nur-lesen"]; }
    if (clip) [a addObjectsFromArray:@[@"--zwischenablage", [VIMFWExchange resource:@"zwischenablage"]]];
    _task = [NSTask new]; _task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"]; _task.arguments = a;
    _task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    if (log) _task.standardOutput = _task.standardError = log;
    NSError *e = nil;
    if (![_task launchAndReturnError:&e]) { _task = nil; [log writeData:[[NSString stringWithFormat:@"[Fensterwerk] Austausch startet nicht: %@\n", e.localizedDescription] dataUsingEncoding:NSUTF8StringEncoding]]; }
}
- (void)stop { if (_task.running) [_task terminate]; _task = nil; }
- (void)dealloc { [self stop]; }
@end

#pragma mark - Rechte fuer Claude
// Dieselbe Datei liest der MCP-Server vor jeder Aktion. Nicht im VM-Paket, damit ein Export keine Rechte mitbringt.
@interface VIMFWRights : NSObject
@property(class, readonly) NSArray<NSArray<NSString *> *> *all;
@property(class, readonly) NSURL *file;
@property(class, readonly) NSDictionary *stored;
@end
@implementation VIMFWRights
+ (NSArray<NSArray<NSString *> *> *)all {
    return @[@[@"bedienen", VIMLocalized(@"fw.right.input", @"Use mouse and keyboard")], @[@"lesen", VIMLocalized(@"fw.right.read", @"Read files in Windows")], @[@"schreiben", VIMLocalized(@"fw.right.write", @"Write files in Windows")],
        @[@"powershell", VIMLocalized(@"fw.right.powershell", @"Run PowerShell with full system rights")], @[@"einstellen", VIMLocalized(@"fw.right.settings", @"Change VM settings")],
        @[@"einrichten", VIMLocalized(@"fw.right.setup", @"Set up Windows for sharing")], @[@"aus", VIMLocalized(@"fw.right.shutdown", @"Shut down Windows")]];
}
+ (NSURL *)file {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Fensterwerk/mcp-rechte.json"];
}
+ (NSDictionary *)stored {
    NSData *d = [NSData dataWithContentsOfURL:self.file];
    id o = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [o isKindOfClass:NSDictionary.class] ? o : @{};
}
+ (NSArray<NSString *> *)kindsForMachine:(NSString *)identifier {
    NSArray *v = identifier ? self.stored[identifier] : nil; NSMutableArray *out = [NSMutableArray array];
    if ([v isKindOfClass:NSArray.class]) for (NSArray *k in self.all) if ([v containsObject:k[0]]) [out addObject:k[0]];
    return out;
}
+ (BOOL)setKinds:(NSArray *)kinds forMachine:(NSString *)identifier error:(NSError **)error {
    NSMutableDictionary *d = [self.stored mutableCopy]; d[identifier] = kinds.count ? kinds : nil;
    NSURL *f = self.file;
    if (![NSFileManager.defaultManager createDirectoryAtURL:f.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:error]) return NO;
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:error];
    if (!j || ![j writeToURL:f options:NSDataWritingAtomic error:error]) return NO;
    return [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:f.path error:error];
}
@end

#pragma mark - Platte importieren
static BOOL importing;
static NSString *Bytes(id n) { return [NSByteCountFormatter stringFromByteCount:[n longLongValue] countStyle:NSByteCountFormatterCountStyleFile]; }
@implementation VIMFWImport
+ (BOOL)active { return importing; }
+ (void)tell:(NSString *)message detail:(NSString *)detail window:(NSWindow *)window {
    NSAlert *a = [NSAlert new]; a.messageText = message; a.informativeText = detail ?: @""; [a beginSheetModalForWindow:window completionHandler:nil];
}
+ (NSURL *)tool { return [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Runtime/bin/qemu-img"]; }
+ (void)chooseForWindow:(NSWindow *)window {
    if (importing || window.attachedSheet) return;
    NSOpenPanel *o = [NSOpenPanel openPanel]; NSMutableArray *types = [NSMutableArray array];
    for (NSString *e in VIMFWDiskFormats()) { UTType *t = [UTType typeWithFilenameExtension:e]; if (t) [types addObject:t]; }
    o.allowedContentTypes = types; o.prompt = VIMLocalized(@"fw.disk.check", @"Check"); o.message = VIMLocalized(@"fw.disk.choose", @"Choose an image of the old PC’s whole disk (VHDX, VHD, VMDK, QCOW2, IMG). It is only read.");
    [o beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK || !o.URL) return;
        importing = YES; NSURL *disk = o.URL.URLByResolvingSymlinksInPath;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *e = nil; NSDictionary *d = VIMFWInspectDisk(disk, self.tool, &e);
            dispatch_async(dispatch_get_main_queue(), ^{
                importing = NO;
                if (d) [self confirm:disk inspected:d window:window]; else [self tell:VIMLocalized(@"fw.disk.unsuitable", @"This image can’t be used") detail:e.localizedDescription window:window];
            });
        });
    }];
}
+ (void)confirm:(NSURL *)disk inspected:(NSDictionary *)d window:(NSWindow *)window {
    BOOL bios = [d[@"WindowsFirmware"] isEqual:@"bios"];
    NSTextField *name = [NSTextField textFieldWithString:disk.lastPathComponent.stringByDeletingPathExtension]; [name.widthAnchor constraintEqualToConstant:280].active = YES;
    NSPopUpButton *guest = [NSPopUpButton new], *bus = [NSPopUpButton new];
    for (NSString *g in VIMSupportedGuests()) if (VIMIsWindowsGuest(g) && (bios || !VIMIsXPWindowsGuest(g))) { [guest addItemWithTitle:VIMReleaseNameForGuest(g)]; guest.lastItem.representedObject = g; }
    [guest selectItemAtIndex:MAX(0, [guest indexOfItemWithRepresentedObject:@"win10"])];
    for (NSArray *b in @[@[@"ahci", @"SATA"], @[@"nvme", @"NVMe"], @[@"ide", @"IDE"]]) { [bus addItemWithTitle:b[1]]; bus.lastItem.representedObject = b[0]; }
    NSGridView *g = [NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:VIMLocalized(@"fw.label.name", @"Name:")], name], @[[NSTextField labelWithString:@"Windows:"], guest], @[[NSTextField labelWithString:VIMLocalized(@"fw.disk.old-bus", @"Connection in the old PC:")], bus]]];
    g.columnSpacing = 10; g.rowSpacing = 8; [g columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing; [g columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    g.frame = NSMakeRect(0, 0, g.fittingSize.width, g.fittingSize.height);
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.disk.confirm", @"Use this disk for a new VM?"); a.accessoryView = g;
    a.informativeText = [NSString stringWithFormat:VIMLocalized(@"fw.disk.confirm-detail", @"Disk size %@, up to %@ of space needed, starts with %@. The connection must match the old PC, otherwise Windows can’t find its disk at startup."), Bytes(d[@"Size"]), Bytes(d[@"Required"]), bios ? @"BIOS" : @"UEFI"];
    [a addButtonWithTitle:VIMLocalized(@"fw.disk.import", @"Import")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    [a beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        if (r != NSAlertFirstButtonReturn) return;
        NSString *title = [name.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], *kind = guest.selectedItem.representedObject, *port = bus.selectedItem.representedObject;
        dispatch_async(dispatch_get_main_queue(), ^{ [self run:disk inspected:d guest:kind name:title.length ? title : VIMLocalized(@"fw.disk.default-name", @"Old PC") bus:port window:window]; });
    }];
}
+ (void)run:(NSURL *)disk inspected:(NSDictionary *)d guest:(NSString *)guest name:(NSString *)name bus:(NSString *)bus window:(NSWindow *)window {
    if (importing) return;
    importing = YES; NSProgress *progress = [NSProgress progressWithTotalUnitCount:1000];
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 320, 20)]; bar.indeterminate = NO; bar.maxValue = 1; bar.observedProgress = progress;
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.disk.importing", @"Importing “%@”"), name]; a.informativeText = VIMLocalized(@"fw.disk.importing-detail", @"The disk is copied and then compared with the image."); a.accessoryView = bar;
    [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    [a beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn) [progress cancel]; }];
    id activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:VIMLocalized(@"fw.disk.activity", @"Disk import")]; NSURL *library = VIMLibraryLocation.currentURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *e = nil;
        VIMMachine *m = [VIMMachine importWindowsDisk:disk inspected:d guest:guest name:name diskBus:bus library:library qemuImage:self.tool progress:progress error:&e];
        if (m) [VIMFWProtocol machine:m.URL note:[NSString stringWithFormat:VIMLocalized(@"fw.log.disk-imported", @"Disk imported from “%@”"), disk.lastPathComponent]];
        dispatch_async(dispatch_get_main_queue(), ^{
            importing = NO; [NSProcessInfo.processInfo endActivity:activity];
            if (a.window.sheetParent) [window endSheet:a.window returnCode:NSModalResponseStop];
            if (m) [NSNotificationCenter.defaultCenter postNotificationName:@"VIMLibraryChanged" object:nil];
            if (m) [self tell:VIMLocalized(@"fw.disk.done", @"The disk has been imported") detail:VIMLocalized(@"fw.disk.done-detail", @"The new VM is off. Before starting it for the first time, you can load the old PC’s hardware identifiers on the “Fensterwerk” page of its settings.") window:window];
            else if (!progress.cancelled) [self tell:VIMLocalized(@"fw.disk.failed", @"The import failed") detail:e.localizedDescription window:window];
        });
    });
}
@end

#pragma mark - Einstellungsseite
static NSString *Name(NSString *key) {
    static NSDictionary *n; static dispatch_once_t once;
    dispatch_once(&once, ^{ n = @{@"CPUCount": VIMLocalized(@"fw.setting.cpu-count", @"Processor cores"), @"MemoryMiB": VIMLocalized(@"fw.setting.memory", @"Memory (MiB)"), @"DiskBus": VIMLocalized(@"fw.setting.disk-bus", @"Disk connection"), @"WindowsGPU": VIMLocalized(@"fw.setting.gpu", @"Graphics card"),
        @"DisplayResolution": VIMLocalized(@"fw.setting.resolution", @"Resolution"), @"NetworkIsolated": VIMLocalized(@"fw.setting.isolated", @"Network isolated"), @"NetworkMode": VIMLocalized(@"fw.setting.network-mode", @"Network type"), @"DriveShareEnabled": VIMLocalized(@"fw.setting.drive", @"Mac folder as drive"),
        @"DriveFolderName": VIMLocalized(@"fw.setting.drive-folder", @"Folder for the drive"), @"TextClipboardEnabled": VIMLocalized(@"fw.setting.text-clipboard", @"Clipboard for text"), @"MCPAccess": VIMLocalized(@"fw.setting.claude", @"Access for Claude"), @"Description": VIMLocalized(@"fw.setting.description", @"Description"),
        @"SharedFolders": VIMLocalized(@"fw.setting.shared-folders", @"Shared folders"), @"MACAddress": VIMLocalized(@"fw.setting.mac-address", @"MAC address"), @"SystemManufacturer": VIMLocalized(@"fw.setting.manufacturer", @"Manufacturer"), @"SystemProduct": VIMLocalized(@"fw.setting.model", @"Model"),
        @"SystemSerial": VIMLocalized(@"fw.setting.serial", @"Serial number"), @"SystemUUID": @"UUID", @"DiskSerial": VIMLocalized(@"fw.setting.disk-serial", @"Disk serial number"),
        @"CPUTemplate": VIMLocalized(@"fw.setting.cpu-template", @"CPU template (QEMU)"), @"CPUModel": VIMLocalized(@"fw.setting.cpu-model", @"CPU model"), @"CPUID1EAX": @"CPUID Leaf 1 EAX", @"CPUID1EBX": @"CPUID Leaf 1 EBX", @"CPUID1ECX": @"CPUID Leaf 1 ECX", @"CPUID1EDX": @"CPUID Leaf 1 EDX"}; });
    return n[key] ?: key;
}
static NSString *Shown(id v, NSString *key) {
    if (!v || [v isEqual:NSNull.null]) return VIMLocalized(@"fw.value.default", @"Default");
    if ([v isKindOfClass:NSNumber.class] && (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID() || [key hasSuffix:@"Enabled"] || [key hasSuffix:@"Isolated"])) return [v boolValue] ? VIMLocalized(@"fw.value.yes", @"yes") : VIMLocalized(@"fw.value.no", @"no");
    if ([v isKindOfClass:NSString.class] && ![v length]) return VIMLocalized(@"fw.value.empty", @"(empty)");
    if ([v isKindOfClass:NSArray.class]) {
        NSMutableArray *a = [NSMutableArray array];
        for (id i in v) [a addObject:[i isKindOfClass:NSDictionary.class] ? i[@"Name"] ?: @"?" : [i description]];
        return a.count ? [a componentsJoinedByString:@", "] : VIMLocalized(@"fw.value.none", @"none");
    }
    return [v description];
}
@interface VIMFWPane ()
@property VIMMachine *machine; @property(weak) NSWindow *window; @property(copy) BOOL (^commit)(NSDictionary *); @property(copy) void (^refresh)(void);
@property NSDictionary<NSString *, NSTextField *> *identityFields;
@property id identityObserver;
@end
@implementation VIMFWPane
static NSTextField *Label(NSString *s, BOOL heading) {
    NSTextField *l = [NSTextField wrappingLabelWithString:s]; l.selectable = NO;
    l.font = [NSFont systemFontOfSize:heading ? 13 : 11 weight:heading ? NSFontWeightSemibold : NSFontWeightRegular];
    l.textColor = heading ? NSColor.labelColor : NSColor.secondaryLabelColor; return l;
}
- (NSPopUpButton *)popup:(NSString *)key options:(NSArray<NSArray<NSString *> *> *)options value:(NSString *)value enabled:(BOOL)enabled {
    NSPopUpButton *b = [NSPopUpButton new]; b.identifier = key; b.target = self; b.action = @selector(choose:); b.enabled = enabled;
    BOOL found = NO;
    for (NSArray *o in options) { [b addItemWithTitle:o[1]]; b.lastItem.representedObject = o[0]; if ([o[0] isEqual:value]) { [b selectItem:b.lastItem]; found = YES; } }
    if (!found && value.length) { [b addItemWithTitle:value]; b.lastItem.representedObject = value; [b selectItem:b.lastItem]; }
    [b.widthAnchor constraintEqualToConstant:330].active = YES; return b;
}
- (NSButton *)check:(NSString *)key title:(NSString *)title on:(BOOL)on enabled:(BOOL)enabled {
    NSButton *b = [NSButton checkboxWithTitle:title target:self action:@selector(toggle:)]; b.identifier = key;
    b.state = on ? NSControlStateValueOn : NSControlStateValueOff; b.enabled = enabled; return b;
}
- (void)choose:(NSPopUpButton *)b { self.commit(@{b.identifier: b.selectedItem.representedObject}); }
- (void)toggle:(NSButton *)b { self.commit(@{b.identifier: b.state == NSControlStateValueOn ? @YES : @NO}); }

+ (NSView *)viewForMachine:(VIMMachine *)machine values:(NSDictionary *)c running:(BOOL)running window:(NSWindow *)window commit:(BOOL (^)(NSDictionary *))commit refresh:(void (^)(void))refresh {
    VIMFWPane *p = [VIMFWPane new]; p.machine = machine; p.window = window; p.commit = commit; p.refresh = refresh;
    NSDictionary *s = VIMFWSummary(c); BOOL off = !running, vga = [s[@"WindowsGPU"] isEqual:@"vga"], shared = [s[@"NetworkMode"] isEqual:@"shared"];
    NSTextField *(^cap)(NSString *) = ^(NSString *t) { return [NSTextField labelWithString:t]; };
    NSMutableArray *folders = [NSMutableArray array];
    for (NSDictionary *f in c[@"SharedFolders"] ?: @[]) [folders addObject:@[f[@"Name"], [NSString stringWithFormat:@"%@%@", f[@"Name"], [f[@"ReadOnly"] boolValue] ? VIMLocalized(@"fw.value.read-only", @" (read only)") : @""]]];
    if (!folders.count) [folders addObject:@[@"", VIMLocalized(@"fw.value.no-folder", @"No folder set")]];
    NSView *e = NSGridCell.emptyContentView;
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        @[cap(VIMLocalized(@"fw.pane.disk-bus", @"Disk connection:")), [p popup:@"DiskBus" options:@[@[@"ahci", VIMLocalized(@"fw.pane.ahci", @"SATA (AHCI), default")], @[@"nvme", @"NVMe"], @[@"virtio", @"VirtIO"]] value:s[@"DiskBus"] enabled:off]],
        @[e, Label(VIMLocalized(@"fw.pane.disk-bus-hint", @"Change this only if Windows loads the matching driver at startup."), NO)],
        @[cap(VIMLocalized(@"fw.pane.gpu", @"Graphics card:")), [p popup:@"WindowsGPU" options:@[@[@"vmware-svga", VIMLocalized(@"fw.pane.svga", @"VMware SVGA with 3D, default")], @[@"vga", VIMLocalized(@"fw.pane.vga", @"Standard VGA")]] value:s[@"WindowsGPU"] enabled:off]],
        @[cap(VIMLocalized(@"fw.pane.resolution", @"Resolution:")), [p popup:@"DisplayResolution" options:@[@[@"", VIMLocalized(@"fw.pane.automatic", @"Automatic")], @[@"1280x800", @"1280 × 800"], @[@"1440x900", @"1440 × 900"], @[@"1680x1050", @"1680 × 1050"], @[@"1920x1200", @"1920 × 1200"], @[@"2560x1600", @"2560 × 1600"]] value:s[@"DisplayResolution"] enabled:off && vga]],
        @[cap(VIMLocalized(@"fw.pane.network", @"Network:")), [p check:@"NetworkIsolated" title:VIMLocalized(@"fw.pane.isolate", @"Isolate: no access to the Mac, home network or internet") on:[s[@"NetworkIsolated"] boolValue] enabled:off && shared]],
        @[cap(VIMLocalized(@"fw.pane.exchange", @"Exchange:")), [p check:@"DriveShareEnabled" title:VIMLocalized(@"fw.pane.drive", @"Mac folder as a drive in Windows") on:[s[@"DriveShareEnabled"] boolValue] enabled:off]],
        @[e, [p popup:@"DriveFolderName" options:folders value:s[@"DriveFolder"][@"Name"] ?: @"" enabled:off && [s[@"DriveFolder"] count]]],
        @[e, [p check:@"TextClipboardEnabled" title:VIMLocalized(@"fw.setting.text-clipboard", @"Clipboard for text") on:[s[@"TextClipboardEnabled"] boolValue] enabled:off]]]];
    NSString *problem = [VIMFWExchange wantedForConfiguration:c] ? [VIMFWExchange problemForConfiguration:c] : nil;
    NSTextField *hint = Label(problem ?: VIMLocalized(@"fw.pane.exchange-hint", @"Needs the SPICE WebDAV service in Windows (UTM guest tools). Claude can set up the rest: “Set up sharing in Windows.”"), NO);
    if (problem) hint.textColor = NSColor.systemRedColor;
    [rows addObjectsFromArray:@[@[e, hint],
        @[cap(@"Claude (MCP):"), [p popup:@"MCPAccess" options:@[@[@"off", VIMLocalized(@"fw.pane.access-off", @"No access")], @[@"read", VIMLocalized(@"fw.pane.access-read", @"View only")], @[@"ask", VIMLocalized(@"fw.pane.access-ask", @"Control, asking on the Mac")]] value:s[@"MCPAccess"] enabled:YES]]]];
    NSButton *copy = [NSButton buttonWithTitle:VIMLocalized(@"fw.pane.copy-mcp", @"Copy MCP Entry") target:p action:@selector(copyMCP:)];
    NSButton *rights = [NSButton buttonWithTitle:VIMLocalized(@"fw.pane.rights", @"Permissions…") target:p action:@selector(editRights:)]; rights.enabled = [s[@"MCPAccess"] isEqual:@"ask"];
    NSStackView *mcp = [NSStackView stackViewWithViews:@[rights, copy]]; mcp.spacing = 8;
    [rows addObject:@[e, mcp]];
    NSUInteger always = rights.enabled ? [VIMFWRights kindsForMachine:machine.configuration[@"Identifier"]].count : 0;
    if (always) [rows addObject:@[e, Label([NSString stringWithFormat:VIMLocalized(@"fw.pane.rights-count", @"%lu of %lu permissions without asking."), (unsigned long)always, (unsigned long)VIMFWRights.all.count], NO)]];
    NSButton *export = [NSButton buttonWithTitle:VIMLocalized(@"fw.pane.export", @"Export VM…") target:p action:@selector(export:)]; export.enabled = off;
    NSButton *log = [NSButton buttonWithTitle:VIMLocalized(@"fw.pane.log", @"Change Log…") target:p action:@selector(showProtocol:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[export, log]]; buttons.spacing = 8;
    [rows addObject:@[cap(VIMLocalized(@"fw.pane.move", @"Move:")), buttons]];
    NSUInteger own = 0; for (NSString *key in VIMFWIdentityKeys()) if ([s[key] length]) own++;
    NSButton *identity = [NSButton buttonWithTitle:VIMLocalized(@"fw.pane.identity", @"Hardware Identifiers…") target:p action:@selector(editIdentity:)];
    identity.enabled = off && [machine.guest hasPrefix:@"win"];
    [rows addObject:@[e, identity]];
    [rows addObject:@[e, Label(own ? [NSString stringWithFormat:VIMLocalized(@"fw.pane.identity-count", @"%lu custom identifiers set."), (unsigned long)own] : VIMLocalized(@"fw.pane.identity-hint", @"For moving a PC you own: manufacturer, model, serial numbers, UUID, MAC address, CPU model and CPUID leaf 1."), NO)]];
    [rows addObject:@[e, Label(VIMLocalized(@"fw.pane.move-hint", @"All settings and the log are stored in the VM and move with it."), NO)]];
    NSDictionary *info = NSBundle.mainBundle.infoDictionary; NSString *ver = info[@"CFBundleShortVersionString"], *build = info[@"CFBundleVersion"];
    [rows addObject:@[cap(VIMLocalized(@"fw.pane.version", @"Version:")), Label([NSString stringWithFormat:@"Fensterwerk %@%@", ver.length ? ver : VIMLocalized(@"fw.pane.unknown", @"unknown"), build.length ? [NSString stringWithFormat:@" (Build %@)", build] : @""], NO)]];
    NSGridView *g = [NSGridView gridViewWithViews:rows]; g.columnSpacing = 12; g.rowSpacing = 9;
    [g columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing; [g columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    NSStackView *col = [NSStackView stackViewWithViews:@[Label(running ? VIMLocalized(@"fw.pane.running", @"The VM is running. Shut it down to change hardware and sharing.") : VIMLocalized(@"fw.pane.next-start", @"These settings apply from the next start of the VM."), NO), g]];
    col.orientation = NSUserInterfaceLayoutOrientationVertical; col.alignment = NSLayoutAttributeLeading; col.spacing = 14;
    objc_setAssociatedObject(col, _cmd, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return col;
}
- (void)editIdentity:(id)sender {
    NSDictionary *c = self.machine.editableConfiguration;
    NSArray *keys = [VIMFWIdentityKeys() arrayByAddingObject:@"MACAddress"];
    NSMutableDictionary<NSString *, NSTextField *> *fields = [NSMutableDictionary dictionary]; NSMutableArray *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        NSTextField *f = [NSTextField textFieldWithString:Text(c, key, @"")]; f.placeholderString = [key isEqual:@"MACAddress"] ? VIMNetworkMACAddress(@{@"Identifier": c[@"Identifier"] ?: @""}) : VIMLocalized(@"fw.identity.default", @"VM default");
        [f.widthAnchor constraintEqualToConstant:290].active = YES; fields[key] = f;
        [rows addObject:@[[NSTextField labelWithString:[Name(key) stringByAppendingString:@":"]], f]];
        if ([key isEqual:@"CPUID1EAX"]) {
            // Family, Model und Stepping stehen in EAX. Die Zeile folgt der Eingabe.
            NSTextField *decoded = [NSTextField labelWithString:VIMFWCPUID1EAXSummary(f.stringValue)]; decoded.textColor = NSColor.secondaryLabelColor; decoded.font = [NSFont systemFontOfSize:11];
            f.toolTip = VIMLocalized(@"fw.identity.eax-tip", @"Hex value from CPUID leaf 1, exactly 8 digits. The VM passes its family, model and stepping to Windows.");
            [rows addObject:@[NSGridCell.emptyContentView, decoded]];
            __weak NSTextField *weakDecoded = decoded;
            self.identityObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSControlTextDidChangeNotification object:f queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
                weakDecoded.stringValue = VIMFWCPUID1EAXSummary([[(NSTextField *)n.object stringValue] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
            }];
        }
    }
    self.identityFields = fields;
    NSStackView *sources = [NSStackView stackViewWithViews:@[[NSButton buttonWithTitle:VIMLocalized(@"fw.identity.load", @"Load from File…") target:self action:@selector(loadIdentity:)],
                                                            [NSButton buttonWithTitle:VIMLocalized(@"fw.identity.read-other", @"Read from Another VM…") target:self action:@selector(readOtherVM:)],
                                                            [NSButton buttonWithTitle:VIMLocalized(@"fw.identity.read-running-button", @"Read from Running VM…") target:self action:@selector(readRunningVM:)]]]; sources.spacing = 8;
    [rows addObject:@[NSGridCell.emptyContentView, sources]];
    NSGridView *g = [NSGridView gridViewWithViews:rows]; g.columnSpacing = 10; g.rowSpacing = 8;
    [g columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing; [g columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    g.frame = NSMakeRect(0, 0, g.fittingSize.width, g.fittingSize.height);
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.identity.title", @"Hardware identifiers");
    a.informativeText = VIMLocalized(@"fw.identity.detail", @"The file is created by pc-kennungen.ps1 on the old PC. Empty fields keep the VM default. Windows and programs may ask to be activated again after a change. The CPU template is a QEMU CPU model as in UTM (for example Skylake-Client): name, family, model, stepping and instruction sets follow it. From CPUID leaf 1 the VM uses family, model and stepping from EAX and the instruction set bits from ECX and EDX (SSE, AVX, AES and so on); EBX belongs to the VM.");
    a.accessoryView = g; [a addButtonWithTitle:VIMLocalized(@"fw.save", @"Save")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        self.identityFields = nil;
        if (self.identityObserver) { [NSNotificationCenter.defaultCenter removeObserver:self.identityObserver]; self.identityObserver = nil; }
        if (r != NSAlertFirstButtonReturn) return;
        NSMutableDictionary *changes = [NSMutableDictionary dictionary]; NSMutableArray *bad = [NSMutableArray array];
        for (NSString *key in keys) {
            NSString *v = [fields[key].stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            BOOL mac = [key isEqual:@"MACAddress"];
            if (mac || [key isEqual:@"SystemUUID"] || VIMFWIsCPUIDKey(key)) v = v.uppercaseString;
            if (mac ? v.length && !VIMNetworkMACAddressIsValid(v) : !VIMFWIdentityValid(key, v)) [bad addObject:Name(key)];
            else if (![v isEqual:Text(c, key, @"")]) changes[key] = v;
        }
        if (bad.count) {
            // Erst nach dem Schliessen dieses Blatts, sonst zeigt macOS das naechste nicht an.
            dispatch_async(dispatch_get_main_queue(), ^{
                NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.nothing-saved", @"Nothing was saved");
                w.informativeText = [NSString stringWithFormat:VIMLocalized(@"fw.identity.invalid", @"Invalid: %@. Use at most 64 characters without accents. The CPU template must be a QEMU CPU model of the runtime (for example Skylake-Client, Haswell, Westmere). The disk serial number holds at most 20 characters because SATA, NVMe and VirtIO transfer no more, the CPU model at most 48. CPUID fields are exactly 8 hex digits."), [bad componentsJoinedByString:@", "]];
                [w beginSheetModalForWindow:self.window completionHandler:nil];
            });
        } else if (changes.count) self.commit(changes);
    }];
}
/// Liest die Kennungen aus der Konfiguration einer UTM- oder VMware-VM. Die VM muss nicht laufen, ihre Platte bleibt unberührt.
/// Entweder fließen die Werte in die Felder (zum Prüfen, gesichert wird erst mit „Sichern“) oder in eine pc-kennungen.json,
/// die „Aus Datei laden…“ auch in einer anderen VM versteht.
- (void)readOtherVM:(NSButton *)sender {
    NSOpenPanel *o = [NSOpenPanel openPanel]; o.canChooseFiles = YES; o.canChooseDirectories = YES;
    o.message = VIMLocalized(@"fw.identity.choose-vm", @"Choose a VM from UTM (.utm) or VMware (.vmwarevm or .vmx). Only its configuration is read.");
    for (NSString *d in @[@"~/Library/Containers/com.utmapp.UTM/Data/Documents", @"~/Virtual Machines.localized"]) {
        NSString *path = d.stringByExpandingTildeInPath; BOOL dir = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir] && dir) { o.directoryURL = [NSURL fileURLWithPath:path]; break; }
    }
    if ([o runModal] != NSModalResponseOK) return;
    NSError *error = nil; NSDictionary *r = VIMFWImportVM(o.URL, &error);
    [self offerImport:r error:error fallbackName:o.URL.lastPathComponent sender:sender];
}
/// Zeigt gelesene Kennungen zur Kontrolle. „Übernehmen“ füllt die Felder, „Als Datei sichern…“ schreibt eine pc-kennungen.json.
- (void)offerImport:(NSDictionary *)r error:(NSError *)error fallbackName:(NSString *)fallback sender:(NSButton *)sender {
    NSDictionary *values = r[@"Werte"];
    if (!values.count) {
        NSAlert *w = [NSAlert new]; w.messageText = r ? VIMLocalized(@"fw.identity.none-found", @"No identifiers found") : VIMLocalized(@"fw.identity.vm-unread", @"The VM could not be read");
        w.informativeText = r ? [r[@"Hinweise"] componentsJoinedByString:@"\n"] : error.localizedDescription ?: VIMLocalized(@"fw.unknown-error", @"Unknown error.");
        [w runModal]; return;
    }
    NSMutableString *text = [NSMutableString string];
    for (NSString *key in [VIMFWIdentityKeys() arrayByAddingObject:@"MACAddress"]) if (values[key]) [text appendFormat:@"%@: %@\n", Name(key), values[key]];
    if ([r[@"Hinweise"] count]) [text appendFormat:VIMLocalized(@"fw.identity.notes", @"\nNotes:\n%@"), [r[@"Hinweise"] componentsJoinedByString:@"\n"]];
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.identity.from", @"Identifiers from “%@” (%@)"), [r[@"Name"] length] ? r[@"Name"] : fallback, r[@"Art"]];
    a.informativeText = text; [a addButtonWithTitle:VIMLocalized(@"fw.identity.apply", @"Use")]; [a addButtonWithTitle:VIMLocalized(@"fw.identity.save-file", @"Save as File…")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    for (;;) {
        NSModalResponse resp = [a runModal];
        if (resp == NSAlertSecondButtonReturn) {
            NSSavePanel *sp = [NSSavePanel savePanel]; sp.nameFieldStringValue = @"pc-kennungen.json"; sp.allowedContentTypes = @[UTTypeJSON];
            if ([sp runModal] != NSModalResponseOK) continue;
            NSData *j = [NSJSONSerialization dataWithJSONObject:values options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil]; NSError *we = nil;
            if (![j writeToURL:sp.URL options:NSDataWritingAtomic error:&we]) {
                NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.file-unsaved", @"The file could not be saved"); w.informativeText = we.localizedDescription ?: @""; [w runModal];
            } else sender.title = [NSString stringWithFormat:VIMLocalized(@"fw.identity.saved", @"Saved: %@"), sp.URL.lastPathComponent];
            continue;
        }
        if (resp != NSAlertFirstButtonReturn) return;
        break;
    }
    NSUInteger found = 0;
    for (NSString *key in values) if (self.identityFields[key]) { self.identityFields[key].stringValue = values[key]; found++; }
    NSTextField *eax = self.identityFields[@"CPUID1EAX"];
    if (eax) [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:eax];
    sender.title = [NSString stringWithFormat:VIMLocalized(@"fw.identity.applied-count", @"%lu values used"), (unsigned long)found];
}
static const void *RunningReadKey = &RunningReadKey;
/// Liest CPU-Name, CPUID Leaf 1 und die übrigen Kennungen aus dem Windows einer laufenden Fensterwerk-VM:
/// pc-kennungen.ps1 läuft über den Gast-Agent mit -Anzeigen und liefert JSON. Es wird nichts im Gast verändert.
- (void)readRunningVM:(NSButton *)sender {
    NSMutableArray *vms = [NSMutableArray array];
    for (NSDictionary *s in [VIMSession debugSessionSnapshots]) if ([s[@"guest"] hasPrefix:@"win"] && [s[@"qga_socket"] length]) [vms addObject:s];
    if (!vms.count) {
        NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.none-running", @"No Windows VM is running");
        w.informativeText = VIMLocalized(@"fw.identity.none-running-detail", @"Start the VM to read from and wait until Windows is up. The guest agent must be running in Windows.");
        [w runModal]; return;
    }
    NSString *script = [NSString stringWithContentsOfFile:[VIMFWExchange resource:@"pc-kennungen.ps1"] encoding:NSUTF8StringEncoding error:nil];
    if (!script.length) {
        NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.script-missing", @"pc-kennungen.ps1 is missing from the app"); [w runModal]; return;
    }
    NSPopUpButton *pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 320, 26) pullsDown:NO];
    for (NSDictionary *s in vms) [pop addItemWithTitle:s[@"name"]];
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.identity.read-running", @"Read from running VM");
    a.informativeText = VIMLocalized(@"fw.identity.read-running-detail", @"Runs pc-kennungen.ps1 in the chosen VM’s Windows and reads CPU name, CPUID leaf 1, UUID, serial number, disk and MAC address. Nothing is changed in Windows.");
    a.accessoryView = pop; [a addButtonWithTitle:VIMLocalized(@"fw.identity.read", @"Read")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    if ([a runModal] != NSAlertFirstButtonReturn) return;
    NSDictionary *vm = vms[MAX(0, pop.indexOfSelectedItem)];
    NSString *b64 = [[script dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSString *wrapper = [NSString stringWithFormat:@"$ProgressPreference='SilentlyContinue';[Console]::OutputEncoding=[Text.Encoding]::UTF8;& ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%@')))) -Anzeigen", b64];
    NSString *enc = [[wrapper dataUsingEncoding:NSUTF16LittleEndianStringEncoding] base64EncodedStringWithOptions:0];
    NSString *oldTitle = sender.title; sender.enabled = NO; sender.title = VIMLocalized(@"fw.identity.reading", @"Reading…");
    VIMQMPConnection *c = [[VIMQMPConnection alloc] initWithGuestAgentSocketPath:vm[@"qga_socket"]];
    objc_setAssociatedObject(self, RunningReadKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    void (^finish)(NSDictionary *, NSString *) = ^(NSDictionary *result, NSString *problem) {
        [c close]; objc_setAssociatedObject(self, RunningReadKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sender.enabled = YES; sender.title = oldTitle;
        if (!result) {
            NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.unread", @"Could not be read"); w.informativeText = problem ?: VIMLocalized(@"fw.unknown-error", @"Unknown error."); [w runModal]; return;
        }
        [self offerImport:result error:nil fallbackName:vm[@"name"] sender:sender];
    };
    [c connectWithCompletion:^(NSError *error) {
        if (error) { finish(nil, [VIMLocalized(@"fw.identity.agent-silent", @"The guest agent does not respond: ") stringByAppendingString:error.localizedDescription ?: @""]); return; }
        NSDictionary *req = @{@"path": @"powershell.exe", @"arg": @[@"-NoProfile", @"-NonInteractive", @"-OutputFormat", @"Text", @"-EncodedCommand", enc], @"capture-output": @YES};
        [c execute:@"guest-exec" arguments:req completion:^(id res, NSError *e) {
            NSNumber *pid = [res isKindOfClass:NSDictionary.class] ? res[@"pid"] : nil;
            if (e || ![pid isKindOfClass:NSNumber.class]) { finish(nil, e.localizedDescription ?: VIMLocalized(@"fw.identity.rejected", @"Windows did not accept the command.")); return; }
            [self pollReading:c pid:pid deadline:NSProcessInfo.processInfo.systemUptime + 90 vm:vm finish:finish];
        }];
    }];
}
- (void)pollReading:(VIMQMPConnection *)c pid:(NSNumber *)pid deadline:(double)deadline vm:(NSDictionary *)vm finish:(void (^)(NSDictionary *, NSString *))finish {
    if (NSProcessInfo.processInfo.systemUptime >= deadline) { finish(nil, VIMLocalized(@"fw.identity.timeout", @"Timed out after 90 seconds. The script may still be running in Windows.")); return; }
    [c execute:@"guest-exec-status" arguments:@{@"pid": pid} completion:^(id r, NSError *e) {
        if (e || ![r isKindOfClass:NSDictionary.class]) { finish(nil, e.localizedDescription ?: VIMLocalized(@"fw.identity.bad-reply", @"Invalid reply from the guest agent.")); return; }
        if (![r[@"exited"] boolValue]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self pollReading:c pid:pid deadline:deadline vm:vm finish:finish]; });
            return;
        }
        NSString *out = [r[@"out-data"] isKindOfClass:NSString.class] ? r[@"out-data"] : nil;
        NSData *data = out ? [[NSData alloc] initWithBase64EncodedString:out options:0] : nil;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *vals = [json isKindOfClass:NSDictionary.class] ? json[@"Werte"] : nil;
        if (![vals isKindOfClass:NSDictionary.class] || !vals.count) {
            NSData *err = [r[@"err-data"] isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:r[@"err-data"] options:0] : nil;
            NSString *t = err.length ? [[NSString alloc] initWithData:err encoding:NSUTF8StringEncoding] : nil;
            finish(nil, t.length ? [t substringToIndex:MIN(t.length, 600)] : VIMLocalized(@"fw.identity.script-empty", @"The script returned no identifiers.")); return;
        }
        NSArray *notes = [json[@"Hinweise"] isKindOfClass:NSArray.class] ? json[@"Hinweise"] : @[];
        finish(VIMFWImportResult(VIMLocalized(@"fw.identity.kind-running", @"running VM"), vm[@"name"] ?: @"", [vals mutableCopy], [notes mutableCopy]), nil);
    }];
}
- (void)loadIdentity:(id)sender {
    NSOpenPanel *o = [NSOpenPanel openPanel]; o.canChooseDirectories = NO; o.message = VIMLocalized(@"fw.identity.choose-file", @"Choose the “pc-kennungen.json” file from the old PC.");
    if ([o runModal] != NSModalResponseOK) return;
    NSNumber *size = nil; [o.URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSData *d = size && size.unsignedLongLongValue <= 65536 ? [NSData dataWithContentsOfURL:o.URL] : nil;
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil; NSUInteger found = 0;
    if ([j isKindOfClass:NSDictionary.class]) for (NSString *key in self.identityFields)
        if ([j[key] isKindOfClass:NSString.class] && [j[key] length]) { self.identityFields[key].stringValue = j[key]; found++; }
    NSTextField *eax = self.identityFields[@"CPUID1EAX"];
    if (eax) [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:eax];
    ((NSButton *)sender).title = found ? [NSString stringWithFormat:VIMLocalized(@"fw.identity.loaded-count", @"%lu values loaded"), (unsigned long)found] : VIMLocalized(@"fw.identity.file-empty", @"No identifiers in the file");
}
- (void)editRights:(id)sender {
    NSString *identifier = self.machine.configuration[@"Identifier"];
    NSSet *current = [NSSet setWithArray:[VIMFWRights kindsForMachine:identifier]];
    NSMutableArray<NSButton *> *boxes = [NSMutableArray array];
    for (NSArray *k in VIMFWRights.all) {
        NSButton *b = [NSButton checkboxWithTitle:k[1] target:nil action:nil]; b.identifier = k[0];
        b.state = [current containsObject:k[0]] ? NSControlStateValueOn : NSControlStateValueOff; [boxes addObject:b];
    }
    NSStackView *stack = [NSStackView stackViewWithViews:boxes]; stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading; stack.spacing = 8; stack.frame = NSMakeRect(0, 0, 400, stack.fittingSize.height);
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.rights.title", @"What may Claude do without asking?");
    a.informativeText = VIMLocalized(@"fw.rights.detail", @"Applies only to this VM on this Mac. Anything not ticked asks every time. Opening the network always asks.");
    a.accessoryView = stack; [a addButtonWithTitle:VIMLocalized(@"fw.save", @"Save")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSAlertFirstButtonReturn) return;
        NSMutableArray *kinds = [NSMutableArray array], *names = [NSMutableArray array];
        for (NSButton *b in boxes) if (b.state == NSControlStateValueOn) { [kinds addObject:b.identifier]; [names addObject:b.title]; }
        if ([[NSSet setWithArray:kinds] isEqualToSet:current]) return;
        NSError *e = nil;
        if (![VIMFWRights setKinds:kinds forMachine:identifier error:&e]) { [[NSAlert alertWithError:e] beginSheetModalForWindow:self.window completionHandler:nil]; return; }
        [VIMFWProtocol machine:self.machine.URL note:names.count ? [VIMLocalized(@"fw.log.rights", @"Claude may do without asking: ") stringByAppendingString:[names componentsJoinedByString:@", "]] : VIMLocalized(@"fw.log.rights-none", @"Claude asks about everything again.")];
        self.refresh();
    }];
}
- (void)copyMCP:(id)sender {
    NSDictionary *d = @{@"mcpServers": @{@"fensterwerk": @{@"command": @"/usr/bin/python3", @"args": @[[VIMFWExchange resource:@"fensterwerk_mcp.py"]]}}};
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted | NSJSONWritingWithoutEscapingSlashes error:nil];
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding] forType:NSPasteboardTypeString];
    ((NSButton *)sender).title = VIMLocalized(@"fw.copied", @"Copied");
}
- (void)showProtocol:(id)sender {
    NSMutableString *t = [NSMutableString string];
    for (NSDictionary *e in [VIMFWProtocol entriesForMachine:self.machine.URL].reverseObjectEnumerator) {
        NSString *when = [[e[@"zeit"] description] stringByReplacingOccurrencesOfString:@"T" withString:@"  "];
        if (when.length > 20) when = [when substringToIndex:20];
        if (e[@"notiz"]) [t appendFormat:@"%@  %@\n    %@\n\n", when, e[@"quelle"], e[@"notiz"]];
        else [t appendFormat:@"%@  %@\n    %@: %@ → %@\n\n", when, e[@"quelle"], Name(e[@"einstellung"]), Shown(e[@"vorher"], e[@"einstellung"]), Shown(e[@"nachher"], e[@"einstellung"])];
    }
    NSScrollView *scroll = [NSTextView scrollableTextView]; scroll.frame = NSMakeRect(0, 0, 560, 320); scroll.borderType = NSBezelBorder;
    NSTextView *v = scroll.documentView; v.editable = NO; v.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    v.string = t.length ? t : VIMLocalized(@"fw.log.empty", @"No changes yet."); v.textContainerInset = NSMakeSize(6, 6);
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.log.title", @"Change log: %@"), self.machine.name]; a.accessoryView = scroll;
    [a addButtonWithTitle:VIMLocalized(@"fw.close", @"Close")]; [a beginSheetModalForWindow:self.window completionHandler:nil];
}
- (void)export:(NSButton *)sender {
    if ([VIMSession isRunningMachine:self.machine]) return;
    NSSavePanel *s = [NSSavePanel savePanel]; s.nameFieldStringValue = self.machine.URL.lastPathComponent; s.prompt = VIMLocalized(@"fw.export.button", @"Export");
    s.message = VIMLocalized(@"fw.export.message", @"Copies the whole VM with its settings and log. On the other Mac, add it in Fensterwerk with File → Open VM….");
    NSURL *source = self.machine.URL; NSWindow *window = self.window;
    [s beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSURL *target = [s.URL.pathExtension.lowercaseString isEqual:@"vintelmac"] ? s.URL : [s.URL URLByAppendingPathExtension:@"vintelmac"];
        NSAlert *(^message)(NSString *, NSString *) = ^(NSString *m, NSString *i) { NSAlert *a = [NSAlert new]; a.messageText = m; a.informativeText = i; return a; };
        if ([NSFileManager.defaultManager fileExistsAtPath:target.path]) { [message(VIMLocalized(@"fw.export.exists", @"A VM with this name already exists there."), VIMLocalized(@"fw.export.rename", @"Choose another name.")) beginSheetModalForWindow:window completionHandler:nil]; return; }
        [VIMFWProtocol machine:source note:VIMLocalized(@"fw.log.exported", @"VM exported")];
        sender.enabled = NO; sender.title = VIMLocalized(@"fw.export.running", @"Exporting…");
        id activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:VIMLocalized(@"fw.export.activity", @"VM export")];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSFileManager *fm = [NSFileManager new]; NSError *e = nil;
            NSURL *part = [target URLByAppendingPathExtension:@"teil"];
            BOOL ok = [fm copyItemAtURL:source toURL:part error:&e] && [fm moveItemAtURL:part toURL:target error:&e];
            if (!ok) [fm removeItemAtURL:part error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSProcessInfo.processInfo endActivity:activity]; sender.enabled = YES; sender.title = VIMLocalized(@"fw.pane.export", @"Export VM…");
                if (ok) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[target]];
                else [message(VIMLocalized(@"fw.export.failed", @"The export failed."), e.localizedDescription ?: @"") beginSheetModalForWindow:window completionHandler:nil];
            });
        });
    }];
}
@end
