solve_exam_count() {
  cat > /home/learner/lab/project-database/exam/count/extra.c <<'EXTRA_EOF'
#include <stdio.h>
#include <string.h>
#include "db.h"
#include "store.h"

int extra_meta(store *s, const char *line, FILE *out) {
    if (strcmp(line, ".count") != 0) {
        fprintf(out, "error: unknown command %s\n", line);
        return DB_OK;
    }
    unsigned long n = 0;
    cursor c;
    row r;
    for (cursor_first(s, &c); cursor_row(&c, &r); cursor_next(&c)) n++;
    fprintf(out, "%lu rows\n", n);
    return DB_OK;
}
EXTRA_EOF
}
