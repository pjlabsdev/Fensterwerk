#import "VIMFensterwerk.h"
#import "VIMMachine.h"
#import "VIMSession.h"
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
NSString *VIMFWDiskSerial(NSDictionary *c) {
    NSString *s = [c[@"Identifier"] isKindOfClass:NSString.class] ? [c[@"Identifier"] stringByReplacingOccurrencesOfString:@"-" withString:@""] : @"";
    return s.length >= 16 ? [@"FW" stringByAppendingString:[s substringToIndex:16]] : @"FW00000001";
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
    return @{@"CPUCount": c[@"CPUCount"] ?: @0, @"MemoryMiB": c[@"MemoryMiB"] ?: @0,
        @"DiskBus": Text(c, @"DiskBus", @"ahci"), @"WindowsGPU": Text(c, @"WindowsGPU", @"vmware-svga"),
        @"DisplayResolution": Text(c, @"DisplayResolution", @""), @"NetworkMode": Text(c, @"NetworkMode", @"shared"),
        @"NetworkIsolated": @([c[@"NetworkIsolated"] boolValue]), @"DriveShareEnabled": @([c[@"DriveShareEnabled"] boolValue]),
        @"DriveFolder": folder ? @{@"Name": folder[@"Name"] ?: @"", @"Path": folder[@"Path"] ?: @"", @"ReadOnly": @([folder[@"ReadOnly"] boolValue])} : @{},
        @"TextClipboardEnabled": @([c[@"TextClipboardEnabled"] boolValue]), @"MCPAccess": Text(c, @"MCPAccess", @"ask")};
}
NSSet<NSString *> *VIMFWRemoteKeys(void) {
    // Bewusst ohne MCPAccess, DiskBus und Ordnerpfade.
    return [NSSet setWithArray:@[@"CPUCount", @"MemoryMiB", @"WindowsGPU", @"DisplayResolution", @"NetworkIsolated", @"DriveShareEnabled", @"TextClipboardEnabled", @"Description"]];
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
    if (![self pythonAvailable]) return @"Auf diesem Mac fehlen die Xcode-Befehlszeilentools. Im Terminal „xcode-select --install“ ausführen.";
    if ([c[@"DriveShareEnabled"] boolValue]) {
        NSDictionary *f = DriveFolder(c); BOOL dir = NO;
        if (!f) return @"Kein Ordner eingetragen. Unter „Sharing“ einen Ordner hinzufügen.";
        if (![NSFileManager.defaultManager fileExistsAtPath:f[@"Path"] isDirectory:&dir] || !dir)
            return [NSString stringWithFormat:@"Den Ordner „%@“ gibt es auf diesem Mac nicht. Unter „Sharing“ neu zuordnen.", f[@"Path"]];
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

#pragma mark - Einstellungsseite
static NSString *Name(NSString *key) {
    static NSDictionary *n; static dispatch_once_t once;
    dispatch_once(&once, ^{ n = @{@"CPUCount": @"Prozessorkerne", @"MemoryMiB": @"Arbeitsspeicher (MiB)", @"DiskBus": @"Plattenanschluss", @"WindowsGPU": @"Grafikkarte",
        @"DisplayResolution": @"Auflösung", @"NetworkIsolated": @"Netz abgeschottet", @"NetworkMode": @"Netzwerkart", @"DriveShareEnabled": @"Mac-Ordner als Laufwerk",
        @"DriveFolderName": @"Ordner für das Laufwerk", @"TextClipboardEnabled": @"Zwischenablage für Text", @"MCPAccess": @"Zugriff für Claude", @"Description": @"Beschreibung",
        @"SharedFolders": @"Gemeinsame Ordner", @"MACAddress": @"MAC-Adresse"}; });
    return n[key] ?: key;
}
static NSString *Shown(id v, NSString *key) {
    if (!v || [v isEqual:NSNull.null]) return @"Standard";
    if ([v isKindOfClass:NSNumber.class] && (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID() || [key hasSuffix:@"Enabled"] || [key hasSuffix:@"Isolated"])) return [v boolValue] ? @"ja" : @"nein";
    if ([v isKindOfClass:NSString.class] && ![v length]) return @"(leer)";
    if ([v isKindOfClass:NSArray.class]) {
        NSMutableArray *a = [NSMutableArray array];
        for (id i in v) [a addObject:[i isKindOfClass:NSDictionary.class] ? i[@"Name"] ?: @"?" : [i description]];
        return a.count ? [a componentsJoinedByString:@", "] : @"keine";
    }
    return [v description];
}
@interface VIMFWPane ()
@property VIMMachine *machine; @property(weak) NSWindow *window; @property(copy) BOOL (^commit)(NSDictionary *);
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

+ (NSView *)viewForMachine:(VIMMachine *)machine values:(NSDictionary *)c running:(BOOL)running window:(NSWindow *)window commit:(BOOL (^)(NSDictionary *))commit {
    VIMFWPane *p = [VIMFWPane new]; p.machine = machine; p.window = window; p.commit = commit;
    NSDictionary *s = VIMFWSummary(c); BOOL off = !running, vga = [s[@"WindowsGPU"] isEqual:@"vga"], shared = [s[@"NetworkMode"] isEqual:@"shared"];
    NSTextField *(^cap)(NSString *) = ^(NSString *t) { return [NSTextField labelWithString:t]; };
    NSMutableArray *folders = [NSMutableArray array];
    for (NSDictionary *f in c[@"SharedFolders"] ?: @[]) [folders addObject:@[f[@"Name"], [NSString stringWithFormat:@"%@%@", f[@"Name"], [f[@"ReadOnly"] boolValue] ? @" (nur lesen)" : @""]]];
    if (!folders.count) [folders addObject:@[@"", @"Kein Ordner eingetragen"]];
    NSView *e = NSGridCell.emptyContentView;
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        @[cap(@"Plattenanschluss:"), [p popup:@"DiskBus" options:@[@[@"ahci", @"SATA (AHCI), Standard"], @[@"nvme", @"NVMe"], @[@"virtio", @"VirtIO"]] value:s[@"DiskBus"] enabled:off]],
        @[e, Label(@"Nur ändern, wenn Windows den passenden Treiber beim Start lädt.", NO)],
        @[cap(@"Grafikkarte:"), [p popup:@"WindowsGPU" options:@[@[@"vmware-svga", @"VMware SVGA mit 3D, Standard"], @[@"vga", @"Standard-VGA"]] value:s[@"WindowsGPU"] enabled:off]],
        @[cap(@"Auflösung:"), [p popup:@"DisplayResolution" options:@[@[@"", @"Automatisch"], @[@"1280x800", @"1280 × 800"], @[@"1440x900", @"1440 × 900"], @[@"1680x1050", @"1680 × 1050"], @[@"1920x1200", @"1920 × 1200"], @[@"2560x1600", @"2560 × 1600"]] value:s[@"DisplayResolution"] enabled:off && vga]],
        @[cap(@"Netzwerk:"), [p check:@"NetworkIsolated" title:@"Abschotten: kein Zugriff auf Mac, Heimnetz und Internet" on:[s[@"NetworkIsolated"] boolValue] enabled:off && shared]],
        @[cap(@"Austausch:"), [p check:@"DriveShareEnabled" title:@"Mac-Ordner als Laufwerk in Windows" on:[s[@"DriveShareEnabled"] boolValue] enabled:off]],
        @[e, [p popup:@"DriveFolderName" options:folders value:s[@"DriveFolder"][@"Name"] ?: @"" enabled:off && [s[@"DriveFolder"] count]]],
        @[e, [p check:@"TextClipboardEnabled" title:@"Zwischenablage für Text" on:[s[@"TextClipboardEnabled"] boolValue] enabled:off]]]];
    NSString *problem = [VIMFWExchange wantedForConfiguration:c] ? [VIMFWExchange problemForConfiguration:c] : nil;
    NSTextField *hint = Label(problem ?: @"Braucht in Windows den SPICE-WebDAV-Dienst (UTM-Gasttools). Den Rest richtet Claude auf Wunsch ein: „Richte den Austausch in Windows ein.“", NO);
    if (problem) hint.textColor = NSColor.systemRedColor;
    [rows addObjectsFromArray:@[@[e, hint],
        @[cap(@"Claude (MCP):"), [p popup:@"MCPAccess" options:@[@[@"off", @"Kein Zugriff"], @[@"read", @"Nur ansehen"], @[@"ask", @"Steuern, mit Rückfrage am Mac"]] value:s[@"MCPAccess"] enabled:YES]]]];
    NSButton *copy = [NSButton buttonWithTitle:@"MCP-Eintrag kopieren" target:p action:@selector(copyMCP:)];
    [rows addObject:@[e, copy]];
    NSButton *export = [NSButton buttonWithTitle:@"VM exportieren…" target:p action:@selector(export:)]; export.enabled = off;
    NSButton *log = [NSButton buttonWithTitle:@"Änderungsprotokoll…" target:p action:@selector(showProtocol:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[export, log]]; buttons.spacing = 8;
    [rows addObject:@[cap(@"Umziehen:"), buttons]];
    [rows addObject:@[e, Label(@"Alle Einstellungen und das Protokoll liegen in der VM und ziehen mit um.", NO)]];
    NSGridView *g = [NSGridView gridViewWithViews:rows]; g.columnSpacing = 12; g.rowSpacing = 9;
    [g columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing; [g columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    NSStackView *col = [NSStackView stackViewWithViews:@[Label(running ? @"Die VM läuft. Hardware und Austausch lassen sich erst nach dem Herunterfahren ändern." : @"Diese Einstellungen gelten ab dem nächsten Start der VM.", NO), g]];
    col.orientation = NSUserInterfaceLayoutOrientationVertical; col.alignment = NSLayoutAttributeLeading; col.spacing = 14;
    objc_setAssociatedObject(col, _cmd, p, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return col;
}
- (void)copyMCP:(id)sender {
    NSDictionary *d = @{@"mcpServers": @{@"fensterwerk": @{@"command": @"/usr/bin/python3", @"args": @[[VIMFWExchange resource:@"fensterwerk_mcp.py"]]}}};
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted | NSJSONWritingWithoutEscapingSlashes error:nil];
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding] forType:NSPasteboardTypeString];
    ((NSButton *)sender).title = @"Kopiert";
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
    v.string = t.length ? t : @"Noch keine Änderungen."; v.textContainerInset = NSMakeSize(6, 6);
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:@"Änderungsprotokoll: %@", self.machine.name]; a.accessoryView = scroll;
    [a addButtonWithTitle:@"Schließen"]; [a beginSheetModalForWindow:self.window completionHandler:nil];
}
- (void)export:(NSButton *)sender {
    if ([VIMSession isRunningMachine:self.machine]) return;
    NSSavePanel *s = [NSSavePanel savePanel]; s.nameFieldStringValue = self.machine.URL.lastPathComponent; s.prompt = @"Exportieren";
    s.message = @"Kopiert die ganze VM mit Einstellungen und Protokoll. Auf dem anderen Mac in Fensterwerk mit „Open Existing Mac…“ hinzufügen.";
    NSURL *source = self.machine.URL; NSWindow *window = self.window;
    [s beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSURL *target = [s.URL.pathExtension.lowercaseString isEqual:@"vintelmac"] ? s.URL : [s.URL URLByAppendingPathExtension:@"vintelmac"];
        NSAlert *(^message)(NSString *, NSString *) = ^(NSString *m, NSString *i) { NSAlert *a = [NSAlert new]; a.messageText = m; a.informativeText = i; return a; };
        if ([NSFileManager.defaultManager fileExistsAtPath:target.path]) { [message(@"Am Ziel gibt es schon eine VM mit diesem Namen.", @"Bitte einen anderen Namen wählen.") beginSheetModalForWindow:window completionHandler:nil]; return; }
        [VIMFWProtocol machine:source note:@"VM exportiert"];
        sender.enabled = NO; sender.title = @"Exportiere…";
        id activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:@"VM-Export"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSFileManager *fm = [NSFileManager new]; NSError *e = nil;
            NSURL *part = [target URLByAppendingPathExtension:@"teil"];
            BOOL ok = [fm copyItemAtURL:source toURL:part error:&e] && [fm moveItemAtURL:part toURL:target error:&e];
            if (!ok) [fm removeItemAtURL:part error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSProcessInfo.processInfo endActivity:activity]; sender.enabled = YES; sender.title = @"VM exportieren…";
                if (ok) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[target]];
                else [message(@"Der Export ist fehlgeschlagen.", e.localizedDescription ?: @"") beginSheetModalForWindow:window completionHandler:nil];
            });
        });
    }];
}
@end
