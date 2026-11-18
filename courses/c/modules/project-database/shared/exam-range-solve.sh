solve_exam_range() {
  cat > /home/learner/lab/project-database/exam/range/extra.c <<'EXTRA_EOF'
#include <stdio.h>
#include <string.h>
#include "db.h"
#include "store.h"

int extra_meta(store *s, const char *line, FILE *out) {
    if (strncmp(line, ".range", 6) != 0) {
        fprintf(out, "error: unknown command %s\n", line);
        return DB_OK;
    }
    unsigned lo, hi;
    char tail;
    if (sscanf(line, ".range %u %u %c", &lo, &hi, &tail) != 2) {
        fputs("error: usage: .range LO HI\n", out);
        return DB_OK;
    }
    cursor c;
    row r;
    for (cursor_seek(s, lo, &c); cursor_row(&c, &r) && r.id <= hi; cursor_next(&c))
        fprintf(out, "(%u, %s, %u)\n", r.id, r.name, r.age);
    return DB_OK;
}
EXTRA_EOF
}
