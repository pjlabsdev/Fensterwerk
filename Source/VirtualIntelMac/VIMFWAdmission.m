#import "VIMFWAdmission.h"
#import <AVFoundation/AVFoundation.h>
#import "VIMFWBackup.h"
#import "VIMFWPackageCheck.h"
#import "VIMFWPortable.h"
#import "VIMFensterwerk.h"
#import "VIMAlerts.h"
#import "VIMLocalization.h"
#import "VIMMachine.h"

static BOOL Refuse(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"Fensterwerk.Package" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}
/// Bei jedem Start: Das Paket darf nicht auf andere Dateien dieses Macs verweisen.
static BOOL StandsAlone(VIMMachine *machine, NSError **error) {
    NSDictionary *c = machine.configuration; char found[4096] = ""; NSString *package = machine.URL.path;
    int link = VIMFWFindLink(package.fileSystemRepresentation, found, sizeof found, 0);
    if (link) {
        NSString *where = [NSFileManager.defaultManager stringWithFileSystemRepresentation:found length:strlen(found)];
        if ([where hasPrefix:[package stringByAppendingString:@"/"]]) where = [where substringFromIndex:package.length + 1];
        return Refuse(error, [NSString stringWithFormat:link > 0 ? VIMLocalized(@"fw.package.link", @"The VM contains a link to another place (%@). Fensterwerk doesn’t start VMs with links. Replace it with the file itself.")
            : VIMLocalized(@"fw.package.unreadable", @"The VM can’t be checked because “%@” is unreadable."), where]);
    }
    // Nur Windows-VMs kennen Rohabbilder, alle anderen oeffnet der Start immer als QCOW2.
    NSString *disk = c[@"Disk"]; BOOL raw = machine.windowsGuest && (c[@"DiskFormat"] ? [c[@"DiskFormat"] isEqual:@"raw"] : [disk.pathExtension.lowercaseString isEqual:@"raw"]);
    if (!disk.isAbsolutePath) disk = [package stringByAppendingPathComponent:disk];
    if (!raw && VIMFWDiskNamesOther(disk.fileSystemRepresentation) > 0)
        return Refuse(error, VIMLocalized(@"fw.package.disk", @"The VM’s disk depends on another file. Fensterwerk only starts VMs with a complete disk of their own."));
    return YES;
}
/// Zwischenspeicher aus einem fremden Paket nicht uebernehmen, die App legt sie selbst neu an.
static BOOL DropCaches(NSURL *package, NSError **error) {
    NSURL *state = [package URLByAppendingPathComponent:@"State"]; NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *files = [fm contentsOfDirectoryAtURL:state includingPropertiesForKeys:nil options:0 error:error]; if (!files) return NO;
    for (NSURL *f in files) if (VIMFWIsCache(f.lastPathComponent) && ![fm removeItemAtURL:f error:error]) return NO;
    return YES;
}

BOOL VIMFWAdmitMachine(VIMMachine *machine, NSError **error) {
    if (!StandsAlone(machine, error)) return NO;
    BOOL portable = [machine.URL.pathExtension.lowercaseString isEqual:VIMPackageExtension], loaded = VIMFWIsDownloaded(machine.URL);
    NSString *identifier = machine.configuration[@"Identifier"], *home = NSHomeDirectory();
    BOOL (^exists)(NSString *) = ^BOOL(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; };
    NSDictionary *c = machine.editableConfiguration;
    // Eine geladene Kopie kann veraendert sein, auch wenn die VM hier bekannt ist.
    BOOL known = VIMFWIsKnown(identifier) && !loaded, allowed = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
    if (!known || (allowed && VIMFWIsKnown(VIMFWMicrophoneOpen(identifier)))) {
        // Rechte ohne Rueckfrage gelten fuer VMs, die hier schon zugelassen waren, nie fuer eine mitgebrachte Kennung.
        if (!known && (portable || loaded) && [VIMFWRights kindsForMachine:identifier].count && ![VIMFWRights setKinds:@[] forMachine:identifier error:error]) return NO;
        NSMutableDictionary *access = [VIMFWHostAccess(c, home, exists) mutableCopy];
        // Ohne Erlaubnis von macOS bekommt die VM kein Mikrofon. Gefragt wird, sobald es sie gibt.
        BOOL later = [access[@"Microphone"] boolValue] && !allowed;
        if (later) access[@"Microphone"] = @NO;
        if (known) { access[@"Folders"] = @[]; access[@"Images"] = @[]; }
        // Diese beiden Dateien gehoeren fest zur VM. Ohne sie startet sie nicht, deshalb gibt es dann nur Erlauben oder Abbrechen.
        NSDictionary *m = machine.configuration;
        NSString *disk = !known && [m[@"DiskExternal"] isEqual:@YES] ? m[@"Disk"] : nil, *installer = !known && [m[@"InstallerMediaShared"] isEqual:@YES] ? m[@"InstallerMedia"] : nil;
        if (VIMFWUsesHost(access) || disk || installer) {
            NSMutableArray *lines = [NSMutableArray array];
            for (NSDictionary *f in access[@"Folders"])
                [lines addObject:[NSString stringWithFormat:[f[@"ReadOnly"] boolValue] ? VIMLocalized(@"fw.admit.folder-read", @"Read the folder %@") : VIMLocalized(@"fw.admit.folder-write", @"Read and change the folder %@"), [f[@"Path"] stringByAbbreviatingWithTildeInPath]]];
            if (disk) [lines addObject:[NSString stringWithFormat:VIMLocalized(@"fw.admit.disk", @"Read and change the file %@ (the VM’s disk)"), disk.stringByAbbreviatingWithTildeInPath]];
            if (installer) [lines addObject:[NSString stringWithFormat:VIMLocalized(@"fw.admit.image", @"Read the file %@"), installer.stringByAbbreviatingWithTildeInPath]];
            for (NSString *path in access[@"Images"]) [lines addObject:[NSString stringWithFormat:VIMLocalized(@"fw.admit.image", @"Read the file %@"), path.stringByAbbreviatingWithTildeInPath]];
            if ([access[@"Microphone"] boolValue]) [lines addObject:VIMLocalized(@"fw.admit.microphone", @"Use the microphone")];
            NSAlert *a = [NSAlert new]; VIMSetAppAlertIcon(a);
            a.messageText = [NSString stringWithFormat:VIMLocalized(@"fw.admit.title-neutral", @"“%@” wants to use things on this Mac. Allow it?"), machine.name];
            NSString *detail = disk || installer ? VIMLocalized(@"fw.admit.detail-fixed", @"This question appears only once on this Mac. Only allow it if you know where the VM comes from.")
                : VIMLocalized(@"fw.admit.detail", @"This question appears only once on this Mac. The VM runs without this access as well.");
            a.informativeText = [[lines componentsJoinedByString:@"\n"] stringByAppendingFormat:@"\n\n%@", detail];
            [a addButtonWithTitle:VIMLocalized(@"fw.admit.allow", @"Allow")]; if (!disk && !installer) [a addButtonWithTitle:VIMLocalized(@"fw.admit.without", @"Open Without Access")];
            [a addButtonWithTitle:VIMLocalized(@"common.cancel", @"Cancel")];
            NSModalResponse r = [a runModal];
            if (r == NSAlertSecondButtonReturn && !disk && !installer) {
                if (![VIMFWBackup applySettings:known ? @{@"AudioInputDevice": @"disabled"} : VIMFWWithoutHost(c) toMachine:machine source:VIMLocalized(@"fw.admit.source", @"First opening on this Mac") error:error]) return NO;
            } else if (r != NSAlertFirstButtonReturn) {
                if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
                return NO;
            }
        }
        if (!known && !DropCaches(machine.URL, error)) return NO;
        VIMFWRemember(identifier); VIMFWClearDownloaded(machine.URL);
        if (later) VIMFWRemember(VIMFWMicrophoneOpen(identifier)); else VIMFWForget(VIMFWMicrophoneOpen(identifier));
        c = machine.editableConfiguration;
    }
    if (!portable) return YES;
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
