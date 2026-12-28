#include "VIMFWArchive.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include "lzma/Alloc.h"
#include "lzma/Bra.h"
#include "lzma/LzmaDec.h"
#include "lzma/LzmaEnc.h"
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <mach/mach.h>
#include <sys/sysctl.h>
#define SHA(data, length, out) CC_SHA256_CTX c; CC_SHA256_Init(&c); for (uint64_t at = 0; at < (length); at += 1u << 30) CC_SHA256_Update(&c, (data) + at, (CC_LONG)((length) - at < 1u << 30 ? (length) - at : 1u << 30)); CC_SHA256_Final(out, &c)
#else
#include <openssl/sha.h>
#define SHA(data, length, out) SHA256(data, length, out)
#endif

// Die Platte einer Windows-VM liegt in Seiten zu 4 KB. Gleiche Seiten kommen einmal in die Datei, leere gar nicht. Der Rest geht in Bloecken durch LZMA,
// Programmcode vorher durch den Filter fuer x86-Sprungziele. Jeder Block steht fuer sich, deshalb arbeiten alle Kerne mit und ein Fehler wird genau gefunden.
enum { Page = 4096, Segment = 65536, BlockPages = 32768, MapLimit = 32 << 20, ManifestLimit = 64 << 20, Slots = 17 };
#define BLOCK ((uint64_t)BlockPages * Page)
static const char Magic[8] = "FEWX\0\0\0\1";
enum { KindHead = 0x44414548, KindBlock = 0x4B434C42, KindEnd = 0x53444E45 };
// Alle Zahlen Little Endian, wie auf jedem Mac.
typedef struct { uint32_t kind, map; uint64_t pages, packed; uint8_t props[5], stored, zero[2]; uint8_t hash[32]; } Header;
_Static_assert(sizeof(Header) == 64, "Kopf eines Blocks");

typedef struct { char *path; uint64_t size, first, count; uint32_t mode; int64_t time; uint8_t directory; } Entry;
typedef struct { Entry *list; uint32_t count, room; uint64_t pages, data; char name[512], identifier[64]; } Table;

static FWXResult Fail(FWXJob *job, FWXResult result, const char *path) {
    job->code = errno; if (result == FWX_WRITE && (errno == ENOSPC || errno == EDQUOT)) result = FWX_NO_SPACE;
    snprintf(job->path, sizeof(job->path), "%s", path ? path : ""); return result;
}
static void Clear(Table *t) { for (uint32_t i = 0; i < t->count; i++) free(t->list[i].path); free(t->list); memset(t, 0, sizeof(*t)); }
static Entry *Add(Table *t, const char *path) {
    if (t->count == t->room) { uint32_t room = t->room ? t->room * 2 : 64; Entry *list = realloc(t->list, room * sizeof(Entry)); if (!list) return NULL; t->list = list; t->room = room; }
    Entry *e = &t->list[t->count]; memset(e, 0, sizeof(*e)); if (!(e->path = strdup(path))) return NULL;
    t->count++; return e;
}
static int ReadAll(int fd, void *buffer, uint64_t length) {
    for (uint8_t *p = buffer; length;) { ssize_t n = read(fd, p, length < 1u << 30 ? length : 1u << 30); if (n < 0 && errno == EINTR) continue; if (n <= 0) { if (!n) errno = 0; return 0; } p += n; length -= n; }
    return 1;
}
static int WriteAll(int fd, const void *buffer, uint64_t length) {
    for (const uint8_t *p = buffer; length;) { ssize_t n = write(fd, p, length < 1u << 30 ? length : 1u << 30); if (n < 0 && errno == EINTR) continue; if (n <= 0) return 0; p += n; length -= n; }
    return 1;
}
/// Liest ab offset, hinter dem Ende der Datei kommen Nullen.
static int ReadAt(int fd, uint8_t *buffer, uint64_t length, uint64_t offset) {
    while (length) { ssize_t n = pread(fd, buffer, length, offset); if (n < 0 && errno == EINTR) continue; if (n < 0) return 0; if (!n) { memset(buffer, 0, length); return 1; } buffer += n; length -= n; offset += n; }
    return 1;
}
static int WriteAt(int fd, const uint8_t *buffer, uint64_t length, uint64_t offset) {
    while (length) { ssize_t n = pwrite(fd, buffer, length, offset); if (n < 0 && errno == EINTR) continue; if (n <= 0) return 0; buffer += n; length -= n; offset += n; }
    return 1;
}

#pragma mark LZMA
static int Cores(void) { long n = sysconf(_SC_NPROCESSORS_ONLN); return n > 0 ? (int)n : 1; }
static uint64_t Memory(void) {
#ifdef __APPLE__
    uint64_t bytes = 0; size_t size = sizeof(bytes); if (!sysctlbyname("hw.memsize", &bytes, &size, NULL, 0)) return bytes;
    return 8ull << 30;
#else
    return (uint64_t)sysconf(_SC_PHYS_PAGES) * sysconf(_SC_PAGESIZE);
#endif
}
/// Was beim Sichern hoechstens belegt wird. Laeuft daneben eine andere VM, bleibt ihr Speicher unangetastet.
static uint64_t Budget(void) {
    uint64_t most = Memory() / 9 * 4;
#ifdef __APPLE__
    vm_statistics64_data_t v; mach_msg_type_number_t n = HOST_VM_INFO64_COUNT; vm_size_t page = 0; mach_port_t host = mach_host_self();
    if (!host_page_size(host, &page) && !host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n)) {
        uint64_t unused = ((uint64_t)v.free_count + v.inactive_count + v.purgeable_count) * page / 10 * 7; if (unused < most) most = unused;
    }
    mach_port_deallocate(mach_task_self(), host);
#endif
    return most;
}
static int Clamp(int value, int low, int high) { return value < low ? low : value > high ? high : value; }

typedef struct { ICompressProgress vt; atomic_int *stop; } Watch;
static SRes Watching(ICompressProgressPtr p, UInt64 in, UInt64 out) { return atomic_load(((const Watch *)(const void *)p)->stop) ? SZ_ERROR_PROGRESS : SZ_OK; }

/// Sprungbefehle in 64-Bit-Code zielen meist nah, das hoechste Byte ist dann 0 oder FF. In anderen Daten schadet der Filter.
static int LooksLikeCode(const uint8_t *p) {
    int hits = 0;
    for (int i = 0; i < Segment - 4; i++) if ((p[i] & 0xFE) == 0xE8 && (p[i + 4] == 0 || p[i + 4] == 0xFF)) hits++;
    return hits > 400;
}
static void Filter(uint8_t *data, uint64_t length, uint8_t *flags, int encode) {
    for (uint64_t i = 0; (i + 1) * Segment <= length; i++) {
        uint8_t *p = data + i * Segment; uint32_t state = Z7_BRANCH_CONV_ST_X86_STATE_INIT_VAL;
        if (encode) { if (LooksLikeCode(p)) { flags[i / 8] |= 1 << i % 8; z7_BranchConvSt_X86_Enc(p, Segment, 0, &state); } }
        else if (flags[i / 8] >> i % 8 & 1) z7_BranchConvSt_X86_Dec(p, Segment, 0, &state);
    }
}
static uint64_t FlagBytes(uint64_t pages) { return (pages / Segment + 7) / 8; }

/// raw: Seiten, danach Karte, danach Platz fuer die Filtermarken. out fasst mindestens so viel wie raw samt Marken.
static FWXResult Compress(uint8_t *raw, Header *h, uint8_t *out, int threads, int level, atomic_int *stop) {
    uint64_t length = h->pages + h->map, flags = FlagBytes(h->pages); SHA(raw, length, h->hash);
    memset(raw + length, 0, flags); Filter(raw, h->pages, raw + length, 1); length += flags;
    CLzmaEncProps p; LzmaEncProps_Init(&p); p.level = level; p.dictSize = (UInt32)(length < 1 << 16 ? 1 << 16 : length); p.fb = level > 5 ? 273 : 32; p.numThreads = threads; p.reduceSize = length;
    Watch watch = {{Watching}, stop}; SizeT packed = length, size = sizeof(h->props);
    SRes r = LzmaEncode(out, &packed, raw, length, &p, h->props, &size, 0, &watch.vt, &g_Alloc, &g_BigAlloc);
    if (atomic_load(stop)) return FWX_CANCELLED;
    if (r == SZ_ERROR_OUTPUT_EOF || (r == SZ_OK && packed >= length)) { memcpy(out, raw, length); packed = length; h->stored = 1; r = SZ_OK; }
    h->packed = packed; return r == SZ_OK ? FWX_OK : r == SZ_ERROR_MEM || r == SZ_ERROR_THREAD ? FWX_MEMORY : FWX_READ;
}
static FWXResult Expand(const uint8_t *in, const Header *h, uint8_t *raw) {
    uint64_t length = h->pages + h->map, whole = length + FlagBytes(h->pages);
    if (h->stored) { if (h->packed != whole) return FWX_DAMAGED; memcpy(raw, in, whole); }
    else {
        SizeT out = whole, used = h->packed; ELzmaStatus status; SRes r = LzmaDecode(raw, &out, in, &used, h->props, sizeof(h->props), LZMA_FINISH_END, &status, &g_Alloc);
        if (r == SZ_ERROR_MEM) return FWX_MEMORY;
        if (r != SZ_OK || out != whole || used != h->packed) return FWX_DAMAGED;
    }
    Filter(raw, h->pages, raw + length, 0);
    uint8_t hash[32]; SHA(raw, length, hash); return memcmp(hash, h->hash, 32) ? FWX_DAMAGED : FWX_OK;
}

#pragma mark Bloecke nebeneinander
// Ein Ring: Der Aufrufer fuellt einen Platz nach dem anderen und holt die Ergebnisse in derselben Reihenfolge ab. Jeder Platz hat seinen Thread.
typedef struct Pool Pool;
typedef struct { Pool *pool; pthread_t thread; int state, started; Header header; uint8_t *raw, *packed; uint64_t room, packedRoom; FWXResult result; } Slot; // state 0 frei, 1 Arbeit, 2 fertig
struct Pool { Slot slot[Slots]; int count, encode, threads, quit; atomic_int stop; pthread_mutex_t lock; pthread_cond_t changed; };
static void *Work(void *context) {
    Slot *s = context; Pool *p = s->pool;
    for (;;) {
        pthread_mutex_lock(&p->lock); while (s->state != 1 && !p->quit) pthread_cond_wait(&p->changed, &p->lock); int quit = p->quit; pthread_mutex_unlock(&p->lock);
        if (quit) return NULL;
        FWXResult r = p->encode ? Compress(s->raw, &s->header, s->packed, p->threads, 9, &p->stop) : Expand(s->packed, &s->header, s->raw);
        pthread_mutex_lock(&p->lock); s->result = r; s->state = 2; pthread_cond_broadcast(&p->changed); pthread_mutex_unlock(&p->lock);
    }
}
static int Room(uint8_t **buffer, uint64_t *room, uint64_t need) {
    if (*room >= need) return 1;
    free(*buffer); *room = 0; if (!(*buffer = malloc(need))) return 0;
    *room = need; return 1;
}
static Pool *Open(int count, int encode, int threads) {
    Pool *p = calloc(1, sizeof(Pool)); if (!p) return NULL;
    p->count = count; p->encode = encode; p->threads = threads; atomic_init(&p->stop, 0); pthread_mutex_init(&p->lock, NULL); pthread_cond_init(&p->changed, NULL);
    pthread_attr_t a; pthread_attr_init(&a); pthread_attr_setstacksize(&a, 1 << 20);
#ifdef __APPLE__
    // Im Hintergrund bleibt der Mac bedienbar, die schnellen Kerne rechnen trotzdem mit.
    pthread_attr_set_qos_class_np(&a, QOS_CLASS_UTILITY, 0);
#endif
    for (int i = 0; i < count; i++) { p->slot[i].pool = p; p->slot[i].started = !pthread_create(&p->slot[i].thread, &a, Work, &p->slot[i]); }
    pthread_attr_destroy(&a); return p;
}
static int Started(Pool *p) { for (int i = 0; i < p->count; i++) if (!p->slot[i].started) return 0; return 1; }
static void Start(Pool *p, Slot *s) { pthread_mutex_lock(&p->lock); s->state = 1; pthread_cond_broadcast(&p->changed); pthread_mutex_unlock(&p->lock); }
/// Wartet auf einen Platz und meldet dabei weiter Fortschritt, damit Abbrechen sofort wirkt.
static int Wait(Pool *p, Slot *s, FWXJob *job, uint64_t done, uint64_t total) {
    for (;;) {
        struct timeval now; gettimeofday(&now, NULL); struct timespec until = {now.tv_sec + (now.tv_usec > 800000), (now.tv_usec + 200000) % 1000000 * 1000};
        pthread_mutex_lock(&p->lock); if (s->state == 1) pthread_cond_timedwait(&p->changed, &p->lock, &until); int busy = s->state == 1; pthread_mutex_unlock(&p->lock);
        if (job->progress && job->progress(job->context, done, total)) atomic_store(&p->stop, 1);
        if (!busy) return !atomic_load(&p->stop);
    }
}
static void Close(Pool *p) {
    if (!p) return;
    atomic_store(&p->stop, 1);
    pthread_mutex_lock(&p->lock); p->quit = 1; pthread_cond_broadcast(&p->changed); pthread_mutex_unlock(&p->lock);
    for (int i = 0; i < p->count; i++) { if (p->slot[i].started) pthread_join(p->slot[i].thread, NULL); free(p->slot[i].raw); free(p->slot[i].packed); }
    pthread_mutex_destroy(&p->lock); pthread_cond_destroy(&p->changed); free(p);
}

#pragma mark Inhaltsverzeichnis
static void Number(uint8_t **p, uint64_t value, int bytes) { for (int i = 0; i < bytes; i++) *(*p)++ = value >> 8 * i; }
static uint64_t Take(const uint8_t **p, int bytes) { uint64_t v = 0; for (int i = 0; i < bytes; i++) v |= (uint64_t)*(*p)++ << 8 * i; return v; }
static int ByPath(const void *a, const void *b) { return strcmp(((const Entry *)a)->path, ((const Entry *)b)->path); }
static uint64_t PagesOf(uint64_t size) { return size / Page + (size % Page != 0); }
static void Count(Table *t) { t->pages = 0; for (uint32_t i = 0; i < t->count; i++) { Entry *e = &t->list[i]; e->first = t->pages; e->count = e->directory ? 0 : PagesOf(e->size); t->pages += e->count; } }

static char *Join(const char *a, const char *b) { size_t n = strlen(a) + strlen(b) + 2; char *s = malloc(n); if (s) snprintf(s, n, "%s/%s", a, b); return s; }
/// Naechster belegter Bereich ab offset, auf Seiten gerundet. 0: keiner mehr.
/// Was macOS komprimiert oder nur in der Cloud liegen hat, meldet sich sonst als eine einzige Luecke, obwohl es Inhalt hat.
static int KnowsGaps(int fd, uint64_t size) {
    if (size < 1 << 20) return 0;
#ifdef __APPLE__
    struct stat s; return !fstat(fd, &s) && !(s.st_flags & (UF_COMPRESSED | SF_DATALESS));
#else
    return 1;
#endif
}
static int NextData(int fd, uint64_t size, uint64_t offset, uint64_t *start, uint64_t *end) {
    if (offset >= size) return 0;
    if (!KnowsGaps(fd, size)) { *start = offset; *end = size; return 1; }
    off_t d = lseek(fd, offset, SEEK_DATA); if (d < 0) { if (errno == ENXIO) return 0; *start = offset; *end = size; return 1; }
    off_t h = lseek(fd, d, SEEK_HOLE); if (h < 0) h = size;
    *start = (uint64_t)d / Page * Page; if (*start < offset) *start = offset;
    *end = PagesOf(h) * Page; if (*end > size) *end = size;
    return *end > *start;
}
static FWXResult Walk(Table *t, const char *root, const char *below, FWXJob *job, int depth) {
    char *path = *below ? Join(root, below) : strdup(root); if (!path) return FWX_MEMORY;
    DIR *d = opendir(path); FWXResult r = d ? FWX_OK : Fail(job, FWX_READ, path); free(path); struct dirent *n;
    while (r == FWX_OK && (n = readdir(d))) {
        if (!strcmp(n->d_name, ".") || !strcmp(n->d_name, "..")) continue;
        char *rel = *below ? Join(below, n->d_name) : strdup(n->d_name), *full = rel ? Join(root, rel) : NULL; struct stat s;
        if (!full) r = FWX_MEMORY;
        else if (lstat(full, &s)) r = Fail(job, FWX_READ, full);
        else if (S_ISDIR(s.st_mode) && depth < 40) { Entry *e = Add(t, rel); if (!e) r = FWX_MEMORY; else { e->directory = 1; e->mode = s.st_mode & 0777; e->time = s.st_mtime; r = Walk(t, root, rel, job, depth + 1); } }
        else if (S_ISREG(s.st_mode)) {
            Entry *e = Add(t, rel); if (!e) r = FWX_MEMORY; else { e->size = s.st_size; e->mode = s.st_mode & 0777; e->time = s.st_mtime; }
            int fd = e ? open(full, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) : -1; uint64_t at = 0, from, to;
            if (e && fd < 0) r = Fail(job, FWX_READ, full);
            while (fd >= 0 && NextData(fd, e->size, at, &from, &to)) { t->data += to - from; at = to; }
            if (fd >= 0) close(fd);
        }
        // Anschluesse einer beendeten VM gehoeren nicht zur Sicherung. Verweise koennten aus dem Paket hinausfuehren.
        else if (!S_ISSOCK(s.st_mode) && !S_ISFIFO(s.st_mode)) { errno = 0; r = Fail(job, FWX_UNSUPPORTED, full); }
        free(rel); free(full);
    }
    if (d) closedir(d);
    if (r == FWX_OK && !*below) { if (t->count) qsort(t->list, t->count, sizeof(Entry), ByPath); Count(t); }
    return r;
}
static uint8_t *Describe(const Table *t, uint64_t *length) {
    uint64_t n = 4 + 2 + strlen(t->name) + 2 + strlen(t->identifier) + 8; for (uint32_t i = 0; i < t->count; i++) n += 1 + 2 + strlen(t->list[i].path) + 8 + 4 + 8;
    uint8_t *b = malloc(n + 8), *p = b; if (!b) return NULL;
    Number(&p, t->data, 8); const char *s[] = {t->name, t->identifier}; for (int i = 0; i < 2; i++) { Number(&p, strlen(s[i]), 2); memcpy(p, s[i], strlen(s[i])); p += strlen(s[i]); }
    Number(&p, t->count, 4);
    for (uint32_t i = 0; i < t->count; i++) { const Entry *e = &t->list[i]; size_t l = strlen(e->path); Number(&p, e->directory, 1); Number(&p, l, 2); memcpy(p, e->path, l); p += l; Number(&p, e->size, 8); Number(&p, e->mode, 4); Number(&p, (uint64_t)e->time, 8); }
    *length = p - b; return b;
}
/// Nur Namen innerhalb des Ordners: Eine fremde Datei darf nirgendwo sonst etwas ablegen.
static int SafePath(const char *p) {
    if (!*p || *p == '/' || strlen(p) > 1000) return 0;
    for (const char *s = p; s; s = strchr(s, '/') ? strchr(s, '/') + 1 : NULL) { size_t n = strcspn(s, "/"); if (!n || n > 255 || (n == 1 && *s == '.') || (n == 2 && s[0] == '.' && s[1] == '.')) return 0; }
    return 1;
}
static int Text(const uint8_t **p, const uint8_t *end, char *out, size_t room) {
    if (end - *p < 2) return 0;
    size_t n = Take(p, 2); if ((size_t)(end - *p) < n || n >= room || memchr(*p, 0, n)) return 0;
    memcpy(out, *p, n); out[n] = 0; *p += n; return 1;
}
static FWXResult Understand(Table *t, const uint8_t *p, uint64_t length) {
    const uint8_t *end = p + length; char path[1100];
    if (length < 8) return FWX_DAMAGED;
    t->data = Take(&p, 8); if (!Text(&p, end, t->name, sizeof(t->name)) || !Text(&p, end, t->identifier, sizeof(t->identifier)) || end - p < 4) return FWX_DAMAGED;
    uint32_t count = (uint32_t)Take(&p, 4);
    for (uint32_t i = 0; i < count; i++) {
        if (end - p < 1) return FWX_DAMAGED;
        int kind = *p++; if (kind > 1 || !Text(&p, end, path, sizeof(path)) || end - p < 20 || !SafePath(path)) return FWX_DAMAGED;
        Entry *e = Add(t, path); if (!e) return FWX_MEMORY;
        e->directory = kind; e->size = Take(&p, 8); e->mode = Take(&p, 4) & 0777; e->time = (int64_t)Take(&p, 8);
        if (e->size > 1ull << 50 || (i && strcmp(t->list[i - 1].path, path) >= 0)) return FWX_DAMAGED;
    }
    Count(t); return p == end ? FWX_OK : FWX_DAMAGED;
}

#pragma mark Sichern
typedef struct { const Table *table; const char *root; int fd; uint32_t open; uint32_t last; } Reader;
static uint32_t EntryAt(const Table *t, uint64_t page, uint32_t hint) {
    if (hint < t->count && page >= t->list[hint].first && page - t->list[hint].first < t->list[hint].count) return hint;
    uint32_t low = 0, high = t->count; // letzter Eintrag, der nicht hinter der Seite beginnt und Seiten hat
    while (high - low > 1) { uint32_t mid = low + (high - low) / 2; if (t->list[mid].first <= page) low = mid; else high = mid; }
    return low;
}
/// Oeffnet die Datei, in der eine fruehere Seite liegt.
static int SourceOf(Reader *r, uint64_t page, uint64_t *offset, int flags) {
    uint32_t i = EntryAt(r->table, page, r->last); const Entry *e = &r->table->list[i];
    if (r->fd < 0 || r->open != i) { if (r->fd >= 0) close(r->fd); char *p = Join(r->root, e->path); r->fd = p ? open(p, flags | O_NOFOLLOW | O_CLOEXEC) : -1; free(p); r->open = i; }
    r->last = i; *offset = (page - e->first) * Page; return r->fd;
}
static uint64_t HashPage(const uint8_t *page) {
    uint64_t h = 0x9E3779B97F4A7C15ull, v; for (int i = 0; i < Page; i += 8) { memcpy(&v, page + i, 8); h = (h ^ v) * 0xFF51AFD7ED558CCDull; h ^= h >> 32; }
    return h;
}
static int IsZero(const uint8_t *p) { uint64_t v, any = 0; for (int i = 0; i < Page && !any; i += 64) for (int j = 0; j < 64; j += 8) { memcpy(&v, p + i + j, 8); any |= v; } return !any; }

enum { RunZero, RunNew, RunCopy };
typedef struct {
    int file; Pool *pool; FWXJob *job; const Table *table; Slot *slot; int next, used; uint8_t *map; uint64_t mapLength; int kind; uint64_t run, distance, page, done; uint8_t chain[32];
} Packer;
static void Varint(Packer *k, uint64_t v) { while (v > 127) { k->map[k->mapLength++] = v | 128; v >>= 7; } k->map[k->mapLength++] = v; }
static void EndRun(Packer *k) { if (!k->run) return; Varint(k, k->run << 2 | k->kind); if (k->kind == RunCopy) Varint(k, k->distance); k->run = 0; }
static void Chain(uint8_t chain[32], const Header *h) { uint8_t b[96]; memcpy(b, chain, 32); memcpy(b + 32, h, 64); SHA(b, 96, chain); }
/// Schreibt das Ergebnis eines Platzes, sobald es fertig ist, und macht ihn frei.
static FWXResult Collect(Packer *k, Slot *s) {
    if (s->state == 0) return FWX_OK;
    if (!Wait(k->pool, s, k->job, k->done, k->table->data)) return FWX_CANCELLED;
    if (s->result != FWX_OK) return s->result;
    if (!WriteAll(k->file, &s->header, sizeof(Header)) || !WriteAll(k->file, s->packed, s->header.packed)) return Fail(k->job, FWX_WRITE, NULL);
    Chain(k->chain, &s->header); s->state = 0; return FWX_OK;
}
static FWXResult NextSlot(Packer *k) {
    Slot *s = &k->pool->slot[k->next]; k->next = (k->next + 1) % k->pool->count; FWXResult r = Collect(k, s); if (r != FWX_OK) return r;
    uint64_t need = BLOCK + MapLimit + FlagBytes(BLOCK) + 64;
    if (!Room(&s->raw, &s->room, need) || !Room(&s->packed, &s->packedRoom, need)) return FWX_MEMORY;
    memset(&s->header, 0, sizeof(Header)); s->header.kind = KindBlock; k->slot = s; k->mapLength = 0; return FWX_OK;
}
static void Submit(Packer *k) {
    EndRun(k); Slot *s = k->slot; memcpy(s->raw + s->header.pages, k->map, k->mapLength); s->header.map = (uint32_t)k->mapLength; Start(k->pool, s); k->slot = NULL;
}
/// Haengt count Seiten gleicher Art an. Neue Seiten kommen einzeln, mit ihrem Inhalt.
static FWXResult Append(Packer *k, int kind, uint64_t count, uint64_t distance, const uint8_t *data) {
    if (k->slot && (k->mapLength > MapLimit - 64 || (kind == RunNew && k->slot->header.pages == BLOCK))) Submit(k);
    if (!k->slot) { FWXResult r = NextSlot(k); if (r != FWX_OK) return r; }
    if (k->run && (k->kind != kind || (kind == RunCopy && k->distance != distance))) EndRun(k);
    k->kind = kind; k->distance = distance; k->run += count; k->page += count;
    if (kind == RunNew) { memcpy(k->slot->raw + k->slot->header.pages, data, Page); k->slot->header.pages += Page; }
    return FWX_OK;
}
FWXResult FWXPack(const char *directory, const char *file, const char *name, const char *identifier, FWXJob *job) {
    Table t = {0}; snprintf(t.name, sizeof(t.name), "%s", name ? name : ""); snprintf(t.identifier, sizeof(t.identifier), "%s", identifier ? identifier : "");
    // Ein abgeschnittener Name darf nicht mitten in einem Zeichen enden.
    for (size_t n = strlen(t.name); name && n < strlen(name) && n && ((uint8_t)name[n] & 0xC0) == 0x80; n--) t.name[n - 1] = 0;
    FWXResult r = Walk(&t, directory, "", job, 0); if (r != FWX_OK) { Clear(&t); return r; }
    int out = open(file, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600); if (out < 0) { r = Fail(job, errno == EEXIST ? FWX_EXISTS : FWX_WRITE, file); Clear(&t); return r; }
    int cores = Cores(), workers = job->workers > 0 ? job->workers : Clamp((int)(Budget() / (1900ull << 20)), 1, cores > 3 ? (cores + 1) / 2 : 1);
    workers = Clamp(workers, 1, Slots - 1);
    Packer k = {.file = out, .job = job, .table = &t}; Reader earlier = {&t, directory, -1};
    uint8_t *chunk = malloc(1 << 20), *other = malloc(Page); k.map = malloc(MapLimit + 64); uint64_t slots = 1 << 16; while (slots < t.data / Page * 3 / 2) slots *= 2;
    // Je Eintrag 24 Bit des Fingerabdrucks und 40 Bit Seitennummer. Gleich heisst erst nach dem Vergleich mit der frueheren Seite gleich.
    uint64_t *seen = calloc(slots, 8), length = 0; uint8_t *manifest = Describe(&t, &length);
    k.pool = Open(workers + 1, 1, cores > 1 ? 2 : 1);
    if (!chunk || !other || !k.map || !seen || !manifest || !k.pool || !Started(k.pool)) r = FWX_MEMORY;
    if (r == FWX_OK && t.pages >> 40) { errno = EFBIG; r = Fail(job, FWX_UNSUPPORTED, NULL); }
    if (r == FWX_OK && !WriteAll(out, Magic, 8)) r = Fail(job, FWX_WRITE, file);
    if (r == FWX_OK) {
        Header h = {.kind = KindHead, .pages = length}; atomic_int stop; atomic_init(&stop, 0); uint8_t *raw = malloc(length + FlagBytes(length) + 1), *packed = malloc(length + FlagBytes(length) + 1);
        if (!raw || !packed) r = FWX_MEMORY; else { memcpy(raw, manifest, length); r = Compress(raw, &h, packed, 1, 9, &stop); }
        if (r == FWX_OK && (!WriteAll(out, &h, sizeof(h)) || !WriteAll(out, packed, h.packed))) r = Fail(job, FWX_WRITE, file);
        if (r == FWX_OK) Chain(k.chain, &h);
        free(raw); free(packed);
    }
    for (uint32_t i = 0; r == FWX_OK && i < t.count; i++) {
        Entry *e = &t.list[i]; if (e->directory || !e->size) continue;
        char *path = Join(directory, e->path); int fd = path ? open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) : -1; if (fd < 0) { r = Fail(job, FWX_READ, e->path); free(path); break; }
#ifdef __APPLE__
        fcntl(fd, F_RDAHEAD, 1);
#endif
        uint64_t at = 0, from, to;
        while (r == FWX_OK && at < e->size) {
            if (!NextData(fd, e->size, at, &from, &to)) from = to = e->size;
            uint64_t first = from == e->size ? e->count : from / Page, zero = first - at / Page; if (zero) r = Append(&k, RunZero, zero, 0, NULL);
            for (at = from; r == FWX_OK && at < to;) {
                uint64_t n = to - at < 1 << 20 ? to - at : 1 << 20, whole = PagesOf(n) * Page;
                if (!ReadAt(fd, chunk, n, at)) { r = Fail(job, FWX_READ, e->path); break; }
                memset(chunk + n, 0, whole - n);
                for (uint64_t o = 0; r == FWX_OK && o < whole; o += Page) {
                    const uint8_t *p = chunk + o; if (IsZero(p)) { r = Append(&k, RunZero, 1, 0, NULL); continue; }
                    uint64_t hash = HashPage(p), s = hash & (slots - 1), tag = hash >> 40, found = 0;
                    for (; seen[s]; s = (s + 1) & (slots - 1)) if (seen[s] >> 40 == tag) {
                        uint64_t page = (seen[s] & ((1ull << 40) - 1)) - 1, offset; int source = SourceOf(&earlier, page, &offset, O_RDONLY);
                        if (source < 0 || !ReadAt(source, other, Page, offset)) { r = Fail(job, FWX_READ, t.list[earlier.last].path); break; }
                        if (!memcmp(other, p, Page)) { found = page + 1; break; }
                    }
                    if (r != FWX_OK) break;
                    if (found) r = Append(&k, RunCopy, 1, k.page - (found - 1), NULL);
                    else { if (!seen[s]) seen[s] = tag << 40 | (k.page + 1); r = Append(&k, RunNew, 1, 0, p); }
                }
                at += n; k.done += n; if (r == FWX_OK && job->progress && job->progress(job->context, k.done, t.data)) r = FWX_CANCELLED;
            }
        }
        // Eine VM, die waehrenddessen lief, ergaebe eine unbrauchbare Sicherung.
        struct stat now; if (r == FWX_OK && (fstat(fd, &now) || (uint64_t)now.st_size != e->size || now.st_mtime != e->time)) { errno = 0; r = Fail(job, FWX_CHANGED, e->path); }
        close(fd); free(path);
    }
    if (r == FWX_OK && k.slot) Submit(&k);
    for (int i = 0; r == FWX_OK && i < k.pool->count; i++) r = Collect(&k, &k.pool->slot[(k.next + i) % k.pool->count]);
    if (r == FWX_OK) {
        Header h = {.kind = KindEnd, .pages = t.pages}; memcpy(h.hash, k.chain, 32);
        if (!WriteAll(out, &h, sizeof(h)) || fsync(out)) r = Fail(job, FWX_WRITE, file);
#ifdef __APPLE__
        else fcntl(out, F_FULLFSYNC);
#endif
    }
    Close(k.pool); if (earlier.fd >= 0) close(earlier.fd);
    if (close(out) && r == FWX_OK) r = Fail(job, FWX_WRITE, file);
    free(chunk); free(other); free(k.map); free(seen); free(manifest); Clear(&t); return r;
}

#pragma mark Lesen
static FWXResult Begin(const char *file, int *fd, Table *t, uint8_t chain[32], uint64_t *size, FWXJob *job) {
    memset(t, 0, sizeof(*t)); memset(chain, 0, 32); struct stat s; char magic[8]; Header h;
    if ((*fd = open(file, O_RDONLY | O_CLOEXEC)) < 0 || fstat(*fd, &s)) return Fail(job, FWX_READ, file);
    *size = s.st_size; if (!ReadAll(*fd, magic, 8)) return Fail(job, errno ? FWX_READ : FWX_DAMAGED, file);
    if (memcmp(magic, Magic, 7)) return FWX_DAMAGED;
    if (magic[7] != Magic[7]) return FWX_NEWER;
    if (!ReadAll(*fd, &h, sizeof(h))) return Fail(job, errno ? FWX_READ : FWX_DAMAGED, file);
    if (h.kind != KindHead || h.map || h.stored > 1 || h.pages > ManifestLimit || h.packed > ManifestLimit || h.packed > *size) return FWX_DAMAGED;
    uint8_t *packed = malloc(h.packed + 1), *raw = malloc(h.pages + FlagBytes(h.pages) + 1); FWXResult r = packed && raw ? FWX_OK : FWX_MEMORY;
    if (r == FWX_OK && !ReadAll(*fd, packed, h.packed)) r = Fail(job, errno ? FWX_READ : FWX_DAMAGED, file);
    if (r == FWX_OK) r = Expand(packed, &h, raw);
    if (r == FWX_OK) r = Understand(t, raw, h.pages);
    free(packed); free(raw); Chain(chain, &h); return r;
}
FWXResult FWXRead(const char *file, FWXInfo *info, FWXJob *job) {
    int fd = -1; Table t; uint8_t chain[32]; uint64_t size; FWXResult r = Begin(file, &fd, &t, chain, &size, job);
    if (r == FWX_OK) { memset(info, 0, sizeof(*info)); strcpy(info->name, t.name); strcpy(info->identifier, t.identifier); info->data = t.data; info->entries = t.count; for (uint32_t i = 0; i < t.count; i++) info->logical += t.list[i].size; }
    if (fd >= 0) close(fd);
    Clear(&t); return r;
}
static int Varget(const uint8_t **p, const uint8_t *end, uint64_t *v) { *v = 0; for (int s = 0; *p < end && s < 63; s += 7) { uint8_t b = *(*p)++; *v |= (uint64_t)(b & 127) << s; if (b < 128) return 1; } return 0; }
// Leere Bereiche ab 64 KB, fortlaufend nach Seiten. APFS belegt beim Schreiben auch uebersprungene Stellen, deshalb gibt sie das Wiederherstellen am Ende frei.
typedef struct { uint64_t (*list)[2]; uint64_t count, room; } Gaps;
static int Remember(Gaps *g, uint64_t page, uint64_t count) {
    if (g->count && g->list[g->count - 1][0] + g->list[g->count - 1][1] == page) { g->list[g->count - 1][1] += count; return 1; }
    // Kleine Bereiche bleiben nur so lange in der Liste, bis der naechste kommt.
    if (g->count && g->list[g->count - 1][1] < 16) g->count--;
    if (g->count == g->room) { uint64_t room = g->room ? g->room * 2 : 1024; void *list = realloc(g->list, room * sizeof(*g->list)); if (!list) return 0; g->list = list; g->room = room; }
    g->list[g->count][0] = page; g->list[g->count++][1] = count; return 1;
}
/// Nicht jedes Dateisystem kann das. Dann belegt die Datei mehr Platz, der Inhalt bleibt richtig.
static void Release(int fd, uint64_t offset, uint64_t length) {
#ifdef __APPLE__
    fpunchhole_t hole = {.fp_offset = (off_t)offset, .fp_length = (off_t)length}; (void)fcntl(fd, F_PUNCHHOLE, &hole);
#else
    (void)!fallocate(fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, offset, length);
#endif
}
static void ReleaseGaps(const Gaps *g, const Entry *e, int fd) {
    uint64_t low = 0, high = g->count, whole = e->size / Page, end = e->first + whole; // die letzte, angebrochene Seite bleibt
    while (low < high) { uint64_t mid = low + (high - low) / 2; if (g->list[mid][0] + g->list[mid][1] <= e->first) low = mid + 1; else high = mid; }
    for (uint64_t i = low; i < g->count && g->list[i][0] < end; i++) {
        uint64_t a = g->list[i][0], b = a + g->list[i][1]; if (a < e->first) a = e->first; if (b > end) b = end;
        if (b > a) Release(fd, (a - e->first) * Page, (b - a) * Page);
    }
}
/// Vergleicht Seiten der Sicherung mit dem Original. Ohne data muessen sie leer sein. buffer fasst 256 Seiten.
static FWXResult Compare(Reader *original, uint64_t page, const uint8_t *data, uint64_t *count, uint8_t *buffer, FWXJob *job) {
    uint64_t offset; int fd = SourceOf(original, page, &offset, O_RDONLY); const Entry *e = &original->table->list[original->last];
    uint64_t left = e->first + e->count - page, n = *count < 256 ? *count : 256; if (n > left) n = left;
    uint64_t bytes = n * Page; if (offset + bytes > e->size) bytes = e->size - offset;
    if (fd < 0 || !ReadAt(fd, buffer, bytes, offset)) return Fail(job, FWX_READ, e->path);
    memset(buffer + bytes, 0, n * Page - bytes); *count = n;
    if (data) { if (memcmp(buffer, data, n * Page)) return Fail(job, FWX_CHANGED, e->path); }
    else for (uint64_t i = 0; i < n; i++) if (!IsZero(buffer + i * Page)) return Fail(job, FWX_CHANGED, e->path);
    return FWX_OK;
}
/// Geschriebene Bytes und Stand der Datei, fuer die Grenze und den Abbruch waehrend eines Blocks.
typedef struct { uint64_t written, asked, done, size; } Spent;
/// Setzt einen Block um. Ohne Zielordner prueft er, ob die Karte stimmt, und vergleicht mit dem Original, wenn es eines gibt.
static FWXResult Apply(const Table *t, Reader *target, Reader *source, Reader *original, const Slot *s, uint64_t *page, uint8_t *buffer, Gaps *gaps, Spent *spent, FWXJob *job) {
    const uint8_t *data = s->raw, *last = data + s->header.pages, *p = last, *end = p + s->header.map;
    while (p < end) {
        uint64_t v, distance = 0; if (!Varget(&p, end, &v)) return FWX_DAMAGED;
        int kind = v & 3; uint64_t count = v >> 2;
        if (!count || kind > RunCopy || count > t->pages - *page) return FWX_DAMAGED;
        if (kind == RunCopy && (!Varget(&p, end, &distance) || !distance || distance > *page)) return FWX_DAMAGED;
        if (kind == RunNew && count > (uint64_t)(last - data) / Page) return FWX_DAMAGED;
        if (target && kind == RunZero && !Remember(gaps, *page, count)) return FWX_MEMORY;
        while (count) {
            uint64_t n = count;
            if (original) {
                // Kopien verweisen auf Seiten, die schon verglichen sind, das Original genuegt also als Quelle.
                const uint8_t *from = kind == RunNew ? data : NULL;
                if (kind == RunCopy) {
                    uint64_t back; if (n > distance) n = distance;
                    if (n > 256) n = 256;
                    int old = SourceOf(source, *page - distance, &back, O_RDONLY); const Entry *b = &t->list[source->last];
                    uint64_t rest = b->first + b->count - (*page - distance); if (n > rest) n = rest;
                    uint64_t bytes = n * Page; if (back + bytes > b->size) bytes = b->size - back;
                    if (old < 0 || !ReadAt(old, buffer + 256 * Page, bytes, back)) return Fail(job, FWX_READ, b->path);
                    memset(buffer + 256 * Page + bytes, 0, n * Page - bytes); from = buffer + 256 * Page;
                }
                FWXResult r = Compare(original, *page, from, &n, buffer, job); if (r != FWX_OK) return r;
            }
            if (target && kind != RunZero) {
                uint64_t offset; int fd = SourceOf(target, *page, &offset, O_RDWR); const Entry *e = &t->list[target->last];
                if (fd < 0) return Fail(job, FWX_WRITE, e->path);
                uint64_t left = e->first + e->count - *page; if (n > left) n = left;
                if (n > 256) n = 256;
                const uint8_t *from = data;
                if (kind == RunCopy) {
                    if (n > distance) n = distance;
                    uint64_t back; int old = SourceOf(source, *page - distance, &back, O_RDONLY); const Entry *b = &t->list[source->last];
                    uint64_t rest = b->first + b->count - (*page - distance); if (n > rest) n = rest;
                    if (old < 0 || !ReadAt(old, buffer, n * Page, back)) return Fail(job, FWX_READ, b->path);
                    from = buffer;
                }
                uint64_t bytes = n * Page; if (offset + bytes > e->size) bytes = e->size - offset;
                // Der Kopf nennt den Platzbedarf, danach richtet sich die Platzpruefung. Mehr schreibt nur eine gefaelschte Datei.
                if ((spent->written += bytes) > t->data + (64u << 20)) return FWX_DAMAGED;
                if (spent->written - spent->asked >= 256u << 20) { spent->asked = spent->written; if (job->progress && job->progress(job->context, spent->done, spent->size)) return FWX_CANCELLED; }
                if (!WriteAt(fd, from, bytes, offset)) return Fail(job, FWX_WRITE, e->path);
            }
            if (kind == RunNew) data += n * Page;
            *page += n; count -= n;
        }
    }
    return data == last ? FWX_OK : FWX_DAMAGED;
}
static FWXResult Scan(const char *file, const char *directory, const char *compare, FWXJob *job) {
    int fd = -1; Table t; uint8_t chain[32], *buffer = malloc(512 * Page); uint64_t size = 0, page = 0; Gaps gaps = {0}; FWXResult r = Begin(file, &fd, &t, chain, &size, job);
    Reader target = {&t, directory, -1}, source = {&t, directory ?: compare, -1}, original = {&t, compare, -1}; int workers = job->workers > 0 ? job->workers : Clamp((int)(Budget() / 2 / (2 * BLOCK)), 1, Cores());
    Pool *pool = r == FWX_OK ? Open(Clamp(workers, 1, Slots - 1) + 1, 0, 1) : NULL; if (r == FWX_OK && (!buffer || !pool || !Started(pool))) r = FWX_MEMORY;
    if (r == FWX_OK && directory) {
        if (mkdir(directory, 0700)) r = Fail(job, errno == EEXIST ? FWX_EXISTS : FWX_WRITE, directory);
        for (uint32_t i = 0; r == FWX_OK && i < t.count; i++) {
            const Entry *e = &t.list[i]; char *path = Join(directory, e->path); if (!path) { r = FWX_MEMORY; break; }
            if (e->directory) { if (mkdir(path, 0700)) r = Fail(job, FWX_WRITE, e->path); }
            else { int o = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600); if (o < 0 || ftruncate(o, e->size)) r = Fail(job, FWX_WRITE, e->path); if (o >= 0) close(o); }
            free(path);
        }
    }
    for (uint32_t i = 0; r == FWX_OK && compare && i < t.count; i++) {
        const Entry *e = &t.list[i]; char *path = Join(compare, e->path); struct stat s; if (!path) { r = FWX_MEMORY; break; }
        if (lstat(path, &s)) r = Fail(job, FWX_READ, e->path);
        else if (e->directory ? !S_ISDIR(s.st_mode) : !S_ISREG(s.st_mode) || (uint64_t)s.st_size != e->size) r = Fail(job, FWX_CHANGED, e->path);
        free(path);
    }
    uint64_t done = 0, waiting = 0; int next = 0, oldest = 0, finished = 0; Spent spent = {0, 0, 0, size};
    while (r == FWX_OK && (!finished || waiting)) {
        if (!finished && waiting < (uint64_t)pool->count) {
            Slot *s = &pool->slot[next]; Header *h = &s->header;
            if (!ReadAll(fd, h, sizeof(*h))) { r = Fail(job, errno ? FWX_READ : FWX_DAMAGED, file); break; }
            if (h->kind == KindEnd) { uint8_t more; if (memcmp(h->hash, chain, 32) || h->pages != t.pages || read(fd, &more, 1) != 0) r = FWX_DAMAGED; finished = 1; continue; }
            if (h->kind != KindBlock || h->stored > 1 || h->pages > BLOCK || h->pages % Page || h->map > MapLimit + 64 || h->packed > BLOCK + MapLimit + FlagBytes(BLOCK) + 64) { r = FWX_DAMAGED; break; }
            Chain(chain, h);
            if (!Room(&s->packed, &s->packedRoom, h->packed + 1) || !Room(&s->raw, &s->room, h->pages + h->map + FlagBytes(h->pages) + 1)) { r = FWX_MEMORY; break; }
            if (!ReadAll(fd, s->packed, h->packed)) { r = Fail(job, errno ? FWX_READ : FWX_DAMAGED, file); break; }
            Start(pool, s); next = (next + 1) % pool->count; waiting++; continue;
        }
        Slot *s = &pool->slot[oldest]; if (!Wait(pool, s, job, done, size)) { r = FWX_CANCELLED; break; }
        spent.done = done; r = s->result; if (r == FWX_OK) r = Apply(&t, directory ? &target : NULL, &source, compare ? &original : NULL, s, &page, buffer, &gaps, &spent, job);
        s->state = 0; oldest = (oldest + 1) % pool->count; waiting--; done += sizeof(Header) + s->header.packed;
    }
    if (r == FWX_OK && page != t.pages) r = FWX_DAMAGED;
    if (target.fd >= 0) close(target.fd);
    if (source.fd >= 0) close(source.fd);
    if (original.fd >= 0) close(original.fd);
    // Zeiten und Rechte zuletzt, Ordner nach ihrem Inhalt.
    for (uint32_t i = t.count; r == FWX_OK && directory && i-- > 0;) {
        const Entry *e = &t.list[i]; char *path = Join(directory, e->path); int o = path ? open(path, (e->directory ? O_RDONLY : O_RDWR) | O_NOFOLLOW | O_CLOEXEC) : -1; struct timeval when[2] = {{e->time}, {e->time}};
        if (o >= 0 && !e->directory) ReleaseGaps(&gaps, e, o);
        if (o < 0 || fsync(o) || fchmod(o, e->mode | (e->directory ? 0700 : 0600)) || futimes(o, when)) r = Fail(job, FWX_WRITE, e->path);
        if (o >= 0) close(o);
        free(path);
    }
    if (r == FWX_OK && job->progress && job->progress(job->context, size, size)) r = FWX_CANCELLED;
    Close(pool); if (fd >= 0) close(fd);
    free(buffer); free(gaps.list); Clear(&t); return r;
}
FWXResult FWXVerify(const char *file, const char *original, FWXJob *job) { return Scan(file, NULL, original, job); }
FWXResult FWXUnpack(const char *file, const char *directory, FWXJob *job) { return Scan(file, directory, NULL, job); }

FWXResult FWXEstimate(const char *directory, uint64_t *data, uint64_t *packed, FWXJob *job) {
    Table t = {0}; *data = *packed = 0; FWXResult r = Walk(&t, directory, "", job, 0); *data = t.data;
    enum { Sample = 4 << 20, Samples = 16 }; uint8_t *raw = malloc(Sample + 1024), *out = malloc(Sample + 1024); uint64_t in = 0, small = 0, seen = 0, wanted = 0; atomic_int stop; atomic_init(&stop, 0);
    if (r == FWX_OK && (!raw || !out)) r = FWX_MEMORY;
    for (uint32_t i = 0; r == FWX_OK && i < t.count; i++) {
        if (t.list[i].directory) continue;
        char *path = Join(directory, t.list[i].path); int fd = path ? open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) : -1; free(path); uint64_t at = 0, from, to;
        while (r == FWX_OK && fd >= 0 && NextData(fd, t.list[i].size, at, &from, &to)) {
            for (at = from; r == FWX_OK && at < to;) {
                // Gleichmaessig ueber die belegten Bytes verteilt.
                if (seen + (to - at) <= wanted) { seen += to - at; at = to; break; }
                if (wanted > seen) { uint64_t skip = (wanted - seen) / Page * Page; at += skip; seen += skip; }
                uint64_t n = to - at < Sample ? to - at : Sample; Header h = {.pages = n / Page * Page};
                if (!ReadAt(fd, raw, n, at)) { r = Fail(job, FWX_READ, t.list[i].path); break; }
                if (h.pages) { r = Compress(raw, &h, out, 1, 5, &stop); in += h.pages; small += h.packed; }
                at += n; seen += n; wanted += t.data / Samples > n ? t.data / Samples : n;
                if (r == FWX_OK && job->progress && job->progress(job->context, seen, t.data)) r = FWX_CANCELLED;
            }
            at = to;
        }
        if (fd >= 0) close(fd);
    }
    // Stichproben sehen weder ferne Wiederholungen noch das grosse Woerterbuch, die Sicherung wird meist kleiner.
    if (r == FWX_OK) *packed = in ? (uint64_t)((double)t.data * small / in) : t.data;
    free(raw); free(out); Clear(&t); return r;
}
