#import "VIMFensterwerk.h"
#import "VIMFWPortable.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"
#import "VIMMachineSettings.h"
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
        if ([old isEqual:new] || ([key isEqual:@"Description"] && [new isEqual:@""] && !old)) continue;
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

#pragma mark - Gespeicherte Ablaeufe
@implementation VIMFWRecipes
+ (instancetype)shared { static VIMFWRecipes *s; static dispatch_once_t once; dispatch_once(&once, ^{ s = [self new]; }); return s; }
+ (NSMenu *)menuForMachine:(VIMMachine *)machine {
    NSMenu *m = [NSMenu new]; m.autoenablesItems = NO; m.title = machine.URL.path ?: @""; m.delegate = VIMFWRecipes.shared; [VIMFWRecipes.shared menuNeedsUpdate:m]; return m;
}
// Claude kann jederzeit einen Ablauf speichern. Deshalb wird die Liste bei jedem Oeffnen neu gelesen.
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    NSString *path = [@"~/Library/Application Support/Fensterwerk/rezepte.json" stringByExpandingTildeInPath]; NSData *d = [NSData dataWithContentsOfFile:path];
    id all = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    NSArray *names = [all isKindOfClass:NSDictionary.class] ? [[all allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)] : @[];
    for (NSString *name in names) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name action:@selector(runRecipe:) keyEquivalent:@""]; item.target = self; item.representedObject = @[name, menu.title];
        item.enabled = [VIMFWExchange pythonAvailable]; [menu addItem:item];
    }
    if (!names.count) [menu addItemWithTitle:VIMLocalized(@"fw.recipes.none", @"Claude has not saved a workflow yet") action:nil keyEquivalent:@""].enabled = NO;
}
- (void)runRecipe:(NSMenuItem *)sender {
    NSArray *what = sender.representedObject; NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    t.arguments = @[[VIMFWExchange resource:@"fensterwerk_mcp.py"], @"--ablauf", what[0], what[1]];
    t.standardInput = NSFileHandle.fileHandleWithNullDevice; t.standardOutput = NSFileHandle.fileHandleWithNullDevice; t.standardError = NSFileHandle.fileHandleWithNullDevice;
    // Rueckfragen und Ergebnis zeigt das Skript selbst.
    NSError *e = nil; if (![t launchAndReturnError:&e]) [[NSAlert alertWithError:e] runModal];
}
@end

#pragma mark - Rechte fuer Claude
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
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 320, 20)]; bar.indeterminate = NO; bar.maxValue = 1;
    if (@available(macOS 14.0, *)) bar.observedProgress = progress; else { bar.indeterminate = YES; [bar startAnimation:nil]; }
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
            if (m) [self tell:VIMLocalized(@"fw.disk.done", @"The disk has been imported") detail:VIMLocalized(@"fw.disk.done-detail", @"The new VM is off. Before starting it for the first time, you can load the old PC’s hardware identifiers on the “Backup” page of its settings.") window:window];
            else if (!progress.cancelled) [self tell:VIMLocalized(@"fw.disk.failed", @"The import failed") detail:e.localizedDescription window:window];
        });
    });
}
@end

#pragma mark - Einstellungsseite
NSString *VIMFWSettingName(NSString *key) {
    static NSDictionary *n; static dispatch_once_t once;
    dispatch_once(&once, ^{ n = @{@"CPUBackend": VIMLocalized(@"settings.cpu.backend.label", @"CPU backend"), @"X87Mode": VIMLocalized(@"fw.setting.x87", @"Floating-point accuracy (x87)"),
        @"PriorityExecutables": VIMLocalized(@"fw.setting.priority", @"Prioritized programs"), @"PassPowerStatus": VIMLocalized(@"fw.setting.battery", @"Pass battery status to the VM"), @"WindowsFirmware": VIMLocalized(@"windows.firmware.label", @"Firmware"),
        @"DisplayMode": VIMLocalized(@"fw.setting.display-mode", @"Display mode"), @"ProgramWindowsEnabled": VIMLocalized(@"fw.setting.programs", @"Windows programs only"), @"RetinaEnabled": VIMLocalized(@"fw.setting.retina", @"Full resolution on Retina displays"), @"AutoDisplayScalingEnabled": VIMLocalized(@"fw.setting.windows-scaling", @"Adjust Windows interface size"),
        @"AutoFitEnabled": VIMLocalized(@"fw.setting.auto-fit", @"Fit resolution to the window"), @"DynamicResolutionEnabled": VIMLocalized(@"fw.setting.auto-fit", @"Fit resolution to the window"), @"DisplayRefreshRate": VIMLocalized(@"fw.setting.refresh-rate", @"Refresh rate"),
        @"DisplayScalingFilter": VIMLocalized(@"menu.scaling-filter", @"Scaling Filter"), @"PassthroughOpenGLEnabled": VIMLocalized(@"settings.opengl.passthrough", @"Passthrough OpenGL"),
        @"BridgeInterface": VIMLocalized(@"fw.setting.bridge", @"Interface for the bridge"), @"NetworkAdapter": VIMLocalized(@"fw.setting.network-adapter", @"Network adapter"), @"NetworkConnected": VIMLocalized(@"fw.setting.network-connected", @"Network connected"),
        @"SSHEnabled": VIMLocalized(@"fw.setting.ssh", @"Allow SSH from this Mac"), @"SSHPort": VIMLocalized(@"fw.setting.ssh-port", @"Port for SSH"), @"FileSharingEnabled": VIMLocalized(@"fw.setting.files", @"Allow file access from this Mac"), @"FileSharingPort": VIMLocalized(@"fw.setting.files-port", @"Port for file access"),
        @"AudioEnabled": VIMLocalized(@"category.sound", @"Sound"), @"AudioOutputDevice": VIMLocalized(@"category.sound-output", @"Sound Output"), @"AudioInputDevice": VIMLocalized(@"category.microphone", @"Microphone"),
        @"InputReleaseShortcut": VIMLocalized(@"fw.setting.release", @"Shortcut that releases the mouse"), @"MouseRegionAccommodation": VIMLocalized(@"fw.setting.mouse-region", @"Mouse region adjustment"),
        @"SharedFoldersEnabled": VIMLocalized(@"fw.setting.folder-sharing", @"Folder sharing"), @"ClipboardSyncEnabled": VIMLocalized(@"fw.setting.clipboard", @"Sync clipboard"), @"ClipboardEnabled": VIMLocalized(@"fw.setting.clipboard", @"Sync clipboard"),
        @"CPUCount": VIMLocalized(@"fw.setting.cpu-count", @"Processor cores"), @"MemoryMiB": VIMLocalized(@"fw.setting.memory", @"Memory (MiB)"), @"DiskBus": VIMLocalized(@"fw.setting.disk-bus", @"Disk connection"), @"WindowsGPU": VIMLocalized(@"fw.setting.gpu", @"Graphics card"),
        @"DisplayResolution": VIMLocalized(@"fw.setting.resolution", @"Resolution"), @"NetworkIsolated": VIMLocalized(@"fw.setting.isolated", @"Network isolated"), @"NetworkMode": VIMLocalized(@"fw.setting.network-mode", @"Network type"), @"DriveShareEnabled": VIMLocalized(@"fw.setting.drive", @"Mac folder as drive"),
        @"DriveFolderName": VIMLocalized(@"fw.setting.drive-folder", @"Folder for the drive"), @"TextClipboardEnabled": VIMLocalized(@"fw.setting.text-clipboard", @"Clipboard for text"), @"MCPAccess": VIMLocalized(@"fw.setting.claude", @"Access for Claude"), @"Description": VIMLocalized(@"fw.setting.description", @"Description"),
        @"SharedFolders": VIMLocalized(@"fw.setting.shared-folders", @"Shared folders"), @"MACAddress": VIMLocalized(@"fw.setting.mac-address", @"MAC address"), @"SystemManufacturer": VIMLocalized(@"fw.setting.manufacturer", @"Manufacturer"), @"SystemProduct": VIMLocalized(@"fw.setting.model", @"Model"),
        @"SystemSerial": VIMLocalized(@"fw.setting.serial", @"Serial number"), @"SystemUUID": @"UUID", @"DiskSerial": VIMLocalized(@"fw.setting.disk-serial", @"Disk serial number"),
        @"CPUTemplate": VIMLocalized(@"fw.setting.cpu-template", @"CPU template (QEMU)"), @"CPUModel": VIMLocalized(@"fw.setting.cpu-model", @"CPU model"), @"CPUID1EAX": @"CPUID Leaf 1 EAX", @"CPUID1EBX": @"CPUID Leaf 1 EBX", @"CPUID1ECX": @"CPUID Leaf 1 ECX", @"CPUID1EDX": @"CPUID Leaf 1 EDX"}; });
    return n[key] ?: key;
}
NSString *VIMFWSettingValue(id v, NSString *key) {
    if (!v || [v isEqual:NSNull.null]) return VIMLocalized(@"fw.value.default", @"Default");
    static NSDictionary<NSString *, NSDictionary *> *choices; static dispatch_once_t once;
    dispatch_once(&once, ^{ choices = @{
        @"CPUBackend": @{@"hybrid": VIMLocalized(@"settings.cpu.backend.hybrid", @"Hybrid Hypervisor"), @"tcg": VIMLocalized(@"settings.cpu.backend.tcg", @"TCG Emulation")},
        @"X87Mode": @{@"accurate": VIMLocalized(@"fw.value.accurate", @"accurate"), @"balanced": VIMLocalized(@"fw.value.balanced", @"balanced"), @"fast": VIMLocalized(@"fw.value.fast", @"fast")},
        @"WindowsFirmware": @{@"bios": @"BIOS", @"uefi32": VIMLocalized(@"windows.firmware.ia32", @"32-bit UEFI"), @"uefi64": VIMLocalized(@"windows.firmware.x64", @"64-bit UEFI")},
        @"DisplayMode": @{@"retina": VIMLocalized(@"settings.best-for-retina-display", @"Best for Retina display"), @"scaled": VIMLocalized(@"ui.scaled", @"Scaled"), @"space": VIMLocalized(@"settings.more-space", @"More Space")},
        @"DisplayScalingFilter": @{@"linear": VIMLocalized(@"ui.linear", @"Linear"), @"nearest": VIMLocalized(@"settings.nearest-neighbor", @"Nearest Neighbor")},
        @"DisplayRefreshRate": @{@"auto": VIMLocalized(@"settings.automatic", @"Automatic")},
        @"NetworkMode": @{@"shared": VIMLocalized(@"fw.value.network-shared", @"Shared Network"), @"host": VIMLocalized(@"settings.host-only-network", @"Host-Only Network"), @"bridged": VIMLocalized(@"settings.bridged-network", @"Bridged Network")},
        @"MouseRegionAccommodation": @{@"automatic": VIMLocalized(@"settings.automatic", @"Automatic"), @"on": VIMLocalized(@"settings.on", @"On"), @"off": VIMLocalized(@"settings.off", @"Off")},
        @"InputReleaseShortcut": @{@"command-option": @"⌘⌥", @"control-option": @"⌃⌥"},
        @"AudioOutputDevice": @{@"default": VIMLocalized(@"fw.value.system-device", @"Device chosen in macOS"), @"disabled": VIMLocalized(@"settings.off", @"Off")},
        @"AudioInputDevice": @{@"default": VIMLocalized(@"fw.value.system-device", @"Device chosen in macOS"), @"disabled": VIMLocalized(@"settings.off", @"Off")}}; });
    if ([v isKindOfClass:NSString.class] && choices[key][v]) return choices[key][v];
    if ([v isKindOfClass:NSNumber.class] && (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID() || [key hasSuffix:@"Enabled"] || [key hasSuffix:@"Isolated"] || [@[@"NetworkConnected", @"PassPowerStatus"] containsObject:key])) return [v boolValue] ? VIMLocalized(@"fw.value.yes", @"yes") : VIMLocalized(@"fw.value.no", @"no");
    if ([v isKindOfClass:NSString.class] && ![v length]) return VIMLocalized(@"fw.value.empty", @"(empty)");
    if ([v isKindOfClass:NSArray.class]) {
        NSMutableArray *a = [NSMutableArray array];
        for (id i in v) [a addObject:[i isKindOfClass:NSDictionary.class] ? i[@"Name"] ?: @"?" : [i description]];
        return a.count ? [a componentsJoinedByString:@", "] : VIMLocalized(@"fw.value.none", @"none");
    }
    return [v description];
}
@interface VIMFWPane ()
@property(weak) NSWindow *window; @property(copy) BOOL (^commit)(NSDictionary *); @property(copy) void (^refresh)(void);
@property NSDictionary<NSString *, NSTextField *> *identityFields;
@property id identityObserver;
@property VIMConfigurationSheet *identitySheet;
@end
@implementation VIMFWPane
- (instancetype)initWithWindow:(NSWindow *)window commit:(BOOL (^)(NSDictionary *))commit refresh:(void (^)(void))refresh {
    if ((self = [super init])) { self.window = window; self.commit = commit; self.refresh = refresh; }
    return self;
}
- (NSString *)rightsSummary {
    NSUInteger always = [VIMFWRights kindsForMachine:self.machine.configuration[@"Identifier"]].count;
    return always ? [NSString stringWithFormat:VIMLocalized(@"fw.pane.rights-count", @"%lu of %lu permissions without asking."), (unsigned long)always, (unsigned long)VIMFWRights.all.count] : nil;
}
- (NSArray<NSArray<NSString *> *> *)identitySummary:(NSDictionary *)c {
    NSSet *always = [NSSet setWithArray:@[@"SystemManufacturer", @"SystemProduct", @"SystemSerial"]];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *key in [VIMFWIdentityKeys() arrayByAddingObject:@"MACAddress"]) {
        NSString *value = Text(c, key, @"");
        if (value.length || [always containsObject:key]) [rows addObject:@[VIMFWSettingName(key), value.length ? value : VIMLocalized(@"fw.identity.default", @"VM default")]];
    }
    return rows;
}
static NSTextField *Note(NSString *text, CGFloat width) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text]; l.selectable = NO; l.font = [NSFont systemFontOfSize:11]; l.textColor = NSColor.secondaryLabelColor;
    [l.widthAnchor constraintEqualToConstant:width].active = YES; return l;
}
- (void)editIdentity:(id)sender {
    if (self.window.attachedSheet) return;
    NSDictionary *c = self.machine.editableConfiguration;
    NSArray *keys = [VIMFWIdentityKeys() arrayByAddingObject:@"MACAddress"];
    NSArray *groups = @[@[VIMLocalized(@"fw.identity.group-pc", @"Computer"), @[@"SystemManufacturer", @"SystemProduct", @"SystemSerial", @"SystemUUID"]],
        @[VIMLocalized(@"fw.identity.group-devices", @"Disk and network"), @[@"DiskSerial", @"MACAddress"]],
        @[VIMLocalized(@"fw.identity.group-cpu", @"Processor"), @[@"CPUTemplate", @"CPUModel", @"CPUID1EAX", @"CPUID1EBX", @"CPUID1ECX", @"CPUID1EDX"]]];
    NSMutableDictionary<NSString *, NSTextField *> *fields = [NSMutableDictionary dictionary]; NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *group in groups) {
        NSTextField *heading = [NSTextField labelWithString:group[0]]; heading.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        [rows addObject:@[NSGridCell.emptyContentView, heading]];
        for (NSString *key in group[1]) {
            NSTextField *f = [NSTextField textFieldWithString:Text(c, key, @"")]; f.placeholderString = [key isEqual:@"MACAddress"] ? VIMNetworkMACAddress(@{@"Identifier": c[@"Identifier"] ?: @""}) : VIMLocalized(@"fw.identity.default", @"VM default");
            [f.widthAnchor constraintEqualToConstant:330].active = YES; f.accessibilityLabel = VIMFWSettingName(key); fields[key] = f;
            [rows addObject:@[[NSTextField labelWithString:[VIMFWSettingName(key) stringByAppendingString:@":"]], f]];
            if (![key isEqual:@"CPUID1EAX"]) continue;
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
    NSGridView *g = [NSGridView gridViewWithViews:rows]; g.columnSpacing = 12; g.rowSpacing = 8; g.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [g columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing; [g columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    NSStackView *content = [NSStackView stackViewWithViews:@[Note(VIMLocalized(@"fw.identity.detail", @"Empty fields keep the VM default. Windows and programs may ask to be activated again after a change. pc-kennungen.ps1 creates the file for “Load from File” on the old PC."), 560), sources, g]];
    content.orientation = NSUserInterfaceLayoutOrientationVertical; content.alignment = NSLayoutAttributeLeading; content.spacing = 16;
    VIMConfigurationSheet *sheet = [[VIMConfigurationSheet alloc] initWithTitle:VIMLocalized(@"fw.identity.title", @"Hardware identifiers") content:content];
    __weak typeof(self) weakSelf = self;
    sheet.save = ^BOOL(NSWindow *window) {
        NSMutableDictionary *changes = [NSMutableDictionary dictionary]; NSMutableArray *bad = [NSMutableArray array];
        for (NSString *key in keys) {
            NSString *v = [fields[key].stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            BOOL mac = [key isEqual:@"MACAddress"];
            if (mac || [key isEqual:@"SystemUUID"] || VIMFWIsCPUIDKey(key)) v = v.uppercaseString;
            if (mac ? v.length && !VIMNetworkMACAddressIsValid(v) : !VIMFWIdentityValid(key, v)) [bad addObject:VIMFWSettingName(key)];
            else if (![v isEqual:Text(c, key, @"")]) changes[key] = v;
        }
        if (!bad.count) return !changes.count || weakSelf.commit(changes);
        NSAlert *w = [NSAlert new]; w.messageText = VIMLocalized(@"fw.identity.nothing-saved", @"Nothing was saved");
        w.informativeText = [NSString stringWithFormat:VIMLocalized(@"fw.identity.invalid", @"Invalid: %@. Use at most 64 characters without accents. The CPU template must be a QEMU CPU model of the runtime (for example Skylake-Client, Haswell, Westmere). The disk serial number holds at most 20 characters because SATA, NVMe and VirtIO transfer no more, the CPU model at most 48. CPUID fields are exactly 8 hex digits."), [bad componentsJoinedByString:@", "]];
        [w beginSheetModalForWindow:window completionHandler:nil]; return NO;
    };
    self.identitySheet = sheet;
    [self.window beginSheet:sheet.window completionHandler:^(NSModalResponse r) {
        self.identityFields = nil; self.identitySheet = nil;
        if (self.identityObserver) { [NSNotificationCenter.defaultCenter removeObserver:self.identityObserver]; self.identityObserver = nil; }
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
    for (NSString *key in [VIMFWIdentityKeys() arrayByAddingObject:@"MACAddress"]) if (values[key]) [text appendFormat:@"%@: %@\n", VIMFWSettingName(key), values[key]];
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
        NSButton *b = [NSButton checkboxWithTitle:k[1] target:self action:@selector(oneRight:)]; b.identifier = k[0];
        b.state = [current containsObject:k[0]] ? NSControlStateValueOn : NSControlStateValueOff; [boxes addObject:b];
    }
    NSButton *every = [NSButton checkboxWithTitle:VIMLocalized(@"fw.rights.all", @"Allow everything") target:self action:@selector(everyRight:)]; every.allowsMixedState = YES; every.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    NSStackView *stack = [NSStackView stackViewWithViews:[@[every] arrayByAddingObjectsFromArray:boxes]]; [self oneRight:every]; [stack setCustomSpacing:14 afterView:every]; stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading; stack.spacing = 8; stack.frame = NSMakeRect(0, 0, 400, stack.fittingSize.height);
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.rights.title", @"What may Claude do without asking?");
    a.informativeText = VIMLocalized(@"fw.rights.detail", @"Applies only to this VM on this Mac. Anything not ticked asks every time. With everything allowed, Claude can run any command in Windows and change or delete files, including in Mac folders shared with the VM. Opening the network always asks.");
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
// Oben in der Liste steht „Alles erlauben“, darunter die einzelnen Rechte.
- (void)everyRight:(NSButton *)sender {
    if (sender.state == NSControlStateValueMixed) sender.state = NSControlStateValueOn;
    for (NSButton *b in (NSArray<NSButton *> *)((NSStackView *)sender.superview).arrangedSubviews) b.state = sender.state;
}
- (void)oneRight:(NSButton *)sender {
    NSArray<NSButton *> *list = (NSArray<NSButton *> *)((NSStackView *)sender.superview).arrangedSubviews; NSUInteger on = 0;
    for (NSButton *b in list) if (b != list.firstObject && b.state == NSControlStateValueOn) on++;
    list.firstObject.state = !on ? NSControlStateValueOff : on == list.count - 1 ? NSControlStateValueOn : NSControlStateValueMixed;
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
        else [t appendFormat:@"%@  %@\n    %@: %@ → %@\n\n", when, e[@"quelle"], VIMFWSettingName(e[@"einstellung"]), VIMFWSettingValue(e[@"vorher"], e[@"einstellung"]), VIMFWSettingValue(e[@"nachher"], e[@"einstellung"])];
    }
    NSScrollView *scroll = [NSTextView scrollableTextView]; scroll.frame = NSMakeRect(0, 0, 560, 320); scroll.borderType = NSBezelBorder;
    NSTextView *v = scroll.documentView; v.editable = NO; v.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    v.string = t.length ? t : VIMLocalized(@"fw.log.empty", @"No changes yet."); v.textContainerInset = NSMakeSize(6, 6);
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.log.title", @"Change log: %@"), self.machine.name]; a.accessoryView = scroll;
    [a addButtonWithTitle:VIMLocalized(@"fw.close", @"Close")]; [a beginSheetModalForWindow:self.window completionHandler:nil];
}
- (void)export:(NSButton *)sender {
    if ([VIMSession isRunningMachine:self.machine]) return;
    NSSavePanel *s = [NSSavePanel savePanel]; s.nameFieldStringValue = [self.machine.URL.lastPathComponent.stringByDeletingPathExtension stringByAppendingPathExtension:VIMPackageExtension]; s.prompt = VIMLocalized(@"fw.export.button", @"Export");
    s.message = VIMLocalized(@"fw.export.message", @"Copies the whole VM with its settings and hardware identifiers into a .fewe file. It opens with a double-click on any Mac with Fensterwerk.");
    NSURL *source = self.machine.URL; NSWindow *window = self.window;
    [s beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSURL *target = [VIMIsPackageExtension(s.URL.pathExtension) ? s.URL.URLByDeletingPathExtension : s.URL URLByAppendingPathExtension:VIMPackageExtension];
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
