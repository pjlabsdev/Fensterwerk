#import "VIMFWBackup.h"
#import "VIMFWBackupFile.h"
#import "VIMFensterwerk.h"
#import "VIMAlerts.h"
#import "VIMCPUBackend.h"
#import "VIMMachine.h"
#import "VIMMachineSettings.h"
#import "VIMNewMachineWindow.h"
#import "VIMSession.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const CGFloat SheetWidth = 700, NameWidth = 230, ValueWidth = 205;

static VIMFWBackupCheck Rules(void) {
    return ^BOOL(NSDictionary *settings, NSString *guest, NSError **error) { return [VIMMachine settingsValid:settings guest:guest error:error]; };
}
static NSURL *UndoFile(VIMMachine *machine) { return [machine.URL URLByAppendingPathComponent:@"State/Vor-Import.fensterwerk"]; }
static NSData *ReadLimited(NSURL *file, NSError **error) {
    NSNumber *size = nil;
    if (![file getResourceValue:&size forKey:NSURLFileSizeKey error:error]) return nil;
    if (size.unsignedLongLongValue > VIMFWBackupLimit) { if (error) *error = VIMFWBackupError(VIMLocalized(@"fw.backup.size", @"The file is empty or larger than 4 MB.")); return nil; }
    return [NSData dataWithContentsOfURL:file options:0 error:error];
}
static BOOL FolderExists(NSString *path) {
    BOOL dir = NO; return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir] && dir;
}
/// Nicht erreichbare VMs stehen in der Bibliothek, haben aber keine Einstellungen.
static NSArray<VIMMachine *> *Readable(NSArray<VIMMachine *> *machines) {
    return [machines filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(VIMMachine *m, NSDictionary *b) {
        return [m isKindOfClass:VIMMachine.class] && m.configuration[@"CPUCount"] != nil;
    }]];
}
static NSDictionary *Entry(VIMMachine *machine, BOOL identity) {
    return VIMFWBackupEntry(machine.pendingName ?: machine.name, machine.editableConfiguration, identity);
}

#pragma mark - App-Einstellungen
static NSDictionary<NSString *, NSString *> *AppDefaults(void) {
    return @{@"CompactLibrary": @"VIMCompactLibrary", @"CompactToolbar": @"VIMCompactToolbar", @"KeepInstallers": @"VIMKeepInstallers", @"UseGuestInstaller": @"VIMUseGuestInstaller"};
}
static NSDictionary *AppSettings(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults; NSMutableDictionary *app = [NSMutableDictionary dictionary];
    // Nur gesetzte Schalter, denn ohne Eintrag kann der Standard auch „ein“ sein.
    for (NSString *key in AppDefaults()) if ([d objectForKey:AppDefaults()[key]]) app[key] = [d boolForKey:AppDefaults()[key]] ? @YES : @NO;
    NSArray *languages = [d persistentDomainForName:NSBundle.mainBundle.bundleIdentifier][@"AppleLanguages"];
    NSString *first = [languages isKindOfClass:NSArray.class] ? languages.firstObject : nil;
    app[@"Language"] = ![first isKindOfClass:NSString.class] ? @"" : [first hasPrefix:@"de"] ? @"de" : @"en";
    return app;
}
static void ApplyAppSettings(NSDictionary *app) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    for (NSString *key in AppDefaults()) if (app[key]) [d setBool:[app[key] boolValue] forKey:AppDefaults()[key]];
    NSString *language = app[@"Language"];
    if (language.length) [d setObject:@[language] forKey:@"AppleLanguages"];
    else if (language) [d removeObjectForKey:@"AppleLanguages"];
}

#pragma mark - Vergleich vor dem Import
static NSTextField *Text(NSString *s, CGFloat width, BOOL quiet) {
    NSTextField *l = [NSTextField wrappingLabelWithString:s]; l.selectable = NO;
    if (quiet) { l.font = [NSFont systemFontOfSize:11]; l.textColor = NSColor.secondaryLabelColor; }
    l.preferredMaxLayoutWidth = width; [l.widthAnchor constraintEqualToConstant:width].active = YES; return l;
}
@interface VIMFWBackupDocument : NSView
@end
@implementation VIMFWBackupDocument
- (BOOL)isFlipped { return YES; }
@end

@interface VIMFWBackupImport : NSObject
@property NSURL *file; @property NSDictionary *contents; @property NSArray<VIMMachine *> *machines;
@property NSPopUpButton *entries, *targets; @property NSButton *app; @property NSScrollView *scroll;
@property NSArray<NSDictionary *> *rows; @property NSMutableDictionary<NSString *, NSNumber *> *chosen;
@property NSMutableDictionary<NSString *, NSString *> *replaced; @property NSArray<NSString *> *missing;
@property VIMConfigurationSheet *sheet;
@end
static VIMFWBackupImport *current;

@implementation VIMFWBackupImport
- (NSDictionary *)entry { NSInteger i = self.entries.indexOfSelectedItem; NSArray *all = self.contents[@"Machines"]; return i >= 0 && i < (NSInteger)all.count ? all[(NSUInteger)i] : nil; }
- (VIMMachine *)target { return self.targets.selectedItem.representedObject; }
- (void)showOnWindow:(NSWindow *)window target:(VIMMachine *)target {
    self.entries = [NSPopUpButton new]; self.targets = [NSPopUpButton new]; self.targets.autoenablesItems = NO;
    for (NSDictionary *e in self.contents[@"Machines"]) {
        // addItemWithTitle: entfernt einen gleichnamigen Eintrag, zwei VMs duerfen aber gleich heissen.
        [self.entries.menu addItem:[[NSMenuItem alloc] initWithTitle:e[@"Name"] action:nil keyEquivalent:@""]];
    }
    NSString *wanted = self.entry[@"Name"]; NSInteger select = -1;
    for (VIMMachine *m in self.machines) {
        BOOL running = [VIMSession isRunningMachine:m];
        NSString *title = running ? [NSString stringWithFormat:VIMLocalized(@"fw.backup.target-running", @"%@ (running)"), m.name] : m.name;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""]; item.representedObject = m; item.enabled = !running;
        [self.targets.menu addItem:item];
        if (running) continue;
        if (target ? [m.URL isEqual:target.URL] : select < 0 && [m.name isEqual:wanted]) select = self.targets.numberOfItems - 1;
    }
    if (self.targets.numberOfItems) [self.targets.menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *fresh = [[NSMenuItem alloc] initWithTitle:VIMLocalized(@"fw.backup.target-new", @"New Windows VM…") action:nil keyEquivalent:@""];
    [self.targets.menu addItem:fresh];
    [self.targets selectItemAtIndex:select >= 0 ? select : self.targets.numberOfItems - 1];
    for (NSPopUpButton *p in @[self.entries, self.targets]) { p.target = self; p.action = @selector(selectionChanged:); [p.widthAnchor constraintEqualToConstant:360].active = YES; }
    self.app = [NSButton checkboxWithTitle:VIMLocalized(@"fw.backup.app-settings", @"Also import the app settings (language, view, installers)") target:nil action:nil];
    self.app.state = NSControlStateValueOff;

    NSMutableArray *top = [NSMutableArray array]; BOOL some = [self.contents[@"Machines"] count] > 0;
    if (some) {
        [top addObject:@[[NSTextField labelWithString:VIMLocalized(@"fw.backup.from", @"Settings of:")], self.entries]];
        [top addObject:@[[NSTextField labelWithString:VIMLocalized(@"fw.backup.into", @"Import into:")], self.targets]];
    }
    if (self.contents[@"App"]) [top addObject:@[NSGridCell.emptyContentView, self.app]];
    if (!some) self.app.state = NSControlStateValueOn;
    NSGridView *head = [NSGridView gridViewWithViews:top]; head.columnSpacing = 12; head.rowSpacing = 10; head.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [head columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    NSMutableArray *parts = [NSMutableArray arrayWithObject:head];
    if (some) {
        self.scroll = [NSScrollView new]; self.scroll.hasVerticalScroller = YES; self.scroll.borderType = NSBezelBorder; self.scroll.drawsBackground = YES;
        [self.scroll.widthAnchor constraintEqualToConstant:SheetWidth].active = YES; [self.scroll.heightAnchor constraintEqualToConstant:320].active = YES;
        [parts addObject:self.scroll];
        [parts addObject:Text(VIMLocalized(@"fw.backup.import-hint", @"Only ticked settings are imported. The previous values are kept, and “Undo Import” on the “Transfer & Backup” page restores them."), SheetWidth, YES)];
    }
    NSStackView *content = [NSStackView stackViewWithViews:parts]; content.orientation = NSUserInterfaceLayoutOrientationVertical; content.alignment = NSLayoutAttributeLeading; content.spacing = 14;
    if (some) [self selectionChanged:nil];
    self.sheet = [[VIMConfigurationSheet alloc] initWithTitle:VIMLocalized(@"fw.backup.import-title", @"Import configuration") content:content];
    self.sheet.saveButton.title = VIMLocalized(@"fw.backup.import-button", @"Import");
    __weak typeof(self) weakSelf = self;
    self.sheet.save = ^BOOL(NSWindow *w) { return [weakSelf importFromWindow:w]; };
    [window beginSheet:self.sheet.window completionHandler:^(NSModalResponse r) { current = nil; }];
}
- (void)selectionChanged:(id)sender {
    NSDictionary *entry = self.entry; VIMMachine *target = self.target; NSDictionary *settings = entry[@"Settings"];
    NSDictionary *now = target ? target.editableConfiguration : @{@"Guest": entry[@"Guest"]};
    self.chosen = [NSMutableDictionary dictionary]; self.replaced = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
#if defined(__arm64__)
    BOOL appleSilicon = YES;
#else
    BOOL appleSilicon = NO;
#endif
    NSMutableDictionary *planned = [now mutableCopy];
    if ([settings[@"CPUBackend"] isKindOfClass:NSString.class]) planned[@"CPUBackend"] = settings[@"CPUBackend"];
    NSUInteger cores = VIMMaximumProcessorCount(planned, appleSilicon), memory = VIMMaximumMemoryMiB(planned, appleSilicon);
    for (NSDictionary *difference in VIMFWBackupDifferences(entry, now)) {
        NSMutableDictionary *row = [difference mutableCopy]; NSString *key = row[@"Key"]; id value = row[@"New"];
        if (!target && (value == NSNull.null || [key isEqual:@"WindowsFirmware"])) continue;
        if (![row[@"Fits"] boolValue]) row[@"Note"] = VIMLocalized(@"fw.backup.other-system", @"Not available for this VM’s operating system.");
        else if ([key isEqual:@"CPUCount"] && [value unsignedIntegerValue] > cores) {
            row[@"Fits"] = row[@"On"] = @NO; row[@"Note"] = [NSString stringWithFormat:VIMLocalized(@"fw.backup.max-cores", @"This Mac allows at most %lu."), (unsigned long)cores];
        } else if ([key isEqual:@"MemoryMiB"] && [value unsignedIntegerValue] > memory) {
            row[@"Fits"] = row[@"On"] = @NO; row[@"Note"] = [NSString stringWithFormat:VIMLocalized(@"fw.backup.max-memory", @"This Mac allows at most %lu MiB."), (unsigned long)memory];
        } else if (!target && [VIMFWBackupOptionalKeys() containsObject:key]) {
            row[@"Fits"] = row[@"On"] = @NO; row[@"Note"] = VIMLocalized(@"fw.backup.set-while-creating", @"Set when the new VM is created.");
        } else if ([@[@"DiskBus", @"WindowsFirmware"] containsObject:key]) row[@"Note"] = VIMLocalized(@"fw.backup.boot-risk", @"An installed Windows may no longer start after this change.");
        else if ([VIMFWBackupForwardingKeys() containsObject:key]) row[@"Note"] = VIMLocalized(@"fw.backup.port-risk", @"Each port can belong to only one VM on this Mac.");
        self.chosen[key] = row[@"On"]; [rows addObject:row];
    }
    self.rows = rows; [self rebuild];
}
- (void)rebuild {
    NSMutableArray *views = [NSMutableArray array]; self.missing = @[];
    if (!self.target && ![self.entry[@"Guest"] hasPrefix:@"win"]) {
        [views addObject:Text(VIMLocalized(@"fw.backup.new-windows-only", @"Only settings of a Windows VM can be used for a new VM. Choose an existing VM."), SheetWidth - 60, NO)];
        self.rows = @[];
    } else if (!self.rows.count) [views addObject:Text(VIMLocalized(@"fw.backup.same", @"The VM already has these settings."), SheetWidth - 60, NO)];
    if (self.rows.count) {
        NSMutableArray *grid = [NSMutableArray array]; NSMutableArray *head = [NSMutableArray array];
        for (NSString *t in @[VIMLocalized(@"fw.backup.column-setting", @"Setting"), VIMLocalized(@"fw.backup.column-now", @"Now"), VIMLocalized(@"fw.backup.column-file", @"From the file")]) {
            NSTextField *l = [NSTextField labelWithString:t]; l.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold]; l.textColor = NSColor.secondaryLabelColor; [head addObject:l];
        }
        [grid addObject:head];
        for (NSUInteger i = 0; i < self.rows.count; i++) {
            NSDictionary *row = self.rows[i]; NSString *key = row[@"Key"];
            NSButton *box = [NSButton checkboxWithTitle:VIMFWSettingName(key) target:self action:@selector(rowChanged:)];
            box.tag = (NSInteger)i; box.enabled = [row[@"Fits"] boolValue]; box.state = [self.chosen[key] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
            NSTextField *old = Text(VIMFWSettingValue(row[@"Old"], key), ValueWidth, NO), *new = Text(VIMFWSettingValue(row[@"New"], key), ValueWidth, NO);
            old.textColor = NSColor.secondaryLabelColor; if (!box.enabled) new.textColor = NSColor.disabledControlTextColor;
            NSView *value = new;
            if (row[@"Note"]) {
                NSStackView *s = [NSStackView stackViewWithViews:@[new, Text(row[@"Note"], ValueWidth, YES)]];
                s.orientation = NSUserInterfaceLayoutOrientationVertical; s.alignment = NSLayoutAttributeLeading; s.spacing = 2; value = s;
            }
            [grid addObject:@[box, old, value]];
        }
        NSGridView *g = [NSGridView gridViewWithViews:grid]; g.columnSpacing = 14; g.rowSpacing = 8; [g columnAtIndex:0].width = NameWidth;
        for (NSInteger r = 0; r < g.numberOfRows; r++) [g rowAtIndex:r].yPlacement = NSGridCellPlacementTop;
        [views addObject:g];
    }
    NSArray *folders = nil;
    for (NSDictionary *row in self.rows) if ([row[@"Key"] isEqual:@"SharedFolders"] && [self.chosen[@"SharedFolders"] boolValue] && [row[@"New"] isKindOfClass:NSArray.class]) folders = row[@"New"];
    NSMutableArray *missing = [NSMutableArray array];
    for (NSDictionary *f in folders) {
        NSString *path = f[@"Path"], *new = self.replaced[path];
        if (!new && FolderExists(path)) continue;
        NSString *text = [NSString stringWithFormat:new ? VIMLocalized(@"fw.backup.folder-replaced", @"“%@” now uses %@.") : VIMLocalized(@"fw.backup.folder-missing", @"“%@” is missing on this Mac (%@) and is left out."), f[@"Name"], new ?: path];
        NSButton *choose = [NSButton buttonWithTitle:VIMLocalized(@"fw.backup.choose-folder", @"Choose Folder…") target:self action:@selector(chooseFolder:)]; choose.tag = (NSInteger)missing.count;
        [missing addObject:path];
        NSStackView *line = [NSStackView stackViewWithViews:@[Text(text, 460, NO), choose]]; line.spacing = 12; [views addObject:line];
    }
    self.missing = missing;
    NSStackView *column = [NSStackView stackViewWithViews:views]; column.orientation = NSUserInterfaceLayoutOrientationVertical; column.alignment = NSLayoutAttributeLeading; column.spacing = 12;
    column.translatesAutoresizingMaskIntoConstraints = NO;
    NSPoint origin = self.scroll.contentView.bounds.origin; BOOL keep = self.scroll.documentView != nil;
    NSView *document = [VIMFWBackupDocument new]; [document addSubview:column];
    [NSLayoutConstraint activateConstraints:@[[column.leadingAnchor constraintEqualToAnchor:document.leadingAnchor constant:12], [column.topAnchor constraintEqualToAnchor:document.topAnchor constant:12]]];
    document.frame = NSMakeRect(0, 0, SheetWidth - 20, MAX(300, column.fittingSize.height + 24));
    self.scroll.documentView = document;
    if (keep) [document scrollPoint:origin];
}
- (void)rowChanged:(NSButton *)sender {
    NSString *key = self.rows[(NSUInteger)sender.tag][@"Key"]; self.chosen[key] = @(sender.state == NSControlStateValueOn);
    if ([key isEqual:@"SharedFolders"]) [self rebuild];
}
- (void)chooseFolder:(NSButton *)sender {
    NSString *path = self.missing[(NSUInteger)sender.tag];
    NSOpenPanel *o = [NSOpenPanel openPanel]; o.canChooseDirectories = YES; o.canChooseFiles = NO; o.canCreateDirectories = YES;
    [o beginSheetModalForWindow:self.sheet.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        self.replaced[path] = o.URL.path; [self rebuild];
    }];
}
- (BOOL)importFromWindow:(NSWindow *)window {
    BOOL app = self.contents[@"App"] && self.app.state == NSControlStateValueOn;
    NSMutableDictionary *changes = [NSMutableDictionary dictionary];
    for (NSDictionary *row in self.rows) if ([self.chosen[row[@"Key"]] boolValue]) changes[row[@"Key"]] = row[@"New"];
    NSDictionary *placed = VIMFWBackupPlaceFolders(changes, self.replaced, ^BOOL(NSString *path) { return FolderExists(path); });
    VIMMachine *target = self.target; NSDictionary *entry = self.entry; NSError *error = nil;
    if (placed.count && target) {
        NSString *source = [NSString stringWithFormat:VIMLocalized(@"fw.backup.source", @"Import from “%@”"), self.file.lastPathComponent];
        if (![VIMFWBackup applySettings:placed toMachine:target source:source error:&error]) { VIMPresentError(error, window); return NO; }
    }
    if (app) ApplyAppSettings(self.contents[@"App"]);
    if (placed.count && !target)
        dispatch_async(dispatch_get_main_queue(), ^{ [VIMNewMachineWindow showWithSettings:placed name:entry[@"Name"]]; });
    else if (app) {
        NSWindow *parent = window.sheetParent;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.backup.app-done", @"The app settings have been imported");
            a.informativeText = VIMLocalized(@"fw.backup.app-done-detail", @"Language and view apply after the next start of Fensterwerk."); VIMPresentAlert(a, parent, nil);
        });
    }
    return YES;
}
@end

#pragma mark - Befehle
@interface VIMFWBackupScope : NSObject
@property(weak) NSSavePanel *panel; @property NSArray<NSString *> *names;
@end
@implementation VIMFWBackupScope
- (void)changed:(NSPopUpButton *)sender { self.panel.nameFieldStringValue = self.names[(NSUInteger)sender.indexOfSelectedItem]; }
@end

@implementation VIMFWBackup
+ (void)saveMachine:(VIMMachine *)machine library:(NSArray<VIMMachine *> *)machines window:(NSWindow *)window {
    machines = Readable(machines); if (machine && ![machine.configuration[@"CPUCount"] integerValue]) machine = nil;
    NSSavePanel *panel = [NSSavePanel savePanel]; panel.title = VIMLocalized(@"fw.backup.save-title", @"Back up configuration");
    UTType *type = [UTType typeWithFilenameExtension:@"fensterwerk"]; if (type) panel.allowedContentTypes = @[type];
    NSPopUpButton *scope = [NSPopUpButton new]; NSMutableArray *names = [NSMutableArray array];
    if (machine) {
        [scope.menu addItem:[[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:VIMLocalized(@"fw.backup.scope-one", @"Only “%@”"), machine.name] action:nil keyEquivalent:@""]];
        [names addObject:[machine.name stringByAppendingPathExtension:@"fensterwerk"] ?: @"VM.fensterwerk"];
    }
    // Aus den Einstellungen einer VM heraus geht es nur um diese VM.
    BOOL offerAll = machines.count || !machine;
    if (offerAll) [scope.menu addItem:[[NSMenuItem alloc] initWithTitle:VIMLocalized(@"fw.backup.scope-all", @"All VMs and the app settings") action:nil keyEquivalent:@""]];
    if (offerAll) [names addObject:VIMLocalized(@"fw.backup.all-name", @"All VMs.fensterwerk")];
    panel.nameFieldStringValue = names.firstObject;
    VIMFWBackupScope *follow = [VIMFWBackupScope new]; follow.panel = panel; follow.names = names;
    scope.target = follow; scope.action = @selector(changed:);
    NSButton *identity = [NSButton checkboxWithTitle:VIMLocalized(@"fw.backup.with-identity", @"Include hardware identifiers (manufacturer, model, serial numbers, UUID, MAC address)") target:nil action:nil];
    NSGridView *grid = [NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:VIMLocalized(@"fw.backup.contents", @"Contents:")], scope], @[NSGridCell.emptyContentView, identity],
        @[NSGridCell.emptyContentView, Text(VIMLocalized(@"fw.backup.save-hint", @"The file holds settings only. The Windows disk, passwords and Claude’s permissions are not included."), 460, YES)]]];
    grid.columnSpacing = 12; grid.rowSpacing = 8; grid.rowAlignment = NSGridRowAlignmentFirstBaseline; [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    NSSize size = grid.fittingSize; NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width + 40, size.height + 24)];
    grid.translatesAutoresizingMaskIntoConstraints = NO; [accessory addSubview:grid];
    [NSLayoutConstraint activateConstraints:@[[grid.centerXAnchor constraintEqualToAnchor:accessory.centerXAnchor], [grid.centerYAnchor constraintEqualToAnchor:accessory.centerYAnchor]]];
    panel.accessoryView = accessory;
    void (^finish)(NSModalResponse) = ^(NSModalResponse r) {
        (void)follow; // Das Bedienelement haelt sein Ziel nicht fest.
        if (r != NSModalResponseOK) return;
        BOOL all = !machine || scope.indexOfSelectedItem == 1, with = identity.state == NSControlStateValueOn;
        NSMutableArray *entries = [NSMutableArray array];
        for (VIMMachine *m in all ? machines : @[machine]) [entries addObject:Entry(m, with)];
        NSError *error = nil; NSData *data = VIMFWBackupWrite(entries, all ? AppSettings() : nil, &error);
        // Eine Datei, die sich nicht wieder importieren laesst, waere keine Sicherung.
        if (data && !VIMFWBackupRead(data, Rules(), &error)) data = nil;
        if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:&error]) { VIMPresentError(error, window); return; }
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[panel.URL]];
    };
    if (window && !window.attachedSheet) [panel beginSheetModalForWindow:window completionHandler:finish];
    else finish([panel runModal]);
}
+ (void)chooseForMachine:(VIMMachine *)target library:(NSArray<VIMMachine *> *)machines window:(NSWindow *)window {
    if (window.attachedSheet) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel]; panel.canChooseDirectories = NO; panel.message = VIMLocalized(@"fw.backup.choose", @"Choose a saved configuration. You see every change before it is applied.");
    UTType *type = [UTType typeWithFilenameExtension:@"fensterwerk"]; if (type) panel.allowedContentTypes = @[type];
    void (^finish)(NSModalResponse) = ^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSURL *file = panel.URL;
        dispatch_async(dispatch_get_main_queue(), ^{ [self openFile:file target:target library:machines window:window]; });
    };
    if (window) [panel beginSheetModalForWindow:window completionHandler:finish]; else finish([panel runModal]);
}
+ (void)openFile:(NSURL *)file target:(VIMMachine *)target library:(NSArray<VIMMachine *> *)machines window:(NSWindow *)window {
    if (current || window.attachedSheet) { NSBeep(); return; }
    NSError *error = nil; NSData *data = ReadLimited(file, &error);
    NSDictionary *contents = data ? VIMFWBackupRead(data, Rules(), &error) : nil;
    if (!contents) { VIMPresentError(error, window); return; }
    if (!window) { VIMPresentError(VIMFWBackupError(VIMLocalized(@"fw.backup.no-window", @"Open the library and import the file from the File menu.")), nil); return; }
    NSMutableArray *all = [Readable(machines) mutableCopy];
    if (target && ![[all valueForKey:@"URL"] containsObject:target.URL]) [all insertObject:target atIndex:0];
    current = [VIMFWBackupImport new]; current.file = file; current.contents = contents; current.machines = all;
    [window makeKeyAndOrderFront:nil]; [current showOnWindow:window target:target];
}
+ (BOOL)applySettings:(NSDictionary *)settings toMachine:(VIMMachine *)machine source:(NSString *)source error:(NSError **)error {
    NSDictionary *now = machine.editableConfiguration; NSMutableDictionary *previous = [NSMutableDictionary dictionary];
    for (NSString *key in settings) previous[key] = VIMFWBackupValue(now, key);
    NSData *undo = VIMFWBackupWrite(@[@{@"Name": machine.name, @"Guest": machine.guest, @"Settings": previous}], nil, error);
    if (!undo) return NO;
    NSURL *file = UndoFile(machine); NSData *older = [NSData dataWithContentsOfURL:file];
    if (![undo writeToURL:file options:NSDataWritingAtomic error:error]) return NO;
    if ([machine replaceSettings:settings source:source error:error]) return YES;
    // Nichts wurde geaendert, also gilt weiter die Sicherung des letzten Imports.
    if (older) [older writeToURL:file options:NSDataWritingAtomic error:nil]; else [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    return NO;
}
+ (BOOL)canUndoForMachine:(VIMMachine *)machine { return [NSFileManager.defaultManager fileExistsAtPath:UndoFile(machine).path]; }
+ (BOOL)revertMachine:(VIMMachine *)machine error:(NSError **)error {
    NSData *data = ReadLimited(UndoFile(machine), error); if (!data) return NO;
    NSDictionary *entry = [VIMFWBackupRead(data, Rules(), error)[@"Machines"] firstObject]; if (!entry) return NO;
    if (![machine replaceSettings:entry[@"Settings"] source:VIMLocalized(@"fw.backup.undo-source", @"Import undone") error:error]) return NO;
    [NSFileManager.defaultManager removeItemAtURL:UndoFile(machine) error:nil]; return YES;
}
+ (void)undoForMachine:(VIMMachine *)machine window:(NSWindow *)window {
    NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.backup.undo-title", @"Undo the last import?");
    a.informativeText = VIMLocalized(@"fw.backup.undo-detail", @"The settings changed by the import get back the values they had before it. Other changes stay.");
    [a addButtonWithTitle:VIMLocalized(@"fw.backup.undo-button", @"Undo Import")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    VIMPresentAlert(a, window, ^(NSModalResponse r) {
        NSError *error = nil;
        if (r == NSAlertFirstButtonReturn && ![self revertMachine:machine error:&error]) VIMPresentError(error, window);
    });
}
@end
