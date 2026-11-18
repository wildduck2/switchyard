solve_recovery() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/recover.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

/* Apply the frames of one committed transaction to the database file. */
static int apply(int dfd, const uint8_t *frames, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        const uint8_t *f = frames + (size_t)i * FRAME_SIZE;
        off_t at = (off_t)get_u32(f) * PAGE_SIZE;
        if (pwrite(dfd, f + FRAME_HEADER, PAGE_SIZE, at) != PAGE_SIZE) return -1;
    }
    return 0;
}

int wal_recover(const char *dbpath, const char *walpath) {
    int wfd = open(walpath, O_RDWR);
    if (wfd < 0) return errno == ENOENT ? 0 : -1;

    uint8_t h[WAL_HEADER];
    if (pread(wfd, h, WAL_HEADER, 0) != WAL_HEADER || memcmp(h, WAL_MAGIC, 8) != 0 ||
        get_u32(h + 8) != PAGE_SIZE) {
        close(wfd); /* no usable log: nothing to replay */
        return 0;
    }
    int dfd = open(dbpath, O_RDWR | O_CREAT, 0644);
    if (dfd < 0) {
        close(wfd);
        return -1;
    }

    uint8_t *pending = nullptr; /* frames of the transaction being read */
    uint32_t npending = 0, cap = 0;
    uint32_t ck = CK_SEED;
    int committed = 0, rc = 0;
    off_t off = WAL_HEADER;
    uint8_t f[FRAME_SIZE];

    while (pread(wfd, f, FRAME_SIZE, off) == FRAME_SIZE) { /* a short read is a torn tail */
        uint32_t sum = wal_checksum(ck, f, 8);
        sum = wal_checksum(sum, f + FRAME_HEADER, PAGE_SIZE);
        if (sum != get_u32(f + 8)) break; /* damaged or left over from before: stop */
        ck = sum;
        off += FRAME_SIZE;

        if (npending == cap) {
            cap = cap ? cap * 2 : 8;
            uint8_t *grown = realloc(pending, (size_t)cap * FRAME_SIZE);
            if (!grown) {
                rc = -1;
                break;
            }
            pending = grown;
        }
        memcpy(pending + (size_t)npending++ * FRAME_SIZE, f, FRAME_SIZE);

        if (get_u32(f + 4) != 0) { /* the commit frame: the whole group counts now */
            if (apply(dfd, pending, npending) < 0) {
                rc = -1;
                break;
            }
            npending = 0;
            committed++;
        }
    }
    free(pending); /* frames after the last commit belong to a transaction that never finished */

    if (rc == 0 && committed > 0 && fsync(dfd) < 0) rc = -1;
    if (rc == 0 && (ftruncate(wfd, 0) < 0 || fsync(wfd) < 0)) rc = -1;
    close(dfd);
    close(wfd);
    return rc;
}
DB_EOF
}
