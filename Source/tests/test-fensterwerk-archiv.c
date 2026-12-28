// Prueft .fewx (VIMFWArchive.c) ohne App und ohne VM. Aufruf siehe test-fensterwerk-kennung.sh. Mit einem Ordner als Argument misst es dessen Sicherung.
#include "../VirtualIntelMac/VIMFWArchive.c"
#include <stdio.h>
static int checks, failed;
static void Is(long long got, long long want, const char *what) { checks++; if (got != want) { failed++; fprintf(stderr, "FEHLER %s: %lld statt %lld\n", what, got, want); } }
static uint64_t seed = 1; static uint8_t Next(void) { seed = seed * 6364136223846793005ull + 1442695040888963407ull; return seed >> 33; }
static char root[512];
static const char *At(const char *name) { static char b[4][1024]; static int i; i = (i + 1) % 4; snprintf(b[i], 1024, "%s/%s", root, name); return b[i]; }
static void Make(const char *name, const uint8_t *data, size_t length, off_t offset, off_t size) {
    int fd = open(At(name), O_RDWR | O_CREAT, 0640); if (fd < 0 || (length && pwrite(fd, data, length, offset) != (ssize_t)length) || ftruncate(fd, size)) { perror(name); exit(2); } close(fd);
}
static int Same(const char *a, const char *b) { char c[2200]; snprintf(c, sizeof(c), "diff -r '%s' '%s'", a, b); return system(c) == 0; }
static FWXJob Job(void) { return (FWXJob){.workers = 3}; }
static int StopLate(void *context, uint64_t done, uint64_t total) { return ++*(int *)context > 3; }
static double lastPart; static int Climb(void *context, uint64_t done, uint64_t total) { double part = total ? (double)done / total : 1; if (part < lastPart || part > 1) *(int *)context += 1; lastPart = part; return 0; }
static void Copy(const char *from, const char *to, off_t flip, off_t cut) {
    int a = open(from, O_RDONLY), b = open(to, O_RDWR | O_CREAT | O_TRUNC, 0600); static uint8_t x[1 << 20]; ssize_t n; while ((n = read(a, x, sizeof(x))) > 0) if (write(b, x, n) != n) exit(2);
    if (cut) { if (ftruncate(b, cut)) exit(2); } else { uint8_t c; if (pread(b, &c, 1, flip) != 1) exit(2); c ^= 1; if (pwrite(b, &c, 1, flip) != 1) exit(2); }
    close(a); close(b);
}
static double Clock(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }

int main(int argc, char **argv) {
    snprintf(root, sizeof(root), "%s/fewx-XXXXXX", getenv("TMPDIR") ?: "/tmp"); if (!mkdtemp(root)) return 2;
    FWXJob job = Job();
    if (argc > 1) {
        uint64_t data, guess; double a = Clock(); job.workers = argc > 2 ? atoi(argv[2]) : 0; int r = FWXEstimate(argv[1], &data, &guess, &job); double b = Clock(); printf("Schaetzung %d: %.1f von %.1f MB, %.1f s\n", r, guess / 1e6, data / 1e6, b - a);
        r = FWXPack(argv[1], At("m.fewx"), "Messung", "", &job); struct stat s = {0}; stat(At("m.fewx"), &s); double c = Clock(); printf("Sichern %d (%d %s): %.1f MB, %.1f s\n", r, job.code, job.path, s.st_size / 1e6, c - b);
        r = FWXVerify(At("m.fewx"), argv[1], &job); double d = Clock(); printf("Pruefen %d: %.1f s\n", r, d - c); r = FWXUnpack(At("m.fewx"), At("m"), &job); printf("Wiederherstellen %d: %.1f s\n", r, Clock() - d);
        int same = Same(argv[1], At("m")); printf("Gleich: %d\n", same); char x[700]; snprintf(x, sizeof(x), "rm -rf '%s'", root); return system(x) || r || !same;
    }
    // Eine kleine VM: Zufall, Wiederholungen, Nullen, Luecken, Programmcode, krumme Laengen
    size_t n = 9 << 20; uint8_t *d = malloc(n); for (size_t i = 0; i < n; i++) d[i] = i < 3 << 20 ? Next() : i < 6 << 20 ? "Fensterwerk "[i % 12] + (i >> 14) : 0;
    memcpy(d + (7 << 20), d + 4096 * 5, 1 << 20); for (int i = 0; i < 300000; i += 6) { d[(6 << 20) + i] = 0xE8; d[(6 << 20) + i + 1] = Next(); d[(6 << 20) + i + 2] = Next(); }
    mkdir(At("vm"), 0755); mkdir(At("vm/Disks"), 0755); mkdir(At("vm/Leer"), 0700);
    Make("vm/Disks/System.qcow2", d, n, 0, n); Make("vm/Disks/Luecke.raw", d, 70000, 5 << 20, (20 << 20) + 123); Make("vm/Machine.plist", d, 777, 0, 777); Make("vm/Nichts", d, 0, 0, 0); Make("vm/Disks/Kopie", d + 4096, 50001, 0, 50001); Make("vm/Größe.txt", d, 4096, 0, 4096);
    chmod(At("vm/Machine.plist"), 0600); struct timeval old[2] = {{1600000000}, {1600000000}}; utimes(At("vm/Machine.plist"), old);
    free(d); int jumps = 0; lastPart = 0; job.progress = Climb; job.context = &jumps;
    Is(FWXPack(At("vm"), At("a.fewx"), "Büro-VM", "ABC", &job), FWX_OK, "Sichern"); Is(jumps, 0, "Fortschritt steigt"); job = Job();
    struct stat s, u; stat(At("a.fewx"), &s); Is(s.st_size > 3 << 20 && s.st_size < 3500000, 1, "Wiederholungen, Nullen und Text kosten fast nichts"); Is(s.st_mode & 0777, 0600, "Nur fuer den Besitzer lesbar");
    Is(FWXVerify(At("a.fewx"), NULL, &job), FWX_OK, "Pruefen"); Is(FWXUnpack(At("a.fewx"), At("b"), &job), FWX_OK, "Wiederherstellen"); Is(Same(At("vm"), At("b")), 1, "Inhalt gleich");
    stat(At("b/Machine.plist"), &s); Is(s.st_mtime, 1600000000, "Aenderungszeit"); Is(s.st_mode & 0777, 0600, "Rechte"); stat(At("b/Disks/Luecke.raw"), &s); Is(s.st_blocks * 512 < 1 << 20, 1, "Luecken bleiben Luecken");
    // Nur Luecken ab 64 KB werden freigegeben
    Gaps g = {0}; for (int i = 0; i < 100; i++) Remember(&g, i * 2, 1); Remember(&g, 300, 10); Remember(&g, 310, 10); Remember(&g, 400, 1); Is(g.count, 2, "Kleine Luecken zaehlen nicht, benachbarte zusammen"); Is(g.list[0][1], 20, "Laenge der Luecke"); free(g.list);
    FWXInfo info; Is(FWXRead(At("a.fewx"), &info, &job), FWX_OK, "Kopf"); Is(strcmp(info.name, "Büro-VM"), 0, "Name"); Is(strcmp(info.identifier, "ABC"), 0, "Nummer der VM"); Is(info.entries, 8, "Eintraege");
    Is(FWXUnpack(At("a.fewx"), At("b"), &job), FWX_EXISTS, "Bestehender Ordner bleibt"); Is(FWXPack(At("vm"), At("a.fewx"), "", "", &job), FWX_EXISTS, "Bestehende Sicherung bleibt");
    uint64_t data, guess; Is(FWXEstimate(At("vm"), &data, &guess, &job), FWX_OK, "Schaetzen"); Is(guess > 2 << 20 && guess < 9 << 20, 1, "Schaetzung in der Naehe");
    // Gegen das Original: gleich, ein Byte anders, etwas in einer Luecke, andere Laenge
    Is(FWXVerify(At("a.fewx"), At("vm"), &job), FWX_OK, "Gleicht dem Original");
    struct { const char *name; off_t at; } odd[] = {{"vm/Disks/System.qcow2", 12345}, {"vm/Disks/System.qcow2", (7 << 20) + 99}, {"vm/Disks/System.qcow2", (8 << 20) + 5}, {"vm/Disks/Luecke.raw", (12 << 20) + 1}, {"vm/Disks/Kopie", 50000}, {"vm/Machine.plist", 776}};
    for (int i = 0; i < 6; i++) {
        int fd = open(At(odd[i].name), O_RDWR); uint8_t c, x; if (pread(fd, &c, 1, odd[i].at) != 1) return 2;
        x = c ^ 1; if (pwrite(fd, &x, 1, odd[i].at) != 1) return 2;
        Is(FWXVerify(At("a.fewx"), At("vm"), &job), FWX_CHANGED, odd[i].name); if (pwrite(fd, &c, 1, odd[i].at) != 1) return 2;
        close(fd);
    }
    truncate(At("vm/Machine.plist"), 778); Is(FWXVerify(At("a.fewx"), At("vm"), &job), FWX_CHANGED, "Andere Laenge"); truncate(At("vm/Machine.plist"), 777); Is(FWXVerify(At("a.fewx"), At("vm"), &job), FWX_OK, "Wieder gleich");
#ifdef __APPLE__
    // Von macOS komprimierte Dateien melden sich als Luecke und kamen frueher leer in die Sicherung.
    {
        size_t m = 3 << 20; uint8_t *text = malloc(m); for (size_t i = 0; i < m; i++) text[i] = "Fensterwerk "[i % 12] + (i >> 14) % 7;
        mkdir(At("roh"), 0755); Make("roh/Gross", text, m, 0, m); Make("roh/Klein", text, 30000, 0, 30000); free(text);
        char c[2200]; snprintf(c, sizeof(c), "ditto -c '%s' '%s' && ditto -x --hfsCompression '%s' '%s'", At("roh"), At("roh.cpio"), At("roh.cpio"), At("kompakt")); struct stat z = {0}; Is(system(c), 0, "ditto"); stat(At("kompakt/Gross"), &z); Is(!!(z.st_flags & UF_COMPRESSED), 1, "macOS hat komprimiert");
        Is(FWXPack(At("kompakt"), At("z.fewx"), "", "", &job), FWX_OK, "Komprimierte Dateien"); Is(FWXVerify(At("z.fewx"), At("kompakt"), &job), FWX_OK, "Komprimierte Dateien geprueft");
        Is(FWXUnpack(At("z.fewx"), At("z"), &job), FWX_OK, "Komprimierte Dateien zurueck"); Is(Same(At("roh"), At("z")), 1, "Komprimierte Dateien gleich");
    }
#endif
    // Leere und winzige Ordner
    mkdir(At("leer"), 0755); Is(FWXPack(At("leer"), At("leer.fewx"), "", "", &job), FWX_OK, "Leerer Ordner"); Is(FWXUnpack(At("leer.fewx"), At("leer2"), &job), FWX_OK, "Leerer Ordner zurueck"); Is(Same(At("leer"), At("leer2")), 1, "Leer bleibt leer");
    // Jede Beschaedigung faellt auf
    stat(At("a.fewx"), &s); off_t spots[] = {0, 7, 8, 13, 30, 45, 71, 90, s.st_size / 3, s.st_size / 2, s.st_size - 65, s.st_size - 64, s.st_size - 50, s.st_size - 10};
    for (unsigned i = 0; i < sizeof(spots) / sizeof(*spots); i++) { Copy(At("a.fewx"), At("k.fewx"), spots[i], 0); char w[80]; snprintf(w, sizeof(w), "Gekipptes Bit bei %lld", (long long)spots[i]); int r = FWXVerify(At("k.fewx"), NULL, &job); Is(r == FWX_DAMAGED || r == FWX_NEWER, 1, w); }
    for (int i = 0; i < 200; i++) { off_t at = ((uint64_t)Next() << 24 | Next() << 16 | Next() << 8 | Next()) % s.st_size; Copy(At("a.fewx"), At("k.fewx"), at, 0); if (FWXVerify(At("k.fewx"), NULL, &job) == FWX_OK) { char w[80]; snprintf(w, sizeof(w), "Unbemerkt bei %lld", (long long)at); Is(0, 1, w); } }
    for (int i = 1; i < 12; i++) { Copy(At("a.fewx"), At("k.fewx"), 0, s.st_size * i / 12); Is(FWXVerify(At("k.fewx"), NULL, &job), FWX_DAMAGED, "Abgeschnitten"); }
    Copy(At("a.fewx"), At("k.fewx"), 0, s.st_size + 5); Is(FWXVerify(At("k.fewx"), NULL, &job), FWX_DAMAGED, "Angehaengtes");
    // Eine fremde Datei kommt nicht aus dem Ordner hinaus
    const char *bad[] = {"../x", "/x", "a/../../x", "a//b", "", ".", "a/", "a/."}; for (int i = 0; i < 8; i++) Is(SafePath(bad[i]), 0, bad[i]);
    Is(SafePath("Disks/System.qcow2"), 1, "Gewoehnlicher Pfad"); Is(SafePath("..a/b.."), 1, "Punkte im Namen");
    Table t = {0}; Add(&t, "../boese"); uint64_t l; uint8_t *m = Describe(&t, &l); Table o = {0}; Is(Understand(&o, m, l), FWX_DAMAGED, "Pfad nach oben im Verzeichnis"); Clear(&t); Clear(&o); free(m);
    symlink("/etc", At("leer/verweis")); Is(FWXPack(At("leer"), At("v.fewx"), "", "", &job), FWX_UNSUPPORTED, "Verweise werden abgelehnt");
    int calls = 0; job.progress = StopLate; job.context = &calls; Is(FWXPack(At("vm"), At("c.fewx"), "", "", &job), FWX_CANCELLED, "Abbrechen"); calls = 3; Is(FWXVerify(At("a.fewx"), NULL, &job), FWX_CANCELLED, "Pruefen abbrechen");
    job = Job(); Is(FWXRead(At("gibtsnicht"), &info, &job), FWX_READ, "Fehlende Datei"); Is(job.code, ENOENT, "Grund"); stat(At("vm"), &u);
    char x[700]; snprintf(x, sizeof(x), "rm -rf '%s'", root); if (system(x)) return 2;
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
}
