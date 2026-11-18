solve_wal() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/wal.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

struct wal {
    int fd;
    uint32_t nframes;
    uint32_t ck; /* checksum of the last frame written */
};

uint32_t wal_checksum(uint32_t seed, const uint8_t *buf, size_t n) {
    uint32_t h = seed;
    for (size_t i = 0; i < n; i++) {
        h ^= buf[i];
        h *= 16777619u;
    }
    return h;
}

/* Empty the file and write the header. */
static int start_log(int fd) {
    uint8_t h[WAL_HEADER] = {0};
    memcpy(h, WAL_MAGIC, 8);
    put_u32(h + 8, PAGE_SIZE);
    if (ftruncate(fd, 0) < 0) return -1;
    return pwrite(fd, h, WAL_HEADER, 0) == WAL_HEADER ? 0 : -1;
}

wal *wal_open(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    wal *w = calloc(1, sizeof *w);
    if (!w || start_log(fd) < 0) {
        close(fd);
        free(w);
        return nullptr;
    }
    w->fd = fd;
    w->ck = CK_SEED;
    return w;
}

int wal_append(wal *w, uint32_t pageno, const uint8_t *page, uint32_t commit) {
    uint8_t f[FRAME_SIZE];
    put_u32(f, pageno);
    put_u32(f + 4, commit);
    memcpy(f + FRAME_HEADER, page, PAGE_SIZE);

    uint32_t ck = wal_checksum(w->ck, f, 8);
    ck = wal_checksum(ck, f + FRAME_HEADER, PAGE_SIZE);
    put_u32(f + 8, ck);

    off_t off = WAL_HEADER + (off_t)w->nframes * FRAME_SIZE;
    if (pwrite(w->fd, f, FRAME_SIZE, off) != FRAME_SIZE) return -1;
    w->ck = ck;
    w->nframes++;
    return 0;
}

int wal_sync(wal *w) { return fsync(w->fd); }

int wal_reset(wal *w) {
    if (start_log(w->fd) < 0 || fsync(w->fd) < 0) return -1;
    w->nframes = 0;
    w->ck = CK_SEED;
    return 0;
}

uint32_t wal_frames(const wal *w) { return w->nframes; }

void wal_close(wal *w) {
    close(w->fd);
    free(w);
}
DB_EOF
}
