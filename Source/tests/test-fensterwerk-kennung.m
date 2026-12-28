// Prueft Regeln und QEMU-Angaben der Hardwarekennungen ohne App und ohne VM.
#import "VIMFWIdentity.h"
static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
int main(void) { @autoreleasepool {
    NSString *own = @"887B680A-E4F9-47DD-86C5-ABE41E059589", *pc = @"4c4c4544-0042-3510-8054-b7c04f4e3332";
    NSDictionary *plain = @{@"Identifier": own};
    // Bestehende VMs muessen Zeichen fuer Zeichen dieselben Angaben behalten wie in 0.3.0.
    Is(VIMFWSystemIdentity(plain), @"type=1,manufacturer=VMware,product=VMware Virtual Platform,uuid=887B680A-E4F9-47DD-86C5-ABE41E059589", @"Vorgabe SMBIOS");
    Is(VIMFWDiskSerial(plain), @"FW887B680AE4F947DD", @"Vorgabe NVMe");
    Is(VIMFWDiskSerial(@{}), @"FW00000001", @"NVMe ohne Kennung");
    Is(VIMFWDiskSerialOption(plain), @"", @"Vorgabe SATA");
    NSDictionary *empty = @{@"Identifier": own, @"SystemManufacturer": @"", @"SystemSerial": @"", @"SystemUUID": @"", @"DiskSerial": @""};
    Is(VIMFWSystemIdentity(empty), VIMFWSystemIdentity(plain), @"Leer wie Vorgabe"); Is(VIMFWDiskSerial(empty), VIMFWDiskSerial(plain), @"Leere Platte wie Vorgabe");
    NSDictionary *moved = @{@"Identifier": own, @"SystemManufacturer": @"Dell, Inc.", @"SystemProduct": @"OptiPlex 7050", @"SystemSerial": @"5BT4N32", @"SystemUUID": pc, @"DiskSerial": @"S3Z,8NB0K"};
    Is(VIMFWSystemIdentity(moved), @"type=1,manufacturer=Dell,, Inc.,product=OptiPlex 7050,uuid=4C4C4544-0042-3510-8054-B7C04F4E3332,serial=5BT4N32", @"Umzug SMBIOS");
    Is(VIMFWDiskSerial(moved), @"S3Z,,8NB0K", @"Umzug NVMe"); Is(VIMFWDiskSerialOption(moved), @",serial=S3Z,,8NB0K", @"Umzug SATA");
    // Ein ungueltiger Wert aus einer von Hand geaenderten Datei darf nie in die QEMU-Angaben gelangen.
    Is(VIMFWSystemIdentity(@{@"Identifier": own, @"SystemSerial": @"a\nb", @"SystemProduct": @7, @"SystemUUID": @"x"}), VIMFWSystemIdentity(plain), @"Ungueltig wie Vorgabe");
    NSString *(^times)(NSUInteger) = ^(NSUInteger n) { return [@"" stringByPaddingToLength:n withString:@"A" startingAtIndex:0]; };
    NSArray *cases = @[@[@"SystemSerial", times(64), @YES], @[@"SystemSerial", times(65), @NO], @[@"DiskSerial", times(20), @YES], @[@"DiskSerial", times(21), @NO],
        @[@"SystemProduct", @"Gerät", @NO], @[@"SystemProduct", @" A", @NO], @[@"SystemProduct", @"A ", @NO], @[@"SystemProduct", @"A\0B", @NO], @[@"SystemProduct", @"", @YES],
        @[@"SystemProduct", @1, @NO], @[@"SystemProduct", NSNull.null, @NO], @[@"SystemUUID", pc, @YES], @[@"SystemUUID", [pc stringByAppendingString:@"0"], @NO],
        @[@"SystemUUID", @"4c4c454400423510 8054b7c04f4e3332", @NO], @[@"SystemUUID", @"00000000-0000-0000-0000-000000000000", @NO], @[@"SystemUUID", @"ffffffff-ffff-ffff-ffff-ffffffffffff", @NO]];
    for (NSArray *c in cases) Is(@(VIMFWIdentityValid(c[0], c[1])), c[2], [NSString stringWithFormat:@"%@ = %@", c[0], c[1]]);
    // CPU-Modell und CPUID Leaf 1. Kaby Lake i7-7700: Family 6, Model 0x9E, Stepping 9. Ryzen 9 5950X: Family 0x19, Model 0x21, Stepping 0.
    unsigned fam, mod, step;
    VIMFWDecodeCPUID1EAX(0x000906E9, &fam, &mod, &step); Is(@[@(fam), @(mod), @(step)], (@[@6, @158, @9]), @"EAX Kaby Lake");
    VIMFWDecodeCPUID1EAX(0x00A20F10, &fam, &mod, &step); Is(@[@(fam), @(mod), @(step)], (@[@25, @33, @0]), @"EAX Ryzen");
    VIMFWDecodeCPUID1EAX(0x00000650, &fam, &mod, &step); Is(@[@(fam), @(mod), @(step)], (@[@6, @5, @0]), @"EAX Pentium II");
    VIMFWDecodeCPUID1EAX(0x000F0650, &fam, &mod, &step); Is(@[@(fam), @(mod), @(step)], (@[@6, @0xF5, @0]), @"Model erweitert bei Family 6");
    VIMFWDecodeCPUID1EAX(0x000F0540, &fam, &mod, &step); Is(@[@(fam), @(mod), @(step)], (@[@5, @4, @0]), @"Model nicht erweitert bei Family 5");
    Is(VIMFWCPUID1EAXSummary(@"000906e9"), @"Family 6, Model 0x9E (158), Stepping 9", @"Anzeige"); Is(VIMFWCPUID1EAXSummary(@"906E9"), @"", @"Anzeige zu kurz");
    Is(VIMFWCPUOption(@"host", plain), @"host", @"Vorgabe -cpu"); Is(VIMFWCPUOption(@"host,model=94", empty), @"host,model=94", @"Leer wie Vorgabe -cpu");
    NSDictionary *cpuMove = @{@"Identifier": own, @"CPUModel": @"Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz", @"CPUID1EAX": @"000906E9", @"CPUID1EBX": @"04100800", @"CPUID1ECX": @"7FFAFBBF", @"CPUID1EDX": @"BFEBFBFF"};
    Is(VIMFWCPUOption(@"host", cpuMove), @"host,model-id=Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz,family=6,model=158,stepping=9,+pni,+pclmulqdq,+ssse3,+fma,+cx16,+pcid,+sse4.1,+sse4.2,+movbe,+popcnt,+aes,+xsave,+avx,+f16c,+rdrand,+cx8,+cmov,+clflush,+mmx,+fxsr,+sse,+sse2", @"Umzug -cpu");
    // Nur ECX oder nur EDX: Fehlende Bits werden abgeschaltet, EBX aendert nichts. Plattform-Bits (APIC, HYPERVISOR, MONITOR) stehen nie in der Angabe.
    Is(VIMFWCPUOption(@"host", @{@"CPUID1ECX": @"00000201"}), @"host,+pni,-pclmulqdq,+ssse3,-fma,-cx16,-pcid,-sse4.1,-sse4.2,-movbe,-popcnt,-aes,-xsave,-avx,-f16c,-rdrand", @"nur ECX");
    Is(VIMFWCPUOption(@"host", @{@"CPUID1EDX": @"078BFBFF"}), @"host,+cx8,+cmov,+clflush,+mmx,+fxsr,+sse,+sse2", @"nur EDX");
    Is(VIMFWCPUOption(@"host", @{@"CPUID1EBX": @"04100800"}), @"host", @"EBX bleibt bei der VM");
    for (NSString *plattform in @[@"apic", @"x2apic", @"hypervisor", @"monitor", @"vmx", @"tsc", @"pae", @"ht"]) Is(@([VIMFWCPUOption(@"host", cpuMove) containsString:plattform]), @NO, plattform);
    Is(VIMFWCPUOption(@"host", @{@"CPUModel": @"A,B"}), @"host,model-id=A,,B", @"Komma im Modell");
    Is(VIMFWCPUOption(@"host", @{@"CPUID1EAX": @"zzzzzzzz", @"CPUModel": @7}), @"host", @"Ungueltige CPU-Angaben");
    NSArray *cpuCases = @[@[@"CPUModel", times(48), @YES], @[@"CPUModel", times(49), @NO], @[@"CPUModel", @"Prozessor µ", @NO], @[@"CPUModel", @" A", @NO],
        @[@"CPUID1EAX", @"000906E9", @YES], @[@"CPUID1EAX", @"000906e9", @YES], @[@"CPUID1EAX", @"", @YES], @[@"CPUID1EAX", @"906E9", @NO], @[@"CPUID1EAX", @"000906E90", @NO],
        @[@"CPUID1EBX", @"0x906E9", @NO], @[@"CPUID1ECX", @"0009 6E9", @NO], @[@"CPUID1EDX", @"GGGGGGGG", @NO], @[@"CPUID1EDX", @1, @NO]];
    for (NSArray *c in cpuCases) Is(@(VIMFWIdentityValid(c[0], c[1])), c[2], [NSString stringWithFormat:@"%@ = %@", c[0], c[1]]);
    Is(@([VIMFWIdentityKeys() containsObject:@"CPUID1ECX"]), @YES, @"Schluessel registriert");
    // CPU-Vorlage: nur Namen der QEMU-Laufzeit, sonst startet die VM nicht.
    for (NSArray *c in @[@[@"Skylake-Client", @YES], @[@"Skylake-Client-v4", @YES], @[@"Skylake-Client-IBRS", @YES], @[@"Haswell-v1", @YES], @[@"qemu64", @YES], @[@"", @YES],
                         @[@"skylake-client", @NO], @[@"Skylake", @NO], @[@"Skylake-Client-v", @NO], @[@"Skylake-Client-v100", @NO], @[@"Skylake-Client,+avx", @NO], @[@"host", @NO], @[@"max", @NO], @[@"Skylake-Client-vX", @NO], @[@1, @NO]])
        Is(@(VIMFWIdentityValid(@"CPUTemplate", c[0])), c[1], [NSString stringWithFormat:@"CPUTemplate = %@", c[0]]);
    // Die Vorlage ersetzt das vorgegebene Modell. Hyper-V-Angaben und +invtsc bleiben, Kennung und Merkmale der Vorgabe nicht.
    NSString *win = @"Westmere,level=0xd,+sse4.2,+avx,+invtsc,model=151,stepping=2,model-id=12th Gen Intel(R) Core(TM) i9-12900K,hv_relaxed,hv_time,hv_spinlocks=0x7f";
    NSDictionary *tpl = @{@"Identifier": own, @"CPUTemplate": @"Skylake-Client"};
    Is(VIMFWCPUOption(win, tpl), @"Skylake-Client,+invtsc,hv_relaxed,hv_time,hv_spinlocks=0x7f", @"Vorlage statt Vorgabe");
    Is(VIMFWCPUOption(@"host", tpl), @"Skylake-Client", @"Vorlage statt host");
    Is(VIMFWCPUOption(win, @{@"CPUTemplate": @"Skylake"}), win, @"ungueltige Vorlage"); Is(VIMFWCPUOption(win, plain), win, @"ohne Vorlage");
    Is(VIMFWCPUOption(@"host", @{@"CPUTemplate": @"Skylake-Client", @"CPUModel": @"Mein Name"}), @"Skylake-Client,model-id=Mein Name", @"Vorlage mit eigenem Namen");
    printf("%d von %d Pruefungen bestanden\n", checks - failed, checks); return failed != 0;
} }
