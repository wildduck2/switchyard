solve_the_repl() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/repl.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdlib.h>
#include <string.h>
#include "repl.h"

/* strtol on a whole token: digits only, nothing left over. */
static bool parse_number(const char *tok, long *out) {
    char *end;
    *out = strtol(tok, &end, 10);
    return end != tok && *end == '\0';
}

prep_result prepare(const char *line, statement *st) {
    if (strcmp(line, "select") == 0) {
        st->kind = STMT_SELECT;
        return PREP_OK;
    }
    if (strncmp(line, "insert", 6) != 0 || (line[6] != ' ' && line[6] != '\0'))
        return PREP_UNKNOWN;

    char buf[256];
    if (strlen(line) >= sizeof buf) return PREP_TOO_LONG;
    strcpy(buf, line);

    char *save;
    strtok_r(buf, " ", &save); /* the word "insert" */
    char *id = strtok_r(nullptr, " ", &save);
    char *name = strtok_r(nullptr, " ", &save);
    char *age = strtok_r(nullptr, " ", &save);
    if (!id || !name || !age || strtok_r(nullptr, " ", &save)) return PREP_SYNTAX;

    long idv, agev;
    if (!parse_number(id, &idv) || !parse_number(age, &agev)) return PREP_SYNTAX;
    if (idv < 0 || agev < 0) return PREP_NEGATIVE;
    if (strlen(name) > NAME_MAX_LEN) return PREP_TOO_LONG;

    st->kind = STMT_INSERT;
    st->r.id = (uint32_t)idv;
    st->r.age = (uint32_t)agev;
    memset(st->r.name, 0, sizeof st->r.name);
    strcpy(st->r.name, name);
    return PREP_OK;
}
DB_EOF
}
