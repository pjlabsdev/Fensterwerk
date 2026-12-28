#import "VIMFWAdmission.h"
#import <AVFoundation/AVFoundation.h>
#import "VIMFWBackup.h"
#import "VIMFWPortable.h"
#import "VIMFensterwerk.h"
#import "VIMAlerts.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"

BOOL VIMFWAdmitMachine(VIMMachine *machine, NSError **error) {
    if (![machine.URL.pathExtension.lowercaseString isEqual:VIMPackageExtension]) return YES;
    NSString *identifier = machine.configuration[@"Identifier"], *home = NSHomeDirectory();
    BOOL (^exists)(NSString *) = ^BOOL(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; };
    NSDictionary *c = machine.editableConfiguration;
    BOOL known = VIMFWIsKnown(identifier), allowed = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
    if (!known || (allowed && VIMFWIsKnown(VIMFWMicrophoneOpen(identifier)))) {
        // Rechte ohne Rueckfrage gelten fuer VMs, die hier schon zugelassen waren, nie fuer eine mitgebrachte Kennung.
        if (!known && [VIMFWRights kindsForMachine:identifier].count && ![VIMFWRights setKinds:@[] forMachine:identifier error:error]) return NO;
        NSMutableDictionary *access = [VIMFWHostAccess(c, home, exists) mutableCopy];
        // Ohne Erlaubnis von macOS bekommt die VM kein Mikrofon. Gefragt wird, sobald es sie gibt.
        BOOL later = [access[@"Microphone"] boolValue] && !allowed;
        if (later) access[@"Microphone"] = @NO;
        if (known) { access[@"Folders"] = @[]; access[@"Images"] = @[]; }
        if (VIMFWUsesHost(access)) {
            NSMutableArray *lines = [NSMutableArray array];
            for (NSDictionary *f in access[@"Folders"])
                [lines addObject:[NSString stringWithFormat:[f[@"ReadOnly"] boolValue] ? VIMLocalized(@"fw.admit.folder-read", @"Read the folder %@") : VIMLocalized(@"fw.admit.folder-write", @"Read and change the folder %@"), [f[@"Path"] stringByAbbreviatingWithTildeInPath]]];
            for (NSString *path in access[@"Images"]) [lines addObject:[NSString stringWithFormat:VIMLocalized(@"fw.admit.image", @"Read the file %@"), path.stringByAbbreviatingWithTildeInPath]];
            if ([access[@"Microphone"] boolValue]) [lines addObject:VIMLocalized(@"fw.admit.microphone", @"Use the microphone")];
            NSAlert *a = [NSAlert new]; VIMSetAppAlertIcon(a);
            a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.admit.title", @"“%@” comes from another Mac. What may it use here?"), machine.name];
            a.informativeText = [[lines componentsJoinedByString:@"\n"] stringByAppendingFormat:@"\n\n%@", VIMLocalized(@"fw.admit.detail", @"This question appears only once on this Mac. The VM runs without this access as well.")];
            [a addButtonWithTitle:VIMLocalized(@"fw.admit.allow", @"Allow")]; [a addButtonWithTitle:VIMLocalized(@"fw.admit.without", @"Open Without Access")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
            NSModalResponse r = [a runModal];
            if (r == NSAlertSecondButtonReturn) {
                if (![VIMFWBackup applySettings:known ? @{@"AudioInputDevice": @"disabled"} : VIMFWWithoutHost(c) toMachine:machine source:VIMLocalized(@"fw.admit.source", @"First opening on this Mac") error:error]) return NO;
            } else if (r != NSAlertFirstButtonReturn) {
                if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
                return NO;
            }
        }
        VIMFWRemember(identifier);
        if (later) VIMFWRemember(VIMFWMicrophoneOpen(identifier)); else VIMFWForget(VIMFWMicrophoneOpen(identifier));
        c = machine.editableConfiguration;
    }
    // Laeuft die VM schon in einer anderen App, meldet das der Start selbst.
    NSArray *folders = VIMFWLocalFolders(c, home, exists);
    if (folders) [machine replaceSettings:@{@"SharedFolders": folders} source:VIMLocalized(@"fw.admit.folders-source", @"Folders matched to this Mac") error:nil];
    return YES;
}

BOOL VIMFWCanConvert(VIMMachine *machine) { return [machine.URL.pathExtension.lowercaseString isEqual:VIMLegacyPackageExtension]; }
void VIMFWOfferConversion(VIMMachine *machine, NSWindow *window, void (^done)(void)) {
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.convert.title", @"Convert “%@” to a .fewe file?"), machine.name];
    a.informativeText = VIMLocalized(@"fw.convert.detail", @"The VM stays in its folder with its Windows disk, settings and hardware identifiers. Only the file extension changes. Fensterwerk 0.4.0 and earlier can’t open the VM afterwards.");
    [a addButtonWithTitle:VIMLocalized(@"fw.convert.button", @"Convert")]; [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
    VIMPresentAlert(a, window, ^(NSModalResponse r) {
        if (r != NSAlertFirstButtonReturn) return;
        NSError *error = nil;
        if (![machine convertToPortablePackage:&error]) { VIMPresentError(error, window); return; }
        [NSNotificationCenter.defaultCenter postNotificationName:@"VIMLibraryChanged" object:nil];
        if (done) done();
    });
}
