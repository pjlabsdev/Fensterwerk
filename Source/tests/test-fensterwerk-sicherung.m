// Prueft die Datei .fensterwerk ohne App und ohne VM: sichern und importieren ergibt dieselben Werte, fehlerhafte Dateien werden abgewiesen.
#import "VIMFWBackupFile.h"
#import "VIMFWPortable.h"
static int failed, checks;
static void Is(id got, id want, NSString *what) {
    checks++; if (got == want || [got isEqual:want]) return;
    failed++; fprintf(stderr, "FEHLER %s: %s statt %s\n", what.UTF8String, [got description].UTF8String, [want description].UTF8String);
}
/// Stellvertreter fuer die Regeln aus VIMMachineValidation.h, die probes/machine-configuration-tests.m prueft.
static BOOL Check(NSDictionary *settings, NSString *guest, NSError **error) {
    NSNumber *cores = settings[@"CPUCount"];
    if (!cores || ([cores isKindOfClass:NSNumber.class] && cores.integerValue >= 1 && cores.integerValue <= 64)) return YES;
    if (error) *error = VIMFWBackupError(@"CPUCount"); return NO;
}
static NSDictionary *Read(NSData *data) { NSError *e = nil; return VIMFWBackupRead(data, ^BOOL(NSDictionary *s, NSString *g, NSError **error) { return Check(s, g, error); }, &e); }
static NSData *JSON(id value) { return [NSJSONSerialization dataWithJSONObject:value options:0 error:nil]; }
static NSDictionary *File(NSDictionary *settings) { return @{@"Format": VIMFWBackupFormat, @"Version": @1, @"Machines": @[@{@"Name": @"A", @"Guest": @"win11", @"Settings": settings}]}; }

int main(void) { @autoreleasepool {
    NSString *documents = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Plaene"];
    NSDictionary *vm = @{@"Guest": @"win11", @"Identifier": @"887B680A-E4F9-47DD-86C5-ABE41E059589", @"CPUCount": @6, @"MemoryMiB": @8192, @"Description": @"Büro „A“", @"DiskBus": @"nvme",
        @"FirmwareSource": @"ovmf", @"RetinaEnabled": @YES, @"ClipboardEnabled": @NO, @"SharedFolders": @[@{@"Name": @"Plaene", @"Path": documents, @"ReadOnly": @YES}], @"DriveFolderName": @"Plaene", @"DriveShareEnabled": @YES,
        @"SystemSerial": @"5BT4N32", @"MACAddress": @"02:34:56:78:9A:BC", @"CPUTemplate": @"Haswell", @"CPUModel": @"X", @"CPUID1EAX": @"000906EA", @"MCPAccess": @"ask", @"SSHEnabled": @YES, @"SSHPort": @2222};

    NSDictionary *plain = VIMFWBackupEntry(@"Büro", vm, NO), *full = VIMFWBackupEntry(@"Büro", vm, YES);
    Is(plain[@"Settings"][@"SystemSerial"], nil, @"Kennungen nur auf Wunsch"); Is(plain[@"Settings"][@"MACAddress"], nil, @"MAC nur auf Wunsch");
    Is(full[@"Settings"][@"SystemSerial"], @"5BT4N32", @"Kennung angekreuzt");
    for (NSString *key in @[@"CPUTemplate", @"CPUModel", @"CPUID1EAX", @"MCPAccess", @"Identifier"]) Is(full[@"Settings"][key], nil, key);
    Is(plain[@"Settings"][@"WindowsFirmware"], @"uefi64", @"Firmware ausgeschrieben"); Is(plain[@"Settings"][@"ClipboardSyncEnabled"], @NO, @"Alte Schreibweise der Zwischenablage");
    Is(plain[@"Settings"][@"WindowsGPU"], NSNull.null, @"Standard bleibt Standard"); Is(plain[@"Settings"][@"FileSharingPort"], nil, @"Kein Port, kein Eintrag");

    NSError *error = nil; NSData *data = VIMFWBackupWrite(@[full, plain], @{@"Language": @"de", @"CompactLibrary": @YES}, &error);
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    Is(@([text rangeOfString:NSHomeDirectory()].location == NSNotFound), @YES, @"Benutzerordner steht als ~ in der Datei");
    NSDictionary *back = Read(data);
    Is(back[@"Machines"], (@[full, plain]), @"Sichern und Lesen ergibt dieselben Werte"); Is(back[@"App"], (@{@"Language": @"de", @"CompactLibrary": @YES}), @"App-Einstellungen");
    Is(VIMFWBackupDifferences([back[@"Machines"] firstObject], vm), @[], @"Zurueck in dieselbe VM ist keine Aenderung");

    // Vergleich mit einer anderen VM
    NSDictionary *other = @{@"Guest": @"win10", @"CPUCount": @2, @"MemoryMiB": @8192, @"DiskBus": @"ahci", @"WindowsGPU": @"qxl", @"FirmwareSource": @"seabios"};
    NSMutableDictionary *rows = [NSMutableDictionary dictionary];
    for (NSDictionary *r in VIMFWBackupDifferences(full, other)) rows[r[@"Key"]] = r;
    Is(rows[@"MemoryMiB"], nil, @"Gleiches erscheint nicht"); Is(rows[@"CPUCount"][@"Old"], @2, @"Alter Wert"); Is(rows[@"CPUCount"][@"New"], @6, @"Neuer Wert"); Is(rows[@"CPUCount"][@"On"], @YES, @"Vorausgewaehlt");
    Is(rows[@"WindowsGPU"][@"New"], NSNull.null, @"Zurueck auf Standard");
    for (NSString *key in @[@"DiskBus", @"WindowsFirmware", @"SSHPort"]) Is(rows[key][@"On"], @NO, key);
    NSDictionary *mac = @{@"Guest": @"mojave", @"CPUCount": @2, @"MemoryMiB": @4096};
    for (NSDictionary *r in VIMFWBackupDifferences(full, mac)) if ([r[@"Key"] isEqual:@"DiskBus"] || [r[@"Key"] isEqual:@"SystemSerial"]) Is(r[@"Fits"], @NO, @"Passt nicht zum System");

    // Ordner, die es auf diesem Mac nicht gibt
    NSDictionary *folders = @{@"SharedFolders": @[@{@"Name": @"A", @"Path": @"/weg"}, @{@"Name": @"B", @"Path": @"/da"}], @"DriveFolderName": @"A", @"DriveShareEnabled": @YES};
    BOOL (^exists)(NSString *) = ^BOOL(NSString *p) { return ![p isEqual:@"/weg"]; };
    Is(VIMFWBackupPlaceFolders(folders, @{}, exists), (@{@"SharedFolders": @[@{@"Name": @"B", @"Path": @"/da"}]}), @"Fehlender Ordner faellt weg, Laufwerk bleibt wie es ist");
    Is(VIMFWBackupPlaceFolders(folders, @{@"/weg": @"/neu"}, exists)[@"SharedFolders"][0][@"Path"], @"/neu", @"Ersatzordner"); Is(VIMFWBackupPlaceFolders(folders, @{@"/weg": @"/neu"}, exists)[@"DriveFolderName"], @"A", @"Laufwerk mit Ersatzordner");
    Is(VIMFWBackupPlaceFolders(@{@"CPUCount": @2}, @{}, exists), @{@"CPUCount": @2}, @"Ohne Ordner unveraendert");

    // Fehlerhafte Dateien
    Is(@(Read(JSON(File(@{@"CPUCount": @2}))) != nil), @YES, @"Kleinste gueltige Datei");
    NSDictionary *bad = @{@"leer": NSData.data, @"kein JSON": [@"x" dataUsingEncoding:NSUTF8StringEncoding], @"fremd": JSON(@{@"a": @1}), @"abgeschnitten": [data subdataWithRange:NSMakeRange(0, data.length / 2)],
        @"neuere Version": JSON(@{@"Format": VIMFWBackupFormat, @"Version": @2, @"Machines": @[]}), @"ohne Inhalt": JSON(@{@"Format": VIMFWBackupFormat, @"Version": @1, @"Machines": @[]}),
        @"ungueltiger Wert": JSON(File(@{@"CPUCount": @0})), @"null bei Pflichtwert": JSON(File(@{@"CPUCount": NSNull.null})), @"unbekannte Einstellung": JSON(File(@{@"Foo": @1})),
        @"Rechte fuer Claude": JSON(File(@{@"MCPAccess": @"ask"})), @"CPUID": JSON(File(@{@"CPUID1EAX": @"000906EA"})), @"CPU-Vorlage": JSON(File(@{@"CPUTemplate": @"Haswell"})), @"nur macOS": JSON(File(@{@"PassthroughOpenGLEnabled": @YES})),
        @"Ordner ohne Pfad": JSON(File(@{@"SharedFolders": @[@{@"Name": @"A"}]})), @"Einstellungen als Liste": JSON(@{@"Format": VIMFWBackupFormat, @"Version": @1, @"Machines": @[@{@"Name": @"A", @"Guest": @"win11", @"Settings": @[]}]}),
        @"fremde App-Einstellung": JSON(@{@"Format": VIMFWBackupFormat, @"Version": @1, @"Machines": @[], @"App": @{@"Pfad": @"/"}}), @"fremde Sprache": JSON(@{@"Format": VIMFWBackupFormat, @"Version": @1, @"Machines": @[], @"App": @{@"Language": @"fr"}})};
    for (NSString *what in bad) Is(Read(bad[what]), nil, what);
    // .fewe von einem anderen Mac
    for (NSString *e in @[@"fewe", @"FEWE", @"vintelmac"]) Is(@(VIMIsPackageExtension(e)), @YES, e);
    for (NSString *e in @[@"", @"fensterwerk", @"iso"]) Is(@(VIMIsPackageExtension(e)), @NO, e);
    BOOL (^here)(NSString *) = ^BOOL(NSString *p) { return [@[@"/Users/neu/Documents/Plaene", @"/Volumes/Daten", @"/Volumes/w.iso"] containsObject:p]; };
    Is(VIMFWLocalPath(@"/Users/alt/Documents/Plaene", @"/Users/neu", here), @"/Users/neu/Documents/Plaene", @"Ordner im eigenen Benutzerordner");
    Is(VIMFWLocalPath(@"/Volumes/Daten", @"/Users/neu", here), @"/Volumes/Daten", @"Vorhandener Ordner bleibt");
    for (NSString *p in @[@"/Users/alt/Bilder", @"/Users/alt", @"/Volumes/weg", @""]) Is(VIMFWLocalPath(p, @"/Users/neu", here), nil, p);
    NSDictionary *moved = @{@"SharedFolders": @[@{@"Name": @"P", @"Path": @"/Users/alt/Documents/Plaene", @"ReadOnly": @YES}, @{@"Name": @"W", @"Path": @"/Volumes/weg"}]};
    Is(VIMFWLocalFolders(moved, @"/Users/neu", here), (@[@{@"Name": @"P", @"Path": @"/Users/neu/Documents/Plaene", @"ReadOnly": @YES}, @{@"Name": @"W", @"Path": @"/Volumes/weg"}]), @"Fehlender Ordner bleibt eingetragen");
    Is(VIMFWLocalFolders(@{@"SharedFolders": VIMFWLocalFolders(moved, @"/Users/neu", here)}, @"/Users/neu", here), nil, @"Zweiter Start aendert nichts");
    Is(VIMFWHostAccess(moved, @"/Users/neu", here)[@"Folders"], (@[@{@"Path": @"/Users/neu/Documents/Plaene", @"ReadOnly": @YES}]), @"Gefragt wird nach dem Ordner dieses Macs");
    NSDictionary *greedy = @{@"SharedFolders": moved[@"SharedFolders"], @"OpticalMedia": @"/Volumes/w.iso", @"AdditionalMedia": @[@"/Volumes/w.iso", @"/weg.iso"], @"AudioInputDevice": @"default"};
    NSDictionary *access = VIMFWHostAccess(greedy, @"/Users/neu", here);
    Is(@([access[@"Images"] count]), @2, @"Abbilder"); Is(access[@"Microphone"], @YES, @"Mikrofon"); Is(@(VIMFWUsesHost(access)), @YES, @"Rueckfrage noetig");
    NSMutableDictionary *closed = [greedy mutableCopy]; [closed addEntriesFromDictionary:VIMFWWithoutHost(greedy)];
    Is(@(VIMFWUsesHost(VIMFWHostAccess(closed, @"/Users/neu", here))), @NO, @"Ohne Zugriff bleibt nichts uebrig");
    Is(@(VIMFWUsesHost(VIMFWHostAccess(@{@"Guest": @"win11", @"AudioInputDevice": @"disabled"}, @"/Users/neu", here))), @NO, @"Einfache VM fragt nicht");
    Is(VIMFWHostAccess(@{@"Guest": @"win11"}, @"/Users/neu", here)[@"Microphone"], @YES, @"Ohne Eintrag ist das Mikrofon an");
    Is(VIMFWHostAccess(@{@"Guest": @"win11", @"AudioEnabled": @NO}, @"/Users/neu", here)[@"Microphone"], @NO, @"Ton aus");

    // Herkunft aus dem Internet
    NSURL *a = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString], *b = [a URLByAppendingPathExtension:@"fewe"];
    [NSFileManager.defaultManager createDirectoryAtURL:b withIntermediateDirectories:YES attributes:nil error:nil]; [NSData.data writeToURL:a atomically:NO];
    Is(@(VIMFWIsDownloaded(a)), @NO, @"Eigene Datei"); Is(@(VIMFWCopyDownloaded(a, b)), @YES, @"Nichts zu uebertragen"); Is(@(VIMFWIsDownloaded(b)), @NO, @"Eigene Sicherung bleibt eigen");
    setxattr(a.fileSystemRepresentation, VIMFWDownloadMark, "0083;0;Safari;", 14, 0, 0);
    Is(@(VIMFWCopyDownloaded(a, b)), @YES, @"Uebertragen"); Is(@(VIMFWIsDownloaded(b)), @YES, @"VM aus geladener Sicherung"); VIMFWClearDownloaded(b); Is(@(VIMFWIsDownloaded(b)), @NO, @"Nach der Zulassung");
    [NSFileManager.defaultManager removeItemAtURL:a error:nil]; [NSFileManager.defaultManager removeItemAtURL:b error:nil];
    for (NSString *n in @[@"win11-hvdbt.aot", @"win11-priority-pages.bin", @"win11-pipelines.cache"]) Is(@(VIMFWIsCache(n)), @YES, n);
    for (NSString *n in @[@"session.log", @"Install.plist", @"OVMF_IA32_VARS.fd"]) Is(@(VIMFWIsCache(n)), @NO, n);
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
} }
