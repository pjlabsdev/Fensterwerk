// Prueft das Lesen von UTM- und VMware-Konfigurationen ohne App und ohne VM. Die Beispiele sind selbst geschrieben.
#import "VIMFWVMImport.h"
static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
static NSString *Note(NSDictionary *r, NSString *part) { for (NSString *n in r[@"Hinweise"]) if ([n containsString:part]) return n; return nil; }
int main(void) { @autoreleasepool {
    // QEMU-Optionen: doppelte Kommas gehoeren zum Wert.
    Is(VIMFWQEMUOptions(@"type=1,manufacturer=Dell,, Inc.,product=OptiPlex 7050"), (@{@"type": @"1", @"manufacturer": @"Dell, Inc.", @"product": @"OptiPlex 7050"}), @"Optionen");
    Is(VIMFWQEMUArgumentValues(@[@"-smbios", @"type=1,serial=A", @"-smbios type=2", @"-x"], @"-smbios"), (@[@"type=1,serial=A", @"type=2"]), @"Argumente");
    Is(VIMFWNormalMAC(@"00-0c-29-aa-bb-cc"), @"00:0C:29:AA:BB:CC", @"MAC mit Strichen"); Is(VIMFWNormalMAC(@"01:00:5e:00:00:01"), nil, @"Multicast"); Is(VIMFWNormalMAC(@"00:00:00:00:00:00"), nil, @"Null");
    Is(VIMFWNormalMAC(@"00:0c:29:aa:bb"), nil, @"zu kurz"); Is(VIMFWNormalMAC(@"zz:0c:29:aa:bb:cc"), nil, @"keine Hexziffern");

    // UTM ohne eigene Angaben: QEMU-Vorgaben, die Windows tatsaechlich sieht.
    NSDictionary *utm = @{@"Information": @{@"Name": @"ePlan Originallizenz", @"UUID": @"4c604d56-2010-33ce-185c-699a1e2690e2"}, @"System": @{@"Target": @"q35"},
        @"Network": @[@{@"MacAddress": @"00:50:56:35:f2:35", @"Mode": @"Shared"}], @"QEMU": @{}};
    NSError *e = nil; NSDictionary *r = VIMFWImportUTM(utm, &e);
    Is(r[@"Art"], @"UTM", @"Art"); Is(r[@"Name"], @"ePlan Originallizenz", @"Name");
    Is(r[@"Werte"], (@{@"SystemUUID": @"4C604D56-2010-33CE-185C-699A1E2690E2", @"MACAddress": @"00:50:56:35:F2:35", @"SystemManufacturer": @"QEMU", @"SystemProduct": @"Standard PC (Q35 + ICH9, 2009)"}), @"UTM Vorgabe");
    // System > CPU: ein festes QEMU-CPU-Modell wird zur CPU-Vorlage, "default" und Unbekanntes nicht.
    for (NSArray *c in @[@[@"Skylake-Client", @"Skylake-Client"], @[@"Haswell-v4", @"Haswell-v4"], @[@"default", NSNull.null], @[@"host", NSNull.null], @[@"Unbekannt", NSNull.null]]) {
        NSMutableDictionary *p = [utm mutableCopy]; p[@"System"] = @{@"Target": @"q35", @"CPU": c[0]};
        NSDictionary *w = VIMFWImportUTM(p, &e)[@"Werte"]; Is(w[@"CPUTemplate"], [c[1] isEqual:NSNull.null] ? nil : c[1], [NSString stringWithFormat:@"UTM CPU %@", c[0]]);
    }
    Is(@(Note(r, @"Vorgabe von QEMU") != nil), @YES, @"Hinweis Vorgabe");
    // UTM mit eigenem SMBIOS, UUID und CPU-Namen.
    NSDictionary *own = @{@"Information": @{@"Name": @"Alt", @"UUID": @"4C604D56-2010-33CE-185C-699A1E2690E2"}, @"System": @{@"Target": @"pc"},
        @"Network": @[@{@"MacAddress": @"AA:BB:CC:00:11:22"}],
        @"QEMU": @{@"AdditionalArguments": @[@"-smbios", @"type=1,manufacturer=Dell,, Inc.,product=OptiPlex 7050,serial=5BT4N32,uuid=4c4c4544-0042-3510-8054-b7c04f4e3332", @"-cpu", @"host,model-id=Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz"]}};
    r = VIMFWImportUTM(own, &e);
    Is(r[@"Werte"], (@{@"SystemManufacturer": @"Dell, Inc.", @"SystemProduct": @"OptiPlex 7050", @"SystemSerial": @"5BT4N32", @"SystemUUID": @"4C4C4544-0042-3510-8054-B7C04F4E3332",
        @"MACAddress": @"AA:BB:CC:00:11:22", @"CPUModel": @"Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz"}), @"UTM eigene Angaben");
    // Ungueltiges aus einer von Hand geaenderten Datei faellt weg.
    r = VIMFWImportUTM(@{@"Information": @{@"UUID": @"kaputt"}, @"System": @{@"Target": @"q35"}, @"QEMU": @{@"AdditionalArguments": @[@"-smbios", @"type=1,serial=a\nb,manufacturer=X,product=Y"]}}, &e);
    Is(r[@"Werte"][@"SystemUUID"], nil, @"UUID ungueltig"); Is(r[@"Werte"][@"SystemSerial"], nil, @"Seriennummer ungueltig"); Is(@(Note(r, @"SystemUUID") != nil), @YES, @"Hinweis ungueltig");
    Is(@(VIMFWImportUTM(@{@"foo": @1}, &e) == nil), @YES, @"keine UTM-Konfiguration"); Is(@(e != nil), @YES, @"Fehler gesetzt");

    // VMware: Seriennummer und UUID kommen aus uuid.bios, die CPU-Maske nur bei festgelegten Bits.
    NSString *vmx = @".encoding = \"UTF-8\"\nconfig.version = \"8\"\ndisplayName = \"Windows 10\"\nguestOS = \"windows9-64\"\n"
        "uuid.bios = \"56 4d 5b 66 a0 e9 2c 94-3b 4f 3d 90 50 7c 33 0e\"\nethernet0.generatedAddress = \"00:0c:29:7c:33:0e\"\nETHERNET0.ADDRESS = \"00:50:56:AA:BB:CC\"\n"
        "cpuid.1.eax = \"0000:0000:0000:1001:0000:0110:1110:1001\"\ncpuid.1.ebx = \"----:----:----:----:----:----:----:----\"\ncpuid.1.edx = \"10111111111010111111101111111111\"\n";
    r = VIMFWImportVMware(vmx, &e);
    Is(r[@"Art"], @"VMware", @"Art VMware"); Is(r[@"Name"], @"Windows 10", @"Name VMware");
    Is(r[@"Werte"], (@{@"SystemManufacturer": @"VMware, Inc.", @"SystemUUID": @"564D5B66-A0E9-2C94-3B4F-3D90507C330E", @"SystemSerial": @"VMware-56 4d 5b 66 a0 e9 2c 94-3b 4f 3d 90 50 7c 33 0e",
        @"MACAddress": @"00:50:56:AA:BB:CC", @"CPUID1EAX": @"000906E9", @"CPUID1EDX": @"BFEBFBFF"}), @"VMware");
    Is(@(Note(r, @"Modell") != nil), @YES, @"Hinweis Modell");
    r = VIMFWImportVMware(@"displayName = \"Neu\"\nguestOS = \"windows9-64\"\n", &e);
    Is(r[@"Werte"][@"SystemUUID"], nil, @"ohne uuid.bios"); Is(r[@"Werte"][@"SystemManufacturer"], @"VMware, Inc.", @"Hersteller bleibt");
    Is(@(VIMFWImportVMware(@"nichts = \"1\"\n", &e) == nil), @YES, @"keine VMware-Konfiguration");

    // Dateien und Pakete.
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString]; NSFileManager *fm = NSFileManager.defaultManager;
    NSString *utmDir = [tmp stringByAppendingPathComponent:@"Test.utm"], *vmDir = [tmp stringByAppendingPathComponent:@"Test.vmwarevm"], *emptyDir = [tmp stringByAppendingPathComponent:@"leer"];
    for (NSString *d in @[utmDir, vmDir, emptyDir]) [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSPropertyListSerialization dataWithPropertyList:utm format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:[utmDir stringByAppendingPathComponent:@"config.plist"] atomically:YES];
    [vmx writeToFile:[vmDir stringByAppendingPathComponent:@"Windows 10.vmx"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    Is(VIMFWImportVM([NSURL fileURLWithPath:utmDir], &e)[@"Art"], @"UTM", @".utm-Paket"); Is(VIMFWImportVM([NSURL fileURLWithPath:vmDir], &e)[@"Art"], @"VMware", @".vmwarevm-Paket");
    Is(VIMFWImportVM([NSURL fileURLWithPath:[vmDir stringByAppendingPathComponent:@"Windows 10.vmx"]], &e)[@"Art"], @"VMware", @".vmx");
    Is(VIMFWImportVM([NSURL fileURLWithPath:[utmDir stringByAppendingPathComponent:@"config.plist"]], &e)[@"Art"], @"UTM", @"config.plist");
    Is(@(VIMFWImportVM([NSURL fileURLWithPath:emptyDir], &e) == nil), @YES, @"leerer Ordner"); Is(@(VIMFWImportVM([NSURL fileURLWithPath:[tmp stringByAppendingPathComponent:@"gibtsnicht"]], &e) == nil), @YES, @"fehlt");
    [fm removeItemAtPath:tmp error:nil];
    printf("%d von %d Pruefungen bestanden\n", checks - failed, checks); return failed != 0;
} }
