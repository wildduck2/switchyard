# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_profile: a loader that leaks on every error path
prepare_profile() {
  d=/home/learner/lab/advanced-c-design/profile
  put "$d/profile.h" <<'H'
#ifndef PROFILE_H
#define PROFILE_H

typedef enum {
    PROFILE_OK = 0,
    PROFILE_ERR_IO,
    PROFILE_ERR_NOMEM,
    PROFILE_ERR_PARSE,
    PROFILE_ERR_RANGE,   /* level is not 1..9 */
} profile_err;

typedef struct {
    char *name;
    char *email;
    int   level;
} profile;

/* Reads one line "<name> <email> <level>". On success *out is owned by the caller. */
[[nodiscard]] profile_err profile_load(const char *path, profile **out);
void profile_free(profile *p);

#endif
H
  put "$d/profile.c" <<'C'
#include "profile.h"

#include <stdio.h>
#include <stdlib.h>

profile_err profile_load(const char *path, profile **out) {
    *out = nullptr;
    FILE *f = fopen(path, "r");
    if (!f) return PROFILE_ERR_IO;
    profile *p = calloc(1, sizeof *p);
    if (!p) return PROFILE_ERR_NOMEM;
    p->name = malloc(32);
    p->email = malloc(64);
    if (!p->name || !p->email) return PROFILE_ERR_NOMEM;
    if (fscanf(f, "%31s %63s %d", p->name, p->email, &p->level) != 3) return PROFILE_ERR_PARSE;
    if (p->level < 1 || p->level > 9) return PROFILE_ERR_RANGE;
    fclose(f);
    *out = p;
    return PROFILE_OK;
}

void profile_free(profile *p) {
    if (!p) return;
    free(p->name);
    free(p->email);
    free(p);
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "profile.h"

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    profile *p;
    profile_err e = profile_load(argv[1], &p);
    if (e != PROFILE_OK) {
        printf("error %d\n", (int)e);
        return 1;
    }
    printf("%s <%s> level %d\n", p->name, p->email, p->level);
    profile_free(p);
    return 0;
}
C
  put "$d/good.txt" <<'T'
ada ada@example.com 3
T
  put "$d/bad.txt" <<'T'
ada ada@example.com three
T
}
