solve_exam_header() {
  cat > /home/learner/lab/project-database/exam/header/extra.c <<'EXTRA_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "bytes.h"
#include "db.h"
#include "pager.h"
#include "store.h"

extern const char *db_path;

int extra_meta(store *s, const char *line, FILE *out) {
    (void)s;
    if (strcmp(line, ".header") != 0) {
        fprintf(out, "error: unknown command %s\n", line);
        return DB_OK;
    }
    int fd = open(db_path, O_RDONLY);
    uint8_t h[PAGE_SIZE];
    struct stat st;
    if (fd < 0 || fstat(fd, &st) < 0 || pread(fd, h, sizeof h, 0) != PAGE_SIZE) {
        fputs("error: cannot read the header page\n", out);
        if (fd >= 0) close(fd);
        return DB_OK;
    }
    close(fd);
    fprintf(out, "magic: %.8s\n", (const char *)h);
    fprintf(out, "page size: %u\n", get_u32(h + 8));
    fprintf(out, "root page: %u\n", get_u32(h + 12));
    fprintf(out, "pages: %lld\n", (long long)(st.st_size / PAGE_SIZE));
    return DB_OK;
}
EXTRA_EOF
}
