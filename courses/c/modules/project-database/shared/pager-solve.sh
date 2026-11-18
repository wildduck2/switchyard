solve_pager() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/pager.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "pager.h"

struct pager {
    int fd;
    uint32_t npages; /* pages in the file, plus pages allocated since it was opened */
    uint8_t *cache[MAX_PAGES]; /* nullptr until a page is first used */
    bool dirty[MAX_PAGES];
};

pager *pager_open(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    off_t size = lseek(fd, 0, SEEK_END);
    if (size < 0 || size % PAGE_SIZE != 0) { /* not a whole number of pages: not ours */
        close(fd);
        return nullptr;
    }
    pager *p = calloc(1, sizeof *p);
    if (!p) {
        close(fd);
        return nullptr;
    }
    p->fd = fd;
    p->npages = (uint32_t)(size / PAGE_SIZE);
    return p;
}

uint8_t *pager_get(pager *p, uint32_t n) {
    if (n >= p->npages) return nullptr;
    if (!p->cache[n]) {
        uint8_t *buf = malloc(PAGE_SIZE);
        if (!buf) return nullptr;
        if (pread(p->fd, buf, PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE) {
            free(buf);
            return nullptr;
        }
        p->cache[n] = buf;
    }
    return p->cache[n];
}

uint8_t *pager_get_w(pager *p, uint32_t n) {
    uint8_t *buf = pager_get(p, n);
    if (buf) p->dirty[n] = true;
    return buf;
}

uint32_t pager_alloc(pager *p) {
    if (p->npages >= MAX_PAGES) return PAGE_NONE;
    uint8_t *buf = calloc(1, PAGE_SIZE);
    if (!buf) return PAGE_NONE;
    uint32_t n = p->npages++;
    p->cache[n] = buf;
    p->dirty[n] = true;
    return n;
}

uint32_t pager_count(const pager *p) { return p->npages; }
uint32_t pager_room(const pager *p) { return MAX_PAGES - p->npages; }

int pager_close(pager *p) {
    int rc = 0;
    for (uint32_t n = 0; n < p->npages; n++) {
        if (p->dirty[n] && pwrite(p->fd, p->cache[n], PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE)
            rc = -1;
        free(p->cache[n]);
    }
    if (fsync(p->fd) < 0) rc = -1;
    close(p->fd);
    free(p);
    return rc;
}
DB_EOF
}
