// Fensterwerk (PJ Labs): .fewx, die Sicherung einer ganzen VM in einer einzelnen, stark komprimierten Datei.
// Reines C mit LZMA aus dem 7-Zip-SDK (Ordner lzma), damit Source/tests/test-fensterwerk-archiv.c alles ohne App und ohne VM prueft. Aufbau: docs/fewx.md.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef enum { FWX_OK, FWX_CANCELLED, FWX_READ, FWX_WRITE, FWX_NO_SPACE, FWX_MEMORY, FWX_DAMAGED, FWX_NEWER, FWX_CHANGED, FWX_UNSUPPORTED, FWX_EXISTS } FWXResult;
typedef struct {
    /// Gelesene Bytes der VM (Sichern, Wiederherstellen) oder der Datei (Pruefen). Ungleich 0 bricht ab. Kommt aus dem aufrufenden Thread.
    int (*progress)(void *context, uint64_t done, uint64_t total);
    void *context;
    /// Bloecke gleichzeitig, je Block etwa 1,8 GB Speicher beim Sichern. 0: nach freiem Speicher und Kernen.
    int workers;
    /// Nach einem Fehler: errno und die betroffene Datei.
    int code; char path[1024];
} FWXJob;
typedef struct { char name[512], identifier[64]; uint64_t data, logical; uint32_t entries; } FWXInfo;

/// Sichert den Ordner in eine neue Datei. name und identifier stehen lesbar im Kopf.
FWXResult FWXPack(const char *directory, const char *file, const char *name, const char *identifier, FWXJob *job);
/// Entpackt alles im Speicher und vergleicht die Pruefsummen. Mit original auch jedes Byte mit dem gesicherten Ordner, bei Abweichung FWX_CHANGED. original darf NULL sein.
FWXResult FWXVerify(const char *file, const char *original, FWXJob *job);
/// Stellt in einen neuen Ordner wieder her, der noch nicht bestehen darf. Nach einem Fehler raeumt der Aufrufer ihn weg.
FWXResult FWXUnpack(const char *file, const char *directory, FWXJob *job);
FWXResult FWXRead(const char *file, FWXInfo *info, FWXJob *job);
/// Belegte Bytes des Ordners und die geschaetzte Groesse der Sicherung aus Stichproben.
FWXResult FWXEstimate(const char *directory, uint64_t *data, uint64_t *packed, FWXJob *job);

#ifdef __cplusplus
}
#endif
