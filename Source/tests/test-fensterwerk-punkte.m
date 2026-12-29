// Nur auf dem Mac, ohne App und ohne VM: Sicherungspunkte mit echtem qemu-img an einer kleinen Testplatte.
// Aufruf: test-fensterwerk-punkte.sh <Pfad zu qemu-img>
#import "VIMSnapshotManager.h"
#import "VIMFensterwerk.h"

static NSURL *gPackage;
static int failed, checks;
static void Ok(BOOL ok, NSString *what) { checks++; if (!ok) { failed++; fprintf(stderr, "FEHLER %s\n", what.UTF8String); } }

// Stellvertreter fuer die Teile der App, die der Verwalter braucht.
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation VIMMachine
- (NSURL *)URL { return gPackage; }
- (NSDictionary *)configuration { return @{@"Disk": @"Disks/System.qcow2"}; }
- (BOOL)windowsGuest { return YES; }
@end
@implementation VIMFWProtocol
+ (void)machine:(NSURL *)package note:(NSString *)note {}
@end
NSString *VIMDevelopmentSourceRoot(void) { return nil; }

static void Wait(BOOL *done) { while (!*done) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; }
static void Run(NSString *tool, NSArray *arguments) {
    NSTask *t = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:tool] arguments:arguments error:NULL terminationHandler:nil];
    [t waitUntilExit]; Ok(t && t.terminationStatus == 0, [arguments componentsJoinedByString:@" "]);
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 2) { fprintf(stderr, "Pfad zu qemu-img fehlt\n"); return 2; }
    NSString *img = @(argv[1]), *io = [img.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"qemu-io"];
    NSFileManager *fm = NSFileManager.defaultManager;
    gPackage = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    for (NSString *d in @[@"Disks", @"State"]) [fm createDirectoryAtURL:[gPackage URLByAppendingPathComponent:d] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *disk = [gPackage URLByAppendingPathComponent:@"Disks/System.qcow2"].path;
    NSURL *vars = [gPackage URLByAppendingPathComponent:@"State/OVMF_VARS.fd"];
    Run(img, @[@"create", @"-q", @"-f", @"qcow2", disk, @"16M"]);
    [[@"alt" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:vars atomically:YES];
    // Inhalt der Platte: qemu-img compare gegen eine Kopie des Stands beim Anlegen.
    NSString *before = [disk stringByAppendingString:@".vorher"];
    [fm copyItemAtPath:disk toPath:before error:NULL];

    NSURL *tool = [NSURL fileURLWithPath:img]; VIMMachine *m = [VIMMachine alloc];
    __block BOOL done = NO; __block VIMSnapshot *point = nil; __block NSError *issue = nil;
    [VIMSnapshotManager createSnapshotForMachine:m name:@"Vorher" notes:@"" qemuImage:tool completion:^(VIMSnapshot *s, NSError *e) { point = s; issue = e; done = YES; }];
    Wait(&done); Ok(point && !issue, @"Anlegen");

    if ([fm isExecutableFileAtPath:io]) Run(io, @[@"-f", @"qcow2", @"-c", @"write -P 0x5a 0 1M", disk]);
    else Run(img, @[@"resize", @"-q", @"--shrink", disk, @"8M"]);
    [[@"neu" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:vars atomically:YES];

    done = NO;
    [VIMSnapshotManager restoreSnapshot:point forMachine:m qemuImage:tool completion:^(NSError *e) { issue = e; done = YES; }];
    Wait(&done); Ok(!issue, @"Wiederherstellen");
    Run(img, @[@"compare", @"-q", before, disk]);
    Ok([[NSString stringWithContentsOfURL:vars encoding:NSUTF8StringEncoding error:NULL] isEqual:@"alt"], @"Firmware-Variablen zurueck");

    done = NO;
    [VIMSnapshotManager deleteSnapshot:point forMachine:m qemuImage:tool completion:^(NSError *e) { issue = e; done = YES; }];
    Wait(&done); Ok(!issue && [VIMSnapshotManager snapshotsForMachineURL:gPackage currentIdentifier:NULL].count == 0, @"Loeschen");

    // Ein Link im Paket: qemu-img darf nichts anfassen.
    [fm createSymbolicLinkAtPath:[gPackage URLByAppendingPathComponent:@"State/link"].path withDestinationPath:@"/tmp" error:NULL];
    done = NO;
    [VIMSnapshotManager createSnapshotForMachine:m name:@"Link" notes:@"" qemuImage:tool completion:^(VIMSnapshot *s, NSError *e) { point = s; issue = e; done = YES; }];
    Wait(&done); Ok(!point && issue, @"Paket mit Link abgewiesen");

    [fm removeItemAtURL:gPackage error:NULL];
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed ? 1 : 0;
} }
