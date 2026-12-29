// Fensterwerk (PJ Labs): prueft vor jedem Start, dass ein VM-Paket fuer sich allein steht.
// Reines C, damit Source/tests/test-fensterwerk-paket.c die Regeln ohne Mac, App und VM prueft.
#pragma once
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/// Sucht im Paket nach symbolischen Links. 0: keiner, 1: gefunden (Pfad in found), -1: ein Ordner ist nicht lesbar (Pfad in found, Grund in errno).
/// Fensterwerk legt in einem Paket nie Links an. Der Ort des Pakets selbst darf ueber einen Link erreichbar sein.
static inline int VIMFWFindLink(const char *folder, char *found, size_t room, int depth) {
    DIR *d = depth < 32 ? opendir(folder) : (errno = ELOOP, (DIR *)0); int result = 0, reason = 0; struct dirent *e;
    if (!d) { reason = errno; snprintf(found, room, "%s", folder); errno = reason; return -1; }
    while (!result && (errno = 0, e = readdir(d))) {
        char path[4096]; struct stat s;
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        if (snprintf(path, sizeof path, "%s/%s", folder, e->d_name) >= (int)sizeof path) { errno = ENAMETOOLONG; result = -1; }
        else if (lstat(path, &s)) result = errno == ENOENT ? 0 : -1;
        else if (S_ISLNK(s.st_mode)) result = 1;
        else if (S_ISDIR(s.st_mode)) { result = VIMFWFindLink(path, found, room, depth + 1); if (result) { reason = errno; break; } continue; }
        if (result) { reason = errno; snprintf(found, room, "%s", path); }
    }
    if (!result && errno) { reason = errno; result = -1; snprintf(found, room, "%s", folder); }
    closedir(d); errno = reason; return result;
}

/// Eine QCOW2-Datei kann ihren Inhalt aus einer anderen Datei holen oder dorthin schreiben. 1: nennt eine andere Datei, 0: nein, -1: nicht lesbar.
/// Andere Formate und beschaedigte Dateien meldet QEMU selbst.
static inline int VIMFWDiskNamesOther(const char *path) {
    uint8_t h[80] = {0}; int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK); if (fd < 0) return -1;
    ssize_t n = pread(fd, h, sizeof h, 0); int reason = errno; close(fd); errno = reason; if (n < 0) return -1;
    if (n < 8 || memcmp(h, "QFI\xfb", 4)) return 0;
    for (int i = 8; i < 20; i++) if (h[i]) return 1;                             // Verweis auf ein Grundabbild
    return h[4] | h[5] | h[6] || (h[7] >= 3 && h[79] & 4);                       // Fassung 3, Merkmal "Daten in anderer Datei"
}
