#import "VIMLocalization.h"
#import "VIMGuestFamilies.h"
#import "VIMMachineSettings.h"
#import "VIMSettingsIcon.h"
#import "VIMMachine.h"
#import "VIMMachineCollections.h"
#import "VIMCPUBackend.h"
#import "VIMGuestProductImage.h"
#import "VIMSession.h"
#import "VIMVMwareToolsController.h"
#import "VIMImageSlots.h"
#import "VIMNetworkDefaults.h"
#import "VIMSMBService.h"
#import "VIMHostAudio.h"
#import "VIMAlerts.h"
#import "VIMFensterwerk.h"
#import "VIMFWAdmission.h"
#import "VIMFWBackup.h"
#import "VIMFWFullBackup.h"
#import "VIMDiskMaintenance.h"
#import "VIMHostSupport.h"
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <math.h>
@import AVFoundation;

@interface VIMConfigurationDocument : NSView
@property BOOL drawsWindowBackground;
@end
@implementation VIMConfigurationDocument
- (BOOL)isFlipped {return YES;}
- (void)drawRect:(NSRect)rect {if(self.drawsWindowBackground){[NSColor.windowBackgroundColor setFill];NSRectFill(rect);}}
@end

@interface VIMStorageDistributionBar : NSView @end
@implementation VIMStorageDistributionBar
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;self.clipsToBounds=YES;
        self.layer.cornerRadius=4;self.layer.masksToBounds=YES;
    }return self;
}
@end

@interface VIMSharedFolderCardView : NSView @end
@implementation VIMSharedFolderCardView
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;
        self.layerContentsRedrawPolicy=NSViewLayerContentsRedrawOnSetNeedsDisplay;
    }return self;
}
- (BOOL)wantsUpdateLayer {return YES;}
- (void)updateLayer {
    self.layer.cornerRadius=6;
    self.layer.borderWidth=0.5;
    self.layer.borderColor=NSColor.separatorColor.CGColor;
    self.layer.backgroundColor=[NSColor.controlBackgroundColor colorWithAlphaComponent:0.35].CGColor;
}
@end

// Native popup rendering indents short and truncated image titles differently.
// Use ordinary image/label views for the closed title; the native popup keeps
// its bezel, arrow, complete menu, keyboard handling and selection/action.
@interface VIMOpticalImageLabel : NSStackView @end
@implementation VIMOpticalImageLabel
- (NSView *)hitTest:(NSPoint)point {return nil;}
@end
static void VIMSetOpticalImageTitle(NSPopUpButton *popup,NSImage *image,NSString *title) {
    NSPopUpButtonCell *cell=popup.cell;cell.usesItemFromMenu=NO;
    cell.menuItem=[[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    NSImageView *icon=[NSImageView imageViewWithImage:image];icon.imageScaling=NSImageScaleProportionallyDown;
    NSTextField *label=[NSTextField labelWithString:title];
    label.font=[NSFont systemFontOfSize:popup.font.pointSize weight:NSFontWeightRegular];label.textColor=NSColor.controlTextColor;
    label.lineBreakMode=NSLineBreakByTruncatingTail;label.usesSingleLineMode=YES;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    VIMOpticalImageLabel *content=[VIMOpticalImageLabel stackViewWithViews:@[icon,label]];
    content.spacing=6;content.alignment=NSLayoutAttributeCenterY;content.translatesAutoresizingMaskIntoConstraints=NO;
    for(NSView *view in @[icon,label,content])view.accessibilityElement=NO;
    popup.accessibilityLabel=title;popup.toolTip=title;[popup addSubview:content];
    [NSLayoutConstraint activateConstraints:@[[icon.widthAnchor constraintEqualToConstant:16],[icon.heightAnchor constraintEqualToConstant:16],
        [content.leadingAnchor constraintEqualToAnchor:popup.leadingAnchor constant:5],
        [content.trailingAnchor constraintEqualToAnchor:popup.trailingAnchor constant:-25],
        [content.centerYAnchor constraintEqualToAnchor:popup.centerYAnchor]]];
}

// Retained by the configuration controller until the native sheet is dismissed.
// Validation keeps the editor open rather than losing the user's input.
@interface VIMConfigurationSheet ()
@property(weak) NSButton *saveButton;
@end
@implementation VIMConfigurationSheet
- (instancetype)initWithTitle:(NSString *)title content:(NSView *)content {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,420,180) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    if((self=[super initWithWindow:window])) {
        window.title=title;window.releasedWhenClosed=NO;
        NSButton *cancel=[NSButton buttonWithTitle:VIMLocalized(@"common.cancel", @"Cancel") target:self action:@selector(cancel:)];cancel.keyEquivalent=@"\e";
        NSButton *save=[NSButton buttonWithTitle:VIMLocalized(@"common.ok", @"OK") target:self action:@selector(save:)];save.keyEquivalent=@"\r";self.saveButton=save;
        NSStackView *buttons=[NSStackView stackViewWithViews:@[cancel,save]];buttons.spacing=12;
        for(NSButton *button in @[cancel,save])[button.widthAnchor constraintGreaterThanOrEqualToConstant:80].active=YES;
        NSView *root=window.contentView;
        for(NSView *view in @[content,buttons]){view.translatesAutoresizingMaskIntoConstraints=NO;[root addSubview:view];}
        [NSLayoutConstraint activateConstraints:@[[content.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
            [content.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
            [content.topAnchor constraintEqualToAnchor:root.topAnchor constant:24],
            [buttons.topAnchor constraintEqualToAnchor:content.bottomAnchor constant:24],
            [buttons.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
            [buttons.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20]]];
        [window setContentSize:NSMakeSize(MAX(420,content.fittingSize.width+48),content.fittingSize.height+84)];
    }return self;
}
- (void)cancel:(id)sender {[self.window.sheetParent endSheet:self.window];}
- (void)save:(id)sender {if(!self.save||self.save(self.window))[self.window.sheetParent endSheet:self.window];}
@end

@interface VIMFixedSidebarClip : NSClipView
@end
@implementation VIMFixedSidebarClip
- (NSRect)constrainBoundsRect:(NSRect)proposed {
    NSRect bounds=[super constrainBoundsRect:proposed];bounds.origin=NSZeroPoint;return bounds;
}
@end
@interface VIMFixedSidebarScroll : NSScrollView
@end
@implementation VIMFixedSidebarScroll
- (void)scrollWheel:(NSEvent *)event {} // All pages fit; this is not scrollable content.
@end

// The settings window has one level of navigation. These tokens name its pages.
static NSArray<NSString *> *VIMSettingsPages(VIMMachine *machine) {
    NSMutableArray *pages=[@[@"General",@"System",@"Display",@"Storage",@"Network",@"Sound",@"Input",@"Sharing",@"Claude",@"Transfer"] mutableCopy];
    if(!machine.windowsGuest)[pages removeObject:@"Claude"];
    // Für Linux ARM gibt es noch keine Freigabe.
    if([machine.guest isEqual:@"linuxarm"])[pages removeObject:@"Sharing"];
    return pages;
}
// Menus, launch arguments and diagnostics name a device; find the page it is on.
static NSString *VIMSettingsPage(NSString *name) {
    return @{@"CPU & Memory":@"System",@"Battery":@"System",@"Graphics":@"Display",@"Hard Disk":@"Storage",@"CD/DVD":@"Storage",
        @"Mouse & Keyboard":@"Input",@"File Sharing":@"Sharing",@"Remote Login":@"Sharing",@"Clipboard":@"Sharing"}[name]?:name;
}
// Shared layout of every page: one caption column, one control width, one kind
// of hint. Pages describe their content and do not choose their own spacing.
static const CGFloat VIMSettingsWidth=780,VIMSettingsHeight=560,VIMSettingsCaption=130,VIMSettingsControl=330;

@interface VIMConfigurationWindow : NSWindowController <NSTableViewDelegate,NSTableViewDataSource,NSTextFieldDelegate,NSTextViewDelegate,NSWindowDelegate>
@property VIMMachine *machine;
@property NSDictionary *renderValues;
@property(copy) void (^completion)(void);
@property NSString *page;
@property NSView *body;
@property NSTextField *feedback;
@property NSMutableDictionary<NSString *,NSControl *> *fields;
@property BOOL invalidField;
@property VIMConfigurationSheet *editorSheet;
@property NSString *guestUsername;
@property NSSlider *memorySlider;
@property NSTextField *memoryValue;
@property NSTextView *descriptionEditor;
@property uint64_t diskBytes;
@property uint64_t otherBytes;
@property BOOL sizesReady;
@property NSTimer *descriptionTimer;
@property NSTableView *sidebar;
@property(nonatomic) VIMFWPane *actions;
@property NSWindow *maintenanceWindow;
@property VIMInstallationActivity *diskActivity;
@end

static NSTextField *VIMText(NSString *text,BOOL heading) {
    NSTextField *label=[NSTextField wrappingLabelWithString:text?:@""];label.selectable=NO;
    label.font=[NSFont systemFontOfSize:13 weight:heading?NSFontWeightSemibold:NSFontWeightRegular];
    label.textColor=heading?NSColor.labelColor:NSColor.secondaryLabelColor;return label;
}
static NSStackView *VIMColumn(NSArray<NSView *> *views) {
    NSStackView *stack=[NSStackView stackViewWithViews:views];stack.orientation=NSUserInterfaceLayoutOrientationVertical;
    stack.alignment=NSLayoutAttributeLeading;stack.spacing=16;return stack;
}
static NSImageView *VIMDiskSymbol(CGFloat size) {
    NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"internaldrive" accessibilityDescription:nil]];
    icon.symbolConfiguration=[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightRegular];
    icon.contentTintColor=NSColor.secondaryLabelColor;
    [icon.widthAnchor constraintEqualToConstant:size+8].active=YES;
    [icon.heightAnchor constraintEqualToConstant:size+8].active=YES;return icon;
}
static NSTextField *VIMHint(NSString *text) {
    NSTextField *label=VIMText(text,NO);label.font=[NSFont systemFontOfSize:11];
    [label.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;return label;
}
static NSTextField *VIMCaption(NSString *text) {return [NSTextField labelWithString:text];}
static NSTextField *VIMNextStartHint(void) {return VIMHint(VIMLocalized(@"settings.next-start", @"Applies from the next start."));}
static NSGridView *VIMForm(NSArray<NSArray<NSView *> *> *rows) {
    NSGridView *grid=[NSGridView gridViewWithViews:rows];grid.columnSpacing=12;grid.rowSpacing=12;
    [grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;return grid;
}
static NSStackView *VIMSection(NSString *title,NSArray<NSView *> *views) {
    NSMutableArray *all=[NSMutableArray array];
    if(title.length)[all addObject:VIMText(title,YES)];
    [all addObjectsFromArray:views];NSStackView *section=VIMColumn(all);section.spacing=12;return section;
}
static NSStackView *VIMPage(NSArray<NSView *> *sections) {NSStackView *page=VIMColumn(sections);page.spacing=28;return page;}
// Forms, sections and explanations fill the page, so that long texts wrap and
// every caption column starts at the same edge.
static void VIMFillPage(NSStackView *column) {
    for(NSView *view in column.arrangedSubviews) {
        BOOL section=[view isKindOfClass:NSStackView.class]&&((NSStackView *)view).orientation==NSUserInterfaceLayoutOrientationVertical;
        BOOL text=[view isKindOfClass:NSTextField.class]&&!((NSTextField *)view).editable;
        if(section||text||[view isKindOfClass:NSGridView.class]) {
            NSLayoutConstraint *width=[view.widthAnchor constraintEqualToAnchor:column.widthAnchor];width.priority=750;width.active=YES;
        }
        if(section)VIMFillPage((NSStackView *)view);
    }
}
static CGFloat VIMCaptionWidth(NSView *view) {
    CGFloat width=0;
    if([view isKindOfClass:NSGridView.class]&&((NSGridView *)view).numberOfColumns==2) {
        NSGridView *grid=(NSGridView *)view;
        for(NSInteger row=0;row<grid.numberOfRows;row++) {
            NSView *caption=[grid cellAtColumnIndex:0 rowIndex:row].contentView;
            if([caption isKindOfClass:NSTextField.class])width=MAX(width,ceil(caption.intrinsicContentSize.width));
        }
    }
    for(NSView *child in view.subviews)width=MAX(width,VIMCaptionWidth(child));
    return width;
}
static void VIMAlignFormBaselines(NSView *view,CGFloat captionWidth) {
    // Pop-up bezels extend beyond their alignment rects. Older AppKit
    // container defaults can clip that outset; keep clipping only on the
    // actual scrolling viewport, not on the grid/stack/control hierarchy.
    if(![view isKindOfClass:NSScrollView.class]&&![view isKindOfClass:NSClipView.class]&&
       ![view isKindOfClass:VIMStorageDistributionBar.class])view.clipsToBounds=NO;
    if([view isKindOfClass:NSGridView.class]) {
        NSGridView *grid=(NSGridView *)view;grid.rowAlignment=NSGridRowAlignmentFirstBaseline;
        if(grid.numberOfColumns==2) {
            for(NSInteger row=0;row<grid.numberOfRows;row++) {
                NSView *caption=[grid cellAtColumnIndex:0 rowIndex:row].contentView;
                if([caption isKindOfClass:NSTextField.class])((NSTextField *)caption).alignment=NSTextAlignmentRight;
            }
            [grid columnAtIndex:0].width=captionWidth;
            [grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
            if([grid columnAtIndex:1].xPlacement!=NSGridCellPlacementFill)[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;
        }
        for(NSInteger row=0;row<grid.numberOfRows;row++) {
            NSView *value=[grid cellAtColumnIndex:1 rowIndex:row].contentView;
            if([value isKindOfClass:NSStackView.class]||[value isKindOfClass:NSScrollView.class])
                [grid rowAtIndex:row].yPlacement=NSGridCellPlacementTop;
        }
    }
    for(NSView *child in view.subviews)VIMAlignFormBaselines(child,captionWidth);
}
static BOOL VIMConfigurationFormLayoutIsValid(NSView *view) {
    if([view isKindOfClass:NSGridView.class]) {
        NSGridView *grid=(NSGridView *)view;
        if(grid.numberOfColumns==2)for(NSInteger row=0;row<grid.numberOfRows;row++) {
            NSView *label=[grid cellAtColumnIndex:0 rowIndex:row].contentView;
            if([label isKindOfClass:NSTextField.class]&&
               (((NSTextField *)label).alignment!=NSTextAlignmentRight||[grid columnAtIndex:0].xPlacement!=NSGridCellPlacementTrailing))return NO;
        }
    }
    if([view isKindOfClass:NSPopUpButton.class]&&[view.identifier isEqual:@"CPUBackend"]) {
        NSPopUpButton *backend=(NSPopUpButton *)view;
        if(!backend.enabled)return NO;
#if !defined(__arm64__)
        if(backend.numberOfItems!=1||![backend.titleOfSelectedItem isEqual:@"Hypervisor"])return NO;
#endif
    }
    for(NSView *child in view.subviews)if(!VIMConfigurationFormLayoutIsValid(child))return NO;
    return YES;
}

@implementation VIMConfigurationWindow
- (instancetype)initWithMachine:(VIMMachine *)machine {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,VIMSettingsWidth,VIMSettingsHeight)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    if((self=[super initWithWindow:window])) {
        self.machine=machine;self.page=@"System";window.releasedWhenClosed=NO;window.delegate=self;window.windowController=self;
        window.backgroundColor=NSColor.windowBackgroundColor;
        window.autorecalculatesKeyViewLoop=YES;
        window.collectionBehavior=NSWindowCollectionBehaviorFullScreenNone;
        self.guestUsername=[NSUserDefaults.standardUserDefaults stringForKey:[@"VIMGuestUsername-" stringByAppendingString:machine.URL.path]]?:@"";
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sessionStateChanged:) name:@"VIMLibraryChanged" object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sessionStateChanged:) name:@"VIMNetworkChanged" object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(machineSettingsChanged:) name:VIMMachineSettingsChanged object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(machineSettingsChanged:) name:VIMSharingStateInvalidated object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(packageRelocated:) name:@"VIMMachineRelocated" object:nil];
        window.title=[NSString stringWithFormat:VIMLocalized(@"ui.configuration", @"“%@” Configuration"),machine.name];
        window.tabbingMode=NSWindowTabbingModeDisallowed;
        [self render];[window center];[self readStorageSizes];
    }return self;
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
- (BOOL)showsNetworkDetails {return [self.page isEqual:@"Sharing"];}
- (VIMFWPane *)actions {
    if(!_actions) {
        __weak typeof(self) weakSelf=self;
        _actions=[[VIMFWPane alloc] initWithWindow:self.window commit:^BOOL(NSDictionary *settings){
            BOOL ok=[weakSelf commitSettings:settings];
            dispatch_async(dispatch_get_main_queue(),^{[weakSelf render];});return ok;}
            refresh:^{dispatch_async(dispatch_get_main_queue(),^{[weakSelf render];});}];
    }
    _actions.machine=self.machine;return _actions;
}
- (void)machineSettingsChanged:(NSNotification *)note {
    if(![note.userInfo[@"Identifier"] isEqual:self.machine.configuration[@"Identifier"]])return;
    NSSet *keys=note.userInfo[@"Keys"];
    NSDictionary *changes=note.userInfo[@"Changes"];
    if(note.userInfo[@"Replaced"]){[self render];return;} // An import can also remove keys.
    // Programmatic state changes leave focus intact and do not send actions.
    for(NSString *key in keys) {
        NSButton *button=(id)self.fields[key];
        if([button isKindOfClass:NSButton.class]&&button.action==@selector(saveToggle:))
            button.state=[changes[key] boolValue]?NSControlStateValueOn:NSControlStateValueOff;
    }
    if([self.page isEqual:@"Sharing"]&&self.machine.windowsGuest&&
       [keys containsObject:@"SharedFolders"]){[self render];return;}
    if([self.window.firstResponder isKindOfClass:NSTextView.class])return;
    if([self showsNetworkDetails]&&![VIMSession isRunningMachine:self.machine]&&([keys containsObject:@"NetworkMode"]||
       [keys containsObject:@"NetworkConnected"])){[self render];return;}
    // Only rebuild pages whose layout or available choices depend on the edit.
    NSDictionary *pageKeys=@{
        @"Display":@[@"DisplayMode",@"RetinaEnabled",@"DisplayScalingFilter"],
        @"Network":@[@"NetworkMode",@"NetworkConnected"],
        @"Sound":@[@"AudioInputDevice",@"AudioOutputDevice"],
        @"Storage":@[@"OpticalMedia",@"AdditionalMedia"]
    };
    for(NSString *key in pageKeys[self.page])
        if([keys containsObject:key]){[self render];return;}
}
- (void)sessionStateChanged:(NSNotification *)notification {
    if([notification.name isEqual:@"VIMNetworkChanged"]) {
        VIMMachine *sender=notification.object;
        if(![self showsNetworkDetails]||![sender.configuration[@"Identifier"] isEqual:self.machine.configuration[@"Identifier"]])return;
    } else {
        VIMMachine *fresh=[VIMMachine loadURL:self.machine.URL error:nil];
        if([fresh.configuration[@"Identifier"] isEqual:self.machine.configuration[@"Identifier"]])self.machine=fresh;
    }
    if(!self.window.firstResponder||![self.window.firstResponder isKindOfClass:NSTextView.class]){
        self.guestUsername=[NSUserDefaults.standardUserDefaults stringForKey:[@"VIMGuestUsername-" stringByAppendingString:self.machine.URL.path]]?:@"";
        [self render];
    }
}
- (void)packageRelocated:(NSNotification *)note {
    if(![note.userInfo[@"Identifier"] isEqual:self.machine.configuration[@"Identifier"]])return;
    VIMMachine *fresh=[VIMMachine loadURL:note.userInfo[@"URL"] error:nil];
    if([fresh.configuration[@"Identifier"] isEqual:self.machine.configuration[@"Identifier"]])self.machine=fresh;
    self.window.title=[NSString stringWithFormat:VIMLocalized(@"ui.configuration", @"“%@” Configuration"),self.machine.name];[self render];
}
- (void)readStorageSizes {
    NSURL *package=self.machine.URL;NSString *disk=self.machine.configuration[@"Disk"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        uint64_t diskSize=0,other=0;
        struct stat diskInfo={0};if(disk.length)stat([package URLByAppendingPathComponent:disk].fileSystemRepresentation,&diskInfo);
        NSDirectoryEnumerator *files=[NSFileManager.defaultManager enumeratorAtURL:package includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLIsSymbolicLinkKey,NSURLFileAllocatedSizeKey,NSURLFileSizeKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
        for(NSURL *file in files) {
            NSDictionary *v=[file resourceValuesForKeys:@[NSURLIsRegularFileKey,NSURLIsSymbolicLinkKey,NSURLFileAllocatedSizeKey,NSURLFileSizeKey] error:nil];
            if([v[NSURLIsSymbolicLinkKey] boolValue]){[files skipDescendants];continue;}
            if(![v[NSURLIsRegularFileKey] boolValue])continue;
            uint64_t size=[v[NSURLFileAllocatedSizeKey] unsignedLongLongValue]?:[v[NSURLFileSizeKey] unsignedLongLongValue];
            struct stat info={0};BOOL isDisk=disk.length&&!stat(file.fileSystemRepresentation,&info)&&info.st_dev==diskInfo.st_dev&&info.st_ino==diskInfo.st_ino;
            if(isDisk)diskSize+=size;else other+=size;
        }
        dispatch_async(dispatch_get_main_queue(),^{
            self.diskBytes=diskSize;self.otherBytes=other;self.sizesReady=YES;
            // Only General displays these values. Replacing another page as this
            // scan finishes needlessly recreates its controls just after opening.
            if(self.window.visible&&[self.page isEqual:@"General"]&&![self.window.firstResponder isKindOfClass:NSTextView.class])[self render];
        });
    });
}
- (void)showPage:(NSString *)name {
    NSString *page=VIMSettingsPage(name);
    if(![VIMSettingsPages(self.machine) containsObject:page])return;
    [self saveDescription];
    [self.window makeFirstResponder:nil];if(self.invalidField)return;
    self.page=page;[self render];
}
- (NSTextField *)field:(NSString *)key value:(NSString *)value {
    NSTextField *field=[NSTextField textFieldWithString:value];field.identifier=key;field.delegate=self;
    if(![key isEqual:@"Name"])
        [field.widthAnchor constraintEqualToConstant:[key isEqual:@"GuestUsername"]?240:90].active=YES;
    self.fields[key]=field;return field;
}
- (BOOL)toggleValue:(NSString *)key configuration:(NSDictionary *)values {
    if(self.machine.windowsGuest&&VIMIsSharingPreference(key,YES))
        return VIMWindowsPreferenceEnabled(values,key);
    if(values[key])return [values[key] boolValue];
    if([key isEqual:@"RetinaEnabled"]||[key isEqual:@"AutoDisplayScalingEnabled"])
        return self.machine.windowsGuest&&VIMWindowsGuestSupportsLiveHiDPI(self.machine.guest);
    return [@[@"SSHEnabled",@"FileSharingEnabled",@"ClipboardEnabled"] containsObject:key];
}
- (NSButton *)toggle:(NSString *)key title:(NSString *)title {
    NSButton *button=[NSButton checkboxWithTitle:title target:self action:@selector(saveToggle:)];
    button.identifier=key;
    button.state=[self toggleValue:key configuration:self.renderValues?:self.machine.editableConfiguration]
        ?NSControlStateValueOn:NSControlStateValueOff;
    self.fields[key]=button;return button;
}
- (NSButton *)button:(NSString *)title action:(SEL)action {
    return [NSButton buttonWithTitle:title target:self action:action];
}
// Choices that only a stopped VM can take over say so right where they are.
- (NSTextField *)stoppedHint {
    return [VIMSession isRunningMachine:self.machine]?VIMHint(VIMLocalized(@"settings.shut-down-to-change", @"Shut down the VM to change this.")):VIMNextStartHint();
}
- (NSPopUpButton *)choice:(NSString *)key options:(NSArray<NSArray<NSString *> *> *)options value:(NSString *)value {
    NSPopUpButton *popup=[NSPopUpButton new];popup.identifier=key;popup.target=self;popup.action=@selector(choiceChanged:);
    BOOL found=NO;
    for(NSArray *option in options) {
        [popup addItemWithTitle:option[1]];popup.lastItem.representedObject=option[0];
        if([option[0] isEqual:value]){[popup selectItem:popup.lastItem];found=YES;}
    }
    // Show a value from another version instead of silently selecting the first.
    if(!found&&value.length){[popup addItemWithTitle:value];popup.lastItem.representedObject=value;[popup selectItem:popup.lastItem];}
    [popup.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;return popup;
}
- (NSButton *)check:(NSString *)key title:(NSString *)title on:(BOOL)on {
    NSButton *button=[NSButton checkboxWithTitle:title target:self action:@selector(checkChanged:)];button.identifier=key;
    button.state=on?NSControlStateValueOn:NSControlStateValueOff;return button;
}
- (void)choiceChanged:(NSPopUpButton *)sender {
    [self commitSettings:@{sender.identifier:sender.selectedItem.representedObject}];
    dispatch_async(dispatch_get_main_queue(),^{[self render];});
}
- (void)programWindowsChanged:(NSPopUpButton *)sender {
    if([self commitSettings:@{@"ProgramWindowsEnabled":@(sender.indexOfSelectedItem==1)}])[VIMSession programWindowsChangedForMachine:self.machine];
}
- (void)checkChanged:(NSButton *)sender {
    [self commitSettings:@{sender.identifier:sender.state==NSControlStateValueOn?@YES:@NO}];
    dispatch_async(dispatch_get_main_queue(),^{[self render];});
}
- (NSView *)generalPage {
    NSString *system=VIMSystemTitleForGuest(self.machine.guest)?:@"Mac OS";
    NSTextField *name=[self field:@"Name" value:self.machine.pendingName?:self.machine.name];
    NSImage *identityImage=VIMGuestProductImage(self.machine.guest)?:
        [NSImage imageNamed:[self.machine.guest stringByAppendingString:@"Roundel"]]?:
        [NSImage imageNamed:[self.machine.guest stringByAppendingString:@"Icon"]]?:NSApp.applicationIconImage;
    NSImageView *mark=[NSImageView imageViewWithImage:identityImage];
    mark.imageScaling=NSImageScaleProportionallyUpOrDown;
    [mark.widthAnchor constraintEqualToConstant:24].active=YES;[mark.heightAnchor constraintEqualToConstant:24].active=YES;
    NSTextField *os=[NSTextField labelWithString:system];
    NSStackView *identity=[NSStackView stackViewWithViews:@[mark,os]];identity.spacing=8;
    NSScrollView *description=[NSScrollView new];description.borderType=NSBezelBorder;description.hasVerticalScroller=YES;description.autohidesScrollers=YES;
    self.descriptionEditor=[[NSTextView alloc] initWithFrame:NSMakeRect(0,0,450,54)];self.descriptionEditor.font=[NSFont systemFontOfSize:13];self.descriptionEditor.richText=NO;
    self.descriptionEditor.textContainerInset=NSMakeSize(4,4);self.descriptionEditor.delegate=self;self.descriptionEditor.string=(self.renderValues?:self.machine.editableConfiguration)[@"Description"]?:@"";
    description.documentView=self.descriptionEditor;self.descriptionEditor.autoresizingMask=NSViewWidthSizable;
    [description.heightAnchor constraintEqualToConstant:58].active=YES;
    NSTextField *descriptionLabel=[NSTextField labelWithString:VIMLocalized(@"settings.description", @"Description:")];
    NSGridView *grid=[NSGridView gridViewWithViews:@[@[NSGridCell.emptyContentView,identity],@[[NSTextField labelWithString:VIMLocalized(@"settings.name", @"Name:")],name],@[descriptionLabel,description]]];
    grid.columnSpacing=12;grid.rowSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    [grid columnAtIndex:1].xPlacement=NSGridCellPlacementFill;[grid rowAtIndex:2].yPlacement=NSGridCellPlacementTop;
    NSGridCell *caption=[grid cellAtColumnIndex:0 rowIndex:2];caption.yPlacement=NSGridCellPlacementNone;
    caption.customPlacementConstraints=@[[descriptionLabel.topAnchor constraintEqualToAnchor:description.topAnchor]];
    NSBox *divider=[NSBox new];divider.boxType=NSBoxSeparator;
    NSView *storage=[self storageOverview];
    NSButton *reveal=[self button:VIMLocalized(@"app.show-in-finder", @"Show in Finder") action:@selector(reveal:)];
    NSTextField *locationLabel=VIMText(VIMLocalized(@"settings.location", @"Location:"),NO);locationLabel.alignment=NSTextAlignmentRight;
    [locationLabel.widthAnchor constraintEqualToConstant:VIMSettingsCaption].active=YES;
    NSStackView *location=[NSStackView stackViewWithViews:@[locationLabel,reveal]];location.spacing=12;
    NSStackView *column=VIMColumn(@[grid,divider,storage,location]);column.spacing=16;
    [grid.widthAnchor constraintEqualToAnchor:column.widthAnchor].active=YES;
    [divider.widthAnchor constraintEqualToAnchor:column.widthAnchor].active=YES;
    [storage.widthAnchor constraintEqualToAnchor:column.widthAnchor].active=YES;
    return column;
}
- (NSView *)storageOverview {
    NSString *(^bytes)(uint64_t)=^NSString *(uint64_t value){return self.sizesReady?[NSByteCountFormatter stringFromByteCount:value countStyle:NSByteCountFormatterCountStyleFile]:VIMLocalized(@"settings.calculating", @"Calculating…");};
    NSView *bar=[[VIMStorageDistributionBar alloc] initWithFrame:NSZeroRect];
    NSView *disk=[NSView new],*other=[NSView new];
    NSColor *diskColor=[NSColor colorWithSRGBRed:.29 green:.67 blue:.91 alpha:1],*otherColor=[NSColor colorWithSRGBRed:.73 green:.48 blue:.83 alpha:1];
    disk.wantsLayer=other.wantsLayer=YES;disk.layer.backgroundColor=diskColor.CGColor;other.layer.backgroundColor=otherColor.CGColor;
    for(NSView *part in @[disk,other]){part.translatesAutoresizingMaskIntoConstraints=NO;[bar addSubview:part];}
    CGFloat share=self.diskBytes+self.otherBytes?MAX(.01,MIN(.99,(double)self.diskBytes/(self.diskBytes+self.otherBytes))):.98;
    [NSLayoutConstraint activateConstraints:@[[bar.heightAnchor constraintEqualToConstant:20],[disk.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],[disk.widthAnchor constraintEqualToAnchor:bar.widthAnchor multiplier:share],
        [disk.topAnchor constraintEqualToAnchor:bar.topAnchor],[disk.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor],[other.leadingAnchor constraintEqualToAnchor:disk.trailingAnchor],
        [other.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],[other.topAnchor constraintEqualToAnchor:bar.topAnchor],[other.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor]]];
    NSMutableArray *legends=[NSMutableArray new];
    NSArray *colors=@[diskColor,otherColor],*titles=@[VIMLocalized(@"settings.hard-disks", @"Hard Disks"),VIMLocalized(@"ui.miscellaneous", @"Miscellaneous")],*values=@[bytes(self.diskBytes),bytes(self.otherBytes)];
    for(NSUInteger i=0;i<2;i++) {
        NSView *swatch=[NSView new];swatch.wantsLayer=YES;swatch.layer.backgroundColor=[colors[i] CGColor];[swatch.widthAnchor constraintEqualToConstant:11].active=YES;[swatch.heightAnchor constraintEqualToConstant:11].active=YES;
        NSStackView *text=VIMColumn(@[VIMText(titles[i],YES),VIMText(values[i],NO)]);text.spacing=1;
        NSStackView *legend=[NSStackView stackViewWithViews:@[swatch,text]];legend.alignment=NSLayoutAttributeTop;legend.spacing=8;[legends addObject:legend];
    }
    NSStackView *legend=[NSStackView stackViewWithViews:legends];legend.spacing=20;legend.distribution=NSStackViewDistributionFillEqually;
    NSStackView *right=VIMColumn(@[bar,legend]);right.spacing=12;[bar.widthAnchor constraintEqualToAnchor:right.widthAnchor].active=YES;
    [legend.widthAnchor constraintEqualToAnchor:right.widthAnchor].active=YES;
    NSTextField *total=VIMText([NSString stringWithFormat:VIMLocalized(@"settings.total-size", @"Total size\n%@"),bytes(self.diskBytes+self.otherBytes)],NO);total.alignment=NSTextAlignmentRight;[total.widthAnchor constraintEqualToConstant:VIMSettingsCaption].active=YES;
    NSStackView *row=[NSStackView stackViewWithViews:@[total,right]];row.alignment=NSLayoutAttributeTop;row.spacing=12;[right.widthAnchor constraintEqualToAnchor:row.widthAnchor constant:-(VIMSettingsCaption+12)].active=YES;return row;
}
- (NSView *)processorSection {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
#if defined(__arm64__)
    BOOL appleSilicon=YES;
#else
    BOOL appleSilicon=NO;
#endif
    NSUInteger maxCores=VIMMaximumProcessorCount(c,appleSilicon);
    NSUInteger maxMemoryMiB=VIMMaximumMemoryMiB(c,appleSilicon);
    BOOL isXP=VIMIsXPWindowsGuest(c[@"Guest"]);
    NSUInteger recCores=MIN((NSUInteger)(isXP?2:4),maxCores);
    NSPopUpButton *cpu=[NSPopUpButton new];cpu.identifier=@"CPUCount";cpu.target=self;cpu.action=@selector(processorsChanged:);
    for(NSUInteger i=1;i<=maxCores;i++)[cpu addItemWithTitle:[NSString stringWithFormat:@"%lu%@",(unsigned long)i,i==recCores?VIMLocalized(@"ui.recommended", @" (Recommended)"):@""]];
    [cpu selectItemAtIndex:MIN((NSInteger)maxCores-1,MAX(0,[c[@"CPUCount"] integerValue]-1))];[cpu.widthAnchor constraintEqualToConstant:170].active=YES;self.fields[@"CPUCount"]=cpu;
    NSTextField *memory=[self field:@"MemoryMiB" value:[c[@"MemoryMiB"] stringValue]];self.memoryValue=memory;
    NSStepper *stepper=[NSStepper new];stepper.minValue=isXP?512:1024;stepper.maxValue=maxMemoryMiB;stepper.increment=isXP?512:1024;stepper.doubleValue=MIN(memory.doubleValue,(double)maxMemoryMiB);stepper.target=self;stepper.action=@selector(memoryStepped:);
    NSStackView *memoryRow=[NSStackView stackViewWithViews:@[memory,[NSTextField labelWithString:@"MB"],stepper]];memoryRow.spacing=4;
    double maxGiB=MAX(1,maxMemoryMiB/1024);
    self.memorySlider=[NSSlider sliderWithValue:MIN(memory.doubleValue/1024,maxGiB) minValue:1 maxValue:maxGiB target:self action:@selector(memorySlid:)];
    self.memorySlider.continuous=NO;self.memorySlider.numberOfTickMarks=(NSInteger)maxGiB;self.memorySlider.allowsTickMarkValuesOnly=YES;self.memorySlider.accessibilityLabel=VIMLocalized(@"settings.memory-allocation-in-gigabytes", @"Memory allocation in gigabytes");
    [self.memorySlider.widthAnchor constraintEqualToConstant:280].active=YES;
    NSTextField *low=VIMText(@"1 GB",NO),*mid=VIMText([NSString stringWithFormat:@"%.0f GB",round((maxGiB+1)/2)],NO),*high=VIMText([NSString stringWithFormat:@"%.0f GB",maxGiB],NO);mid.alignment=NSTextAlignmentCenter;high.alignment=NSTextAlignmentRight;
    NSStackView *ticks=[NSStackView stackViewWithViews:@[low,mid,high]];ticks.distribution=NSStackViewDistributionFillEqually;[ticks.widthAnchor constraintEqualToConstant:280].active=YES;
    NSMutableArray *colViews=[NSMutableArray arrayWithObjects:memoryRow,self.memorySlider,ticks,nil];
    if(isXP) {
        NSTextField *xpMemNote=VIMText(VIMLocalized(@"settings.xp-memory-note", @"32-bit Windows XP requires a PAE-patched kernel above 3 GB (Windows XP x64 recognizes >3 GB natively)."),NO);
        xpMemNote.textColor=NSColor.secondaryLabelColor;
        xpMemNote.font=[NSFont systemFontOfSize:11];
        [xpMemNote.widthAnchor constraintEqualToConstant:280].active=YES;
        [colViews addObject:xpMemNote];
    }
    NSStackView *memoryColumn=VIMColumn(colViews);memoryColumn.spacing=10;
    NSPopUpButton *backend=[NSPopUpButton new];
    backend.autoenablesItems=NO;backend.identifier=@"CPUBackend";backend.accessibilityLabel=VIMLocalized(@"settings.cpu.backend.label", @"CPU backend");
    backend.target=self;backend.action=@selector(cpuBackendChanged:);
    [backend addItemsWithTitles:appleSilicon?@[
        VIMLocalized(@"settings.cpu.backend.hybrid", @"Hybrid Hypervisor"),
        VIMLocalized(@"settings.cpu.backend.tcg", @"TCG Emulation")]:@[
        VIMLocalized(@"settings.cpu.backend.hvf", @"Hypervisor")]];
    [backend selectItemAtIndex:VIMCPUUsesEmulation(c,appleSilicon)?1:0];
    backend.enabled=YES;
    backend.toolTip=!appleSilicon?nil:VIMLocalized(@"vimmachinesettings.uses-emulation-for-unsupported-code-changes-apply-after-restart", @"Uses emulation for unsupported code. Changes apply after restart.");
    [backend.widthAnchor constraintEqualToConstant:MAX(170,backend.intrinsicContentSize.width)].active=YES;
    // ARM-Gäste laufen immer über Apples Hypervisor, da gibt es nichts zu wählen.
    BOOL arm=VIMIsARMGuest(self.machine.guest);
    NSMutableArray *hardware=[NSMutableArray arrayWithArray:@[
        @[[NSTextField labelWithString:VIMLocalized(@"settings.processors", @"Processors:")],cpu],@[[NSTextField labelWithString:VIMLocalized(@"settings.memory", @"Memory:")],memoryColumn]]];
    if(!arm)[hardware addObject:@[[NSTextField labelWithString:VIMLocalized(@"vimmachinesettings.cpu-backend", @"CPU Backend:")],backend]];
    [hardware addObject:@[NSGridCell.emptyContentView,VIMNextStartHint()]];
    NSGridView *grid=[NSGridView gridViewWithViews:hardware];
    grid.columnSpacing=12;grid.rowSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;[grid rowAtIndex:1].yPlacement=NSGridCellPlacementTop;
    NSMutableArray *views=[NSMutableArray arrayWithObject:grid];
    NSTextField *credit=nil;
    if(appleSilicon&&!arm&&!VIMCPUUsesEmulation(c,appleSilicon)) {
        NSString *copy=VIMLocalized(@"vimmachinesettings.hybrid-hypervisor-is-invented-by-sam-henri-gold-the", @"Hybrid Hypervisor is developed by Sam Henri Gold.");
        credit=VIMText(copy,NO);credit.selectable=YES;credit.allowsEditingTextAttributes=YES;
        NSMutableAttributedString *text=[[NSMutableAttributedString alloc] initWithString:copy
            attributes:@{NSFontAttributeName:credit.font,NSForegroundColorAttributeName:credit.textColor,NSUnderlineStyleAttributeName:@0}];
        [text addAttribute:NSLinkAttributeName value:[NSURL URLWithString:@"https://samhenri.gold"] range:[copy rangeOfString:@"Sam Henri Gold"]];
        credit.attributedStringValue=text;[views addObject:credit];
    }
    NSStackView *column=VIMColumn(views);
    if(credit)[credit.widthAnchor constraintEqualToAnchor:column.widthAnchor].active=YES;
    return column;
}
- (NSView *)firmwareForm {
    NSPopUpButton *firmware=[NSPopUpButton new];
    [firmware addItemsWithTitles:VIMWindowsFirmwareLabels()];
    NSString *mode=VIMWindowsFirmwareMode(self.renderValues?:self.machine.editableConfiguration,self.machine.guest);
    [firmware selectItemAtIndex:[VIMWindowsFirmwareModes() indexOfObject:mode]];
    firmware.enabled=![VIMSession isRunningMachine:self.machine]&&![VIMDiskMaintenance hasActiveOperation];
    firmware.target=self;firmware.action=@selector(windowsFirmwareChanged:);
    firmware.toolTip=VIMLocalized(@"windows.firmware.tip",@"Changes boot firmware only. The existing disk and partition table are preserved.");
    [firmware.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
    return VIMForm(@[@[VIMCaption([VIMLocalized(@"windows.firmware.label",@"Firmware") stringByAppendingString:@":"]),firmware],
        @[NSGridCell.emptyContentView,[self stoppedHint]]]);
}
- (NSView *)batterySection {
    NSButton *passPower=[self toggle:@"PassPowerStatus" title:VIMLocalized(@"settings.battery.pass-power-status", @"Pass power status to VM")];
    NSTextField *description=VIMText(VIMLocalized(@"settings.battery.description", @"Exposes a virtual ACPI battery and AC adapter mirroring your Mac’s power status."),NO);
    return VIMColumn(@[passPower,description,VIMNextStartHint()]);
}
- (NSView *)systemPage {
    NSMutableArray *sections=[NSMutableArray arrayWithObject:[self processorSection]];
    if(self.machine.windowsGuest&&!VIMIsARMGuest(self.machine.guest))[sections addObject:[self firmwareForm]];
    if(VIMGuestSupportsBatteryPassthrough(self.machine.guest))[sections addObject:VIMSection(VIMLocalizedLabel(@"Battery"),@[[self batterySection]])];
    return VIMPage(sections);
}
- (NSView *)displayPage {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
    if(VIMIsARMGuest(self.machine.guest)) {
        NSPopUpButton *scaling=[NSPopUpButton new];
        [scaling addItemsWithTitles:@[VIMLocalized(@"settings.nearest-neighbor", @"Nearest Neighbor"),VIMLocalized(@"ui.linear", @"Linear")]];
        [scaling selectItemAtIndex:[VIMDisplayScalingFilter(c) isEqual:@"nearest"]?0:1];
        scaling.target=self;scaling.action=@selector(scalingFilterChanged:);
        NSMutableArray *views=[NSMutableArray arrayWithObject:scaling];
        // Windows ARM läuft noch ohne Grafiktreiber, die Auflösung folgt dem Fenster nur unter Linux.
        if([self.machine.guest isEqual:@"linuxarm"])
            [views addObject:[self toggle:@"DynamicResolutionEnabled" title:VIMLocalized(@"settings.auto-fit-linux", @"Automatically resize the desktop to match the window")]];
        return VIMColumn(views);
    }
    if(self.machine.windowsGuest) {
        NSPopUpButton *filter=[NSPopUpButton new];
        [filter addItemsWithTitles:@[VIMLocalized(@"settings.nearest-neighbor", @"Nearest Neighbor"),VIMLocalized(@"ui.linear", @"Linear")]];
        [filter selectItemAtIndex:[VIMDisplayScalingFilter(c) isEqual:@"nearest"]?0:1];
        filter.target=self;filter.action=@selector(scalingFilterChanged:);
        NSPopUpButton *refresh=[NSPopUpButton new];
        NSArray *rates=@[@"auto",@"60",@"75",@"90",@"120",@"144"];
        NSArray *rateTitles=@[VIMLocalized(@"settings.refresh-automatic", @"Automatic (Host ProMotion)"),@"60 Hz",@"75 Hz",@"90 Hz",@"120 Hz",@"144 Hz"];
        [refresh addItemsWithTitles:rateTitles];
        NSString *curRate=c[@"DisplayRefreshRate"]?:@"auto";
        NSUInteger rateIdx=[rates indexOfObject:curRate];
        [refresh selectItemAtIndex:rateIdx!=NSNotFound?rateIdx:0];
        refresh.target=self;refresh.action=@selector(windowsRefreshRateChanged:);
        NSButton *autofit=[self toggle:@"AutoFitEnabled" title:VIMLocalized(@"settings.auto-fit-guest-resolution", @"Automatically resize Windows desktop to match window")];
        BOOL isXP=VIMIsXPWindowsGuest(self.machine.guest);
        BOOL supportsScaling=VIMWindowsGuestSupportsDisplayScaling(self.machine.guest);
        BOOL liveHiDPI=VIMWindowsGuestSupportsLiveHiDPI(self.machine.guest);
        NSButton *retinaBox=[self toggle:@"RetinaEnabled" title:VIMLocalized(@"settings.use-full-resolution-for-retina", @"Use full resolution for Retina display")];
        if(isXP){retinaBox.state=NSControlStateValueOff;retinaBox.enabled=NO;}
        NSButton *autoScaleBox=[self toggle:@"AutoDisplayScalingEnabled" title:VIMLocalized(@"settings.auto-adjust-windows-ui-size", @"Automatically adjust user interface size in Windows")];
        if(!supportsScaling||retinaBox.state!=NSControlStateValueOn)autoScaleBox.enabled=NO;
        NSDictionary *summary=VIMFWSummary(c);BOOL stopped=![VIMSession isRunningMachine:self.machine];
        NSPopUpButton *gpu=[self choice:@"WindowsGPU" options:@[@[@"vmware-svga",VIMLocalized(@"fw.pane.svga", @"VMware SVGA with 3D, default")],@[@"vga",VIMLocalized(@"fw.pane.vga", @"Standard VGA")]] value:summary[@"WindowsGPU"]];
        gpu.enabled=stopped;
        // Only the standard adapter starts with a fixed mode. With VMware SVGA
        // the resolution follows the window.
        NSPopUpButton *resolution=[self choice:@"DisplayResolution" options:@[@[@"",VIMLocalized(@"fw.pane.automatic", @"Automatic")],@[@"1280x800",@"1280 × 800"],@[@"1440x900",@"1440 × 900"],@[@"1680x1050",@"1680 × 1050"],@[@"1920x1200",@"1920 × 1200"],@[@"2560x1600",@"2560 × 1600"]] value:summary[@"DisplayResolution"]];
        resolution.enabled=stopped&&[summary[@"WindowsGPU"] isEqual:@"vga"];
        NSMutableArray *rows=[NSMutableArray array];
        if([@[@"win10",@"win11"] containsObject:self.machine.guest?:@""]) {
            NSPopUpButton *shown=[self choice:@"ProgramWindowsEnabled" options:@[@[@"0",VIMLocalized(@"settings.show-as-desktop", @"Windows desktop")],@[@"1",VIMLocalized(@"settings.show-as-programs", @"Windows programs only")]] value:[c[@"ProgramWindowsEnabled"] boolValue]?@"1":@"0"];
            shown.action=@selector(programWindowsChanged:);
            [rows addObject:@[VIMCaption(VIMLocalized(@"settings.show-as", @"Show as:")),shown]];
        }
        [rows addObjectsFromArray:@[
            @[VIMCaption(VIMLocalized(@"fw.pane.gpu", @"Graphics card:")),gpu],
            @[VIMCaption(VIMLocalized(@"fw.pane.resolution", @"Resolution:")),resolution],
            @[NSGridCell.emptyContentView,[self stoppedHint]],
            @[VIMCaption(VIMLocalized(@"settings.scaling-filter", @"Scaling Filter:")),filter],
            @[VIMCaption(VIMLocalized(@"settings.refresh-rate", @"Refresh Rate:")),refresh]]];
        NSGridView *grid=VIMForm(rows);
        [filter.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
        [refresh.widthAnchor constraintEqualToAnchor:filter.widthAnchor].active=YES;
        NSString *hint=liveHiDPI
            ?VIMLocalized(@"settings.windows-hidpi-live-hint", @"Windows 10/11 automatically matches this Mac’s Retina scale live via VMware Tools without signing out.")
            :(supportsScaling
                ?VIMLocalized(@"settings.windows-hidpi-legacy-hint", @"Scaling filter and Auto-Fit apply immediately. Windows 7/8 caps DPI scaling at 150%. Changing the scale prompts you to sign out.")
                :VIMLocalized(@"settings.windows-svga3d-resolution-and-scaling", @"Scaling filter and Auto-Fit apply immediately via VMware Tools."));
        NSMutableArray<NSView *> *items=[NSMutableArray arrayWithObjects:grid,autofit,retinaBox,nil];
        if(supportsScaling)[items addObject:autoScaleBox];
        [items addObject:VIMText(hint,NO)];
        return VIMColumn(items);
    }
    NSMutableArray *views=[NSMutableArray new];
    NSArray *modes=@[@"space",@"retina",@"scaled"],*titles=@[VIMLocalized(@"settings.more-space", @"More Space"),VIMLocalized(@"settings.best-for-retina-display", @"Best for Retina display"),VIMLocalized(@"ui.scaled", @"Scaled")];
    NSArray *descriptions=@[VIMLocalized(@"settings.graphics-at-full-retina-resolution-text-and-interface-are-small", @"Graphics at full Retina resolution. Text and interface are small."),@"",VIMLocalized(@"settings.graphics-scaled-to-full-size", @"Graphics scaled to full size.")];
    NSButton *firstOption=nil;
    for(NSUInteger i=0;i<modes.count;i++) {
        if(i==1&&!VIMGuestSupportsRetinaDisplay(c))continue;
        NSButton *option=[NSButton radioButtonWithTitle:titles[i] target:self action:@selector(retinaChanged:)];option.tag=i;
        if(!firstOption)firstOption=option;
        option.state=[VIMDisplayMode(c) isEqual:modes[i]];
        if(![descriptions[i] length]){[views addObject:option];continue;}
        NSString *copy=i==0&&!VIMGuestSupportsRetinaDisplay(c)?VIMLocalized(@"settings.graphics-at-full-display-resolution-text-and-interface-are-small", @"Graphics at full display resolution. Text and interface are small."):descriptions[i];
        NSTextField *description=VIMText(copy,NO);
        NSView *pair=[NSView new];
        for(NSView *view in @[option,description]){view.translatesAutoresizingMaskIntoConstraints=NO;[pair addSubview:view];}
        [NSLayoutConstraint activateConstraints:@[[option.topAnchor constraintEqualToAnchor:pair.topAnchor],
            [option.leadingAnchor constraintEqualToAnchor:pair.leadingAnchor],
            [description.leadingAnchor constraintEqualToAnchor:pair.leadingAnchor constant:20],
            [description.topAnchor constraintEqualToAnchor:option.bottomAnchor constant:4],
            [description.widthAnchor constraintEqualToConstant:285],
            [description.trailingAnchor constraintEqualToAnchor:pair.trailingAnchor],
            [description.bottomAnchor constraintEqualToAnchor:pair.bottomAnchor]]];[views addObject:pair];
    }
    NSStackView *options=VIMColumn(views);options.spacing=18;
    NSView *form=[NSView new];NSTextField *label=[NSTextField labelWithString:VIMLocalized(@"settings.resolution", @"Resolution:")];
    for(NSView *view in @[label,options]){view.translatesAutoresizingMaskIntoConstraints=NO;[form addSubview:view];}
    [NSLayoutConstraint activateConstraints:@[[label.leadingAnchor constraintEqualToAnchor:form.leadingAnchor],
        [label.firstBaselineAnchor constraintEqualToAnchor:firstOption.firstBaselineAnchor],
        [options.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:12],
        [options.trailingAnchor constraintEqualToAnchor:form.trailingAnchor],
        [options.topAnchor constraintEqualToAnchor:form.topAnchor],
        [options.bottomAnchor constraintEqualToAnchor:form.bottomAnchor]]];
    NSPopUpButton *filter=[NSPopUpButton new];
    [filter addItemsWithTitles:@[VIMLocalized(@"settings.nearest-neighbor", @"Nearest Neighbor"),VIMLocalized(@"ui.linear", @"Linear")]];
    [filter selectItemAtIndex:[VIMDisplayScalingFilter(c) isEqual:@"nearest"]?0:1];
    filter.target=self;filter.action=@selector(scalingFilterChanged:);
    NSTextField *samplingLabel=[NSTextField labelWithString:VIMLocalized(@"settings.scaling-filter", @"Scaling Filter:")];
    CGFloat labelWidth=MAX(VIMSettingsCaption,ceil(MAX(label.intrinsicContentSize.width,samplingLabel.intrinsicContentSize.width)));
    label.alignment=NSTextAlignmentRight;
    [label.widthAnchor constraintEqualToConstant:labelWidth].active=YES;
    NSMutableArray *rows=[@[@[samplingLabel,filter]] mutableCopy];
    NSPopUpButton *renderer=nil;
    if([self.machine.guest isEqual:@"mojave"]) {
        renderer=[NSPopUpButton new];
        [renderer addItemsWithTitles:@[VIMLocalized(@"settings.opengl.passthrough", @"Passthrough OpenGL"),VIMLocalized(@"vimmachinesettings.apple-64-bit-only", @"Apple (64-bit only)")]];
        [renderer selectItemAtIndex:[c[@"PassthroughOpenGLEnabled"]?:@YES boolValue]?0:1];
        renderer.target=self;renderer.action=@selector(openGLRendererChanged:);renderer.accessibilityLabel=VIMLocalized(@"settings.opengl.renderer", @"OpenGL renderer");
        [rows addObject:@[[NSTextField labelWithString:@"OpenGL:"],renderer]];
    }
    NSGridView *sampling=[NSGridView gridViewWithViews:rows];
    // The grid must own both controls before their cross-view constraint.
    if(renderer)[renderer.widthAnchor constraintEqualToAnchor:filter.widthAnchor].active=YES;
    sampling.columnSpacing=12;sampling.rowSpacing=16;
    [sampling columnAtIndex:0].width=labelWidth;
    [sampling columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    [sampling columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;
    return VIMColumn(@[form,sampling,VIMText(VIMLocalized(@"vimmachinesettings.changes-apply-after-restart-the-scaling-filter-applies-immediately", @"Changes apply after restart. The scaling filter applies immediately."),NO)]);
}
- (NSView *)soundPage {
    NSPopUpButton *output=[self audioPopup:NO],*input=[self audioPopup:YES];
    NSButton *hostAccess=[self button:VIMLocalized(@"vimmachinesettings.open-system-settings", @"Open System Settings") action:@selector(microphone:)];
    hostAccess.toolTip=VIMLocalized(@"settings.allow-virtual-intel-mac-to-use-this-mac-s-microphone", @"Allow Fensterwerk to use this Mac’s microphone.");
    NSGridView *grid=[NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:VIMLocalized(@"settings.sound-output", @"Sound Output:")],output],@[[NSTextField labelWithString:VIMLocalized(@"settings.microphone", @"Microphone:")],input],@[NSGridCell.emptyContentView,VIMNextStartHint()],@[NSGridCell.emptyContentView,hostAccess]]];grid.rowSpacing=12;grid.columnSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    return VIMColumn(@[grid]);
}
- (NSView *)networkPage {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
    NSPopUpButton *source=[NSPopUpButton new];source.target=self;source.action=@selector(networkChanged:);
    [source addItemsWithTitles:@[VIMLocalized(@"settings.disconnected", @"Disconnected"),VIMLocalized(@"settings.shared-network-recommended", @"Shared Network (Recommended)"),VIMLocalized(@"settings.host-only-network", @"Host-Only Network"),VIMLocalized(@"settings.bridged-network", @"Bridged Network")]];
    NSArray *modes=@[@"shared",@"host",@"bridged"];NSString *mode=VIMNetworkMode(c);
    [source selectItemAtIndex:c[@"NetworkConnected"]&&![c[@"NetworkConnected"] boolValue]?0:1+[modes indexOfObject:mode]];
    [source.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
    NSMutableArray *rows=[NSMutableArray arrayWithObject:@[[NSTextField labelWithString:VIMLocalized(@"settings.source", @"Source:")],source]];
    if([mode isEqual:@"bridged"]) {
        NSPopUpButton *bridge=[NSPopUpButton new];bridge.target=self;bridge.action=@selector(bridgeChanged:);
        [bridge addItemWithTitle:VIMLocalized(@"settings.automatic", @"Automatic")];bridge.lastItem.representedObject=@"";
        for(NSDictionary *interface in VIMNetworkBridgeInterfaces()){[bridge addItemWithTitle:interface[@"Name"]];bridge.lastItem.representedObject=interface[@"Identifier"];}
        for(NSMenuItem *item in bridge.itemArray)if([item.representedObject isEqual:c[@"BridgeInterface"]?:@""])[bridge selectItem:item];
        [rows addObject:@[[NSTextField labelWithString:VIMLocalized(@"settings.interface", @"Interface:")],bridge]];
    }
    [rows addObject:@[NSGridCell.emptyContentView,[self button:VIMLocalized(@"settings.advanced", @"Advanced…") action:@selector(networkAdvanced:)]]];
    if(self.machine.windowsGuest) {
        NSButton *isolate=[self check:@"NetworkIsolated" title:VIMLocalized(@"fw.pane.isolate", @"Isolate: no access to the Mac, home network or internet") on:[c[@"NetworkIsolated"] boolValue]];
        isolate.enabled=[mode isEqual:@"shared"]&&![VIMSession isRunningMachine:self.machine];
        [rows addObject:@[NSGridCell.emptyContentView,isolate]];[rows addObject:@[NSGridCell.emptyContentView,[self stoppedHint]]];
    }
    NSGridView *grid=VIMForm(rows);
    NSString *explanation=[mode isEqual:@"host"]?VIMLocalized(@"settings.connects-to-this-mac-and-other-host-only-virtual-macs", @"Connects to this Mac and other host-only VMs, without access to the internet."):([mode isEqual:@"bridged"]?VIMLocalized(@"settings.connects-directly-to-your-local-network-other-devices-can-reach", @"Connects directly to your local network. Other devices can reach services you enable inside the VM."):VIMLocalized(@"settings.the-virtual-mac-shares-this-mac-s-internet-connection", @"The VM shares this Mac’s internet connection."));
    return VIMColumn(@[grid,VIMText(explanation,NO)]);
}
- (NSView *)inputPage {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
    NSPopUpButton *region=[NSPopUpButton new];[region addItemsWithTitles:@[VIMLocalized(@"vimmachinesettings.automatic-default", @"Automatic (Default)"),VIMLocalized(@"settings.on", @"On"),VIMLocalized(@"settings.off", @"Off")]];
    region.identifier=@"MouseRegionAccommodation";region.target=self;region.action=@selector(inputPreferenceChanged:);
    NSUInteger regionIndex=[@[@"automatic",@"on",@"off"] indexOfObject:c[region.identifier]?:@"automatic"];
    [region selectItemAtIndex:regionIndex==NSNotFound?0:regionIndex];
    NSPopUpButton *release=[NSPopUpButton new];[release addItemsWithTitles:@[@"Control–Option",@"Command–Option"]];
    release.identifier=@"InputReleaseShortcut";release.target=self;release.action=@selector(inputPreferenceChanged:);
    [release selectItemAtIndex:[c[release.identifier] isEqual:@"command-option"]?1:0];
    for(NSPopUpButton *popup in @[region,release])[popup.widthAnchor constraintEqualToConstant:220].active=YES;
    NSGridView *grid=[NSGridView gridViewWithViews:@[
        @[[NSTextField labelWithString:VIMLocalized(@"vimmachinesettings.mouse-region-accommodation", @"Mouse Region Accommodation:")],region],
        @[[NSTextField labelWithString:VIMLocalized(@"vimmachinesettings.release-mouse-keyboard", @"Release Mouse & Keyboard:")],release]]];
    grid.columnSpacing=12;grid.rowSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    return VIMColumn(@[grid]);
}
- (NSView *)opticalForm {
    NSArray *images=[VIMSession connectedImagesForMachine:self.machine];NSMutableArray *rows=[NSMutableArray new];
    NSUInteger driveNumber=0;
    for(NSDictionary *image in images) {
        NSUInteger slot=[image[@"Slot"] unsignedIntegerValue];NSString *path=image[@"Path"];
        NSPopUpButton *source=[NSPopUpButton new];
        source.target=self;source.action=@selector(opticalChanged:);source.tag=(NSInteger)slot;
        source.alignment=NSTextAlignmentLeft;
        [source addItemWithTitle:path.lastPathComponent];source.selectedItem.tag=0;
        NSImage *disc=[[NSImage alloc] initWithContentsOfFile:@"/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/CDAudioVolumeIcon.icns"]?:[NSImage imageWithSystemSymbolName:@"opticaldisc" accessibilityDescription:nil];
        disc.size=NSMakeSize(16,16);
        source.selectedItem.image=disc;
        [source.menu addItem:NSMenuItem.separatorItem];[source addItemWithTitle:VIMLocalized(@"ui.disconnect", @"Disconnect")];source.lastItem.tag=2;
        VIMSetOpticalImageTitle(source,disc,path.lastPathComponent);
        [source.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
        [rows addObject:@[[NSTextField labelWithString:[NSString stringWithFormat:VIMLocalized(@"settings.drive-lu", @"Drive %lu:"),(unsigned long)++driveNumber]],source]];
    }
    if(!images.count) {
        NSPopUpButton *source=[NSPopUpButton new];source.target=self;source.action=@selector(opticalChanged:);source.tag=0;
        [source addItemWithTitle:VIMLocalized(@"settings.no-disc", @"No Disc")];[source.menu addItem:NSMenuItem.separatorItem];
        [source addItemWithTitle:VIMLocalized(@"settings.choose-image", @"Choose Image…")];source.lastItem.tag=1;
        [source.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
        [rows addObject:@[[NSTextField labelWithString:VIMLocalized(@"settings.source", @"Source:")],source]];
    } else if(images.count<VIMImageSlotCount)[rows addObject:@[NSGridCell.emptyContentView,[self button:VIMLocalized(@"settings.connect-image", @"Connect Image…") action:@selector(chooseDisc:)]]];
    if(self.machine.windowsGuest&&!VIMIsARMGuest(self.machine.guest))[rows addObject:@[NSGridCell.emptyContentView,[self button:VIMLocalized(@"session.install-vmware-tools", @"Install VMware Tools") action:@selector(installVMwareTools:)]]];
    NSGridView *grid=[NSGridView gridViewWithViews:rows];grid.columnSpacing=12;grid.rowSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    return VIMColumn(@[grid,VIMText(VIMLocalized(@"vimmachinesettings.connect-iso-cdr-toast-or-unencrypted-dmg-images", @"Connect ISO, CDR, Toast or unencrypted DMG images."),NO)]);
}
- (NSView *)storagePage {
    return VIMPage(@[VIMSection(VIMLocalizedLabel(@"Hard Disk"),@[[self diskForm]]),VIMSection(VIMLocalizedLabel(@"CD/DVD"),@[[self opticalForm]])]);
}
- (NSView *)diskForm {
    NSString *file=[self.machine.configuration[@"Disk"] lastPathComponent]?:@"System.qcow2";
    NSPopUpButton *source=[NSPopUpButton new];[source addItemWithTitle:file];source.toolTip=file;
    [source.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
    uint64_t capacity=self.machine.diskCapacityBytes;NSNumber *allocated=nil;
    [[self.machine.URL URLByAppendingPathComponent:self.machine.configuration[@"Disk"]] getResourceValue:&allocated forKey:NSURLTotalFileAllocatedSizeKey error:nil];
    NSString *size=allocated?[NSByteCountFormatter stringFromByteCount:allocated.longLongValue countStyle:NSByteCountFormatterCountStyleFile]:VIMLocalized(@"library.unavailable", @"Unavailable");
    NSButton *reclaim=[self button:VIMLocalized(@"diskmaintenance.reclaim-space", @"Reclaim Space…") action:@selector(maintainDisk:)],*compress=[self button:VIMLocalized(@"diskmaintenance.compress", @"Compress…") action:@selector(maintainDisk:)];compress.tag=1;
    BOOL running=[VIMSession isRunningMachine:self.machine];reclaim.enabled=compress.enabled=!running&&![VIMDiskMaintenance hasActiveOperation];
    reclaim.toolTip=VIMLocalized(@"diskmaintenance.rebuild-the-disk-image-to-recover-unused-storage", @"Rebuild the disk image to recover unused storage.");
    compress.toolTip=VIMLocalized(@"diskmaintenance.reclaim-unused-storage-and-compress-existing-data", @"Reclaim unused storage and compress existing data.");
    NSStackView *tools=[NSStackView stackViewWithViews:@[reclaim,compress]];tools.spacing=8;
    BOOL isXP=VIMIsXPWindowsGuest(self.machine.guest);
    NSMutableArray *rows=[NSMutableArray arrayWithObjects:
        @[[NSTextField labelWithString:VIMLocalized(@"settings.source", @"Source:")],source],
        @[NSGridCell.emptyContentView,[self button:VIMLocalized(@"app.show-in-finder", @"Show in Finder") action:@selector(reveal:)]], nil];
    if(isXP) {
        NSPopUpButton *bus=[NSPopUpButton new];
        [bus addItemWithTitle:VIMLocalized(@"settings.ide-recommended", @"PIIX3 IDE (Compatible — Recommended)")];bus.lastItem.representedObject=@"ide";
        [bus addItemWithTitle:VIMLocalized(@"settings.ahci-fast", @"SATA AHCI (ICH9 — High Performance)")];bus.lastItem.representedObject=@"ahci";
        NSString *curBus=(self.renderValues?:self.machine.editableConfiguration)[@"DiskBus"]?:@"ide";
        [bus selectItemAtIndex:[curBus isEqual:@"ahci"]?1:0];
        bus.target=self;bus.action=@selector(diskBusChanged:);
        bus.enabled=!running;
        bus.toolTip=VIMLocalized(@"settings.xp-bus-tip", @"PIIX3 IDE works with all retail Windows XP discs. Use SATA AHCI (ICH9) only if your XP guest includes ICH7–ICH10 AHCI drivers (e.g. Integral Edition).");
        [bus.widthAnchor constraintEqualToConstant:VIMSettingsControl].active=YES;
        [rows addObject:@[[NSTextField labelWithString:VIMLocalized(@"settings.controller", @"Controller:")],bus]];
        [rows addObject:@[NSGridCell.emptyContentView,VIMHint(VIMLocalized(@"settings.xp-bus-note", @"IDE is compatible with all retail XP discs. Use AHCI (ICH9) only when ICH7–ICH10 AHCI drivers are installed in XP (e.g. Integral Edition)."))]];
        [rows addObject:@[NSGridCell.emptyContentView,[self stoppedHint]]];
    } else if(self.machine.windowsGuest&&!VIMIsARMGuest(self.machine.guest)) {
        NSPopUpButton *bus=[self choice:@"DiskBus" options:@[@[@"ahci",VIMLocalized(@"fw.pane.ahci", @"SATA (AHCI), default")],@[@"nvme",@"NVMe"],@[@"virtio",@"VirtIO"]] value:VIMFWSummary(self.renderValues?:self.machine.editableConfiguration)[@"DiskBus"]];
        bus.enabled=!running;
        [rows addObject:@[VIMCaption(VIMLocalized(@"settings.controller", @"Controller:")),bus]];
        [rows addObject:@[NSGridCell.emptyContentView,VIMHint(VIMLocalized(@"fw.pane.disk-bus-hint", @"Change this only if Windows loads the matching driver at startup."))]];
        [rows addObject:@[NSGridCell.emptyContentView,[self stoppedHint]]];
    }
    [rows addObjectsFromArray:@[
        @[[NSTextField labelWithString:VIMLocalized(@"diskmaintenance.capacity", @"Capacity:")],[NSTextField labelWithString:capacity?[NSString stringWithFormat:@"%g GB",capacity/(double)(1ULL<<30)]:VIMLocalized(@"settings.not-recorded", @"Not recorded")]],
        @[[NSTextField labelWithString:VIMLocalized(@"diskmaintenance.space-on-this-mac", @"Space on this Mac:")],[NSTextField labelWithString:size]],
        @[[NSTextField labelWithString:VIMLocalized(@"diskmaintenance.maintenance", @"Maintenance:")],tools]]];
    NSGridView *grid=[NSGridView gridViewWithViews:rows];
    grid.columnSpacing=12;grid.rowSpacing=12;
    [grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;
    return VIMColumn(@[grid]);
}
- (void)maintainDisk:(NSButton *)sender {
    if(self.maintenanceWindow||[VIMDiskMaintenance hasActiveOperation])return;
    if([VIMSession isRunningMachine:self.machine]){self.feedback.stringValue=VIMLocalized(@"diskmaintenance.shut-down-this-mac-before-maintaining-its-disk", @"Shut down this VM before maintaining its disk.");return;}
    BOOL compressed=sender.tag==1;
    NSAlert *alert=[NSAlert new];alert.messageText=compressed?VIMLocalized(@"diskmaintenance.compress-this-mac-s-disk", @"Compress this VM’s disk?"):VIMLocalized(@"diskmaintenance.reclaim-space-from-this-mac-s-disk", @"Reclaim space from this VM’s disk?");
    alert.informativeText=[NSString stringWithFormat:compressed?
        VIMLocalized(@"diskmaintenance.reclaim-unused-image-storage-and-compress-existing-data-for-new-writes-stay", @"Reclaim unused image storage and compress existing data for “%@”. New writes stay uncompressed.\n\nThis needs temporary free space. Wait for the operation to finish and keep the drive connected."):
        VIMLocalized(@"diskmaintenance.recover-unused-image-storage-for-deleted-files-may-still-occupy-space-inside", @"Recover unused image storage for “%@”. Deleted files may still occupy space inside the image.\n\nThis needs temporary free space. Wait for the operation to finish and keep the drive connected."),self.machine.name];
    [alert addButtonWithTitle:compressed?VIMLocalized(@"diskmaintenance.compress-2", @"Compress"):VIMLocalized(@"diskmaintenance.reclaim-space-2", @"Reclaim Space")];[alert addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    VIMPresentAlert(alert,self.window,^(NSModalResponse response){
        if(response==NSAlertFirstButtonReturn)[self runDiskMaintenance:compressed];
    });
}
- (void)runDiskMaintenance:(BOOL)compressed {
    if(self.maintenanceWindow||[VIMDiskMaintenance hasActiveOperation])return;
    NSURL *image=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"Runtime/bin/qemu-img"];
    NSString *root=VIMDevelopmentSourceRoot();
    if(root.length) {
        NSString *runtime=[NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingPathComponent:@"Build/RuntimeLocation.plist"]][@"Directory"];
        if(!runtime.length){VIMPresentError([NSError errorWithDomain:@"VirtualIntelMac.Runtime" code:1 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"vimmachinesettings.open-the-complete-virtual-intel-mac-app-to-maintain", @"Open the complete Fensterwerk app to maintain its disks.")}],self.window);return;}
        image=[[NSURL fileURLWithPath:runtime] URLByAppendingPathComponent:@"qemu-img"];
    }
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,440,208) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.title=self.machine.name;window.releasedWhenClosed=NO;
    window.tabbingMode=NSWindowTabbingModeDisallowed;
    NSTextField *title=VIMText(compressed?VIMLocalized(@"diskmaintenance.compressing-disk-2", @"Compressing Disk"):VIMLocalized(@"diskmaintenance.reclaiming-disk-space-2", @"Reclaiming Disk Space"),YES);title.font=[NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    NSTextField *machine=VIMText(self.machine.name,NO);machine.lineBreakMode=NSLineBreakByTruncatingMiddle;machine.maximumNumberOfLines=1;machine.toolTip=self.machine.name;
    NSStackView *identity=VIMColumn(@[title,machine]);identity.spacing=4;
    NSStackView *header=[NSStackView stackViewWithViews:@[VIMDiskSymbol(28),identity]];header.spacing=14;header.alignment=NSLayoutAttributeCenterY;
    NSTextField *status=VIMText(VIMLocalized(@"diskmaintenance.checking-disk", @"Checking disk…"),NO);status.textColor=NSColor.labelColor;
    NSTextField *percentage=[NSTextField labelWithString:@""];percentage.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    percentage.textColor=NSColor.secondaryLabelColor;percentage.alignment=NSTextAlignmentRight;
    [percentage.widthAnchor constraintEqualToConstant:44].active=YES;
    NSStackView *statusRow=[NSStackView stackViewWithViews:@[status,percentage]];statusRow.spacing=12;statusRow.alignment=NSLayoutAttributeFirstBaseline;
    [status.widthAnchor constraintEqualToAnchor:statusRow.widthAnchor constant:-56].active=YES;
    NSTextField *explanation=VIMText(VIMLocalized(@"vimmachinesettings.the-original-disk-is-kept-until-the-operation-finishes", @"The original disk is kept until the operation finishes."),NO);explanation.font=[NSFont systemFontOfSize:11];
    NSProgressIndicator *progress=[NSProgressIndicator new];progress.style=NSProgressIndicatorStyleBar;progress.indeterminate=YES;
    progress.minValue=0;progress.maxValue=1;[progress startAnimation:nil];
    NSStackView *activity=VIMColumn(@[statusRow,progress]);activity.spacing=8;
    NSStackView *content=VIMColumn(@[header,activity,explanation]);content.spacing=20;content.translatesAutoresizingMaskIntoConstraints=NO;
    [window.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[[content.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:24],
        [content.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor constant:-24],
        [content.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:24],
        [content.bottomAnchor constraintEqualToAnchor:window.contentView.bottomAnchor constant:-24],
        [header.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [identity.widthAnchor constraintEqualToAnchor:header.widthAnchor constant:-50],
        [activity.widthAnchor constraintEqualToAnchor:content.widthAnchor],
        [statusRow.widthAnchor constraintEqualToAnchor:activity.widthAnchor],
        [progress.widthAnchor constraintEqualToAnchor:activity.widthAnchor],
        [explanation.widthAnchor constraintEqualToAnchor:content.widthAnchor]]];
    self.maintenanceWindow=window;
    NSError *error=nil;
    BOOL started=[VIMDiskMaintenance startForPackage:self.machine.URL identifier:self.machine.configuration[@"Identifier"] qemuImage:image compressed:compressed
        progress:^(NSString *phase,double fraction){
            status.stringValue=phase;percentage.stringValue=fraction<0?@"":[NSString stringWithFormat:@"%.0f%%",floor(fraction*100)];
            progress.accessibilityLabel=phase;
            progress.indeterminate=fraction<0;
            if(fraction<0)[progress startAnimation:nil];else {[progress stopAnimation:nil];progress.doubleValue=fraction;}
        } completion:^(NSDictionary *value,NSError *issue){
            [self.window endSheet:window];[window orderOut:nil];
            self.maintenanceWindow=nil;self.diskActivity=nil;
            [self diskMaintenanceFinished:value error:issue compressed:compressed];
        } error:&error];
    if(!started){self.maintenanceWindow=nil;VIMPresentError(error,self.window);return;}
    self.diskActivity=[VIMInstallationActivity beginWithReason:compressed?VIMLocalized(@"diskmaintenance.compressing-a-virtual-mac-disk", @"Compressing a VM disk"):VIMLocalized(@"diskmaintenance.reclaiming-virtual-mac-disk-space", @"Reclaiming VM disk space")];
    [self.window beginSheet:window completionHandler:nil];
}
- (void)diskMaintenanceFinished:(NSDictionary *)result error:(NSError *)failure compressed:(BOOL)compressed {
    [self readStorageSizes];[self render];
    [NSNotificationCenter.defaultCenter postNotificationName:@"VIMLibraryChanged" object:nil];
    if(self.completion)self.completion();
    if(failure){VIMPresentError(failure,self.window);return;}
    NSAlert *finished=[NSAlert new];finished.messageText=[result[@"Changed"] boolValue]?(compressed?VIMLocalized(@"diskmaintenance.disk-compressed", @"Disk compressed"):VIMLocalized(@"diskmaintenance.space-reclaimed", @"Space reclaimed")):VIMLocalized(@"diskmaintenance.no-additional-space-to-reclaim", @"No additional space to reclaim");
    if([result[@"Changed"] boolValue]) {
        NSString *(^size)(NSNumber *)=^NSString *(NSNumber *bytes){return [NSByteCountFormatter stringFromByteCount:bytes.longLongValue countStyle:NSByteCountFormatterCountStyleFile];};
        NSNumber *saved=@([result[@"BeforeBytes"] unsignedLongLongValue]-[result[@"AfterBytes"] unsignedLongLongValue]);
        finished.informativeText=[NSString stringWithFormat:VIMLocalized(@"diskmaintenance.saved-for-the-virtual-disk-s-capacity-is-unchanged", @"Saved %@ for “%@”. The virtual disk’s capacity is unchanged."),size(saved),self.machine.name];
        NSGridView *summary=[NSGridView gridViewWithViews:@[@[VIMText(VIMLocalized(@"diskmaintenance.before", @"Before"),NO),VIMText(size(result[@"BeforeBytes"]),NO)],
            @[VIMText(VIMLocalized(@"diskmaintenance.after", @"After"),NO),VIMText(size(result[@"AfterBytes"]),YES)]]];summary.columnSpacing=24;summary.rowSpacing=8;
        [summary columnAtIndex:1].xPlacement=NSGridCellPlacementTrailing;finished.accessoryView=summary;
    } else finished.informativeText=[NSString stringWithFormat:VIMLocalized(@"diskmaintenance.already-uses-the-same-or-less-storage-its-original-disk-was-kept", @"“%@” already uses the same or less storage. Its original disk was kept."),self.machine.name];
    [finished addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")];VIMPresentAlert(finished,self.window,nil);
}
- (NSView *)sharingContentForHost:(BOOL)host files:(BOOL)files {
    NSDictionary *network=[VIMSession networkDetailsForMachine:self.machine];BOOL shared=[network[@"Mode"] isEqual:@"shared"];
    NSInteger hostVersion=NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    NSString *hostSettings=hostVersion>=13?VIMLocalized(@"settings.system-settings-general-sharing", @"System Settings → General → Sharing"):VIMLocalized(@"settings.system-preferences-sharing", @"System Preferences → Sharing");
    if(host) {
        BOOL windowsFileSharing=files&&
            [@[@"tiger",@"leopard",@"snowleopard"] containsObject:self.machine.guest];
        NSString *sharingInstructions=windowsFileSharing?
            VIMLocalized(@"settings.1-on-this-mac-go-to-system-settings-general-sharing", @"1. On this Mac, go to System Settings → General → Sharing. Click the info button next to File Sharing and turn it on. Click Options, turn on SMB sharing, then select your account under Windows File Sharing and enter its password."):
            [NSString stringWithFormat:VIMLocalized(@"settings.1-on-this-mac-open-and-enable", @"1. On this Mac, open %@ and enable %@."),hostSettings,files?VIMLocalized(@"settings.file-sharing", @"File Sharing"):VIMLocalized(@"settings.remote-login", @"Remote Login")];
        NSString *username=[NSUserName() stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
        NSString *hostIP=network[@"HostAddress"];
        NSString *address=hostIP.length?(files?[@"smb://" stringByAppendingString:hostIP]:[NSString stringWithFormat:@"ssh -l '%@' %@",username,hostIP]):@"";
        if(!files&&self.machine.preMetalGuest&&hostIP.length)
            address=[NSString stringWithFormat:@"'/Library/Application Support/Virtual Intel Mac/GuestTools/guest-ssh' -l '%@' %@",username,hostIP];
        NSButton *copy=[self button:files?VIMLocalized(@"settings.copy-address", @"Copy Address"):VIMLocalized(@"settings.copy-command", @"Copy Command") action:@selector(copyConnection:)];copy.identifier=address;
        copy.enabled=address.length>0;
        NSURLComponents *connection=[NSURLComponents new];connection.scheme=files?@"smb":@"ssh";connection.host=hostIP;if(!files)connection.user=NSUserName();
        NSButton *open=[self button:files?VIMLocalized(@"settings.open-in-finder", @"Open in Finder"):VIMLocalized(@"settings.open-in-terminal", @"Open in Terminal") action:@selector(openGuestConnection:)];open.identifier=address.length?connection.URL.absoluteString:@"";open.enabled=[network[@"Connected"] boolValue]&&address.length;
        NSStackView *actions=[NSStackView stackViewWithViews:self.machine.windowsGuest?@[copy]:@[open,copy]];actions.spacing=12;
        return VIMColumn(@[VIMText(files?VIMLocalized(@"settings.open-this-mac-s-files-inside-the-virtual-mac", @"Open this Mac’s files inside the VM"):VIMLocalized(@"settings.connect-to-this-mac-from-the-virtual-mac", @"Connect to this Mac from the VM"),YES),
            VIMText(sharingInstructions,NO),
            [self button:VIMLocalized(@"settings.open-sharing-settings", @"Open Sharing Settings") action:@selector(openSharing:)],
            VIMText(files?VIMLocalized(@"settings.2-in-the-virtual-mac-s-finder-choose-go-connect", @"2. In the VM’s Finder, choose Go → Connect to Server and enter:"):VIMLocalized(@"settings.2-in-the-virtual-mac-s-terminal-run", @"2. In the VM’s Terminal, run:"),NO),
            VIMText(address.length?address:VIMLocalized(@"settings.start-the-virtual-mac-and-connect-its-network-to-discover", @"Start the VM and connect its network to discover this Mac’s address."),NO),actions,VIMText(VIMLocalized(@"settings.use-this-mac-s-account-and-password-not-the-virtual", @"Use this Mac’s account and password, not the VM’s."),NO)]);
    }
    NSString *key=files?@"FileSharingEnabled":@"SSHEnabled";
    NSString *portKey=files?@"FileSharingPort":@"SSHPort";
    NSNumber *port=(self.renderValues?:self.machine.editableConfiguration)[portKey];
    NSButton *enabled=[self toggle:key title:files?VIMLocalized(@"settings.allow-connections-to-this-virtual-mac-s-shared-files", @"Allow connections to this VM’s shared files"):VIMLocalized(@"settings.allow-ssh-connections-to-this-virtual-mac", @"Allow SSH connections to this VM")];
    NSString *address=@"";
    NSString *guestIP=[network[@"GuestAddresses"] firstObject];
    if(!shared)address=guestIP.length?(files?[@"smb://" stringByAppendingString:guestIP]:[NSString stringWithFormat:@"ssh -l '%@' %@",self.guestUsername,guestIP]):@"";
    else if(port)address=files?[VIMSMBService URLForMachine:self.machine].absoluteString:
        [NSString stringWithFormat:@"ssh -p %@ -l '%@' 127.0.0.1",port,self.guestUsername];
    BOOL tigerSharing=files&&[self.machine.guest isEqual:@"tiger"];
    if(tigerSharing&&self.guestUsername.length&&address.length) {
        // A current host can mount Tiger's home share and transfer files,
        // but its server-browser request to Tiger's native Samba can fail.
        // Connect to the actual share rather than enumerating the server.
        NSURLComponents *home=[NSURLComponents new];home.scheme=@"smb";
        home.host=shared?@"127.0.0.1":guestIP;home.port=shared?port:nil;
        home.user=self.guestUsername;home.path=[@"/" stringByAppendingString:self.guestUsername];
        address=home.URL.absoluteString;
    }
    if(!files&&self.machine.preMetalGuest&&address.length){
        NSString *user=[self.guestUsername stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
        // Stock 13F34 advertises AES-GCM but its sshd aborts when using it.
        // Keep period crypto options and the known-host identity VM-scoped;
        // never weaken the user's global SSH configuration.
        address=[NSString stringWithFormat:@"ssh -o HostKeyAlgorithms=+ssh-rsa -c aes128-ctr -o HostKeyAlias=vim-%@ -p %@ -l '%@' '%@'",
            [self.machine.configuration[@"Identifier"] lowercaseString],shared?port:@22,user,shared?@"127.0.0.1":guestIP];
    }
    NSButton *copy=[self button:files?VIMLocalized(@"settings.copy-address", @"Copy Address"):VIMLocalized(@"settings.copy-command", @"Copy Command") action:@selector(copyConnection:)];copy.identifier=address;
    copy.enabled=address.length&&(files||self.guestUsername.length>0);
    NSURLComponents *connection=[NSURLComponents new];connection.scheme=files?@"smb":@"ssh";connection.host=@"127.0.0.1";connection.port=port;if(!files)connection.user=self.guestUsername;
    if(!shared){connection.host=guestIP;connection.port=nil;}
    NSButton *open=[self button:files?VIMLocalized(@"settings.open-in-finder", @"Open in Finder"):VIMLocalized(@"settings.open-in-terminal", @"Open in Terminal") action:@selector(openConnection:)];open.identifier=files||self.machine.preMetalGuest?address:(address.length?connection.URL.absoluteString:@"");open.enabled=[network[@"Connected"] boolValue]&&(!shared||enabled.state==NSControlStateValueOn)&&address.length&&(files||self.guestUsername.length>0);
    NSStackView *actions=[NSStackView stackViewWithViews:@[open,copy]];actions.spacing=12;
    NSString *enableSharing=tigerSharing?VIMLocalized(@"vimmachinesettings.1-in-the-virtual-mac-open-system-preferences-sharing", @"1. In the VM, open System Preferences → Sharing and turn on Windows Sharing for your account."):
        VIMLocalized(@"settings.1-in-the-virtual-mac-open-system-preferences-sharing-and", @"1. In the VM, open System Preferences → Sharing and turn on File Sharing. In Options, enable SMB for your account.");
    NSMutableArray *views=[NSMutableArray arrayWithArray:@[VIMText(files?VIMLocalized(@"settings.open-the-virtual-mac-s-files-on-this-mac", @"Open the VM’s files on this Mac"):VIMLocalized(@"settings.connect-to-the-virtual-mac-with-ssh", @"Connect to the VM with SSH"),YES),
        VIMText(files?enableSharing:self.machine.windowsGuest?VIMLocalized(@"settings.ssh-windows-server", @"1. In Windows, install the optional feature “OpenSSH Server” and start its service."):VIMLocalized(@"settings.1-in-the-virtual-mac-open-system-preferences-sharing-and-2", @"1. In the VM, open System Preferences → Sharing and turn on Remote Login."),NO)]];
    if(files) {
        [views addObject:[self guestSettingsButton:VIMLocalized(@"settings.open-sharing-in-virtual-mac", @"Open Sharing in VM…") pane:@"sharing"]];
    }
    if(!files) {
        NSButton *automatic=[self button:VIMLocalized(@"settings.set-up-remote-login", @"Set Up Remote Login…") action:@selector(enableGuestRemoteLogin:)];
        automatic.enabled=[VIMSession isRunningMachine:self.machine];
        automatic.toolTip=VIMLocalized(@"settings.uses-the-built-in-guest-tools-start-the-virtual-mac", @"Uses the built-in guest tools. Start the VM first.");
        if(!self.machine.windowsGuest)[views addObject:automatic]; // macOS guest tools only
        NSTextField *username=[self field:@"GuestUsername" value:self.guestUsername];username.placeholderString=VIMLocalized(@"settings.guest-account-short-name", @"Guest account short name");
        username.accessibilityLabel=VIMLocalized(@"settings.guest-account-short-name", @"Guest account short name");[views addObject:username];
    }
    if(shared){
        NSButton *advanced=[self button:VIMLocalized(@"settings.advanced", @"Advanced…") action:@selector(toggleAdvancedSharing:)];
        advanced.tag=files?0:1;[actions addArrangedSubview:advanced];
    }
    [views addObjectsFromArray:@[VIMText(files?VIMLocalized(@"settings.2-on-this-mac-connect-using-the-virtual-mac-s", @"2. On this Mac, connect using the VM’s account and password:"):VIMLocalized(@"settings.2-run-this-command-in-terminal-on-this-mac", @"2. Run this command in Terminal on this Mac:"),NO),
        VIMText(!files&&!self.guestUsername.length?VIMLocalized(@"settings.enter-your-guest-account-s-short-name-above", @"Enter your guest account’s short name above."):(address.length?address:VIMLocalized(@"settings.start-the-virtual-mac-and-wait-for-its-network-address", @"Start the VM and wait for its network address.")),NO),actions]];
    if(shared&&enabled.state!=NSControlStateValueOn)[views addObject:VIMText(VIMLocalized(@"settings.local-connections-are-turned-off-enable-them-in-advanced-then", @"Local connections are turned off. Enable them in Advanced, then restart this VM."),NO)];
    if(!shared)[views addObject:VIMText(VIMLocalized(@"settings.connect-directly-using-the-address-above-service-access-is-controlled", @"Connect directly using the address above. Service access is controlled by Sharing and Firewall settings inside the VM; local port forwarding is not used."),NO)];
    return VIMColumn(views);
}
- (NSView *)windowsSharedFoldersPane {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
    NSButton *enabled=[self toggle:@"SharedFoldersEnabled" title:VIMLocalized(@"settings.enable-vmware-shared-folders", @"Enable Shared Folders (\\\\vmware-host\\Shared Folders)")];
    NSTextField *sectionTitle=VIMText(VIMLocalized(@"settings.shared-folders", @"Shared Folders"),YES);
    [sectionTitle setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [sectionTitle setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *addBtn=[self button:VIMLocalized(@"settings.add-folder", @"Add Folder…") action:@selector(addWindowsSharedFolder:)];
    [addBtn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [addBtn setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *headerRow=[NSStackView stackViewWithViews:@[sectionTitle,addBtn]];
    headerRow.orientation=NSUserInterfaceLayoutOrientationHorizontal;
    headerRow.alignment=NSLayoutAttributeCenterY;
    headerRow.distribution=NSStackViewDistributionFill;
    headerRow.spacing=12;
    [headerRow setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    NSMutableArray<NSView *> *rows=[NSMutableArray arrayWithObjects:enabled,headerRow,nil];
    NSArray<NSDictionary *> *folders=c[@"SharedFolders"]?:@[];
    NSArray *liveFolders=[VIMSession runningVMwareToolsForMachine:self.machine].sharedFolders;
    if(!folders.count) {
        [rows addObject:VIMText(VIMLocalized(@"settings.no-shared-folders-configured", @"No shared folders added. Add a folder to access it in Windows at \\\\vmware-host\\Shared Folders."),NO)];
    } else {
        NSMutableArray<NSView *> *cards=[NSMutableArray arrayWithCapacity:folders.count];
        for(NSDictionary *entry in folders) {
            NSString *name=entry[@"Name"]?:@"";
            NSString *path=entry[@"Path"]?:@"";
            NSControlStateValue permission=[VIMSession readOnlyStateForFolder:entry liveFolders:liveFolders];
            NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil]];
            icon.imageScaling=NSImageScaleProportionallyDown;
            [icon.widthAnchor constraintEqualToConstant:18].active=YES;
            [icon.heightAnchor constraintEqualToConstant:18].active=YES;
            [icon setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
            [icon setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

            NSTextField *titleLabel=[NSTextField labelWithString:name];
            titleLabel.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
            titleLabel.usesSingleLineMode=YES;
            titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
            titleLabel.toolTip=name;
            [titleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

            NSTextField *pathLabel=[NSTextField labelWithString:path];
            pathLabel.font=[NSFont systemFontOfSize:11];
            pathLabel.textColor=NSColor.secondaryLabelColor;
            pathLabel.usesSingleLineMode=YES;
            pathLabel.lineBreakMode=NSLineBreakByTruncatingMiddle;
            pathLabel.toolTip=path;
            [pathLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [pathLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

            NSStackView *textCol=VIMColumn(@[titleLabel,pathLabel]);
            textCol.spacing=2;
            [textCol setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [textCol setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [textCol setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
            [titleLabel.widthAnchor constraintLessThanOrEqualToAnchor:textCol.widthAnchor].active=YES;
            [pathLabel.widthAnchor constraintLessThanOrEqualToAnchor:textCol.widthAnchor].active=YES;

            NSButton *roBox=[NSButton checkboxWithTitle:VIMLocalized(@"settings.read-only", @"Read-Only") target:self action:@selector(toggleWindowsSharedFolderReadOnly:)];
            roBox.identifier=name;
            if(permission==NSControlStateValueMixed) {
                roBox.allowsMixedState=YES;
                roBox.toolTip=VIMLocalized(@"settings.folder-access-mismatch", @"The running VM’s access differs from the saved permission. Check access before using this folder.");
            }
            roBox.state=permission;
            roBox.controlSize=NSControlSizeSmall;
            roBox.font=[NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
            NSButton *revealBtn=[self button:VIMLocalized(@"settings.show", @"Show") action:@selector(revealWindowsSharedFolder:)];
            revealBtn.identifier=path;revealBtn.controlSize=NSControlSizeSmall;
            NSButton *removeBtn=[self button:VIMLocalized(@"settings.remove", @"Remove") action:@selector(removeWindowsSharedFolder:)];
            removeBtn.identifier=name;removeBtn.controlSize=NSControlSizeSmall;
            roBox.cell.representedObject=entry;
            removeBtn.cell.representedObject=entry;
            for(NSControl *ctrl in @[roBox,revealBtn,removeBtn]) {
                [ctrl setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
                [ctrl setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
            }

            NSStackView *row=[NSStackView stackViewWithViews:@[icon,textCol,roBox,revealBtn,removeBtn]];
            row.orientation=NSUserInterfaceLayoutOrientationHorizontal;
            row.distribution=NSStackViewDistributionFill;
            row.spacing=8;row.alignment=NSLayoutAttributeCenterY;
            row.translatesAutoresizingMaskIntoConstraints=NO;
            [row setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];

            VIMSharedFolderCardView *card=[VIMSharedFolderCardView new];
            card.translatesAutoresizingMaskIntoConstraints=NO;
            [card setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
            [card setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
            [card addSubview:row];
            [NSLayoutConstraint activateConstraints:@[
                [row.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
                [row.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
                [row.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
                [row.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
            ]];
            [cards addObject:card];
        }
        NSStackView *cardsCol=VIMColumn(cards);
        cardsCol.spacing=8;
        [cardsCol setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
        for(NSView *card in cards) {
            NSLayoutConstraint *w=[card.widthAnchor constraintEqualToAnchor:cardsCol.widthAnchor];
            w.priority=999;w.active=YES;
        }
        [rows addObject:cardsCol];
    }
    NSStackView *col=VIMColumn(rows);
    col.spacing=12;
    [col setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    for(NSView *v in rows) {
        if(v!=enabled) {
            NSLayoutConstraint *w=[v.widthAnchor constraintEqualToAnchor:col.widthAnchor];
            w.priority=999;w.active=YES;
        }
    }
    return col;
}
// Folder and text exchange for a Windows without VMware Tools.
- (NSView *)exchangeSection {
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration,*summary=VIMFWSummary(c);
    BOOL stopped=![VIMSession isRunningMachine:self.machine];
    NSMutableArray *folders=[NSMutableArray array];
    for(NSDictionary *folder in c[@"SharedFolders"]?:@[])
        [folders addObject:@[folder[@"Name"],[folder[@"Name"] stringByAppendingString:[folder[@"ReadOnly"] boolValue]?VIMLocalized(@"fw.value.read-only", @" (read only)"):@""]]];
    if(!folders.count)[folders addObject:@[@"",VIMLocalized(@"fw.value.no-folder", @"No folder set")]];
    NSButton *drive=[self check:@"DriveShareEnabled" title:VIMLocalized(@"fw.pane.drive", @"Mac folder as a drive in Windows") on:[summary[@"DriveShareEnabled"] boolValue]];
    NSPopUpButton *folder=[self choice:@"DriveFolderName" options:folders value:summary[@"DriveFolder"][@"Name"]?:@""];
    NSButton *text=[self check:@"TextClipboardEnabled" title:VIMLocalized(@"fw.setting.text-clipboard", @"Clipboard for text") on:[summary[@"TextClipboardEnabled"] boolValue]];
    drive.enabled=text.enabled=stopped;folder.enabled=stopped&&[summary[@"DriveFolder"] count]>0;
    NSString *problem=[VIMFWExchange wantedForConfiguration:c]?[VIMFWExchange problemForConfiguration:c]:nil;
    NSTextField *hint=VIMText(problem?:VIMLocalized(@"fw.pane.exchange-hint", @"Needs the SPICE WebDAV service in Windows (UTM guest tools). Claude can set up the rest: “Set up sharing in Windows.”"),NO);
    if(problem)hint.textColor=NSColor.systemRedColor;
    return VIMSection(VIMIsARMGuest(self.machine.guest)?VIMLocalizedLabel(@"Sharing"):VIMLocalized(@"settings.exchange-without-tools", @"Without VMware Tools"),@[hint,drive,folder,text,[self stoppedHint]]);
}
- (NSView *)sharingPage {
    BOOL windows=self.machine.windowsGuest;NSMutableArray *sections=[NSMutableArray array];
    // VMware Tools gibt es für ARM nicht: dort bleibt nur der Austausch ohne sie.
    if(windows&&VIMIsARMGuest(self.machine.guest))return VIMColumn(@[[self exchangeSection]]);
    if(windows)[sections addObject:[self windowsSharedFoldersPane]];
    else for(NSNumber *host in @[@YES,@NO])[sections addObject:[self sharingContentForHost:host.boolValue files:YES]];
    [sections addObject:VIMSection(VIMLocalizedLabel(@"Clipboard"),@[[self toggle:windows?@"ClipboardSyncEnabled":@"ClipboardEnabled" title:VIMLocalized(@"settings.share-copied-text-with-this-mac", @"Share copied text with this Mac")]])];
    if(windows)[sections addObject:[self exchangeSection]];
    for(NSNumber *host in @[@NO,@YES])[sections addObject:[self sharingContentForHost:host.boolValue files:NO]];
    return VIMPage(sections);
}
- (NSView *)claudePage {
    NSDictionary *summary=VIMFWSummary(self.renderValues?:self.machine.editableConfiguration);BOOL asks=[summary[@"MCPAccess"] isEqual:@"ask"];
    NSPopUpButton *access=[self choice:@"MCPAccess" options:@[@[@"off",VIMLocalized(@"fw.pane.access-off", @"No access")],@[@"read",VIMLocalized(@"fw.pane.access-read", @"View only")],@[@"ask",VIMLocalized(@"fw.pane.access-ask", @"Control, asking on the Mac")]] value:summary[@"MCPAccess"]];
    NSButton *rights=[NSButton buttonWithTitle:VIMLocalized(@"fw.pane.rights", @"Permissions…") target:self.actions action:@selector(editRights:)];rights.enabled=asks;
    NSButton *copy=[NSButton buttonWithTitle:VIMLocalized(@"fw.pane.copy-mcp", @"Copy MCP Entry") target:self.actions action:@selector(copyMCP:)];
    NSMutableArray *rows=[NSMutableArray arrayWithArray:@[@[VIMCaption(VIMLocalized(@"settings.claude-access", @"Access:")),access],@[NSGridCell.emptyContentView,rights]]];
    NSString *granted=asks?self.actions.rightsSummary:nil;
    if(granted)[rows addObject:@[NSGridCell.emptyContentView,VIMHint(granted)]];
    [rows addObject:@[VIMCaption(VIMLocalized(@"settings.claude-connection", @"Connection:")),copy]];
    [rows addObject:@[NSGridCell.emptyContentView,VIMHint(VIMLocalized(@"settings.claude-connection-hint", @"Paste the entry into the MCP configuration of the Claude app. It is the same for all VMs."))]];
    return VIMPage(@[VIMForm(rows)]);
}
- (void)convertVM:(id)sender { VIMFWOfferConversion(self.machine,self.window,nil); }
- (void)saveFullBackup:(id)sender { [VIMFWFullBackup saveMachine:self.machine window:self.window]; }
- (void)restoreFullBackup:(id)sender { [VIMFWFullBackup chooseForWindow:self.window]; }
- (NSView *)transferPage {
    BOOL stopped=![VIMSession isRunningMachine:self.machine];
    NSButton *export=[NSButton buttonWithTitle:VIMLocalized(@"fw.pane.export", @"Export VM…") target:self.actions action:@selector(export:)];export.enabled=stopped;
    NSButton *log=[NSButton buttonWithTitle:VIMLocalized(@"fw.pane.log", @"Change Log…") target:self.actions action:@selector(showProtocol:)];
    NSMutableArray *sections=[NSMutableArray arrayWithObject:VIMSection(VIMLocalized(@"settings.whole-vm", @"Whole VM"),@[
        VIMText(VIMLocalized(@"fw.pane.move-hint", @"All settings and the log are stored in the VM and move with it."),NO),
        [NSStackView stackViewWithViews:@[export,log]]])];
    NSButton *pack=[NSButton buttonWithTitle:VIMLocalized(@"fw.archive.menu-save", @"Back Up Whole VM…") target:self action:@selector(saveFullBackup:)];pack.enabled=stopped;
    NSButton *unpack=[NSButton buttonWithTitle:VIMLocalized(@"fw.archive.menu-restore", @"Restore VM…") target:self action:@selector(restoreFullBackup:)];
    [sections addObject:VIMSection(VIMLocalized(@"fw.archive.section", @"Compact backup"),@[
        VIMText(VIMLocalized(@"fw.archive.section-hint", @"The whole VM in one strongly compressed .fewx file."),NO),
        [NSStackView stackViewWithViews:@[pack,unpack]]])];
    if(VIMFWCanConvert(self.machine)) {
        NSButton *convert=[NSButton buttonWithTitle:VIMLocalized(@"fw.convert.menu", @"Convert to .fewe…") target:self action:@selector(convertVM:)];convert.enabled=stopped;
        [sections addObject:VIMSection(VIMLocalized(@"fw.convert.section", @"File format"),@[
            VIMText(VIMLocalized(@"fw.convert.hint", @"This VM uses the older .vintelmac format and keeps working. As a .fewe file it opens on any Mac with Fensterwerk."),NO),convert])];
    }
    NSButton *save=[NSButton buttonWithTitle:VIMLocalized(@"fw.backup.save", @"Back Up Configuration…") target:self action:@selector(saveConfiguration:)];
    NSButton *import=[NSButton buttonWithTitle:VIMLocalized(@"fw.backup.import", @"Import Configuration…") target:self action:@selector(importConfiguration:)];import.enabled=stopped;
    NSMutableArray *commands=[NSMutableArray arrayWithObjects:save,import,nil];
    if([VIMFWBackup canUndoForMachine:self.machine]) {
        NSButton *undo=[NSButton buttonWithTitle:VIMLocalized(@"fw.backup.undo", @"Undo Import…") target:self action:@selector(undoImport:)];undo.enabled=stopped;
        [commands addObject:undo];
    }
    [sections addObject:VIMSection(VIMLocalized(@"fw.backup.section", @"Settings only"),@[
        VIMText(VIMLocalized(@"fw.backup.section-hint", @"A small file with the settings, without the Windows disk."),NO),
        [NSStackView stackViewWithViews:commands]])];
    if(self.machine.windowsGuest) {
        NSMutableArray *rows=[NSMutableArray array];
        for(NSArray *entry in [self.actions identitySummary:self.renderValues?:self.machine.editableConfiguration]) {
            NSTextField *value=[NSTextField labelWithString:entry[1]];value.selectable=YES;value.lineBreakMode=NSLineBreakByTruncatingMiddle;value.toolTip=entry[1];
            [value.widthAnchor constraintLessThanOrEqualToConstant:VIMSettingsControl].active=YES;
            [rows addObject:@[VIMCaption([entry[0] stringByAppendingString:@":"]),value]];
        }
        NSButton *edit=[NSButton buttonWithTitle:VIMLocalized(@"settings.edit", @"Edit…") target:self.actions action:@selector(editIdentity:)];edit.enabled=stopped;
        [rows addObject:@[NSGridCell.emptyContentView,edit]];[rows addObject:@[NSGridCell.emptyContentView,[self stoppedHint]]];
        [sections addObject:VIMSection(VIMLocalized(@"fw.identity.title", @"Hardware identifiers"),@[
            VIMText(VIMLocalized(@"settings.identity-purpose", @"For moving a PC you own into a VM."),NO),VIMForm(rows)])];
    }
    return VIMPage(sections);
}
- (void)saveConfiguration:(id)sender {[VIMFWBackup saveMachine:self.machine library:@[] window:self.window];}
- (void)importConfiguration:(id)sender {[VIMFWBackup chooseForMachine:self.machine library:@[] window:self.window];}
- (void)undoImport:(id)sender {[VIMFWBackup undoForMachine:self.machine window:self.window];}
- (NSView *)contentForPage {
    NSString *page=self.page;
    if([page isEqual:@"General"])return [self generalPage];
    if([page isEqual:@"Display"])return [self displayPage];
    if([page isEqual:@"Storage"])return [self storagePage];
    if([page isEqual:@"Network"])return [self networkPage];
    if([page isEqual:@"Sound"])return [self soundPage];
    if([page isEqual:@"Input"])return [self inputPage];
    if([page isEqual:@"Sharing"])return [self sharingPage];
    if([page isEqual:@"Claude"])return [self claudePage];
    if([page isEqual:@"Transfer"])return [self transferPage];
    return [self systemPage];
}
- (void)presentEditor:(VIMConfigurationSheet *)sheet {
    if(self.window.attachedSheet)return;
    self.editorSheet=sheet;__weak typeof(self) weakSelf=self;
    [self.window beginSheet:sheet.window completionHandler:^(NSModalResponse response){weakSelf.editorSheet=nil;}];
}
- (void)toggleAdvancedSharing:(NSButton *)sender {
    [self.window makeFirstResponder:nil];if(self.invalidField)return;
    BOOL files=sender.tag==0;NSString *key=files?@"FileSharingEnabled":@"SSHEnabled",*portKey=files?@"FileSharingPort":@"SSHPort";
    NSDictionary *c=self.renderValues?:self.machine.editableConfiguration;
    BOOL wasEnabled=c[key]?[c[key] boolValue]:YES;
    NSButton *allowed=[NSButton checkboxWithTitle:files?VIMLocalized(@"settings.allow-connections-to-shared-files", @"Allow connections to shared files"):VIMLocalized(@"settings.allow-ssh-connections", @"Allow SSH connections") target:nil action:nil];allowed.state=wasEnabled;
    NSString *initialPort=VIMSuggestedForwardPort(portKey,c,self.machine.URL).stringValue?:@"";
    NSTextField *field=[NSTextField textFieldWithString:initialPort];[field.widthAnchor constraintEqualToConstant:100].active=YES;
    NSGridView *grid=[NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:VIMLocalized(@"settings.local-port", @"Local port:")],field]]];grid.columnSpacing=12;
    grid.rowAlignment=NSGridRowAlignmentFirstBaseline;
    [grid columnAtIndex:0].width=80;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;[grid columnAtIndex:1].xPlacement=NSGridCellPlacementLeading;
    [grid.widthAnchor constraintEqualToConstant:240].active=YES;
    NSTextField *explanation=VIMText(VIMLocalized(@"settings.accessible-only-from-this-mac-changes-take-effect-at-the", @"Accessible only from this Mac. Changes take effect at the next start."),NO);
    [explanation.widthAnchor constraintEqualToConstant:360].active=YES;
    VIMConfigurationSheet *sheet=[[VIMConfigurationSheet alloc] initWithTitle:files?VIMLocalized(@"settings.file-sharing-advanced", @"File Sharing — Advanced"):VIMLocalized(@"settings.remote-login-advanced", @"Remote Login — Advanced")
        content:VIMColumn(@[allowed,grid,explanation])];
    __weak typeof(self) weakSelf=self;
    sheet.save=^BOOL(NSWindow *window){
        BOOL enabled=allowed.state==NSControlStateValueOn;
        NSMutableDictionary *changes=[NSMutableDictionary dictionary];
        if(enabled!=wasEnabled)changes[key]=@(enabled);
        // A suggestion is not an assignment. Preserve any custom port set
        // while the sheet was open unless the user edited that field.
        NSNumber *current=weakSelf.machine.editableConfiguration[portKey];
        NSError *error=nil;
        if(![field.stringValue isEqual:initialPort]||(enabled&&!wasEnabled&&!current)) {
            NSScanner *scanner=[NSScanner scannerWithString:field.stringValue];long long value=0;
            if(![scanner scanLongLong:&value]||!scanner.isAtEnd||value<1024||value>65535)
                error=[NSError errorWithDomain:@"VirtualIntelMac.Settings" code:1 userInfo:@{@"Reason":@"InvalidValue",@"Setting":portKey,NSLocalizedDescriptionKey:VIMLocalized(@"settings.enter-a-local-port-from-1024-to-65535", @"Enter a local port from 1024 to 65535.")}];
            else if(![current isEqual:@(value)])changes[portKey]=@(value);
        }
        if(!error&&!changes.count)return YES;
        if(!error)[weakSelf.machine saveSettings:changes error:&error];
        if(error){VIMPresentError(error,window);if(!error.userInfo[@"RetryMachine"])return NO;}
        [weakSelf render];return YES;
    };[self presentEditor:sheet];
}
- (NSPopUpButton *)audioPopup:(BOOL)input {
    NSPopUpButton *popup=[NSPopUpButton new];popup.identifier=input?@"AudioInputDevice":@"AudioOutputDevice";
    popup.target=self;popup.action=@selector(audioChanged:);[popup.widthAnchor constraintEqualToConstant:240].active=YES;
    [popup addItemWithTitle:VIMLocalized(@"app.default", @"Default")];popup.lastItem.representedObject=@"default";
    NSString *selected=VIMAudioSelection(self.machine.editableConfiguration,input);
    for(NSDictionary *device in VIMHostAudioDevices(input)) {
        [popup addItemWithTitle:device[@"Name"]];popup.lastItem.representedObject=device[@"UID"];
    }
    NSMenuItem *choice=nil;for(NSMenuItem *item in popup.itemArray)if([item.representedObject isEqual:selected])choice=item;
    if(!choice&&![selected isEqual:@"disabled"]){[popup addItemWithTitle:VIMLocalized(@"settings.selected-device-disconnected", @"Selected Device (Disconnected)")];choice=popup.lastItem;choice.representedObject=selected;}
    [popup.menu addItem:NSMenuItem.separatorItem];
    [popup addItemWithTitle:VIMLocalized(@"settings.disconnected", @"Disconnected")];popup.lastItem.representedObject=@"disabled";
    if([selected isEqual:@"disabled"])choice=popup.lastItem;
    [popup selectItem:choice];return popup;
}
- (void)audioChanged:(NSPopUpButton *)sender {
    [self commitSettings:@{@"AudioEnabled":@YES,sender.identifier:sender.selectedItem.representedObject}];
}
- (void)networkChanged:(NSPopUpButton *)sender {
    BOOL connected=sender.indexOfSelectedItem!=0;
    NSString *mode=connected?@[@"shared",@"host",@"bridged"][sender.indexOfSelectedItem-1]:VIMNetworkMode(self.machine.editableConfiguration);
    [VIMSession changeNetworkMode:mode connected:connected machine:self.machine window:self.window completion:^(NSError *error){
        if(error){VIMPresentError(error,self.window);[self render];}
    }];
}
- (void)bridgeChanged:(NSPopUpButton *)sender {
    if([self commitSettings:@{@"BridgeInterface":sender.selectedItem.representedObject?:@""}]) {
        if([VIMSession isRunningMachine:self.machine]) {
            NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"settings.restart-to-change-the-bridge-interface", @"Restart to change the bridge interface");alert.informativeText=VIMLocalized(@"settings.your-selection-is-saved-for-the-next-start", @"Your selection is saved for the next start.");[alert addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")];VIMPresentAlert(alert,self.window,nil);
        }[self render];
    }
}
- (void)generateMAC:(NSButton *)sender {
    uint8_t bytes[6];arc4random_buf(bytes,sizeof(bytes));bytes[0]=(bytes[0]|2)&0xfe;
    NSTextField *field=(id)sender.cell.representedObject;
    field.stringValue=[NSString stringWithFormat:@"%02X:%02X:%02X:%02X:%02X:%02X",bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5]];
}
- (void)networkAdvanced:(id)sender {
    NSTextField *mac=[NSTextField textFieldWithString:VIMNetworkMACAddress(self.machine.editableConfiguration)];[mac.widthAnchor constraintEqualToConstant:175].active=YES;
    NSButton *generate=[self button:VIMLocalized(@"ui.generate", @"Generate") action:@selector(generateMAC:)];generate.cell.representedObject=mac;
    NSStackView *macRow=[NSStackView stackViewWithViews:@[mac,generate]];macRow.spacing=12;
    macRow.alignment=NSLayoutAttributeFirstBaseline;
    NSString *model=VIMNetworkDeviceModel(self.machine.guest,self.machine.editableConfiguration);
    BOOL virtio=[model isEqual:@"virtio-net-pci"],realtek=[model isEqual:@"rtl8139"];
    NSPopUpButton *type=[NSPopUpButton new];[type addItemWithTitle:virtio?@"VirtIO Network":realtek?@"Realtek RTL8139 Fast Ethernet":@"Intel 82545EM Gigabit Ethernet"];
    type.toolTip=virtio?@"QEMU virtio-net-pci · PCI 1AF4:1041":realtek?@"QEMU rtl8139 · PCI 10EC:8139":@"QEMU e1000-82545em · PCI 8086:100F";
    NSGridView *grid=[NSGridView gridViewWithViews:@[@[[NSTextField labelWithString:@"MAC:"],macRow],@[[NSTextField labelWithString:VIMLocalized(@"settings.type", @"Type:")],type]]];grid.rowSpacing=16;grid.columnSpacing=12;[grid columnAtIndex:0].xPlacement=NSGridCellPlacementTrailing;
    // A stack's bounds and a popup's bezel are not text baselines. Align the
    // captions with the actual editable/control text, not their outer frames.
    for(NSInteger row=0;row<2;row++) {
        NSGridCell *caption=[grid cellAtColumnIndex:0 rowIndex:row];
        caption.yPlacement=NSGridCellPlacementNone;
        caption.customPlacementConstraints=@[[caption.contentView.firstBaselineAnchor constraintEqualToAnchor:(row==0?mac:type).firstBaselineAnchor]];
    }
    VIMConfigurationSheet *sheet=[[VIMConfigurationSheet alloc] initWithTitle:VIMLocalized(@"ui.network-advanced", @"Network — Advanced") content:VIMColumn(@[grid,VIMText(VIMLocalized(@"settings.changes-take-effect-the-next-time-this-mac-starts", @"Changes take effect the next time this VM starts."),NO)])];
    __weak typeof(self) weakSelf=self;
    sheet.save=^BOOL(NSWindow *window){
        NSError *error=nil;
        if(!VIMNetworkMACAddressIsValid(mac.stringValue))error=[NSError errorWithDomain:@"VirtualIntelMac.Settings" code:1 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"settings.enter-a-valid-mac-address-such-as-52-54-00", @"Enter a valid MAC address, such as 52:54:00:12:34:56. Use a unicast address unique to this network.")}];
        if(!error)[weakSelf.machine saveSettings:@{@"MACAddress":mac.stringValue.uppercaseString} error:&error];
        if(error){VIMPresentError(error,window);if(!error.userInfo[@"RetryMachine"])return NO;}[weakSelf render];return YES;
    };[self presentEditor:sheet];
}
- (void)opticalChanged:(NSPopUpButton *)sender {
    NSInteger action=sender.selectedItem.tag;[sender selectItemAtIndex:0];
    if(action==1)[VIMSession chooseImageForMachine:self.machine slot:(NSUInteger)sender.tag window:self.window];
    else if(action==2)[VIMSession ejectImageForMachine:self.machine slot:(NSUInteger)sender.tag window:self.window];
}
- (NSButton *)guestSettingsButton:(NSString *)title pane:(NSString *)pane {
    NSButton *button=[self button:title action:@selector(openGuestSettings:)];button.identifier=pane;
    button.enabled=[VIMSession isRunningMachine:self.machine];
    button.toolTip=VIMLocalized(@"settings.uses-the-built-in-guest-tools-start-the-virtual-mac-2", @"Uses the built-in guest tools. Start the VM and sign in first.");return button;
}
- (void)openGuestSettings:(NSButton *)sender {
    sender.enabled=NO;
    [VIMSession openGuestPreferences:sender.identifier machine:self.machine completion:^(NSError *error){
        sender.enabled=[VIMSession isRunningMachine:self.machine];
        if(error){VIMPresentError(error,self.window);return;}
        [VIMSession showMachineWindow:self.machine];
    }];
}
- (BOOL)includeMissingForwardPort:(NSMutableDictionary *)settings {
    NSString *portKey=[settings[@"SSHEnabled"] boolValue]?@"SSHPort":
        ([settings[@"FileSharingEnabled"] boolValue]?@"FileSharingPort":nil);
    if(!portKey)return YES;
    NSDictionary *current=self.machine.editableConfiguration;
    if(current[portKey])return YES;
    NSNumber *port=VIMSuggestedForwardPort(portKey,current,self.machine.URL);
    if(!port) {
        VIMPresentError([NSError errorWithDomain:@"VirtualIntelMac.Settings" code:1 userInfo:@{
            @"Reason":@"PortUnavailable",@"Setting":portKey,NSLocalizedDescriptionKey:VIMLocalized(@"ui.no-local-connection-ports-are-available-close-unused-virtual-macs-or-network", @"No local connection ports are available. Close unused VMs or network services, then try again.")
        }],self.window);
        return NO;
    }
    settings[portKey]=port;
    return YES;
}
- (void)enableGuestRemoteLogin:(NSButton *)sender {
    sender.enabled=NO;
    [VIMSession enableGuestRemoteLogin:self.machine completion:^(NSError *error){
        sender.enabled=YES;
        if(error){VIMPresentError(error,self.window);return;}
        NSError *saveError=nil;
        NSMutableDictionary *settings=[@{@"SSHEnabled":@YES} mutableCopy];
        if(![self includeMissingForwardPort:settings])return;
        if(![self.machine saveSettings:settings error:&saveError]){VIMPresentError(saveError,self.window);return;}
        [self render];
        NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"settings.remote-login-is-on", @"Remote Login is on");
        BOOL restart=![self.machine.configuration[@"SSHEnabled"] boolValue]||
            ![self.machine.configuration[@"SSHPort"] isEqual:self.machine.editableConfiguration[@"SSHPort"]];
        alert.informativeText=restart?VIMLocalized(@"settings.remote-login-is-enabled-in-the-virtual-mac-you-previously", @"Remote Login is enabled in the VM. You previously turned off or changed its local connection port; restart the VM to apply that change, then use the command shown here."):
            VIMLocalized(@"settings.remote-login-is-enabled-use-the-command-shown-here-with", @"Remote Login is enabled. Use the command shown here with your VM’s account and password—there’s no need to restart.");
        [alert addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")];VIMPresentAlert(alert,self.window,nil);
    }];
}
- (void)render {
    if(self.maintenanceWindow)return;
    // Show one consistent projection and identify any blocked pending group
    // once, even when a pane builds several controls from that projection.
    NSError *error=nil;
    self.renderValues=[self.machine editableConfigurationWithError:&error];
    @try { [self renderWithSettingsError:error]; }
    @finally { self.renderValues=nil; }
}
- (void)renderWithSettingsError:(NSError *)error {
    // AppKit can finish laying out an outgoing table during a page switch.
    // Retire its callbacks before replacing the body.
    self.sidebar.delegate=nil;self.sidebar.dataSource=nil;self.sidebar=nil;
    BOOL hasRestore=[@[@"System",@"Display",@"Network",@"Sound"] containsObject:self.page];
    self.fields=[NSMutableDictionary dictionary];self.descriptionEditor=nil;
    VIMConfigurationDocument *content=[VIMConfigurationDocument new];content.drawsWindowBackground=YES;self.window.contentView=content;
    // Every page keeps the window at one size; AppKit otherwise shrinks it to the page.
    [NSLayoutConstraint activateConstraints:@[[content.widthAnchor constraintEqualToConstant:VIMSettingsWidth],[content.heightAnchor constraintEqualToConstant:VIMSettingsHeight]]];
    self.feedback=VIMText(error.localizedDescription?:@"",NO);self.feedback.textColor=NSColor.systemRedColor;
    self.feedback.translatesAutoresizingMaskIntoConstraints=NO;[content addSubview:self.feedback];
    NSScrollView *sidebar=[VIMFixedSidebarScroll new];sidebar.translatesAutoresizingMaskIntoConstraints=NO;
    sidebar.contentView=[VIMFixedSidebarClip new];
    sidebar.borderType=NSLineBorder;sidebar.hasVerticalScroller=NO;sidebar.hasHorizontalScroller=NO;
    sidebar.verticalScrollElasticity=NSScrollElasticityNone;
    sidebar.horizontalScrollElasticity=NSScrollElasticityNone;
    NSTableView *table=[NSTableView new];self.sidebar=table;
    table.headerView=nil;table.style=NSTableViewStylePlain;table.rowHeight=40;table.intercellSpacing=NSZeroSize;table.selectionHighlightStyle=NSTableViewSelectionHighlightStyleRegular;table.backgroundColor=NSColor.textBackgroundColor;
    table.allowsEmptySelection=NO;table.allowsMultipleSelection=NO;
    NSTableColumn *column=[[NSTableColumn alloc] initWithIdentifier:@"page"];column.width=187;[table addTableColumn:column];
    table.columnAutoresizingStyle=NSTableViewLastColumnOnlyAutoresizingStyle;table.accessibilityLabel=VIMLocalized(@"settings.pages", @"Settings pages");
    table.dataSource=self;sidebar.documentView=table;[content addSubview:sidebar];
    // With empty selection disallowed, AppKit may select row zero while
    // attaching the data source. Establish the intended page before observing
    // changes, rather than reentering render during setup.
    NSUInteger row=[VIMSettingsPages(self.machine) indexOfObject:self.page];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row==NSNotFound?0:row] byExtendingSelection:NO];table.delegate=self;
    // Rebuilding the page must not leave first responder on the discarded
    // table, which makes the newly selected row immediately turn inactive.
    [self.window makeFirstResponder:table];
    NSBox *box=[NSBox new];box.identifier=@"ConfigurationDetailFrame";box.boxType=NSBoxCustom;box.borderWidth=.5;box.borderColor=NSColor.separatorColor;box.cornerRadius=4;
    if(@available(macOS 26.0,*))box.fillColor=NSColor.controlBackgroundColor;
    else box.fillColor=NSColor.clearColor;
    box.translatesAutoresizingMaskIntoConstraints=NO;[content addSubview:box positioned:NSWindowBelow relativeTo:nil];
    NSScrollView *scroll=[NSScrollView new];scroll.hasVerticalScroller=YES;scroll.autohidesScrollers=YES;
    scroll.identifier=@"ConfigurationDetail";
    scroll.verticalScrollElasticity=NSScrollElasticityNone;scroll.horizontalScrollElasticity=NSScrollElasticityNone;
    scroll.drawsBackground=NO;scroll.translatesAutoresizingMaskIntoConstraints=NO;[content addSubview:scroll];
    NSView *document=[VIMConfigurationDocument new];document.translatesAutoresizingMaskIntoConstraints=NO;scroll.documentView=document;
    NSView *pane=[self contentForPage];
    if([pane isKindOfClass:NSStackView.class])VIMFillPage((NSStackView *)pane);
    VIMAlignFormBaselines(pane,MAX(VIMSettingsCaption,VIMCaptionWidth(pane)));
    pane.translatesAutoresizingMaskIntoConstraints=NO;[document addSubview:pane];
    // Leave the native text-field focus ring inside the clip view. Fields that
    // fill their form would otherwise lose the ring at that exact edge.
    CGFloat focusMargin=4;
    [NSLayoutConstraint activateConstraints:@[
        [sidebar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12],
        [sidebar.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [sidebar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
        [sidebar.widthAnchor constraintEqualToConstant:189],
        [box.leadingAnchor constraintEqualToAnchor:sidebar.trailingAnchor constant:12],
        [box.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12],
        [box.topAnchor constraintEqualToAnchor:sidebar.topAnchor],[box.bottomAnchor constraintEqualToAnchor:sidebar.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:16],
        [scroll.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12],
        [scroll.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],
        [scroll.bottomAnchor constraintEqualToAnchor:self.feedback.topAnchor constant:hasRestore?-46:-12],
        [self.feedback.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [self.feedback.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [self.feedback.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16],
        [document.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
        [pane.leadingAnchor constraintEqualToAnchor:document.leadingAnchor constant:focusMargin],
        [pane.trailingAnchor constraintEqualToAnchor:document.trailingAnchor constant:-focusMargin],
        [pane.topAnchor constraintEqualToAnchor:document.topAnchor constant:6],
        [pane.bottomAnchor constraintEqualToAnchor:document.bottomAnchor constant:-6]]];
    if(hasRestore) {
        NSButton *restore=[self button:VIMLocalized(@"settings.restore-defaults", @"Restore Defaults") action:@selector(restoreDefaults:)];restore.translatesAutoresizingMaskIntoConstraints=NO;[content addSubview:restore];
        [NSLayoutConstraint activateConstraints:@[[restore.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-32],[restore.bottomAnchor constraintEqualToAnchor:self.feedback.topAnchor constant:-14]]];
    }
    // Resolve the scroll view, grid and fixed-width controls before this page
    // can be presented. Otherwise the processor popup is first drawn at its
    // intrinsic menu width and shrinks on the next AppKit layout pass.
    [content layoutSubtreeIfNeeded];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {return VIMSettingsPages(self.machine).count;}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSArray *pages=VIMSettingsPages(self.machine);
    if(row<0||row>=(NSInteger)pages.count)return nil;
    NSTableCellView *cell=[NSTableCellView new];NSString *page=pages[row];
    NSArray *look=@{@"General":@[@"gearshape",NSColor.systemGrayColor],@"System":@[@"cpu",NSColor.systemBlueColor],
        @"Display":@[@"display",NSColor.systemIndigoColor],@"Storage":@[@"internaldrive",NSColor.systemGrayColor],
        @"Network":@[@"network",NSColor.systemBlueColor],@"Sound":@[@"speaker.wave.2",NSColor.systemPinkColor],
        @"Input":@[@"keyboard",NSColor.darkGrayColor],@"Sharing":@[@"folder",NSColor.systemBlueColor],
        @"Claude":@[@"sparkles",NSColor.systemOrangeColor],@"Transfer":@[@"shippingbox",NSColor.systemTealColor]}[page];
    NSView *icon=[[VIMSettingsIcon alloc] initWithSymbol:look[0] color:look[1] glyphSize:20];
    NSTextField *label=[NSTextField labelWithString:VIMLocalizedLabel(page)];label.font=[NSFont systemFontOfSize:13];
    icon.translatesAutoresizingMaskIntoConstraints=NO;label.translatesAutoresizingMaskIntoConstraints=NO;[cell addSubview:icon];[cell addSubview:label];
    [NSLayoutConstraint activateConstraints:@[[icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8],[icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],[icon.widthAnchor constraintEqualToConstant:32],[icon.heightAnchor constraintEqualToConstant:32],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],[label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],[label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-8]]];
    cell.textField=label;return cell;
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSTableView *table=notification.object;NSArray *pages=VIMSettingsPages(self.machine);
    if(table!=self.sidebar||table.selectedRow<0||table.selectedRow>=(NSInteger)pages.count||[pages[table.selectedRow] isEqual:self.page])return;
    NSString *page=pages[table.selectedRow];[self showPage:page];
    // An invalid entry keeps its page open until it is corrected.
    if(![self.page isEqual:page])[table selectRowIndexes:[NSIndexSet indexSetWithIndex:[pages indexOfObject:self.page]] byExtendingSelection:NO];
}
- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    NSTextField *field=notification.object;
    field.cell.representedObject=field.stringValue;
}
- (void)restoreField:(NSTextField *)field key:(NSString *)key error:(NSError *)error {
    if(error.userInfo[@"RetryMachine"]) {
        self.feedback.stringValue=@"";
        VIMPresentError(error,self.window);
        return;
    }
    // A rejected write is different from an incomplete number being typed.
    // Keep a readable earlier pending value even if we cannot reacquire the lock.
    NSError *readFailure=nil;
    NSDictionary *values=[self.machine editableConfigurationWithError:&readFailure];
    NSString *value=[key isEqual:@"Name"]?(self.machine.pendingName?:self.machine.name):[values[key] stringValue];
    if(readFailure&&![readFailure.userInfo[@"Reason"] isEqual:@"Blocked"])
        value=field.cell.representedObject?:value;
    field.stringValue=value?:@"";
    self.feedback.stringValue=error.localizedDescription;
}
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *field=notification.object;NSError *error=nil;NSString *key=field.identifier;
    self.invalidField=NO;
    if([key isEqual:@"GuestUsername"]) {
        NSString *value=field.stringValue;
        NSCharacterSet *allowed=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
        if([value rangeOfCharacterFromSet:allowed.invertedSet].location!=NSNotFound){self.feedback.stringValue=VIMLocalized(@"settings.use-the-guest-account-s-short-name-letters-numbers-dots", @"Use the guest account’s short name (letters, numbers, dots, hyphens or underscores).");self.invalidField=YES;return;}
        if([value isEqual:self.guestUsername]){self.feedback.stringValue=@"";return;}
        self.guestUsername=value;[NSUserDefaults.standardUserDefaults setObject:value forKey:[@"VIMGuestUsername-" stringByAppendingString:self.machine.URL.path]];
        dispatch_async(dispatch_get_main_queue(),^{[self render];});return;
    }
    if([key isEqual:@"Name"]) {
        if([field.stringValue isEqual:self.machine.pendingName?:self.machine.name]){self.feedback.stringValue=@"";return;}
        if(![self.machine rename:field.stringValue error:&error])[self restoreField:field key:key error:error];
        else {self.feedback.stringValue=@"";self.window.title=[NSString stringWithFormat:VIMLocalized(@"ui.configuration", @"“%@” Configuration"),self.machine.pendingName?:self.machine.name];if(self.completion)self.completion();}
        return;
    }
    NSScanner *scanner=[NSScanner scannerWithString:field.stringValue];long long value=0;
    BOOL port=[key hasSuffix:@"Port"];
    BOOL megabytes=[key isEqual:@"MemoryMiB"];
#if defined(__arm64__)
    BOOL appleSilicon=YES;
#else
    BOOL appleSilicon=NO;
#endif
    NSError *readFailure=nil;
    NSDictionary *current=[self.machine editableConfigurationWithError:&readFailure];
    NSUInteger maxCores=VIMMaximumProcessorCount(current,appleSilicon);
    NSUInteger maxMemoryMiB=VIMMaximumMemoryMiB(current,appleSilicon);
    long long minMemoryMiB=VIMIsXPWindowsGuest(self.machine.guest)?512:1024;
    if(![scanner scanLongLong:&value]||!scanner.isAtEnd||value<(port?1024:(megabytes?minMemoryMiB:1))||value>(port?65535:(megabytes?(long long)maxMemoryMiB:([key isEqual:@"CPUCount"]?(long long)maxCores:1024)))) {
        self.feedback.stringValue=port?VIMLocalized(@"settings.enter-a-local-port-from-1024-65535", @"Enter a local port from 1024–65535."):[NSString stringWithFormat:VIMLocalized(@"settings.use-up-to-lu-processors-or-llu-mb-of-memory", @"Use up to %lu processors or %llu MB of memory."),(unsigned long)maxCores,(unsigned long long)maxMemoryMiB];self.invalidField=YES;return;
    }
    if([key isEqual:@"MemoryGiB"]){key=@"MemoryMiB";value*=1024;}
    if(!readFailure&&[current[key] longLongValue]==value){self.feedback.stringValue=@"";return;}
    if(![self.machine saveSettings:@{key:@(value)} error:&error])[self restoreField:field key:key error:error];
    else {self.feedback.stringValue=@"";if(port)dispatch_async(dispatch_get_main_queue(),^{[self render];});}
}
- (void)saveToggle:(NSButton *)sender {
    NSString *key=sender.identifier;
    BOOL val=sender.state==NSControlStateValueOn;
    if(VIMIsSharingPreference(key,self.machine.windowsGuest)) {
        NSError *error=nil;
        if(![VIMSession saveSharingEdit:VIMSharingPreferenceEdit(key,@(val)) forMachine:self.machine error:&error]) {
            if(!error.userInfo[@"RetryMachine"])[self restoreToggle:sender afterRequest:val];
            VIMPresentError(error,self.window);
        }
        return;
    }
    NSMutableDictionary *settings=[NSMutableDictionary dictionaryWithObject:@(val) forKey:key];
    if(self.machine.windowsGuest&&[sender.identifier isEqual:@"RetinaEnabled"]) {
        settings[@"DisplayMode"]=val?@"retina":@"scaled";
    }
    if(![self includeMissingForwardPort:settings]){[self restoreToggle:sender afterRequest:val];return;}
    VIMSettingsResult *result=[self.machine saveSettingsWithResult:settings];
    if(result.error) {
        if(result.state==VIMSettingsRejected||result.state==VIMSettingsSuperseded) {
            [self restoreToggle:sender afterRequest:val];
            self.feedback.stringValue=result.error.localizedDescription;
            return;
        }
        VIMPresentError(result.error,self.window);
    }
    if(self.machine.windowsGuest&&([sender.identifier isEqual:@"RetinaEnabled"]||[sender.identifier isEqual:@"AutoDisplayScalingEnabled"]))
        [VIMSession windowsDisplayPreferencesChangedForMachine:self.machine];
    if([sender.identifier isEqual:@"SSHEnabled"]||[sender.identifier isEqual:@"FileSharingEnabled"])[self render];
}
- (void)restoreToggle:(NSButton *)sender afterRequest:(BOOL)requested {
    NSError *failure=nil;
    NSDictionary *current=[self.machine editableConfigurationWithError:&failure];
    // If the lock is still held, the launch configuration may be stale.
    // Restore the pre-click value until the next successful refresh.
    BOOL unavailable=failure&&![failure.userInfo[@"Reason"] isEqual:@"Blocked"];
    sender.state=unavailable?!requested:[self toggleValue:sender.identifier configuration:current];
}
- (void)windowsRefreshRateChanged:(NSPopUpButton *)sender {
    NSArray *rates=@[@"auto",@"60",@"75",@"90",@"120",@"144"];
    NSInteger idx=sender.indexOfSelectedItem;
    if(idx<0||idx>=(NSInteger)rates.count)return;
    if([self commitSettings:@{@"DisplayRefreshRate":rates[idx]}])
        [VIMSession displayRefreshPreferencesChangedForMachine:self.machine];
}
- (void)commitSharedFolderEdit:(VIMCollectionEdit)edit {
    NSError *error=nil;
    if(![VIMSession saveSharingEdit:edit forMachine:self.machine error:&error]) {
        VIMPresentError(error,self.window);
    }
}
- (void)addWindowsSharedFolder:(id)sender {
    NSOpenPanel *panel=[NSOpenPanel openPanel];
    panel.canChooseDirectories=YES;panel.canChooseFiles=NO;panel.allowsMultipleSelection=NO;
    panel.prompt=VIMLocalized(@"session.add-folder", @"Add Folder");
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){
        if(response!=NSModalResponseOK||!panel.URL)return;
        [self commitSharedFolderEdit:VIMAddSharedFolder(panel.URL)];
    }];
}
- (void)toggleWindowsSharedFolderReadOnly:(NSButton *)sender {
    NSDictionary *folder=sender.cell.representedObject;
    BOOL requested=sender.state==NSControlStateValueOn;
    // Keep the last verified state visible until the session reports back,
    // including when the lock prevents a fresh read.
    sender.state=[VIMSession readOnlyStateForFolder:folder liveFolders:[VIMSession runningVMwareToolsForMachine:self.machine].sharedFolders];
    if(sender.state==NSControlStateValueMixed)requested=![folder[@"ReadOnly"] boolValue];
    [self commitSharedFolderEdit:VIMChangeSharedFolder(folder,@(requested))];
}
- (void)revealWindowsSharedFolder:(NSButton *)sender {
    NSString *path=sender.identifier;
    if(path.length)[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
}
- (void)removeWindowsSharedFolder:(NSButton *)sender {
    [self commitSharedFolderEdit:VIMChangeSharedFolder(sender.cell.representedObject,nil)];
}
- (BOOL)commitSettings:(NSDictionary *)settings {
    VIMSettingsResult *result=[self.machine saveSettingsWithResult:settings];
    BOOL accepted=result.state!=VIMSettingsRejected&&result.state!=VIMSettingsSuperseded;
    if(!accepted&&![self.window.firstResponder isKindOfClass:NSTextView.class])[self render];
    if(result.error)VIMPresentError(result.error,self.window);
    return accepted;
}
- (void)processorsChanged:(NSPopUpButton *)sender {[self commitSettings:@{@"CPUCount":@(sender.indexOfSelectedItem+1)}];}
- (void)windowsFirmwareChanged:(NSPopUpButton *)sender {
    NSUInteger i=(NSUInteger)sender.indexOfSelectedItem;
    if(i<VIMWindowsFirmwareModes().count&&![VIMSession isRunningMachine:self.machine]&&![VIMDiskMaintenance hasActiveOperation])
        [self commitSettings:@{@"WindowsFirmware":VIMWindowsFirmwareModes()[i]}];
    [self render];
}
- (void)diskBusChanged:(NSPopUpButton *)sender {
    NSString *bus=sender.selectedItem.representedObject;
    if([bus isKindOfClass:NSString.class]&&[self commitSettings:@{@"DiskBus":bus}])[self render];
}
- (void)cpuBackendChanged:(NSPopUpButton *)sender {
#if defined(__arm64__)
    NSString *backend=sender.indexOfSelectedItem==0?@"hybrid":@"tcg";
    NSMutableDictionary *update=[NSMutableDictionary dictionaryWithObject:backend forKey:@"CPUBackend"];
    if([backend isEqual:@"hybrid"]) {
        NSDictionary *c=self.machine.editableConfiguration;
        NSMutableDictionary *merged=[c mutableCopy]?:[NSMutableDictionary dictionary];
        merged[@"CPUBackend"]=backend;
        NSUInteger maxCores=VIMMaximumProcessorCount(merged,YES);
        NSUInteger maxMemoryMiB=VIMMaximumMemoryMiB(merged,YES);
        if([c[@"CPUCount"] unsignedIntegerValue]>maxCores)update[@"CPUCount"]=@(maxCores);
        if([c[@"MemoryMiB"] unsignedIntegerValue]>maxMemoryMiB)update[@"MemoryMiB"]=@(maxMemoryMiB);
    }
    if([self commitSettings:update])[self render];
#else
    // Intel has one backend; choosing it must not replace an ARM-side preference.
    (void)sender;
#endif
}
- (void)inputPreferenceChanged:(NSPopUpButton *)sender {
    NSArray *values=[sender.identifier isEqual:@"MouseRegionAccommodation"]?@[@"automatic",@"on",@"off"]:@[@"control-option",@"command-option"];
    if([self commitSettings:@{sender.identifier:values[sender.indexOfSelectedItem]}])
        [VIMSession inputPreferencesChangedForMachine:self.machine];
}
- (void)memoryStepped:(NSStepper *)sender {self.memoryValue.integerValue=sender.integerValue;self.memorySlider.doubleValue=sender.doubleValue/1024;[self commitSettings:@{@"MemoryMiB":@(sender.integerValue)}];}
- (void)memorySlid:(NSSlider *)sender {
#if defined(__arm64__)
    BOOL appleSilicon=YES;
#else
    BOOL appleSilicon=NO;
#endif
    NSUInteger maxMemoryMiB=VIMMaximumMemoryMiB(self.machine.editableConfiguration,appleSilicon);
    NSInteger mib=(NSInteger)MIN(maxMemoryMiB,(NSUInteger)(1024*(NSInteger)llround(sender.doubleValue)));self.memoryValue.integerValue=mib;
    [self commitSettings:@{@"MemoryMiB":@(mib)}];
}
- (void)retinaChanged:(NSButton *)sender {[self commitSettings:@{@"DisplayMode":@[@"space",@"retina",@"scaled"][sender.tag],@"RetinaEnabled":@(sender.tag!=2)}];}
- (void)openGLRendererChanged:(NSPopUpButton *)sender {
    if([self commitSettings:@{@"PassthroughOpenGLEnabled":@(sender.indexOfSelectedItem==0)}])[self render];
}
- (void)scalingFilterChanged:(NSPopUpButton *)sender {
    if([self commitSettings:@{@"DisplayScalingFilter":sender.indexOfSelectedItem==0?@"nearest":@"linear"}])
        [VIMSession displayScalingPreferencesChangedForMachine:self.machine];
}
- (void)restoreDefaults:(id)sender {
    BOOL isXP=VIMIsXPWindowsGuest(self.machine.guest);
    if([self.page isEqual:@"Network"]) {
        if(![self commitSettings:@{@"MACAddress":@"",@"BridgeInterface":@""}])return;
        [VIMSession changeNetworkMode:@"shared" connected:YES machine:self.machine window:self.window completion:^(NSError *error){if(error){VIMPresentError(error,self.window);[self render];}}];
    } else if([self.page isEqual:@"System"]) {
        NSMutableDictionary *settings=[@{@"CPUCount":@(MIN((NSUInteger)(isXP?2:4),NSProcessInfo.processInfo.processorCount)),@"MemoryMiB":isXP?@3072:@4096} mutableCopy];
        if(VIMGuestSupportsBatteryPassthrough(self.machine.guest))settings[@"PassPowerStatus"]=@NO;
        if([self commitSettings:settings])[self render];
    } else if([self.page isEqual:@"Display"]) {
        BOOL retina=!isXP&&VIMGuestSupportsRetinaDisplay(self.machine.editableConfiguration);
        if([self commitSettings:@{@"DisplayMode":retina?@"retina":@"scaled",@"RetinaEnabled":@(retina),@"DisplayScalingFilter":(retina||self.machine.windowsGuest)?@"linear":@"nearest"}])
            [VIMSession displayScalingPreferencesChangedForMachine:self.machine];
    } else if([self.page isEqual:@"Sound"])
        [self commitSettings:@{@"AudioEnabled":@YES,@"AudioInputDevice":@"default",@"AudioOutputDevice":@"default"}];
}
- (void)textDidChange:(NSNotification *)notification {
    if(notification.object!=self.descriptionEditor)return;
    [self.descriptionTimer invalidate];__weak typeof(self) weakSelf=self;
    self.descriptionTimer=[NSTimer scheduledTimerWithTimeInterval:.5 repeats:NO block:^(NSTimer *timer){[weakSelf saveDescription];}];
}
- (void)saveDescription {
    [self.descriptionTimer invalidate];self.descriptionTimer=nil;
    if(self.descriptionEditor&&![self.descriptionEditor.string isEqual:self.machine.editableConfiguration[@"Description"]?:@""])[self commitSettings:@{@"Description":self.descriptionEditor.string}];
}
- (BOOL)windowShouldClose:(NSWindow *)sender {if(self.maintenanceWindow)return NO;[sender makeFirstResponder:nil];[self saveDescription];return !self.invalidField;}
- (void)reveal:(id)sender {[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[self.machine.URL]];}
- (void)chooseDisc:(id)sender {[VIMSession chooseOpticalMediaForMachine:self.machine window:self.window];}
- (void)ejectDisc:(id)sender {[VIMSession ejectOpticalMediaForMachine:self.machine window:self.window];}
- (void)installVMwareTools:(id)sender {[VIMSession installVMwareToolsForMachine:self.machine window:self.window];}
- (void)copyConnection:(NSButton *)sender {[NSPasteboard.generalPasteboard clearContents];[NSPasteboard.generalPasteboard setString:sender.identifier forType:NSPasteboardTypeString];}
- (void)openConnection:(NSButton *)sender {
    if([sender.identifier hasPrefix:@"ssh "]&&self.machine.preMetalGuest){
        // Terminal's native profile document opens the interactive connection
        // without AppleEvents permission or global ssh_config edits. There is
        // no credential or generated shell script in this document.
        NSURL *directory=[[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"dev.pjlabs.fensterwerk/Connections" isDirectory:YES];
        NSURL *profile=[directory URLByAppendingPathComponent:[self.machine.configuration[@"Identifier"] stringByAppendingPathExtension:@"terminal"]];NSError *failure=nil;
        NSDictionary *settings=@{@"type":VIMLocalized(@"vimmachinesettings.window-settings", @"Window Settings"),@"name":self.machine.name,@"CommandString":sender.identifier,@"RunCommandAsShell":@NO,@"ProfileCurrentVersion":@2.08};
        if(![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&failure]||![settings writeToURL:profile error:&failure]||![NSWorkspace.sharedWorkspace openURL:profile])
            VIMPresentError(failure?:[NSError errorWithDomain:@"VirtualIntelMac.RemoteLogin" code:1 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"settings.terminal-couldn-t-open-this-connection-use-copy-command-and", @"Terminal couldn’t open this connection. Use Copy Command and paste it into Terminal.")}],self.window);
        return;
    }
    // Finder connects over the VM's network, not the guest-control socket.
    // Let Finder report SMB errors even if guest tools are busy or unavailable.
    NSURL *url=[NSURL URLWithString:sender.identifier];
    if(url)[NSWorkspace.sharedWorkspace openURL:url];
}
- (void)openGuestConnection:(NSButton *)sender {
    NSString *title=sender.title;sender.enabled=NO;sender.title=VIMLocalized(@"settings.opening", @"Opening…");
    [VIMSession openHostConnection:[NSURL URLWithString:sender.identifier] inMachine:self.machine completion:^(NSError *error){
        sender.title=title;sender.enabled=YES;if(error)VIMPresentError(error,self.window);
    }];
}
- (void)openSharing:(id)sender {[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preferences.sharing"]];}
- (void)microphone:(id)sender {
    [VIMMachineSettings requestMicrophoneAccessFromWindow:self.window];
}
@end

@implementation VIMMachineSettings
+ (void)checkPaneCyclingForMachine:(VIMMachine *)machine completion:(void (^)(BOOL))completion {
    [self showForMachine:machine window:nil completion:nil];
    VIMConfigurationWindow *controller=nil;
    for(NSWindow *window in NSApp.windows)if([window.windowController isKindOfClass:VIMConfigurationWindow.class]&&
       [[(VIMConfigurationWindow *)window.windowController machine].configuration[@"Identifier"] isEqual:machine.configuration[@"Identifier"]])controller=(id)window.windowController;
    if(!controller){completion(NO);return;}
    __block NSUInteger cycle=0;__block void (^step)(void);
    step=^{
        if(cycle==21){void (^done)(BOOL)=completion;step=nil;done(YES);return;}
        NSArray *pages=VIMSettingsPages(machine);NSString *page=pages[cycle%pages.count];
        NSTableView *outgoing=controller.sidebar;
        [controller showPage:page];[outgoing layoutSubtreeIfNeeded];
        [controller.window.contentView layoutSubtreeIfNeeded];
        NSScrollView *scroll=controller.sidebar.enclosingScrollView;
        if(scroll.verticalScrollElasticity!=NSScrollElasticityNone||scroll.horizontalScrollElasticity!=NSScrollElasticityNone||
           scroll.hasVerticalScroller||scroll.hasHorizontalScroller||
           controller.sidebar.numberOfRows!=(NSInteger)pages.count||
           controller.sidebar.selectedRow!=(NSInteger)[pages indexOfObject:page]||
           fabs(NSWidth(controller.window.contentView.bounds)-VIMSettingsWidth)>.5||
           !VIMConfigurationFormLayoutIsValid(controller.window.contentView)){void (^done)(BOOL)=completion;step=nil;done(NO);return;}
        cycle++;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_MSEC),dispatch_get_main_queue(),step);
    };
    step();
}
+ (BOOL)captureForMachine:(VIMMachine *)machine toURL:(NSURL *)URL error:(NSError **)error {
    for(NSWindow *window in NSApp.windows)if([window.windowController isKindOfClass:VIMConfigurationWindow.class]&&
        [[(VIMConfigurationWindow *)window.windowController machine].configuration[@"Identifier"] isEqual:machine.configuration[@"Identifier"]]) {
        NSView *view=window.contentView;[view layoutSubtreeIfNeeded];
        NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
        return [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:URL options:NSDataWritingAtomic error:error];
    }
    if(error)*error=[NSError errorWithDomain:@"VirtualIntelMac.Configuration" code:1 userInfo:@{NSLocalizedDescriptionKey:VIMLocalized(@"settings.open-this-mac-s-configuration-before-capturing-its-preview", @"Open this VM’s configuration before capturing its preview.")}];
    return NO;
}
+ (void)capturePagesForMachine:(VIMMachine *)machine toDirectory:(NSURL *)directory completion:(void (^)(NSError *))completion {
    [self showForMachine:machine window:nil completion:nil];
    NSMutableArray<NSArray *> *views=[NSMutableArray array];
    for(NSString *page in VIMSettingsPages(machine))for(NSString *look in @[@"Light",@"Dark"])[views addObject:@[page,look]];
    __block NSUInteger index=0;__block void (^step)(void);
    step=^{
        if(index==views.count){void (^done)(NSError *)=completion;step=nil;done(nil);return;} // Clearing step frees this block and what it captured.
        NSString *page=views[index][0],*look=views[index][1];index++;
        NSApp.appearance=[NSAppearance appearanceNamed:[look isEqual:@"Dark"]?NSAppearanceNameDarkAqua:NSAppearanceNameAqua];
        [self showForMachine:machine page:page window:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            NSError *error=nil;
            NSURL *file=[directory URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.png",page,look]];
            if(![self captureForMachine:machine toURL:file error:&error]){step=nil;completion(error);return;}
            step();
        });
    };
    step();
}
+ (void)requestMicrophoneAccessFromWindow:(NSWindow *)window {
    if([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]==AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted){
            if(!granted)dispatch_async(dispatch_get_main_queue(),^{NSAlert *alert=[NSAlert new];alert.messageText=VIMLocalized(@"settings.microphone-access-is-turned-off", @"Microphone access is turned off");alert.informativeText=VIMLocalized(@"settings.you-can-allow-virtual-intel-mac-to-use-this-mac", @"You can allow Fensterwerk to use this Mac’s microphone in Privacy settings.");[alert addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")];VIMPresentAlert(alert,window,nil);});
        }];
    } else [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
}
+ (void)showForMachine:(VIMMachine *)machine page:(NSString *)page window:(NSWindow *)window {
    [self showForMachine:machine window:window completion:nil];
    for(NSWindow *candidate in NSApp.windows)if([candidate.windowController isKindOfClass:VIMConfigurationWindow.class]) {
        VIMConfigurationWindow *controller=(id)candidate.windowController;
        if([controller.machine.configuration[@"Identifier"] isEqual:machine.configuration[@"Identifier"]])[controller showPage:page];
    }
}
+ (void)showForMachine:(VIMMachine *)machine window:(NSWindow *)window completion:(void (^)(void))completion {
    static NSMutableDictionary<NSString *,VIMConfigurationWindow *> *windows;
    if(!windows)windows=[NSMutableDictionary dictionary];NSString *key=[[[NSUUID alloc] initWithUUIDString:machine.configuration[@"Identifier"]] UUIDString]?:machine.URL.URLByResolvingSymlinksInPath.path;
    VIMConfigurationWindow *controller=windows[key];
    if(!controller){controller=[[VIMConfigurationWindow alloc] initWithMachine:machine];windows[key]=controller;}
    else if(!controller.window.visible){controller.machine=machine;controller.invalidField=NO;[controller render];}
    controller.completion=completion;
    if(controller.window.miniaturized)[controller.window deminiaturize:nil];
    [controller showWindow:nil];[controller.window makeKeyAndOrderFront:nil];
}
@end
