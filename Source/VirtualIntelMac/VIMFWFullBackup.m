#import "VIMFWFullBackup.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <unistd.h>
#import "VIMAlerts.h"
#import "VIMFWArchive.h"
#import "VIMFWPortable.h"
#import "VIMFensterwerk.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"
#import "VIMSession.h"

NSString *const VIMFWArchiveExtension = @"fewx";

static NSString *SizeText(uint64_t bytes) { return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile]; }
static uint64_t FreeSpace(NSURL *folder) {
    NSNumber *n = nil; [folder getResourceValue:&n forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
    // Externe Laufwerke melden diesen Wert nicht immer.
    if (!n.unsignedLongLongValue) [folder getResourceValue:&n forKey:NSURLVolumeAvailableCapacityKey error:nil];
    return n.unsignedLongLongValue;
}
static void Tell(NSString *title, NSString *detail, NSWindow *window) { NSAlert *a = [NSAlert new]; a.messageText = title; a.informativeText = detail ?: @""; VIMPresentAlert(a, window, nil); }
static NSString *Reason(FWXResult result, const FWXJob *job, BOOL reading) {
    NSString *file = [NSFileManager.defaultManager stringWithFileSystemRepresentation:job->path length:strlen(job->path)].lastPathComponent ?: @"", *system = job->code ? @(strerror(job->code)) : @"";
    switch (result) {
        case FWX_NO_SPACE: return VIMLocalized(@"fw.archive.no-space", @"The drive is full. Free up space or choose another drive.");
        case FWX_MEMORY: return VIMLocalized(@"fw.archive.memory", @"There is not enough memory. Quit other apps and try again.");
        case FWX_DAMAGED: return VIMLocalized(@"fw.archive.damaged", @"The backup is damaged or incomplete.");
        case FWX_NEWER: return VIMLocalized(@"fw.archive.newer", @"A newer version of Fensterwerk created this backup. Update Fensterwerk first.");
        case FWX_CHANGED: return VIMLocalized(@"fw.archive.changed", @"The backup does not match the VM. It probably changed during the backup. Shut it down and try again.");
        case FWX_UNSUPPORTED: return [NSString stringWithFormat:VIMLocalized(@"fw.archive.unsupported", @"“%@” in the VM can’t be backed up."), file];
        case FWX_EXISTS: return VIMLocalized(@"fw.archive.exists", @"A file with this name already exists there.");
        default: return [NSString stringWithFormat:reading ? VIMLocalized(@"fw.archive.read-failed", @"“%@” can’t be read. %@") : VIMLocalized(@"fw.archive.write-failed", @"“%@” can’t be written. %@"), file, system];
    }
}

#pragma mark - Fortschritt
@interface VIMFWArchiveRun : NSObject
@property NSWindow *panel, *parent; @property NSTextField *title, *detail; @property NSProgressIndicator *bar; @property NSButton *cancel;
@property(copy) NSString *phase; @property NSDate *began, *shown; @property(atomic) BOOL cancelled; @property NSURL *part; @property id activity, quitting;
- (int)done:(uint64_t)done of:(uint64_t)total;
@end
static VIMFWArchiveRun *active;
static int Progress(void *context, uint64_t done, uint64_t total) { return [(__bridge VIMFWArchiveRun *)context done:done of:total]; }

@implementation VIMFWArchiveRun
- (instancetype)initWithTitle:(NSString *)title window:(NSWindow *)window part:(NSURL *)part {
    if ((self = [super init])) {
        _part = part; _parent = window; _title = [NSTextField labelWithString:title]; _title.font = [NSFont boldSystemFontOfSize:13]; _title.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _detail = [NSTextField labelWithString:@" "]; _detail.textColor = NSColor.secondaryLabelColor; _detail.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
        _bar = [NSProgressIndicator new]; _bar.style = NSProgressIndicatorStyleBar; _bar.indeterminate = YES; _bar.maxValue = 1; [_bar startAnimation:nil];
        _cancel = [NSButton buttonWithTitle:VIMLocalized(@"common.cancel", @"Cancel") target:self action:@selector(stop:)]; _cancel.keyEquivalent = @"\e";
        NSStackView *stack = [NSStackView stackViewWithViews:@[_title, _bar, _detail, _cancel]]; stack.orientation = NSUserInterfaceLayoutOrientationVertical; stack.alignment = NSLayoutAttributeLeading; stack.spacing = 10; stack.edgeInsets = NSEdgeInsetsMake(20, 20, 16, 20);
        for (NSView *v in @[_title, _bar, _detail]) [v.widthAnchor constraintEqualToConstant:420].active = YES;
        [_cancel.trailingAnchor constraintEqualToAnchor:_bar.trailingAnchor].active = YES;
        _panel = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 460, 140) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; _panel.releasedWhenClosed = NO; _panel.title = @"Fensterwerk"; _panel.contentView = stack; [_panel setContentSize:stack.fittingSize];
        _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated | NSActivitySuddenTerminationDisabled reason:title];
        // Beim Beenden der App bleibt keine halbe Datei liegen.
        _quitting = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) { if (part) [NSFileManager.defaultManager removeItemAtURL:part error:nil]; }];
        active = self;
        if (window) [window beginSheet:_panel completionHandler:nil]; else { [_panel center]; [_panel makeKeyAndOrderFront:nil]; }
    }
    return self;
}
- (void)stop:(id)sender { self.cancelled = YES; self.cancel.enabled = NO; self.detail.stringValue = VIMLocalized(@"fw.archive.cancelling", @"Cancelling …"); }
- (void)begin:(NSString *)phase { dispatch_async(dispatch_get_main_queue(), ^{ self.phase = phase; self.began = NSDate.date; self.shown = nil; if (!self.cancelled) self.detail.stringValue = phase; self.bar.indeterminate = YES; [self.bar startAnimation:nil]; }); }
/// Kommt aus dem Hintergrund, auch sehr oft.
- (int)done:(uint64_t)done of:(uint64_t)total {
    if (self.cancelled) return 1;
    if (self.shown && -self.shown.timeIntervalSinceNow < .25) return 0;
    self.shown = NSDate.date; double part = total ? MIN(1, (double)done / total) : 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.cancelled || !self.phase) return;
        self.bar.indeterminate = NO; self.bar.doubleValue = part; NSTimeInterval spent = -self.began.timeIntervalSinceNow; NSString *text = [NSString stringWithFormat:VIMLocalized(@"fw.archive.progress", @"%@ %d %%"), self.phase, (int)(part * 100)];
        if (part > .03 && spent > 8) {
            NSDateComponentsFormatter *f = [NSDateComponentsFormatter new]; f.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute; f.unitsStyle = NSDateComponentsFormatterUnitsStyleShort;
            NSTimeInterval left = MAX(60, ceil(spent / part * (1 - part) / 60) * 60); text = [text stringByAppendingFormat:VIMLocalized(@"fw.archive.remaining", @", about %@ left"), [f stringFromTimeInterval:left] ?: @""];
        }
        self.detail.stringValue = text;
    });
    return 0;
}
- (void)finish {
    [NSProcessInfo.processInfo endActivity:self.activity]; [NSNotificationCenter.defaultCenter removeObserver:self.quitting]; self.quitting = nil;
    if (self.panel.sheetParent) [self.panel.sheetParent endSheet:self.panel]; [self.panel orderOut:nil]; if (active == self) active = nil;
}
@end

@implementation VIMFWFullBackup
+ (BOOL)busy:(NSWindow *)window {
    if (!active) return NO;
    Tell(VIMLocalized(@"fw.archive.busy", @"Another backup is still running"), VIMLocalized(@"fw.archive.busy-detail", @"Wait until it has finished or cancel it."), window); return YES;
}

#pragma mark Sichern
+ (void)saveMachine:(VIMMachine *)machine window:(NSWindow *)window {
    if (!machine || [self busy:window]) return;
    NSString *title = VIMLocalized(@"fw.archive.failed", @"The VM could not be backed up");
    if ([VIMSession isRunningMachine:machine]) { Tell(title, VIMLocalized(@"fw.archive.running", @"Shut down the VM first."), window); return; }
    NSDateFormatter *day = [NSDateFormatter new]; day.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; day.dateFormat = @"yyyy-MM-dd";
    NSSavePanel *p = [NSSavePanel savePanel]; p.allowedContentTypes = @[[UTType typeWithFilenameExtension:VIMFWArchiveExtension]]; p.prompt = VIMLocalized(@"fw.archive.save-button", @"Back Up");
    p.nameFieldStringValue = [NSString stringWithFormat:@"%@ %@.%@", machine.URL.lastPathComponent.stringByDeletingPathExtension, [day stringFromDate:NSDate.date], VIMFWArchiveExtension];
    p.message = VIMLocalized(@"fw.archive.save-message", @"Saves the whole VM with its Windows disk, settings and hardware identifiers in one strongly compressed file. This can take a while. An external drive works too.");
    void (^chosen)(NSModalResponse) = ^(NSModalResponse r) { if (r == NSModalResponseOK && p.URL) dispatch_async(dispatch_get_main_queue(), ^{ [self saveMachine:machine to:p.URL window:window]; }); };
    if (window) [p beginSheetModalForWindow:window completionHandler:chosen]; else chosen([p runModal]);
}
+ (void)saveMachine:(VIMMachine *)machine to:(NSURL *)target window:(NSWindow *)window {
    if ([self busy:window]) return;
    NSString *title = VIMLocalized(@"fw.archive.failed", @"The VM could not be backed up"); NSURL *source = machine.URL;
    if ([[target.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"] hasPrefix:[source.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"]]) { Tell(title, VIMLocalized(@"fw.archive.inside", @"Choose a place outside the VM."), window); return; }
    // Die Sperre haelt die VM aus, bis die Sicherung fertig ist.
    NSError *error = nil; int lock = [machine lockForBackup:&error]; if (lock < 0) { Tell(title, error.localizedDescription, window); return; }
    [VIMFWProtocol machine:source note:VIMLocalized(@"fw.archive.log", @"Whole VM backed up (.fewx)")];
    NSURL *part = [target URLByAppendingPathExtension:@"teil"]; NSString *name = machine.name, *identifier = machine.configuration[@"Identifier"] ?: @"";
    VIMFWArchiveRun *run = [[VIMFWArchiveRun alloc] initWithTitle:[NSString stringWithFormat:VIMLocalized(@"fw.archive.saving", @"Backing up “%@”"), name] window:window part:part];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager new]; __block FWXJob job = {.progress = Progress, .context = (__bridge void *)run}; uint64_t data = 0, guess = 0;
        [run begin:VIMLocalized(@"fw.archive.estimating", @"Estimating the size …")];
        FWXResult r = FWXEstimate(source.fileSystemRepresentation, &data, &guess, &job); uint64_t space = FreeSpace(target.URLByDeletingLastPathComponent);
        if (r == FWX_OK && space && space < guess / 10 * 11) {
            __block BOOL go = NO; dispatch_semaphore_t asked = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_main_queue(), ^{
                NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.archive.tight", @"The space may not be enough");
                a.informativeText = [NSString stringWithFormat:VIMLocalized(@"fw.archive.tight-detail", @"The backup will need up to about %@, %@ are free. If the drive gets full, the backup stops and the unfinished file is deleted."), SizeText(guess), SizeText(space)];
                [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")]; [a addButtonWithTitle:VIMLocalized(@"fw.archive.anyway", @"Back Up Anyway")];
                VIMPresentAlert(a, run.panel, ^(NSModalResponse answer) { go = answer == NSAlertSecondButtonReturn; dispatch_semaphore_signal(asked); });
            });
            dispatch_semaphore_wait(asked, DISPATCH_TIME_FOREVER); if (!go) r = FWX_CANCELLED;
        }
        BOOL writing = NO;
        if (r == FWX_OK) {
            // Das Sicherungsfenster hat das Ersetzen bestaetigt. Die alte Datei bleibt, bis die neue geprueft ist.
            unlink(part.fileSystemRepresentation); writing = YES; [run begin:VIMLocalized(@"fw.archive.packing", @"Compressing …")];
            r = FWXPack(source.fileSystemRepresentation, part.fileSystemRepresentation, name.UTF8String, identifier.UTF8String, &job);
        }
        BOOL checking = NO;
        if (r == FWX_OK) { checking = YES; [run begin:VIMLocalized(@"fw.archive.checking", @"Checking …")]; r = FWXVerify(part.fileSystemRepresentation, source.fileSystemRepresentation, &job); }
        NSString *problem = nil;
        if (r == FWX_OK) { if (rename(part.fileSystemRepresentation, target.fileSystemRepresentation)) problem = @(strerror(errno)); }
        else if (r != FWX_CANCELLED) problem = Reason(r, &job, r == FWX_READ || checking);
        if ((r != FWX_OK || problem) && writing) [fm removeItemAtURL:part error:nil];
        uint64_t size = [[fm attributesOfItemAtPath:target.path error:nil] fileSize];
        close(lock);
        dispatch_async(dispatch_get_main_queue(), ^{
            [run finish]; if (r == FWX_CANCELLED) return;
            if (problem) { Tell(title, problem, window); return; }
            NSAlert *a = [NSAlert new]; a.messageText = VIMLocalized(@"fw.archive.done", @"The VM is backed up"); a.informativeText = [NSString stringWithFormat:VIMLocalized(@"fw.archive.done-detail", @"%@ became %@. The file was read back completely and matches the VM."), SizeText(data), SizeText(size)];
            [a addButtonWithTitle:VIMLocalized(@"common.ok", @"OK")]; [a addButtonWithTitle:VIMLocalized(@"fw.archive.reveal", @"Show in Finder")];
            VIMPresentAlert(a, window, ^(NSModalResponse answer) { if (answer == NSAlertSecondButtonReturn) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[target]]; });
        });
    });
}

#pragma mark Wiederherstellen
+ (void)chooseForWindow:(NSWindow *)window {
    if ([self busy:window]) return;
    NSOpenPanel *p = [NSOpenPanel openPanel]; p.allowedContentTypes = @[[UTType typeWithFilenameExtension:VIMFWArchiveExtension]]; p.message = VIMLocalized(@"fw.archive.choose", @"Choose a VM backup (.fewx).");
    void (^chosen)(NSModalResponse) = ^(NSModalResponse r) { if (r == NSModalResponseOK && p.URL) dispatch_async(dispatch_get_main_queue(), ^{ [self restoreFile:p.URL window:window]; }); };
    if (window) [p beginSheetModalForWindow:window completionHandler:chosen]; else chosen([p runModal]);
}
+ (void)restoreFile:(NSURL *)file window:(NSWindow *)window {
    if ([self busy:window]) return;
    NSString *title = VIMLocalized(@"fw.archive.restore-failed", @"The backup could not be restored"); FWXJob job = {0}; FWXInfo info; FWXResult r = FWXRead(file.fileSystemRepresentation, &info, &job);
    if (r != FWX_OK) { Tell(title, Reason(r, &job, YES), window); return; }
    NSString *name = [[(@(info.name) ?: @"") stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"]; if (!name.length) name = file.lastPathComponent.stringByDeletingPathExtension;
    uint64_t data = info.data, logical = info.logical;
    NSSavePanel *p = [NSSavePanel savePanel]; p.nameFieldStringValue = [name stringByAppendingPathExtension:VIMPackageExtension]; p.prompt = VIMLocalized(@"fw.archive.restore-button", @"Restore"); p.directoryURL = file.URLByDeletingLastPathComponent;
    p.message = [NSString stringWithFormat:VIMLocalized(@"fw.archive.restore-message", @"Restores “%@” as a new VM (.fewe) that needs about %@. The backup stays. Don’t run the restored VM and the original at the same time, they have the same identifiers."), name, SizeText(data)];
    void (^chosen)(NSModalResponse) = ^(NSModalResponse answer) {
        if (answer != NSModalResponseOK || !p.URL) return;
        NSURL *target = [[p.URL.pathExtension.lowercaseString isEqual:VIMPackageExtension] ? p.URL.URLByDeletingPathExtension : p.URL URLByAppendingPathExtension:VIMPackageExtension];
        dispatch_async(dispatch_get_main_queue(), ^{ [self restoreFile:file to:target data:data logical:logical window:window]; });
    };
    if (window) [p beginSheetModalForWindow:window completionHandler:chosen]; else chosen([p runModal]);
}
+ (void)restoreFile:(NSURL *)file to:(NSURL *)target data:(uint64_t)data logical:(uint64_t)logical window:(NSWindow *)window {
    if ([self busy:window]) return;
    NSString *title = VIMLocalized(@"fw.archive.restore-failed", @"The backup could not be restored"); NSURL *folder = target.URLByDeletingLastPathComponent;
    // Eine vorhandene VM ersetzt die App nie, auch nicht nach der Rueckfrage des Sicherungsfensters.
    if ([NSFileManager.defaultManager fileExistsAtPath:target.path]) { Tell(VIMLocalized(@"fw.export.exists", @"A VM with this name already exists there."), VIMLocalized(@"fw.export.rename", @"Choose another name."), window); return; }
    NSNumber *sparse = nil; [folder getResourceValue:&sparse forKey:NSURLVolumeSupportsSparseFilesKey error:nil]; uint64_t need = sparse && !sparse.boolValue ? logical : data, space = FreeSpace(folder);
    if (space && space < need) { Tell(title, [NSString stringWithFormat:VIMLocalized(@"fw.archive.restore-space", @"The VM needs %@, %@ are free. Free up space or choose another drive."), SizeText(need), SizeText(space)], window); return; }
    NSURL *part = [folder URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.%@.teil", target.lastPathComponent, [NSUUID.UUID.UUIDString substringToIndex:8]]];
    VIMFWArchiveRun *run = [[VIMFWArchiveRun alloc] initWithTitle:[NSString stringWithFormat:VIMLocalized(@"fw.archive.restoring", @"Restoring “%@”"), target.lastPathComponent.stringByDeletingPathExtension] window:window part:part];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager new]; FWXJob job = {.progress = Progress, .context = (__bridge void *)run}; [run begin:VIMLocalized(@"fw.archive.unpacking", @"Unpacking …")];
        FWXResult r = FWXUnpack(file.fileSystemRepresentation, part.fileSystemRepresentation, &job); NSString *problem = r == FWX_OK || r == FWX_CANCELLED ? nil : Reason(r, &job, r == FWX_READ);
        NSError *error = nil;
        if (r == FWX_OK && !VIMFWCopyDownloaded(file, part)) problem = @(strerror(errno));
        if (r == FWX_OK && !problem && ![fm moveItemAtURL:part toURL:target error:&error]) problem = error.localizedDescription ?: @"";
        if (r != FWX_OK || problem) [fm removeItemAtURL:part error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [run finish]; if (r == FWX_CANCELLED) return;
            if (problem) { Tell(title, problem, window); return; }
            // Derselbe Weg wie ein Doppelklick auf die .fewe: Bibliothek, Pruefung des Pakets, VM-Fenster. Gestartet wird nichts.
            [NSApp.delegate application:NSApp openURLs:@[target]];
        });
    });
}
@end
