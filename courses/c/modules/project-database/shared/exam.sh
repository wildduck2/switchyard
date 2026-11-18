exam_prepare() {
  name="$1"
  X=/home/learner/lab/project-database/exam/$name
  mkdir -p "$X"
  if [ ! -f "$X/db.c" ]; then
    PD_DIR=$X write_final
    sed -i '/^struct db {/i int extra_meta(store *s, const char *line, FILE *out);\nconst char *db_path;\n' "$X/db.c"
    sed -i 's|^    d->s = store_open(path);|    db_path = path;\n    d->s = store_open(path);|' "$X/db.c"
    sed -i 's|^    fprintf(out, "error: unknown command %s\\n", line);|    return extra_meta(d->s, line, out);|' "$X/db.c"
  fi
  if [ ! -f "$X/extra.c" ]; then
    cat > "$X/extra.c" <<'EXTRA_EOF'
#include <stdio.h>
#include "db.h"
#include "store.h"

/* The one dot-command this exercise adds. db_meta hands every command it does not know to this
 * function. db.c also sets the global db_path (const char *) to the file being opened. */
int extra_meta(store *s, const char *line, FILE *out) {
    (void)s;
    fprintf(out, "error: unknown command %s\n", line);
    return DB_OK;
}
EXTRA_EOF
  fi
}
