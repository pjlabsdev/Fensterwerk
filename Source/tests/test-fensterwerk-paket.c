// Prueft VIMFWPackageCheck.h. Laeuft auf Mac und Linux: cc -I ../VirtualIntelMac test-fensterwerk-paket.c -o t && ./t <leerer Ordner>
#include "VIMFWPackageCheck.h"
#include <stdlib.h>
static int failed, checks; static char root[1024];
static void Is(int got, int want, const char *what) { checks++; if (got != want) { failed++; fprintf(stderr, "FEHLER %s: %d statt %d\n", what, got, want); } }
static const char *At(const char *p) { static char b[4][2048]; static int n; char *o = b[n++ & 3]; snprintf(o, 2048, "%s/%s", root, p); return o; }
static void Put(const char *p, const void *d, size_t n) { FILE *f = fopen(At(p), "wb"); if (!f || fwrite(d, 1, n, f) != n || fclose(f)) { perror(p); exit(2); } }
int main(int argc, char **argv) {
    if (argc != 2) return 2;
    snprintf(root, sizeof root, "%s", argv[1]); char found[4096] = "";
    mkdir(At("vm.fewe"), 0700); mkdir(At("vm.fewe/State"), 0700); mkdir(At("vm.fewe/Disks"), 0700); mkdir(At("aussen"), 0700);
    Put("vm.fewe/Machine.plist", "x", 1); Put("vm.fewe/State/serial.log", "x", 1); Put("aussen/zshrc", "x", 1);
    Is(VIMFWFindLink(At("vm.fewe"), found, sizeof found, 0), 0, "Normales Paket");
    if (symlink(At("vm.fewe"), At("ort"))) return 2;
    Is(VIMFWFindLink(At("ort"), found, sizeof found, 0), 0, "Paket ueber einen Link erreicht");
    const char *targets[] = {"aussen/zshrc", "aussen", "gibtsnicht"};
    for (int i = 0; i < 3; i++) {
        if (symlink(At(targets[i]), At("vm.fewe/State/session.log"))) return 2;
        Is(VIMFWFindLink(At("vm.fewe"), found, sizeof found, 0), 1, targets[i]); Is(strcmp(found, At("vm.fewe/State/session.log")), 0, "Pfad genannt");
        unlink(At("vm.fewe/State/session.log"));
    }
    Is(VIMFWFindLink(At("fehlt"), found, sizeof found, 0), -1, "Fehlender Ordner");

    uint8_t h[512] = {'Q', 'F', 'I', 0xfb, 0, 0, 0, 3};
    Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 0, "Eigenstaendige Platte");
    h[7] = 2; h[79] = 4; Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 0, "Fassung 2 kennt keine Merkmale");
    h[7] = 3; Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 1, "Daten in anderer Datei");
    h[79] = 1; Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 0, "Nicht sauber geschlossen ist erlaubt");
    h[79] = 0; h[15] = 0x70; Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 1, "Grundabbild");
    memset(h, 0, sizeof h); h[8] = 1; Put("d", h, sizeof h); Is(VIMFWDiskNamesOther(At("d")), 0, "Rohabbild");
    Put("d", "QFI\xfb", 4); Is(VIMFWDiskNamesOther(At("d")), 0, "Zu kurz"); Is(VIMFWDiskNamesOther(At("fehlt")), -1, "Fehlt");
    printf("%d Pruefungen, %d Fehler\n", checks, failed); return failed != 0;
}
