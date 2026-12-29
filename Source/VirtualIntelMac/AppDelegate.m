#import "VIMFWProgramMode.h"
#import "VIMLocalization.h"
#import "VIMFWPortable.h"
#import "VIMFensterwerk.h"
#import "VIMFWBackup.h"
#import "VIMFWFullBackup.h"
#import "AppDelegate.h"
#import "VIMLibraryLocation.h"
#import "VIMLibraryViewController.h"
#import "VIMSession.h"
#import "VIMMachine.h"
#import "VIMInstallerWindow.h"
#import "VIMHostSupport.h"
#import "VIMNewMachineWindow.h"
#import "VIMAlerts.h"
#import "VIMMenuController.h"
#import "VIMMachineSettings.h"
#import "VIMDiagnostics.h"
#import "VIMDebugServer.h"
#import "VIMDiskMaintenance.h"
#import "VIMSnapshotManager.h"
#import "VIMUSBClient.h"
#import "VIMNetworkClient.h"
#include <sys/sysctl.h>
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>

@interface VIMSettingsPage : NSView
@end
@implementation VIMSettingsPage
- (void)drawRect:(NSRect)dirtyRect {[NSColor.windowBackgroundColor setFill];NSRectFill(dirtyRect);}
- (void)viewDidChangeEffectiveAppearance {[super viewDidChangeEffectiveAppearance];self.needsDisplay=YES;}
@end

// Preference pages have different content heights. Keep the toolbar and top
// edge stationary instead of leaving the shorter Advanced page in a large box.
@interface VIMSettingsTabs : NSTabViewController
- (void)fitSelectedPage;
@end
@implementation VIMSettingsTabs
- (void)fitSelectedPage {
    NSWindow *window=self.view.window;
    if(!window||self.selectedTabViewItemIndex<0)return;
    NSSize size=self.tabViewItems[self.selectedTabViewItemIndex].viewController.preferredContentSize;
    if(size.width<=0||size.height<=0)return;
    CGFloat top=NSMaxY(window.frame);
    [window setContentSize:size];
    NSRect frame=window.frame;frame.origin.y=top-NSHeight(frame);
    [window setFrame:frame display:YES];
}
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item {
    [super tabView:tabView didSelectTabViewItem:item];
    dispatch_async(dispatch_get_main_queue(),^{[self fitSelectedPage];});
}
@end

@interface AppDelegate ()

@property (strong) IBOutlet NSWindow *window;
@property (strong) VIMLibraryViewController *libraryController;
@property (strong) NSWindow *settingsWindow;
@property (strong) NSPopUpButton *libraryLocationPopup;
@property (strong) NSPopUpButton *languagePopup;
@property (strong) NSTextField *languageNote;
@property BOOL relaunchAfterQuit;
@property (strong) NSTimer *quitTimer;
@property BOOL quitConfirmationPending;
@property BOOL quitApproved;
@property VIMMenuController *menuController;
@end

// Empty means that the language follows macOS. A language chosen for this app
// in System Settings appears here as well, because both use one preference.
static NSString *VIMChosenLanguage(void) {
    NSArray *languages=[NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier][@"AppleLanguages"];
    NSString *first=[languages isKindOfClass:NSArray.class]?languages.firstObject:nil;
    if(![first isKindOfClass:NSString.class])return @"";
    return [first hasPrefix:@"de"]?@"de":@"en";
}

@implementation AppDelegate

- (BOOL)applicationShouldSaveSecureApplicationState:(NSApplication *)application {return NO;}
- (BOOL)applicationShouldRestoreSecureApplicationState:(NSApplication *)application {return NO;}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    // Let AppKit resolve the compiled Icon Composer asset, including the
    // system's appearance-specific rendition, instead of overriding the Dock.
    NSArray *arguments=NSProcessInfo.processInfo.arguments;
    NSUInteger usbProbe=[arguments indexOfObject:@"--usb-interface-policy"];
    if(usbProbe!=NSNotFound&&usbProbe+4<arguments.count) {
        // Development harness uses the real signed app/XPC authorization path,
        // without starting a VM or opening a second emulator-control connection.
        NSMutableArray *numbers=[NSMutableArray new];BOOL valid=YES;
        for(NSUInteger index=usbProbe+1;index<usbProbe+4;index++) {
            const char *text=[arguments[index] UTF8String];char *end=NULL;errno=0;
            unsigned long long value=strtoull(text,&end,0);
            if(errno||!text[0]||text[0]=='-'||!end||*end||!value||value>(index==usbProbe+1?UINT32_MAX:UINT16_MAX))valid=NO;
            [numbers addObject:@(value)];
        }
        NSString *output=arguments[usbProbe+4];
        if(valid&&output.isAbsolutePath) {
            VIMUSBClient *client=[VIMUSBClient new];
            NSDictionary *identity=@{@"LocationID":numbers[0],@"VendorID":numbers[1],@"ProductID":numbers[2]};
            [client checkStorageInterface:identity inUserSession:![arguments containsObject:@"--usb-system-context"] completion:^(NSDictionary *result,NSError *error){
                // Retain the XPC owner until the one bounded request completes.
                (void)client;
                NSDictionary *response=error?@{@"Error":error.localizedDescription}:result;
                NSData *data=[NSJSONSerialization dataWithJSONObject:response options:NSJSONWritingPrettyPrinted error:NULL];
                if(data)[data writeToFile:output options:NSDataWritingAtomic error:NULL];
            }];
        }
    }
    if([arguments containsObject:@"--usb-helper-authorize-stdin"])
        [VIMUSBClient authorizeUsingTerminalWithCompletion:^(NSError *error){NSLog(@"USB helper authorization: %@",error.localizedDescription?:@"ready");}];
    if([arguments containsObject:@"--network-helper-authorize-stdin"])
        [VIMNetworkClient authorizeUsingTerminalWithCompletion:^(NSError *error){NSLog(@"Network helper authorization: %@",error.localizedDescription?:@"ready");}];
    NSUInteger helperCheck=[arguments indexOfObject:@"--check-privileged-helpers"];
    if(helperCheck!=NSNotFound&&helperCheck+1<arguments.count&&[arguments[helperCheck+1] isAbsolutePath]) {
        // Finite development check through the production clients: no USB
        // capture or guest required, and the temporary host-only network closes.
        NSString *output=arguments[helperCheck+1];NSMutableDictionary *results=[NSMutableDictionary new];
        VIMUSBClient *usb=[VIMUSBClient new];VIMNetworkClient *network=[VIMNetworkClient new];
        void (^record)(NSString *,NSError *)=^(NSString *kind,NSError *error){
            results[kind]=error?@{@"Ready":@NO,@"Error":error.localizedDescription}:@{@"Ready":@YES};
            if(results.count==2) {
                NSData *data=[NSJSONSerialization dataWithJSONObject:results options:NSJSONWritingPrettyPrinted error:NULL];
                [data writeToFile:output options:NSDataWritingAtomic error:NULL];
            }
        };
        [usb prepareWithCompletion:^(NSError *error){[usb stop];record(@"USB",error);}];
        [network startMode:@"host" bridge:@"" completion:^(NSError *error){[network stop];record(@"Network",error);}];
    }
    NSError *layoutError=nil;
    if(![VIMLibraryLocation prepareLayout:&layoutError]&&layoutError.code!=EBUSY)
        dispatch_async(dispatch_get_main_queue(),^{VIMPresentError(layoutError,self.window);});
    [VIMNewMachineWindow prewarmLibraryCapacity];
    [VIMDebugServer.sharedServer start];
    if (!self.window) self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 920, 560)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO;
    self.libraryController = [VIMLibraryViewController new];
    self.window.title = VIMLocalized(@"app.virtual-intel-mac-library", @"Fensterwerk Library");
    self.window.excludedFromWindowsMenu=YES;
    self.window.collectionBehavior=(self.window.collectionBehavior&~(NSWindowCollectionBehaviorFullScreenPrimary|NSWindowCollectionBehaviorFullScreenAuxiliary))|NSWindowCollectionBehaviorFullScreenNone;
    self.window.contentViewController = self.libraryController;
    [self.window setContentSize:NSMakeSize(540, 378)];
    [self.window center];
    NSMenuItem *format=VIMMenuItem(NSApp.mainMenu, @"vim.format");
    if(format)[NSApp.mainMenu removeItem:format];
    NSMenu *appMenu = NSApp.mainMenu.itemArray.firstObject.submenu;
    for(NSMenuItem *item in appMenu.itemArray)if(item.action==@selector(orderFrontStandardAboutPanel:)) {
        item.target=self;item.action=@selector(showAbout:);
    }
    for(NSMenuItem *item in appMenu.itemArray.copy)
        if([item.keyEquivalent isEqual:@","])[appMenu removeItem:item];
    NSMenuItem *settings=[[NSMenuItem alloc] initWithTitle:VIMLocalized(@"app.settings", @"Settings…") action:@selector(showSettings:) keyEquivalent:@","];
    settings.target=self;[appMenu insertItem:settings atIndex:MIN(2,appMenu.numberOfItems)];
    NSMenu *help = [[NSMenu alloc] initWithTitle:VIMLocalized(@"app.help", @"Help")];
    [help addItemWithTitle:VIMLocalized(@"app.manual", @"Manual") action:@selector(showManual:) keyEquivalent:@"?"].target = self;
    [help addItemWithTitle:VIMLocalized(@"app.export-diagnostics", @"Export Diagnostics…") action:@selector(exportDiagnostics:) keyEquivalent:@""].target = self;
    [help addItemWithTitle:VIMLocalized(@"app.report-an-issue", @"Report an Issue…") action:@selector(reportIssue:) keyEquivalent:@""].target = self;
    NSMenuItem *helpItem = nil;
    for (NSMenuItem *item in NSApp.mainMenu.itemArray) if (item.submenu == NSApp.helpMenu) helpItem = item;
    if (!helpItem) { helpItem = [NSMenuItem new]; [NSApp.mainMenu addItem:helpItem]; }
    helpItem.submenu = help; NSApp.helpMenu = help;
    self.menuController=[[VIMMenuController alloc] initWithLibrary:self.libraryController];
    // UI iteration can coexist with a separate app instance finishing media.
    // Relaunch opens the library, never an unsolicited creation assistant.
    // Saved downloads remain resumable when the user explicitly opens setup.
    if([arguments containsObject:@"--new-mac"])[VIMNewMachineWindow showWithInstaller:nil guest:nil];
    NSUInteger newGuestConfiguration=[arguments indexOfObject:@"--configure-new-guest"];
    if(newGuestConfiguration!=NSNotFound&&newGuestConfiguration+1<arguments.count)
        [VIMNewMachineWindow showConfigurationForGuest:arguments[newGuestConfiguration+1]];
    NSUInteger creationCapture=[arguments indexOfObject:@"--creation-capture"];
    if(creationCapture!=NSNotFound&&creationCapture+1<arguments.count&&[arguments[creationCapture+1] isAbsolutePath]) {
        NSString *path=arguments[creationCapture+1];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
            for(NSWindow *window in NSApp.windows)if([window.windowController isKindOfClass:VIMNewMachineWindow.class]) {
                NSView *view=window.contentView;[view layoutSubtreeIfNeeded];
                NSBitmapImageRep *image=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
                [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
                [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];break;
            }
        });
    }
    // Unattended acceptance: the same Create as the configuration step. The
    // password comes from the environment, never the argument list.
    NSUInteger newGuestCreation=[arguments indexOfObject:@"--create-new-guest"];
    if(newGuestCreation!=NSNotFound&&newGuestCreation+1<arguments.count)
        [VIMNewMachineWindow createGuest:arguments[newGuestCreation+1]
                  automaticSetupPassword:NSProcessInfo.processInfo.environment[@"VIM_DEVELOPMENT_GUEST_PASSWORD"]];
    NSUInteger installerDownload=[arguments indexOfObject:@"--download-installer"];
    if(installerDownload!=NSNotFound&&installerDownload+1<arguments.count)
        [VIMNewMachineWindow downloadInstallerForGuest:arguments[installerDownload+1]];
    if([arguments containsObject:@"--show-settings"]) {
        [self showSettings:nil];
        NSUInteger tab=[arguments indexOfObject:@"--settings-tab"];
        if(tab!=NSNotFound&&tab+1<arguments.count&&[arguments[tab+1] isEqual:@"Advanced"])
            [(NSTabViewController *)self.settingsWindow.contentViewController setSelectedTabViewItemIndex:1];
        NSUInteger capture=[arguments indexOfObject:@"--settings-capture"];
        if(capture!=NSNotFound&&capture+1<arguments.count&&[arguments[capture+1] isAbsolutePath]) {
            NSString *path=arguments[capture+1];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
                NSView *view=self.settingsWindow.contentView;[view layoutSubtreeIfNeeded];
                NSBitmapImageRep *image=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
                [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
                [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
            });
        }
    }
    if([arguments containsObject:@"--about"])[self showAbout:nil];
    for(NSUInteger openIndex=1;openIndex<arguments.count;openIndex++) {
        BOOL prepare=[arguments[openIndex] isEqual:@"--prepare-vm"];
        BOOL install=[arguments[openIndex] isEqual:@"--install-vm"];
        BOOL repair=[arguments[openIndex] isEqual:@"--repair-vm"];
        BOOL show=[arguments[openIndex] isEqual:@"--show-vm"];
        BOOL configure=[arguments[openIndex] isEqual:@"--configure-vm"];
        if(!show&&!configure&&!prepare&&!install&&!repair&&![arguments[openIndex] isEqual:@"--open-vm"])continue;
        NSError *error=nil;
        VIMMachine *machine=openIndex+1<arguments.count?[VIMMachine loadURL:[NSURL fileURLWithPath:arguments[openIndex+1]] error:&error]:nil;
        if(machine) {
            // Explicit harness option uses the same persistent settings path as
            // Configure. It is not a second emulator/network implementation.
            NSUInteger network=[arguments indexOfObject:@"--network-mode"];
            if(network!=NSNotFound) {
                NSString *mode=network+1<arguments.count?arguments[network+1]:@"";
                if(![@[@"shared",@"host",@"bridged"] containsObject:mode]) {
                    VIMPresentError([NSError errorWithDomain:@"VirtualIntelMac.Arguments" code:64 userInfo:@{NSLocalizedDescriptionKey:@"--network-mode requires shared, host, or bridged."}],nil);continue;
                }
                NSMutableDictionary *settings=[@{@"NetworkMode":mode,@"NetworkConnected":@YES} mutableCopy];
                NSUInteger bridge=[arguments indexOfObject:@"--bridge-interface"];
                if(bridge!=NSNotFound&&bridge+1<arguments.count)settings[@"BridgeInterface"]=arguments[bridge+1];
                if(![machine saveSettings:settings error:&error]){VIMPresentError(error,nil);continue;}
            }
            NSUInteger renderer=[arguments indexOfObject:@"--opengl-renderer"];
            if(renderer!=NSNotFound) {
                NSString *value=renderer+1<arguments.count?arguments[renderer+1]:@"";
                if(![machine.guest isEqual:@"mojave"]||![@[@"passthrough",@"apple"] containsObject:value]) {
                    VIMPresentError([NSError errorWithDomain:@"VirtualIntelMac.Arguments" code:64 userInfo:@{NSLocalizedDescriptionKey:@"--opengl-renderer requires a Mojave Mac and passthrough or apple."}],nil);continue;
                }
                if(![machine saveSettings:@{@"PassthroughOpenGLEnabled":@([value isEqual:@"passthrough"])} error:&error]) {
                    VIMPresentError(error,nil);continue;
                }
            }
            if(configure) {
                [VIMMachineSettings showForMachine:machine window:nil completion:nil];
                NSUInteger paneIndex=[arguments indexOfObject:@"--configuration-pane"];
                NSString *pane=paneIndex!=NSNotFound&&paneIndex+1<arguments.count?arguments[paneIndex+1]:nil;
                if(pane)[VIMMachineSettings showForMachine:machine page:pane window:nil];
                if([arguments containsObject:@"--configuration-cycle-check"])
                    [VIMMachineSettings checkPaneCyclingForMachine:machine completion:^(BOOL passed){NSLog(@"Configuration pane cycling: %@ (21 transitions, outgoing table layout and sidebar elasticity)",passed?@"PASS":@"FAIL");}];
                NSUInteger pagesIndex=[arguments indexOfObject:@"--configuration-pages"];
                if(pagesIndex!=NSNotFound&&pagesIndex+1<arguments.count&&[arguments[pagesIndex+1] isAbsolutePath])
                    [VIMMachineSettings capturePagesForMachine:machine toDirectory:[NSURL fileURLWithPath:arguments[pagesIndex+1] isDirectory:YES] completion:^(NSError *failure){
                        NSLog(@"Settings pages: %@",failure.localizedDescription?:@"captured");[NSApp terminate:nil];
                    }];
                NSUInteger captureIndex=[arguments indexOfObject:@"--configuration-capture"];
                if(captureIndex!=NSNotFound&&captureIndex+1<arguments.count&&[arguments[captureIndex+1] isAbsolutePath]) {
                    NSURL *destination=[NSURL fileURLWithPath:arguments[captureIndex+1]];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
                        NSError *failure=nil;if(![VIMMachineSettings captureForMachine:machine toURL:destination error:&failure]&&failure)VIMPresentError(failure,NSApp.mainWindow);
                    });
                }
            } else if(show) {
                [VIMSession showMachineWindow:machine];
                NSUInteger toolbarCheck=[arguments indexOfObject:@"--toolbar-inspect"];
                if(toolbarCheck!=NSNotFound&&toolbarCheck+1<arguments.count&&[arguments[toolbarCheck+1] isAbsolutePath]) {
                    NSString *output=arguments[toolbarCheck+1];
                    dispatch_async(dispatch_get_main_queue(),^{
                        NSDictionary *result=[VIMSession inspectToolbarForMachine:machine];
                        [[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:NULL]
                            writeToFile:output options:NSDataWritingAtomic error:NULL];
                    });
                }
            }
            else if(!(repair?[VIMSession repairMachine:machine error:&error]:(install?[VIMSession installMachine:machine error:&error]:(prepare?[VIMSession prepareMachine:machine error:&error]:[VIMSession openMachine:machine error:&error]))))VIMPresentError(error,nil);
        }
        else if(error) VIMPresentError(error,nil);
        else VIMPresentError([NSError errorWithDomain:@"VirtualIntelMac.Arguments" code:64
            userInfo:@{NSLocalizedDescriptionKey:@"--configure-vm/--show-vm/--open-vm/--prepare-vm/--install-vm requires a Mac package path."}],nil);
        openIndex++;
    }
    if(![arguments containsObject:@"--open-vm"]&&![arguments containsObject:@"--show-vm"]&&
       ![arguments containsObject:@"--configure-vm"]&&![arguments containsObject:@"--install-vm"]&&
       ![arguments containsObject:@"--prepare-vm"]&&![arguments containsObject:@"--repair-vm"]) {
        NSString *autoOpen=[NSUserDefaults.standardUserDefaults stringForKey:@"VIMAutoOpenMachine"]?:NSBundle.mainBundle.infoDictionary[@"VIMAutoOpenMachine"];
        if([autoOpen isKindOfClass:NSString.class]&&autoOpen.length) {
            NSURL *url=autoOpen.isAbsolutePath?[NSURL fileURLWithPath:autoOpen]:[VIMLibraryLocation.machinesURL URLByAppendingPathComponent:autoOpen];
            NSError *autoErr=nil;
            VIMMachine *m=[VIMMachine loadURL:url error:&autoErr];
            if(m)[VIMSession openMachine:m error:&autoErr];
            if(autoErr)VIMPresentError(autoErr,nil);
        }
    }
    int translated=0;size_t translatedSize=sizeof(translated);
    if(sysctlbyname("sysctl.proc_translated",&translated,&translatedSize,NULL,0)==0&&translated) {
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.turn-off-rosetta-for-virtual-intel-mac", @"Turn off Rosetta for Fensterwerk");
        alert.informativeText=VIMLocalized(@"app.virtual-intel-mac-needs-to-run-natively-on-this-apple", @"Fensterwerk needs to run natively on this Apple silicon Mac. Quit the app, select it in Finder, and choose File → Get Info. Turn off “Open using Rosetta”, then open the app again.");
        [alert addButtonWithTitle:VIMLocalized(@"app.show-in-finder", @"Show in Finder")];[alert addButtonWithTitle:VIMLocalized(@"app.not-now", @"Not Now")];
        VIMPresentAlert(alert,NSApp.mainWindow,^(NSModalResponse response){if(response==NSAlertFirstButtonReturn)[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[NSBundle.mainBundle.bundleURL]];});
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    if([VIMDiskMaintenance hasActiveOperation]||[VIMSnapshotManager hasActiveOperation])return NSTerminateCancel;
    if(self.quitConfirmationPending)return NSTerminateCancel;
    if(VIMNewMachineWindow.isCreating||VIMFWImport.active) {
        self.quitApproved=NO;
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.a-mac-is-being-created", @"A VM is being created");
        alert.informativeText=VIMLocalized(@"app.wait-for-the-new-disk-to-finish-being-created-before", @"Wait for the new disk to finish being created before quitting. Your existing VMs are unchanged.");
        [alert addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")];VIMPresentAlert(alert,nil,nil);return NSTerminateCancel;
    }
    if(VIMSession.hasRunningMachines&&!self.quitApproved) {
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.shut-down-your-macs-and-quit", @"Shut down your VMs and quit?");
        alert.informativeText=[NSString stringWithFormat:VIMLocalized(@"app.running-save-your-work-in-each-virtual-mac-before-shutting", @"Running: %@\n\nSave your work in each VM before shutting down. Force Stop stops immediately without letting macOS finish."),[[VIMSession runningMachineNames] componentsJoinedByString:@", "]];
        [alert addButtonWithTitle:VIMLocalized(@"app.shut-down-and-quit", @"Shut Down and Quit")];[alert addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];[alert addButtonWithTitle:VIMLocalized(@"app.force-stop-and-quit", @"Force Stop and Quit")];
        self.quitConfirmationPending=YES;
        VIMPresentAlert(alert,nil,^(NSModalResponse response){
            self.quitConfirmationPending=NO;
            if(response==NSAlertFirstButtonReturn)[self waitForShutdown];
            else if(response==NSAlertThirdButtonReturn){self.quitApproved=YES;[NSApp terminate:nil];}
            else {[self.quitTimer invalidate];self.quitTimer=nil;}
        });return NSTerminateCancel;
    }
    self.quitApproved=NO;
    [self.quitTimer invalidate];self.quitTimer=nil;
    if([VIMNewMachineWindow stopForTermination:^{
        [VIMSession stopAll];[NSApp replyToApplicationShouldTerminate:YES];
    }])return NSTerminateLater;
    [VIMSession stopAll];return NSTerminateNow;
}
- (void)waitForShutdown {
    [self.quitTimer invalidate];[VIMSession requestShutdownAll];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:60];
    __weak typeof(self) weakSelf=self;
    self.quitTimer=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){
        if(!VIMSession.hasRunningMachines){[timer invalidate];weakSelf.quitTimer=nil;[NSApp terminate:nil];return;}
        if(deadline.timeIntervalSinceNow>0)return;
        [timer invalidate];weakSelf.quitTimer=nil;
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.your-virtual-mac-is-still-shutting-down", @"Your VM is still shutting down");
        alert.informativeText=VIMLocalized(@"app.the-app-will-stay-open-so-you-can-check-the", @"The app will stay open so you can check the VM’s window. If guest tools are unavailable, choose Shut Down from its Apple menu. Use Force Stop only if it is unresponsive.");
        [alert addButtonWithTitle:VIMLocalized(@"app.keep-app-open", @"Keep App Open")];VIMPresentAlert(alert,nil,nil);
    }];
    [NSRunLoop.mainRunLoop addTimer:self.quitTimer forMode:NSRunLoopCommonModes];
}

- (void)showInstallers:(id)sender { [VIMNewMachineWindow showWithInstaller:nil guest:nil]; }
- (void)newMac:(id)sender { [VIMNewMachineWindow showWithInstaller:nil guest:nil]; }
- (void)showLibrary:(id)sender { [self.libraryController showLibrary]; }
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)URLs {
    for(NSURL *URL in URLs) {
        NSError *error=nil;
        NSString *ext=URL.isFileURL?URL.pathExtension.lowercaseString:@"";
        if([@[@"iso",@"wim",@"esd"] containsObject:ext]) {
            [VIMNewMachineWindow showWithInstaller:URL guest:nil];
            continue;
        }
        if([ext isEqual:@"fensterwerk"]) {
            [self.libraryController showLibrary];
            [self openConfiguration:URL attempts:10];
            continue;
        }
        if([ext isEqual:VIMFWArchiveExtension]) {
            [self.libraryController showLibrary];
            [VIMFWFullBackup restoreFile:URL window:self.libraryController.view.window];
            continue;
        }
        if([ext isEqual:VIMFWProgramLaunchExtension]) {
            [self openProgram:URL attempts:10];
            continue;
        }
        if(!URL.isFileURL||!VIMIsPackageExtension(ext)) {
            error=[NSError errorWithDomain:@"VirtualIntelMac.Documents" code:1 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"app.choose-a-vm-file", @"Choose a VM (.fewe or .vintelmac).")}];
        } else {
            [self.libraryController registerPackageURL:URL];
            VIMMachine *machine=[VIMMachine loadURL:URL error:&error];
            if(machine)[VIMSession showMachineWindow:machine];
        }
        if(error)VIMPresentError(error,nil);
    }
    [self.libraryController reloadLibrary];
}
// A file can also launch the app. Wait for the first library scan, because the
// import offers the VMs in it.
- (void)openConfiguration:(NSURL *)URL attempts:(NSUInteger)attempts {
    if(!self.libraryController.machines.count&&attempts) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.3*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[self openConfiguration:URL attempts:attempts-1];});
        return;
    }
    [VIMFWBackup openFile:URL target:nil library:self.libraryController.machines window:self.libraryController.view.window];
}
// A Windows program saved as a Mac app names its VM and the program.
- (void)openProgram:(NSURL *)URL attempts:(NSUInteger)attempts {
    NSNumber *size=nil;[URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSData *data=size&&size.unsignedLongLongValue<65536?[NSData dataWithContentsOfURL:URL]:nil;
    NSDictionary *start=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    if(![start isKindOfClass:NSDictionary.class])start=nil;
    NSString *identifier=start[@"Machine"],*program=start[@"Program"];
    VIMMachine *machine=nil;NSError *error=nil;
    if([identifier isKindOfClass:NSString.class]&&identifier.length&&[program isKindOfClass:NSString.class]&&program.length)
        for(VIMMachine *candidate in self.libraryController.machines)if([candidate.configuration[@"Identifier"] isEqual:identifier]){machine=candidate;break;}
    if(!machine&&attempts) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.3*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[self openProgram:URL attempts:attempts-1];});
        return;
    }
    if(!machine)error=[NSError errorWithDomain:@"VirtualIntelMac.Documents" code:2 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"fw.programs.vm-missing", @"The VM of this program is not in the library.")}];
    else [VIMSession openProgram:program machine:machine error:&error];
    if(error)VIMPresentError(error,nil);
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    if (!visible) {
        for (NSWindow *window in sender.windows)
            if (window.isMiniaturized) return YES;
        [self.libraryController showLibrary];
    }
    return YES;
}
- (void)chooseLibraryFolder:(id)sender {
    [VIMLibraryLocation chooseFromWindow:self.settingsWindow?:self.window completion:^(BOOL changed) {
        if (changed) {
            self.window.representedURL = VIMLibraryLocation.currentURL;
            [self.libraryController reloadLibrary];
        }
        [self refreshLibraryLocationPopup];
    }];
}
- (void)refreshLibraryLocationPopup {
    NSPopUpButton *popup=self.libraryLocationPopup;[popup removeAllItems];
    [popup addItemWithTitle:VIMLocalized(@"app.folders", @"Folders:")];popup.lastItem.enabled=NO;
    NSString *folderPath=VIMLibraryLocation.rootURL.path;
    [popup addItemWithTitle:folderPath];popup.lastItem.tag=0;
    NSImage *folderIcon=VIMLibraryLocation.folderIcon;
    folderIcon.size=NSMakeSize(16,16);popup.lastItem.image=folderIcon;
    [popup.menu addItem:NSMenuItem.separatorItem];
    if(![VIMLibraryLocation.rootURL.URLByResolvingSymlinksInPath.path isEqual:VIMLibraryLocation.defaultURL.URLByResolvingSymlinksInPath.path]) {
        [popup addItemWithTitle:VIMLocalized(@"app.default", @"Default")];popup.lastItem.tag=2;
        NSImage *defaultIcon=[NSWorkspace.sharedWorkspace iconForFile:VIMLibraryLocation.defaultURL.path].copy;
        defaultIcon.size=NSMakeSize(16,16);popup.lastItem.image=defaultIcon;
    }
    [popup addItemWithTitle:VIMLocalized(@"app.other", @"Other…")];popup.lastItem.tag=1;[popup selectItemAtIndex:1];
}
- (void)libraryLocationChanged:(NSPopUpButton *)sender {
    if(sender.selectedItem.tag==2) {
        NSError *error=nil;NSURL *URL=VIMLibraryLocation.defaultURL;
        if([NSFileManager.defaultManager createDirectoryAtURL:URL withIntermediateDirectories:YES attributes:nil error:&error]&&[VIMLibraryLocation setURL:URL error:&error]) {
            self.window.representedURL=URL;[self.libraryController reloadLibrary];
        }else VIMPresentError(error,self.settingsWindow);
        [self refreshLibraryLocationPopup];return;
    }
    BOOL choose=sender.selectedItem.tag==1;[sender selectItemAtIndex:1];
    if(choose)[self chooseLibraryFolder:sender];
}
- (void)showSettings:(id)sender {
    if(!self.settingsWindow) {
        self.settingsWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,330)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.settingsWindow.releasedWhenClosed=NO;self.settingsWindow.title=VIMLocalized(@"app.settings-2", @"Settings");
        self.settingsWindow.collectionBehavior=NSWindowCollectionBehaviorFullScreenNone;
        VIMSettingsTabs *tabs=[VIMSettingsTabs new];tabs.tabStyle=NSTabViewControllerTabStyleToolbar;
        NSViewController *general=[NSViewController new];general.view=[[VIMSettingsPage alloc] initWithFrame:NSMakeRect(0,0,640,330)];
        self.libraryLocationPopup=[NSPopUpButton new];self.libraryLocationPopup.target=self;
        self.libraryLocationPopup.action=@selector(libraryLocationChanged:);self.libraryLocationPopup.autoenablesItems=NO;
        self.libraryLocationPopup.accessibilityLabel=VIMLocalized(@"app.virtual-macs-folder", @"Fensterwerk folder");
        [self.libraryLocationPopup.widthAnchor constraintEqualToConstant:400].active=YES;
        self.libraryLocationPopup.cell.lineBreakMode=NSLineBreakByTruncatingMiddle;[self refreshLibraryLocationPopup];
        NSButton *showLibrary=[NSButton buttonWithTitle:VIMLocalized(@"app.show-in-finder", @"Show in Finder") target:self action:@selector(revealLibrary:)];
        NSTextField *explanation=[NSTextField wrappingLabelWithString:VIMLocalized(@"app.changing-libraries-does-not-move-existing-macs-setups-already-in", @"Changing libraries does not move existing VMs. Setups already in progress keep their original location.")];explanation.textColor=NSColor.secondaryLabelColor;
        NSButton *downloads=[NSButton buttonWithTitle:VIMLocalized(@"app.show-downloads-in-finder", @"Show Downloads in Finder") target:self action:@selector(revealDownloads:)];
        NSStackView *libraryActions=[NSStackView stackViewWithViews:@[showLibrary,downloads]];libraryActions.spacing=12;
        NSButton *diagnostics=[NSButton buttonWithTitle:VIMLocalized(@"app.export-diagnostics", @"Export Diagnostics…") target:self action:@selector(exportDiagnostics:)];
        NSStackView *library=[NSStackView stackViewWithViews:@[self.libraryLocationPopup,libraryActions,explanation]];library.orientation=NSUserInterfaceLayoutOrientationVertical;library.alignment=NSLayoutAttributeLeading;library.spacing=8;
        self.languagePopup=[NSPopUpButton new];self.languagePopup.target=self;self.languagePopup.action=@selector(languageChanged:);
        self.languagePopup.accessibilityLabel=VIMLocalized(@"app.language", @"Language");
        [self.languagePopup.widthAnchor constraintEqualToConstant:220].active=YES;
        // Each language is listed by its own name, so it can be found again
        // after choosing one that the user cannot read.
        for(NSArray<NSString *> *choice in @[@[@"",VIMLocalized(@"app.language-system", @"Same as macOS")],@[@"de",@"Deutsch"],@[@"en",@"English"]]) {
            [self.languagePopup addItemWithTitle:choice[1]];self.languagePopup.lastItem.representedObject=choice[0];
        }
        self.languageNote=[NSTextField wrappingLabelWithString:VIMLocalized(@"app.language-after-restart", @"Applies the next time Fensterwerk is opened.")];self.languageNote.textColor=NSColor.secondaryLabelColor;
        NSStackView *language=[NSStackView stackViewWithViews:@[self.languagePopup,self.languageNote]];language.orientation=NSUserInterfaceLayoutOrientationVertical;language.alignment=NSLayoutAttributeLeading;language.spacing=8;
        NSGridView *grid=[NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:VIMLocalized(@"app.language-label", @"Language:")],language],@[[NSTextField labelWithString:VIMLocalized(@"app.virtual-macs-folder-2", @"Fensterwerk folder:")],library],@[[NSTextField labelWithString:VIMLocalized(@"app.support", @"Support:")],diagnostics]]];
        grid.columnSpacing=14;grid.rowSpacing=24;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;[grid columnAtIndex:0].width=150;[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;
        for(NSInteger row=0;row<2;row++)[grid rowAtIndex:row].yPlacement=NSGridCellPlacementTop;
        [grid rowAtIndex:2].yPlacement=NSGridCellPlacementCenter;
        grid.translatesAutoresizingMaskIntoConstraints=NO;[general.view addSubview:grid];
        [NSLayoutConstraint activateConstraints:@[[grid.leadingAnchor constraintEqualToAnchor:general.view.leadingAnchor constant:24],[grid.trailingAnchor constraintEqualToAnchor:general.view.trailingAnchor constant:-24],[grid.topAnchor constraintEqualToAnchor:general.view.topAnchor constant:28],
            [grid.bottomAnchor constraintEqualToAnchor:general.view.bottomAnchor constant:-22],
            [general.view.widthAnchor constraintEqualToConstant:640],[library.widthAnchor constraintEqualToConstant:400]]];
        NSTabViewItem *item=[NSTabViewItem tabViewItemWithViewController:general];item.label=VIMLocalized(@"app.general", @"General");
        item.image=[NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:VIMLocalized(@"app.general", @"General")];
        [tabs addTabViewItem:item];
        NSViewController *advanced=[NSViewController new];advanced.view=[[VIMSettingsPage alloc] initWithFrame:NSMakeRect(0,0,640,330)];
        NSButton *keep=[NSButton checkboxWithTitle:VIMLocalized(@"app.keep-downloaded-files-and-installers", @"Keep downloaded files and installers") target:self action:@selector(changeInstallerRetention:)];
        keep.state=[NSUserDefaults.standardUserDefaults boolForKey:@"VIMKeepInstallers"]?NSControlStateValueOn:NSControlStateValueOff;
        NSButton *guestInstaller=[NSButton checkboxWithTitle:VIMLocalized(@"appdelegate.use-slower-guest-side-installation-for-troubleshooting", @"Use slower guest-side installation for troubleshooting") target:self action:@selector(changeGuestInstaller:)];
        guestInstaller.state=[NSUserDefaults.standardUserDefaults boolForKey:@"VIMUseGuestInstaller"]?NSControlStateValueOn:NSControlStateValueOff;
        NSStackView *options=[NSStackView stackViewWithViews:@[keep,guestInstaller]];options.orientation=NSUserInterfaceLayoutOrientationVertical;options.alignment=NSLayoutAttributeLeading;options.spacing=16;options.translatesAutoresizingMaskIntoConstraints=NO;[advanced.view addSubview:options];
        [NSLayoutConstraint activateConstraints:@[[options.leadingAnchor constraintEqualToAnchor:advanced.view.leadingAnchor constant:32],[options.trailingAnchor constraintEqualToAnchor:advanced.view.trailingAnchor constant:-32],[options.topAnchor constraintEqualToAnchor:advanced.view.topAnchor constant:28],[options.bottomAnchor constraintEqualToAnchor:advanced.view.bottomAnchor constant:-24],[advanced.view.widthAnchor constraintEqualToConstant:640]]];
        NSTabViewItem *advancedItem=[NSTabViewItem tabViewItemWithViewController:advanced];advancedItem.label=VIMLocalized(@"app.advanced", @"Advanced");advancedItem.image=[NSImage imageWithSystemSymbolName:@"gearshape.2" accessibilityDescription:VIMLocalized(@"app.advanced", @"Advanced")];[tabs addTabViewItem:advancedItem];
        self.settingsWindow.contentViewController=tabs;
        [general.view layoutSubtreeIfNeeded];
        NSSize fitting=NSMakeSize(640,ceil(general.view.fittingSize.height));
        general.preferredContentSize=fitting;tabs.preferredContentSize=fitting;
        advanced.preferredContentSize=NSMakeSize(640,ceil(options.fittingSize.height)+52);
        [self.settingsWindow setContentSize:fitting];[self.settingsWindow center];
    }
    [self refreshLibraryLocationPopup];
    [self.languagePopup selectItemAtIndex:MAX(0,[self.languagePopup indexOfItemWithRepresentedObject:VIMChosenLanguage()])];
    [self.settingsWindow makeKeyAndOrderFront:nil];
}
- (void)languageChanged:(NSPopUpButton *)sender {
    NSString *language=sender.selectedItem.representedObject;
    if([language isEqual:VIMChosenLanguage()])return;
    // This is the preference that System Settings > Language & Region writes
    // for a single app. Foundation reads it before the first string lookup.
    if(language.length)[NSUserDefaults.standardUserDefaults setObject:@[language] forKey:@"AppleLanguages"];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppleLanguages"];
    if(VIMSession.hasRunningMachines||VIMNewMachineWindow.isCreating||VIMFWImport.active||[VIMDiskMaintenance hasActiveOperation])return;
    NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.language-restart", @"Restart Fensterwerk now?");
    alert.informativeText=VIMLocalized(@"app.language-restart-detail", @"The new language applies after a restart.");
    [alert addButtonWithTitle:VIMLocalized(@"app.restart-now", @"Restart Now")];[alert addButtonWithTitle:VIMLocalized(@"app.later", @"Later")];
    VIMPresentAlert(alert,self.settingsWindow,^(NSModalResponse response){
        if(response!=NSAlertFirstButtonReturn)return;
        dispatch_async(dispatch_get_main_queue(),^{
            self.relaunchAfterQuit=YES;[NSApp terminate:nil];
            // terminate: returns only when quitting was cancelled.
            self.relaunchAfterQuit=NO;
        });
    });
}
- (void)changeInstallerRetention:(NSButton *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state==NSControlStateValueOn forKey:@"VIMKeepInstallers"];
}
- (void)changeGuestInstaller:(NSButton *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state==NSControlStateValueOn forKey:@"VIMUseGuestInstaller"];
}
- (void)exportDiagnostics:(id)sender {[VIMDiagnostics exportFromWindow:self.settingsWindow.visible?self.settingsWindow:NSApp.mainWindow?:self.window];}
- (void)showAbout:(id)sender {
    // What belongs to the projects Fensterwerk is built on stands below "Licenses". The MIT License requires its notice to stay.
    NSArray *people=@[@[@"nfzerox",@"https://github.com/nfzerox"],@[@"AotianNeo",@"https://github.com/AotianNeo"],@[@"Sam Henri Gold",@"https://github.com/samhenrigold"],
        @[@"Damon Lu",@"https://github.com/WhatDamon"],@[@"Ely Wright",@"https://github.com/KiwiOnGit"],@[@"Nihaal Sharma",@"https://github.com/neon443"],
        @[@"UrkiMimi",@"https://github.com/UrkiMimi"],@[@"Zach Bennoui",@"https://github.com/ZachB100"],@[@"いえなが",@"https://github.com/ienaga045"]];
    // Two literals, so scripts/pjlabs/umbenennen.py leaves the name of the original project alone.
    NSString *origin=@"Chimera" @"VM",*project=@"https://github.com/pjlabsdev/Fensterwerk";
    NSURL *folder=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Lizenzen" isDirectory:YES];
    NSString *licence=[NSString stringWithContentsOfURL:[folder URLByAppendingPathComponent:@"LICENSE"] encoding:NSUTF8StringEncoding error:NULL];
    NSMutableAttributedString *credits=[NSMutableAttributedString new];
    void (^add)(NSString *,CGFloat,NSFontWeight,NSTextAlignment,NSURL *)=^(NSString *text,CGFloat size,NSFontWeight weight,NSTextAlignment alignment,NSURL *link) {
        NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.alignment=alignment;paragraph.paragraphSpacing=5;
        NSMutableDictionary *style=[@{NSFontAttributeName:[NSFont systemFontOfSize:size weight:weight],NSForegroundColorAttributeName:NSColor.labelColor,NSParagraphStyleAttributeName:paragraph} mutableCopy];
        if(link)style[NSLinkAttributeName]=link;
        [credits appendAttributedString:[[NSAttributedString alloc] initWithString:[text stringByAppendingString:@"\n"] attributes:style]];
    };
    add(VIMLocalized(@"about.made-by", @"An app by PJ Labs"),12,NSFontWeightRegular,NSTextAlignmentCenter,nil);
    add(VIMLocalized(@"app.project-on-github", @"Project on GitHub"),12,NSFontWeightRegular,NSTextAlignmentCenter,[NSURL URLWithString:project]);
    add([@"\n" stringByAppendingString:VIMLocalized(@"about.licenses", @"Licenses")],12,NSFontWeightSemibold,NSTextAlignmentLeft,nil);
    NSUInteger start=credits.length;
    add([NSString stringWithFormat:VIMLocalized(@"about.origin", @"Fensterwerk is built on %@ by AotianNeo and %@ by nfzerox (MIT License). GPU acceleration and original app interface by nfzerox, Hybrid Hypervisor by Sam Henri Gold. With contributions by %@."),
        origin,@"Virtual Intel Mac",[[[people subarrayWithRange:NSMakeRange(3,people.count-3)] valueForKey:@"firstObject"] componentsJoinedByString:@", "]],11,NSFontWeightRegular,NSTextAlignmentLeft,nil);
    for(NSArray *person in people) {
        NSRange range=[credits.string rangeOfString:person[0] options:0 range:NSMakeRange(start,credits.length-start)];
        if(range.location!=NSNotFound)[credits addAttribute:NSLinkAttributeName value:[NSURL URLWithString:person[1]] range:range];
    }
    add(VIMLocalized(@"about.qemu", @"QEMU is licensed under the GNU General Public License, version 2. Its source code is part of the project on GitHub. The LZMA SDK is in the public domain."),11,NSFontWeightRegular,NSTextAlignmentLeft,nil);
    if([folder checkResourceIsReachableAndReturnError:NULL])add(VIMLocalized(@"about.show-licenses", @"Show All License Texts in Finder"),11,NSFontWeightRegular,NSTextAlignmentLeft,folder);
    if(licence.length)add([@"\n" stringByAppendingString:licence],10,NSFontWeightRegular,NSTextAlignmentLeft,nil);
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionApplicationName:VIMLocalized(@"app.name", @"Fensterwerk"),NSAboutPanelOptionCredits:credits,@"Copyright":@"© 2026 PJ Labs"}];
}
- (void)revealLibrary:(id)sender {[NSWorkspace.sharedWorkspace openURL:VIMLibraryLocation.rootURL];}
- (void)revealDownloads:(id)sender {
    NSURL *URL=VIMLibraryLocation.downloadsURL;
    if(![NSFileManager.defaultManager fileExistsAtPath:URL.path]) {
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"app.no-downloads-yet", @"No downloads yet");alert.informativeText=VIMLocalized(@"app.downloads-will-appear-here-when-you-create-a-mac", @"Downloads will appear here when you create a VM.");VIMPresentAlert(alert,self.settingsWindow,nil);return;
    }
    [NSWorkspace.sharedWorkspace openURL:URL];
}
- (void)showManual:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/pjlabsdev/Fensterwerk#readme"]];
}
- (void)reportIssue:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/pjlabsdev/Fensterwerk/issues?q=is%3Aissue"]];
}


- (void)applicationWillTerminate:(NSNotification *)aNotification {
    if(self.relaunchAfterQuit) {
        // Wait for this process to exit; two copies must not share a library.
        NSTask *task=[NSTask new];task.executableURL=[NSURL fileURLWithPath:@"/bin/sh"];
        task.arguments=@[@"-c",@"while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$2\"",@"relaunch",
            [NSString stringWithFormat:@"%d",NSProcessInfo.processInfo.processIdentifier],NSBundle.mainBundle.bundlePath];
        [task launchAndReturnError:NULL];
    }
    [VIMDebugServer.sharedServer stop];
    [self.quitTimer invalidate];[NSNotificationCenter.defaultCenter removeObserver:self];
}


- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    return YES;
}


@end
