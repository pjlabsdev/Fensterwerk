#import "VIMLocalization.h"
#import "VIMMenuController.h"
#import "VIMLibraryViewController.h"
#import "VIMMachine.h"
#import "VIMSession.h"
#import "AppDelegate.h"
#import "VIMSymbolImages.h"
#import "VIMToolbarAppearance.h"
#import "VIMFensterwerk.h"
#import "VIMFWAdmission.h"
#import "VIMFWBackup.h"
#import "VIMFWFullBackup.h"
#import "VIMSnapshotWindow.h"

@interface VIMMenuController ()
@property VIMLibraryViewController *library;
@property NSMenu *fileMenu;
@property NSMenu *viewMenu;
@property NSMenuItem *editItem;
@property NSMenu *hostEditMenu;
@property NSMenu *guestEditMenu;
@property NSMenuItem *actionsItem;
@property NSMenuItem *devicesItem;
@property BOOL guestContext;
@property VIMFWPane *exporter;
@end
// The cross-built nib keeps plain English titles. Look them up by title, so
// that both the Xcode build and the cross build show translated menus.
static void VIMLocalizeMenu(NSMenu *menu) {
    NSBundle *bundle=NSBundle.mainBundle;
    if(menu.title.length)menu.title=[bundle localizedStringForKey:menu.title value:menu.title table:@"MainMenu"];
    for(NSMenuItem *item in menu.itemArray) {
        if(!item.separatorItem&&item.title.length)item.title=[bundle localizedStringForKey:item.title value:item.title table:@"MainMenu"];
        if(item.submenu)VIMLocalizeMenu(item.submenu);
    }
}
static void VIMShowMenuImage(NSMenuItem *item,NSImage *image) {
    item.image=image;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if(@available(macOS 27.0,*))item.preferredImageVisibility=NSMenuItemImageVisibilityVisible;
#endif
}
@implementation VIMMenuController
- (instancetype)initWithLibrary:(VIMLibraryViewController *)library {
    if((self=[super init])) {
        self.library=library;
        NSMenu *main=NSApp.mainMenu;VIMLocalizeMenu(main);
        NSMenuItem *legacy=VIMMenuItem(main, @"vim.mac");if(legacy)[main removeItem:legacy];
        self.fileMenu=VIMMenuItem(main, @"vim.file").submenu;
        self.fileMenu.autoenablesItems=YES;
        // Do not inherit the document-template menu's Print/Recent sections.
        self.fileMenu.minimumWidth=0;
        self.editItem=VIMMenuItem(main, @"vim.edit");self.hostEditMenu=self.editItem.submenu;
        self.guestEditMenu=[[NSMenu alloc] initWithTitle:VIMLocalized(@"menu.edit", @"Edit")];
        NSArray *editTitles=@[VIMLocalized(@"menu.undo", @"Undo"),VIMLocalized(@"menu.cut", @"Cut"),VIMLocalized(@"menu.copy", @"Copy"),VIMLocalized(@"menu.paste", @"Paste"),VIMLocalized(@"menu.select-all", @"Select All")],*editActions=@[@"undo:",@"cut:",@"copy:",@"paste:",@"selectAll:"],*editKeys=@[@"z",@"x",@"c",@"v",@"a"];
        for(NSUInteger i=0;i<editTitles.count;i++){if(i==1)[self.guestEditMenu addItem:NSMenuItem.separatorItem];[self.guestEditMenu addItemWithTitle:editTitles[i] action:NSSelectorFromString(editActions[i]) keyEquivalent:editKeys[i]];}
        self.guestEditMenu.delegate=self;self.hostEditMenu.delegate=self;
        NSMenuItem *view=VIMMenuItem(main, @"vim.view");
        if(!view){view=[[NSMenuItem alloc] initWithTitle:VIMLocalized(@"library.view", @"View") action:nil keyEquivalent:@""];[main insertItem:view atIndex:MIN(3,main.numberOfItems)];}
        view.identifier=@"vim.view";self.viewMenu=[[NSMenu alloc] initWithTitle:VIMLocalized(@"library.view", @"View")];view.submenu=self.viewMenu;
        self.fileMenu.delegate=self;self.viewMenu.delegate=self;
        self.actionsItem=[[NSMenuItem alloc] initWithTitle:VIMLocalized(@"menu.actions", @"VM") action:nil keyEquivalent:@""];self.actionsItem.submenu=[[NSMenu alloc] initWithTitle:VIMLocalized(@"menu.actions", @"VM")];self.actionsItem.submenu.delegate=self;
        self.devicesItem=[[NSMenuItem alloc] initWithTitle:VIMLocalized(@"menu.devices", @"Devices") action:nil keyEquivalent:@""];self.devicesItem.submenu=[[NSMenu alloc] initWithTitle:VIMLocalized(@"menu.devices", @"Devices")];self.devicesItem.submenu.delegate=self;
        self.actionsItem.identifier=@"vim.actions";self.devicesItem.identifier=@"vim.devices";
        NSInteger index=[main indexOfItem:view]+1;[main insertItem:self.actionsItem atIndex:index];[main insertItem:self.devicesItem atIndex:index+1];
        NSMenu *windows=NSApp.windowsMenu?:VIMMenuItem(main, @"vim.window").submenu;
        if(windows){[windows addItem:NSMenuItem.separatorItem];[windows addItemWithTitle:VIMLocalized(@"menu.library", @"Library") action:@selector(showLibrary:) keyEquivalent:@""].target=NSApp.delegate;}
        for(NSString *name in @[NSWindowDidBecomeKeyNotification,NSWindowDidResignKeyNotification,NSWindowWillCloseNotification,@"VIMLibraryChanged",@"VIMLibrarySelectionChanged"])
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(contextChanged:) name:name object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(machineSettingsChanged:) name:VIMMachineSettingsChanged object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(machineSettingsChanged:) name:VIMSharingStateInvalidated object:nil];
        [self refresh];
    }return self;
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
- (NSWindow *)activeWindow {
    NSWindow *window=NSApp.keyWindow;while(window.isSheet)window=window.sheetParent;
    // A real key panel (About, Help search, etc.) is not a guest context. Only
    // use the main window when menu tracking temporarily leaves no key window.
    // Rebuilding remains deferred out of tracking in contextChanged: below.
    return window?:NSApp.mainWindow;
}
- (VIMSession *)session {id controller=self.activeWindow.windowController;return [controller isKindOfClass:VIMSession.class]?controller:nil;}
- (void)machineSettingsChanged:(NSNotification *)note {
    // Keep the current submenu intact, including during menu tracking.
    NSDictionary *changes=note.userInfo[@"Changes"];
    if(!changes[@"AutoFitEnabled"]&&!changes[@"RetinaEnabled"]&&!changes[@"AutoDisplayScalingEnabled"])return;
    NSMenu *resolution=VIMMenuItem(self.viewMenu,@"vim.resolution").submenu;
    for(NSMenuItem *item in resolution.itemArray) {
        VIMSession *session=item.target;
        if(![session isKindOfClass:VIMSession.class]||![session.machineIdentifier isEqual:note.userInfo[@"Identifier"]])continue;
        if(item.action==@selector(toggleWindowsAutoFit:)&&changes[@"AutoFitEnabled"])
            item.state=[changes[@"AutoFitEnabled"] boolValue]?NSControlStateValueOn:NSControlStateValueOff;
        if((item.action==@selector(toggleWindowsRetinaMode:)&&changes[@"RetinaEnabled"])||
           (item.action==@selector(toggleWindowsAutoDisplayScaling:)&&(changes[@"RetinaEnabled"]||changes[@"AutoDisplayScalingEnabled"])))
            item.enabled=[session validateMenuItem:item];
    }
}
- (void)contextChanged:(NSNotification *)note {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh) object:nil];
    // Menu tracking runs a nested run loop. A main-queue block can run inside
    // it and replace the very submenu AppKit is laying out. Wait for normal UI
    // dispatch before rebuilding any menu hierarchy.
    [self performSelector:@selector(refresh) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
}
- (NSMenuItem *)add:(NSString *)title action:(SEL)action key:(NSString *)key to:(NSMenu *)menu target:(id)target {
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:key];item.target=target;return item;
}
// The VM that commands apply to: the one in front, or the library's selection.
- (VIMMachine *)machine {
    VIMSession *session=self.session;if(session)return session.currentMachine;
    if(self.activeWindow!=self.library.view.window)return nil;
    VIMMachine *selected=self.library.selectedMachine;
    return selected.configuration[@"Identifier"]?selected:nil;
}
- (void)refresh {
    VIMSession *session=self.session;BOOL guest=session!=nil;self.guestContext=guest;
    NSMenu *edit=guest?self.guestEditMenu:self.hostEditMenu;
    if(self.editItem.submenu!=edit)self.editItem.submenu=edit;
    // Every menu keeps its items across library, creation and guest windows.
    // A command that does not apply is dimmed and holds no session target.
    self.actionsItem.hidden=self.devicesItem.hidden=NO;
    [self buildGuestMenus:session];
    [self buildFileMenu:session];
    [self buildViewMenu:session];
}
- (void)buildFileMenu:(VIMSession *)session {
    NSMenu *file=self.fileMenu;[file removeAllItems];
    // Inside a VM these shortcuts belong to its programs.
    [self add:VIMLocalized(@"menu.new-virtual-intel-mac", @"New VM…") action:@selector(newMac:) key:session?@"":@"n" to:file target:NSApp.delegate];
    [self add:VIMLocalized(@"menu.open-virtual-intel-mac", @"Open VM…") action:@selector(openVM:) key:session?@"":@"o" to:file target:self];
    [self add:VIMLocalized(@"menu.import-windows-disk", @"Import Windows Disk…") action:@selector(importWindowsDisk:) key:@"" to:file target:self];
    [file addItem:NSMenuItem.separatorItem];
    [self add:VIMLocalized(@"fw.pane.export", @"Export VM…") action:@selector(exportVM:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"fw.convert.menu", @"Convert to .fewe…") action:@selector(convertVM:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"menu.snapshots", @"Snapshots…") action:@selector(showSnapshots:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"fw.archive.menu-save", @"Back Up Whole VM…") action:@selector(saveFullBackup:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"fw.archive.menu-restore", @"Restore VM…") action:@selector(restoreFullBackup:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"fw.backup.save", @"Back Up Configuration…") action:@selector(saveConfiguration:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"fw.backup.import", @"Import Configuration…") action:@selector(importConfiguration:) key:@"" to:file target:self];
    [file addItem:NSMenuItem.separatorItem];
    [self add:VIMLocalized(@"library.delete", @"Delete…") action:@selector(deleteVM:) key:@"" to:file target:self];
    [self add:VIMLocalized(@"menu.close-window", @"Close Window") action:@selector(performClose:) key:@"w" to:file target:nil];
}
- (void)buildViewMenu:(VIMSession *)session {
    NSMenu *view=self.viewMenu;[view removeAllItems];view.autoenablesItems=NO;
    NSMenuItem *full=[self add:session&&(self.activeWindow.styleMask&NSWindowStyleMaskFullScreen)?VIMLocalized(@"menu.exit-full-screen", @"Exit Full Screen"):VIMLocalized(@"menu.enter-full-screen", @"Enter Full Screen") action:@selector(toggleFullScreen:) key:@"f" to:view target:session?self.activeWindow:nil];
    full.keyEquivalentModifierMask=NSEventModifierFlagControl|NSEventModifierFlagCommand;full.enabled=session!=nil&&!session.showsProgramWindows;
    NSMenuItem *programs=[self add:VIMLocalized(@"menu.programs-only", @"Windows Programs Only") action:@selector(toggleProgramWindows:) key:@"" to:view target:session];
    programs.enabled=session.supportsProgramWindows;programs.state=session.showsProgramWindows?NSControlStateValueOn:NSControlStateValueOff;
    NSMenuItem *open=[view addItemWithTitle:VIMLocalized(@"fw.programs.open", @"Open Program") action:nil keyEquivalent:@""];
    open.submenu=session.programMenu;open.enabled=open.submenu!=nil;
    NSMenuItem *detach=[view addItemWithTitle:VIMLocalized(@"menu.detach-window", @"Detach Window") action:nil keyEquivalent:@""];
    detach.submenu=session.detachMenu;detach.enabled=detach.submenu!=nil;
    [view addItem:NSMenuItem.separatorItem];
    NSMenuItem *resolution=[view addItemWithTitle:VIMLocalized(@"ui.resolution", @"Resolution") action:nil keyEquivalent:@""];
    resolution.identifier=@"vim.resolution";resolution.submenu=[NSMenu new];resolution.enabled=session!=nil;
    if(session.isWindowsGuest) {
        NSMenuItem *autofit=[self add:VIMLocalized(@"menu.auto-fit-window", @"Auto-Fit Window Resolution") action:@selector(toggleWindowsAutoFit:) key:@"" to:resolution.submenu target:session];
        autofit.state=session.dynamicResolutionEnabled?NSControlStateValueOn:NSControlStateValueOff;
        NSMenuItem *retinaItem=[self add:VIMLocalized(@"menu.use-full-resolution-for-retina", @"Use Full Resolution for Retina Display") action:@selector(toggleWindowsRetinaMode:) key:@"" to:resolution.submenu target:session];
        retinaItem.state=session.windowsRetinaEnabled?NSControlStateValueOn:NSControlStateValueOff;
        if(session.windowsSupportsDisplayScaling) {
            NSMenuItem *dpiItem=[self add:VIMLocalized(@"menu.auto-adjust-windows-ui-size", @"Automatically Adjust Windows UI Size") action:@selector(toggleWindowsAutoDisplayScaling:) key:@"" to:resolution.submenu target:session];
            dpiItem.state=session.windowsAutoDisplayScalingEnabled?NSControlStateValueOn:NSControlStateValueOff;
            dpiItem.enabled=session.windowsRetinaEnabled;
        }
    } else if(session)for(NSUInteger i=0;i<3;i++) {
        if(i==1&&!session.supportsRetinaDisplay)continue;
        NSMenuItem *item=[self add:@[VIMLocalized(@"settings.more-space", @"More Space"),VIMLocalized(@"settings.best-for-retina-display", @"Best for Retina display"),VIMLocalized(@"ui.scaled", @"Scaled")][i] action:@selector(changeRetinaMode:) key:@"" to:resolution.submenu target:session];item.tag=i;item.state=[session.displayMode isEqual:@[@"space",@"retina",@"scaled"][i]]?NSControlStateValueOn:NSControlStateValueOff;
    }
    NSMenuItem *filter=[view addItemWithTitle:VIMLocalized(@"menu.scaling-filter", @"Scaling Filter") action:nil keyEquivalent:@""];filter.submenu=[NSMenu new];filter.enabled=session!=nil;
    if(session)for(NSString *value in @[@"nearest",@"linear"]) {
        NSMenuItem *item=[self add:[value isEqual:@"nearest"]?VIMLocalized(@"settings.nearest-neighbor", @"Nearest Neighbor"):VIMLocalized(@"ui.linear", @"Linear") action:@selector(changeDisplayScalingFilter:) key:@"" to:filter.submenu target:session];
        item.representedObject=value;item.state=[session.displayScalingFilter isEqual:value]?NSControlStateValueOn:NSControlStateValueOff;
    }
    [view addItem:NSMenuItem.separatorItem];
    NSMenuItem *performance=[self add:VIMLocalized(@"session.performance-monitor", @"Performance Monitor") action:session?@selector(showPerformanceMonitor:):@selector(showSelectedPerformanceMonitor:) key:@"p" to:view target:session?:(id)self.library];
    performance.keyEquivalentModifierMask=NSEventModifierFlagOption|NSEventModifierFlagCommand;
    [self add:VIMLocalized(@"menu.take-screenshot", @"Take Screenshot…") action:@selector(takeScreenshot:) key:@"" to:view target:session].enabled=session!=nil;
    [view addItem:NSMenuItem.separatorItem];
    for(NSUInteger i=0;i<2;i++){NSMenuItem *item=[self add:i?VIMLocalized(@"menu.compact-view", @"Compact View"):VIMLocalized(@"menu.expanded-view", @"Expanded View") action:@selector(setDensity:) key:@"" to:view target:self];item.tag=i;item.state=self.library.compact==(i==1)?NSControlStateValueOn:NSControlStateValueOff;}
    NSMenuItem *arrange=[view addItemWithTitle:VIMLocalized(@"menu.arrange-by", @"Arrange By") action:nil keyEquivalent:@""];arrange.submenu=[[NSMenu alloc] initWithTitle:VIMLocalized(@"menu.arrange-by", @"Arrange By")];arrange.enabled=session==nil;
    NSArray *names=@[@"Name",@"Type",@"macOS Release",@"Date Last Opened",@"Date Created",@"Size",@"Tags",@"None"];
    NSArray *keys=@[@"1",@"2",@"7",@"3",@"4",@"5",@"6",@"0"];
    for(NSUInteger i=0;i<names.count;i++) {
        if(i==names.count-1)[arrange.submenu addItem:NSMenuItem.separatorItem];
        NSMenuItem *item=[self add:VIMLocalizedLabel(names[i]) action:@selector(arrange:) key:session?@"":keys[i] to:arrange.submenu target:self];
        item.keyEquivalentModifierMask=NSEventModifierFlagControl|NSEventModifierFlagCommand;item.representedObject=names[i];item.state=[self.library.arrangement isEqual:names[i]]?NSControlStateValueOn:NSControlStateValueOff;
    }
    [view addItem:NSMenuItem.separatorItem];
    NSMenuItem *compact=[self add:VIMLocalized(@"vimmenucontroller.compact-toolbar", @"Compact Toolbar") action:@selector(toggleCompactToolbar:) key:@"" to:view target:self];
    compact.state=VIMCompactToolbarEnabled()?NSControlStateValueOn:NSControlStateValueOff;
    NSMenuItem *toolbar=[self add:self.activeWindow.toolbar.visible?VIMLocalized(@"menu.hide-toolbar", @"Hide Toolbar"):VIMLocalized(@"menu.show-toolbar", @"Show Toolbar") action:@selector(toggleToolbarShown:) key:@"t" to:view target:self];
    toolbar.keyEquivalentModifierMask=NSEventModifierFlagOption|NSEventModifierFlagCommand;
    [self menuNeedsUpdate:view];
}
// These work on library contents and present their panels on its window.
- (void)openVM:(id)sender {[self.library showLibrary];[self.library openExistingMac:sender];}
- (void)importWindowsDisk:(id)sender {[self.library showLibrary];[self.library importWindowsDisk:sender];}
- (void)deleteVM:(id)sender {[self.library removeSelectedMachine:sender];}
// Without a library or VM window in front, the library takes the sheet.
- (NSWindow *)commandWindow {
    if(self.machine&&self.activeWindow)return self.activeWindow;
    [self.library showLibrary];return self.library.view.window;
}
- (void)saveConfiguration:(id)sender {[VIMFWBackup saveMachine:self.machine library:self.library.machines window:[self commandWindow]];}
- (void)importConfiguration:(id)sender {[VIMFWBackup chooseForMachine:self.machine library:self.library.machines window:[self commandWindow]];}
- (void)convertVM:(id)sender {if(self.machine)VIMFWOfferConversion(self.machine,[self commandWindow],nil);}
- (void)saveFullBackup:(id)sender {[VIMFWFullBackup saveMachine:self.machine window:[self commandWindow]];}
- (void)showSnapshots:(id)sender {if(self.machine)[VIMSnapshotWindow showForMachine:self.machine];}
- (void)restoreFullBackup:(id)sender {[VIMFWFullBackup chooseForWindow:[self commandWindow]];}
- (void)exportVM:(NSMenuItem *)sender {
    VIMMachine *machine=self.machine;if(!machine)return;
    self.exporter=[[VIMFWPane alloc] initWithWindow:self.activeWindow commit:^BOOL(NSDictionary *settings){return NO;} refresh:^{}];
    self.exporter.machine=machine;[self.exporter export:nil];
}
// Stopping a VM asks first, so its own window comes forward for the question.
- (void)controlSelectedVM:(NSMenuItem *)sender {
    VIMMachine *machine=self.machine;VIMSession *session=[VIMSession sessionForMachine:machine];
    if(!session)return;
    [VIMSession showMachineWindow:machine];
    [NSApp sendAction:NSSelectorFromString(sender.representedObject) to:session from:sender];
}
- (void)toggleCompactToolbar:(id)sender {
    [NSUserDefaults.standardUserDefaults setBool:!VIMCompactToolbarEnabled() forKey:@"VIMCompactToolbar"];
    for(NSWindow *window in NSApp.windows)if(VIMUsesUnifiedToolbar(window)) {
        // AppKit caches custom/group view metrics when inserting toolbar items.
        // Recreate them in the new style rather than retaining clipped frames.
        NSToolbar *toolbar=window.toolbar;
        NSArray *identifiers=[toolbar.items valueForKey:@"itemIdentifier"];
        while(toolbar.items.count)[toolbar removeItemAtIndex:toolbar.items.count-1];
        VIMApplyToolbarAppearance(window);
        for(NSUInteger i=0;i<identifiers.count;i++)[toolbar insertItemWithItemIdentifier:identifiers[i] atIndex:i];
        [window.contentView.superview layoutSubtreeIfNeeded];
    }
    [self contextChanged:nil];
}
- (void)toggleToolbarShown:(id)sender {
    [self.activeWindow toggleToolbarShown:sender];[self refresh];
}
- (void)buildGuestMenus:(VIMSession *)session {
    NSMenu *actions=self.actionsItem.submenu,*devices=self.devicesItem.submenu;[actions removeAllItems];[devices removeAllItems];
    // The library's selection offers the same commands as an open VM window.
    VIMMachine *selected=session?nil:self.machine;
    BOOL paused=session?session.isPaused:selected&&[VIMSession isPausedMachine:selected];
    actions.autoenablesItems=NO;devices.autoenablesItems=session!=nil;
    NSArray *commands=session?@[@"startAgain:",@"togglePause:",@"shutdown:",@"forceStop:",@"resetMachine:"]:
        @[@"startMachine:",@"togglePauseSelectedMachine:",@"shutdown:",@"forceStop:",@"resetMachine:"];
    NSArray *titles=@[VIMLocalized(@"library.start", @"Start"),paused?VIMLocalized(@"menu.resume", @"Resume"):VIMLocalized(@"menu.pause", @"Pause"),VIMLocalized(@"menu.shut-down", @"Shut Down"),VIMLocalized(@"menu.stop", @"Power Off…"),VIMLocalized(@"menu.reset", @"Reset…")];
    for(NSUInteger i=0;i<titles.count;i++) {
        if(i==1||i==3)[actions addItem:NSMenuItem.separatorItem];
        BOOL forwarded=!session&&i>1;
        NSMenuItem *item=[self add:titles[i] action:forwarded?@selector(controlSelectedVM:):NSSelectorFromString(commands[i]) key:i==1?@"p":@"" to:actions target:session?:forwarded?(id)self:(id)self.library];
        if(forwarded)item.representedObject=commands[i];
        if(i==1)item.keyEquivalentModifierMask=NSEventModifierFlagControl|NSEventModifierFlagCommand;
        VIMShowMenuImage(item,VIMCommandImage(i==1&&paused?@"resume":@[@"start",@"pause",@"shutdown",@"stop",@"reset"][i],titles[i]));
        item.enabled=session!=nil;
    }
    if(session.supportsFirmwareBootMenu) {
        NSString *fwTitle=session.supportsSeaBIOSBootMenu?
            VIMLocalized(@"menu.start-to-bios-boot-menu", @"Start to BIOS Boot Menu"):
            VIMLocalized(@"menu.start-to-uefi-firmware", @"Start to UEFI Firmware");
        NSMenuItem *fwItem=[self add:fwTitle action:@selector(bootToUEFIFirmware:) key:@"" to:actions target:session];
        VIMShowMenuImage(fwItem,VIMCommandImage(@"firmware",fwTitle));fwItem.enabled=YES;
    }
    if(session&&!session.isWindowsGuest) {
        [actions addItem:NSMenuItem.separatorItem];
        VIMShowMenuImage([self add:VIMLocalized(@"menu.download-apps", @"Download Apps…") action:@selector(downloadApps:) key:@"" to:actions target:session],VIMAppsSymbolImage());
    }
    if(session.isWindowsGuest) {
        [actions addItem:NSMenuItem.separatorItem];
        [actions addItemWithTitle:VIMLocalized(@"menu.recipes", @"Workflows") action:nil keyEquivalent:@""].submenu=[VIMFWRecipes menuForMachine:session.currentMachine];
    }
    [actions addItem:NSMenuItem.separatorItem];
    NSString *configureTitle=VIMLocalized(@"library.configure", @"Configure…");
    NSMenuItem *configure=[self add:configureTitle action:session?@selector(configureMachine:):@selector(machineSettings:) key:@"" to:actions target:session?:(id)self.library];
    VIMShowMenuImage(configure,VIMCommandImage(@"configure",configureTitle));
    [self menuNeedsUpdate:actions];
    for(NSString *name in @[@"Network",@"Sound Output",@"Microphone",@"CD/DVD",@"USB",@"Sharing",@"Keyboard"]) {
        NSMenuItem *item=[devices addItemWithTitle:VIMLocalizedLabel(name) action:nil keyEquivalent:@""];
        if(!session) {
            item.enabled=NO;item.submenu=[NSMenu new];item.submenu.autoenablesItems=NO;
            NSMenuItem *placeholder=[item.submenu addItemWithTitle:VIMLocalized(@"menu.no-virtual-mac-selected", @"No VM Selected") action:nil keyEquivalent:@""];placeholder.enabled=NO;
            continue;
        }
        if(![name isEqual:@"Sharing"]){item.submenu=[session deviceMenuForKind:name];continue;}
        item.submenu=[NSMenu new];[self add:VIMLocalized(@"menu.file-sharing", @"File Sharing…") action:@selector(showSharingSettings:) key:@"" to:item.submenu target:session];[self add:VIMLocalized(@"menu.remote-login", @"Remote Login…") action:@selector(showSSHSettings:) key:@"" to:item.submenu target:session];
    }
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    // Context changes rebuild the menus before tracking. Replacing every menu
    // while AppKit sizes a tracked submenu leaves stale blank section space.
    for(NSMenuItem *item in menu.itemArray)
        if(item.action&&!item.hasSubmenu&&[item.target respondsToSelector:@selector(validateMenuItem:)])
            item.enabled=[(id<NSMenuItemValidation>)item.target validateMenuItem:item];
}
- (void)menuWillOpen:(NSMenu *)menu {[self.session releaseGuestKeys];}
- (void)setDensity:(NSMenuItem *)sender {[self.library setDensityFromMenu:sender];[self contextChanged:nil];}
- (void)arrange:(NSMenuItem *)sender {[self.library arrangeFromMenu:sender];[self contextChanged:nil];}
// Ask the real owner of a forwarded command without changing the visible item.
- (NSMenuItem *)item:(NSMenuItem *)item forCommand:(NSString *)command {
    return [[NSMenuItem alloc] initWithTitle:item.title action:NSSelectorFromString(command) keyEquivalent:@""];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if(item.action==@selector(toggleCompactToolbar:)){item.state=VIMCompactToolbarEnabled()?NSControlStateValueOn:NSControlStateValueOff;return YES;}
    if(item.action==@selector(toggleToolbarShown:)){item.title=self.activeWindow.toolbar.visible?VIMLocalized(@"menu.hide-toolbar", @"Hide Toolbar"):VIMLocalized(@"menu.show-toolbar", @"Show Toolbar");return self.activeWindow.toolbar!=nil;}
    if(item.action==@selector(exportVM:)||item.action==@selector(saveFullBackup:))return self.machine&&![VIMSession isRunningMachine:self.machine];
    if(item.action==@selector(showSnapshots:))return self.machine!=nil;
    if(item.action==@selector(convertVM:)){item.hidden=self.machine&&!VIMFWCanConvert(self.machine);return self.machine&&![VIMSession isRunningMachine:self.machine];}
    if(item.action==@selector(deleteVM:))return self.activeWindow==self.library.view.window&&[self.library validateMenuItem:[self item:item forCommand:@"removeSelectedMachine:"]];
    if(item.action==@selector(controlSelectedVM:)) {
        VIMSession *session=self.machine?[VIMSession sessionForMachine:self.machine]:nil;
        return session&&[session validateMenuItem:[self item:item forCommand:item.representedObject]];
    }
    if(item.action==@selector(setDensity:)||item.action==@selector(arrange:))return self.activeWindow==self.library.view.window;
    return YES;
}
@end
