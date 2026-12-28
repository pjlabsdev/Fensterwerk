// Legt ARM-VMs mit leerer Platte an und lädt sie wieder. Startet nichts.
// Aufruf über test-arm-vm.sh. Argumente: qemu-img, leerer Arbeitsordner.
#import <Cocoa/Cocoa.h>
#import "VIMFensterwerk.h"
#import "VIMMachine.h"
#import "VIMGuestFamilies.h"

// Ersatz fuer die beiden App-Teile, die VIMMachine.m aus VIMFensterwerk.m braucht.
NSSize VIMFWResolution(id value) { return NSZeroSize; }
@implementation VIMFWProtocol
+ (void)machine:(NSURL *)p before:(NSDictionary *)b changes:(NSDictionary *)c source:(NSString *)s {}
+ (void)machine:(NSURL *)p note:(NSString *)n {}
+ (NSArray *)entriesForMachine:(NSURL *)p { return @[]; }
+ (void)performAs:(NSString *)s block:(void (NS_NOESCAPE ^)(void))b { b(); }
@end

static int failed;
static void Check(BOOL ok, NSString *what) { if (!ok) { failed++; fprintf(stderr, "FEHLER %s\n", what.UTF8String); } }
int main(int argc, char **argv) { @autoreleasepool {
    NSURL *tool = [NSURL fileURLWithPath:@(argv[1])], *library = [NSURL fileURLWithPath:@(argv[2])];
    for (NSString *guest in @[@"win11arm", @"linuxarm"]) {
        NSError *e = nil;
        VIMMachine *m = [VIMMachine createARMGuest:guest name:guest diskGiB:32 cores:4 memoryMiB:4096 installerISO:nil library:library qemuImage:tool error:&e];
        Check(m != nil, [NSString stringWithFormat:@"%@ angelegt: %@", guest, e.localizedDescription]);
        if (!m) continue;
        Check([m.guest isEqual:guest] && m.windowsGuest && !m.preMetalGuest, @"PC-Gast");
        Check([m.URL.pathExtension isEqual:@"fewe"], @".fewe-Paket");
        Check([m verifyLaunchConfiguration:&e], [NSString stringWithFormat:@"%@ startklar: %@", guest, e.localizedDescription]);
        Check([VIMMachine loadURL:m.URL error:&e] != nil, @"wieder ladbar");
    }
    NSError *e = nil;
    Check([VIMMachine createARMGuest:@"win11" name:@"x" diskGiB:32 cores:1 memoryMiB:1024 installerISO:nil library:library qemuImage:tool error:&e] == nil, @"x86-Gast abgelehnt");
    if (!failed) puts("test-arm-vm: ok");
    return failed ? 1 : 0;
}}
