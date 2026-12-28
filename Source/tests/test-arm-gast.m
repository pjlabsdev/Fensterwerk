// Prüft die Geräte eines ARM-Gasts. Mit --boot <Motorordner> <ISO> <Arbeitsordner> gibt es die
// Argumente zeilenweise aus, damit sie mit dem echten Motor gestartet werden können.
// xcrun clang -fobjc-arc -I VirtualIntelMac tests/test-arm-gast.m -framework Foundation -o /tmp/test-arm-gast
#import "VIMARMGuest.h"
#import "VIMGuestFamilies.h"
#import "VIMImageSlots.h"

static int failures=0;
static void Check(BOOL ok,const char *what){if(!ok){failures++;fprintf(stderr,"FEHLT: %s\n",what);}}
static BOOL Has(NSArray *a,NSString *part){for(NSString *s in a)if([s containsString:part])return YES;return NO;}

static NSArray *Arguments(NSString *guest,NSDictionary *config,NSString *motor,NSString *iso,NSString *dir) {
    return VIMARMGuestArguments(guest,config,@{@"Name":@"Test, mit Komma",
        @"Firmware":[motor stringByAppendingPathComponent:@"share/edk2-aarch64-code.fd"],
        @"Variables":[dir stringByAppendingPathComponent:@"vars.fd"],@"Disk":[dir stringByAppendingPathComponent:@"disk.qcow2"],
        @"DiskSerial":@"FW0000000000000001",@"Optical":iso,@"ROMs":[motor stringByAppendingPathComponent:@"share"],
        @"CPUCount":@"4",@"MemoryMiB":@"2048",@"MAC":@"52:54:00:12:34:56",@"Network":@"user,id=net0,ipv6=off",
        @"QMP":[dir stringByAppendingPathComponent:@"qmp"],@"DebugQMP":[dir stringByAppendingPathComponent:@"debug"],
        @"Agent":[dir stringByAppendingPathComponent:@"agent"],@"Serial":[dir stringByAppendingPathComponent:@"serial.log"]});
}

int main(int argc,char **argv) { @autoreleasepool {
    if(argc==6&&!strcmp(argv[1],"--boot")) {
        for(NSString *s in Arguments(@(argv[2]),@{},@(argv[3]),@(argv[4]),@(argv[5])))puts(s.UTF8String);
        return 0;
    }
    NSArray *win=Arguments(@"win11arm",@{},@"/m",@"/w.iso",@"/d");
    Check(Has(win,@"nvme,id=system-disk"),"Windows-Platte als NVMe");
    Check([win containsObject:@"ramfb"],"Windows-Anzeige ramfb");
    Check([win containsObject:@"base=localtime"],"Windows-Uhr in Ortszeit");
    Check(Has(win,@"file=/w.iso"),"ISO eingelegt");
    Check(Has(win,@"name=Test") || [win containsObject:@"Test,, mit Komma"],"Komma im Namen verdoppelt");
    Check([win containsObject:@"hvf,kernel-irqchip=off"],"Interrupt-Controller in QEMU, sonst hängt UEFI");
    NSArray *linux=Arguments(@"linuxarm",@{@"AudioEnabled":@NO,@"NetworkConnected":@NO},@"/m",@"",@"/d");
    Check(Has(linux,@"virtio-blk-pci,id=system-disk"),"Linux-Platte als VirtIO");
    Check([linux containsObject:@"virtio-gpu-pci"],"Linux-Anzeige virtio-gpu");
    Check([linux containsObject:@"id=cdrom,if=none,media=cdrom,readonly=on"],"leeres Laufwerk");
    Check(!Has(linux,@"usb-audio")&&[linux containsObject:@"-S"],"Ton aus, Netz getrennt");
    for(NSString *guest in @[@"win11arm",@"linuxarm"]) {
        Check(VIMIsARMGuest(guest)&&VIMIsPCGuest(guest),"ARM- und PC-Gast");
        Check([VIMSupportedGuests() containsObject:guest],"unterstützt");
        Check([VIMImageUSBBus(guest) isEqual:@"xhci.0"],"Zusatzlaufwerke an xhci");
        Check(VIMSystemTitleForGuest(guest).length>0,"Name in der Auswahl");
    }
    Check(!VIMIsARMGuest(@"win11")&&VIMIsWindowsGuest(@"win11arm")&&!VIMIsWindowsGuest(@"linuxarm"),"Familien");
    Check(!Has(win,@"tpm"),"ohne swtpm kein TPM");
    NSArray *chip=VIMARMGuestArguments(@"win11arm",@{},@{@"Name":@"x",@"TPM":@"/d/tpm.sock",@"ROMs":@"/m",@"MAC":@"m",
        @"CPUCount":@"1",@"MemoryMiB":@"1",@"Network":@"user,id=net0"});
    Check([chip containsObject:@"tpm-tis-device,tpmdev=tpm0,ppi=off"]&&Has(chip,@"path=/d/tpm.sock"),"TPM angeschlossen");
    NSArray *setup=VIMARMGuestArguments(@"win11arm",@{},@{@"Name":@"x",@"Unattend":@"/r/a,b.iso",@"ROMs":@"/m",@"MAC":@"m",
        @"CPUCount":@"1",@"MemoryMiB":@"1",@"Network":@"user,id=net0"});
    Check(Has(setup,@"file=/r/a,,b.iso")&&Has(setup,@"id=win11-unattend-device"),"Antwortdatei eingelegt");
    Check(!Has(win,@"win11-unattend"),"ohne Antwortdatei kein zweites Laufwerk");
    NSArray *own=VIMARMGuestArguments(@"linuxarm",@{},@{@"Name":@"x",@"SMBIOS":@"type=1,manufacturer=Acme",@"ROMs":@"/m",@"MAC":@"m",
        @"CPUCount":@"1",@"MemoryMiB":@"1",@"Network":@"user,id=net0"});
    Check([own containsObject:@"-smbios"]&&[own containsObject:@"type=1,manufacturer=Acme"],"eigene Hardwarekennung");
    Check(![win containsObject:@"-smbios"],"ohne eigene Angabe kein -smbios");
    Check(!VIMGuestSupportsBatteryPassthrough(@"win11arm")&&VIMGuestSupportsBatteryPassthrough(@"win11"),"Batterie nur x86");
    if(!failures)puts("test-arm-gast: ok");
    return failures?1:0;
}}
