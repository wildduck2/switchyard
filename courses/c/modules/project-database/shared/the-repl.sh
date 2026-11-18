prepare_the_repl() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  mkdir -p "$D/later"
  for f in row.c bytes.h pager.h pager.c node.h leaf.c tree.h tree.c split.c internal.c dump.c sql.h sql.c ast.c vm.h program.c compile.c vm.c sorter.c wal.h wal.c recover.c sqlite.h sqlite.c; do
    [ -f "$D/$f" ] && mv -f "$D/$f" "$D/later/$f"
  done
  cat > "$D/row.h" <<'DB_EOF'
#ifndef ROW_H
#define ROW_H

#include <stdint.h>

#define NAME_MAX_LEN 31
#define ROW_SIZE 40

/* One row of the only table: users(id, name, age). */
typedef struct {
    uint32_t id;
    uint32_t age;
    char name[NAME_MAX_LEN + 1];
} row;


#endif
DB_EOF
  cat > "$D/repl.h" <<'DB_EOF'
#ifndef REPL_H
#define REPL_H

#include "row.h"

typedef enum { STMT_INSERT, STMT_SELECT } stmt_kind;

typedef struct {
    stmt_kind kind;
    row r; /* the row to insert */
} statement;

typedef enum { PREP_OK, PREP_SYNTAX, PREP_NEGATIVE, PREP_TOO_LONG, PREP_UNKNOWN } prep_result;

/* Turn one input line ("insert 1 ada 36", "select") into a statement. */
prep_result prepare(const char *line, statement *st);

#endif
DB_EOF
  cat > "$D/db.h" <<'DB_EOF'
#ifndef DB_H
#define DB_H

#include <stdio.h>

typedef struct db db;

enum { DB_OK = 0, DB_QUIT = 1 };

db *db_open(const char *path);
int db_close(db *d);

/* Run one statement and write its results to out. */
int db_exec(db *d, const char *line, FILE *out);

/* Run one dot-command such as .exit; returns DB_QUIT to end the session. */
int db_meta(db *d, const char *line, FILE *out);

#endif
DB_EOF
  cat > "$D/db.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "db.h"
#include "store.h"
#include "repl.h"

struct db {
    store *s;
};

db *db_open(const char *path) {
    db *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->s = store_open(path);
    if (!d->s) {
        free(d);
        return nullptr;
    }
    return d;
}

int db_close(db *d) {
    int rc = store_close(d->s);
    free(d);
    return rc;
}

static void print_row(const row *r, FILE *out) {
    fprintf(out, "(%u, %s, %u)\n", r->id, r->name, r->age);
}

int db_exec(db *d, const char *line, FILE *out) {
    statement st;
    switch (prepare(line, &st)) {
    case PREP_OK: break;
    case PREP_SYNTAX: fputs("error: expected: insert ID NAME AGE\n", out); return DB_OK;
    case PREP_NEGATIVE: fputs("error: id and age must not be negative\n", out); return DB_OK;
    case PREP_TOO_LONG: fputs("error: name is longer than 31 characters\n", out); return DB_OK;
    case PREP_UNKNOWN: fprintf(out, "error: unknown command '%s'\n", line); return DB_OK;
    }

    if (st.kind == STMT_INSERT) {
        switch (store_insert(d->s, &st.r)) {
        case ST_OK:
            if (store_commit(d->s) < 0) fputs("error: commit failed\n", out);
            else fputs("ok\n", out);
            break;
        case ST_DUP: fprintf(out, "error: duplicate key %u\n", st.r.id); break;
        case ST_FULL: fputs("error: table full\n", out); break;
        case ST_IO: fputs("error: I/O error\n", out); break;
        }
        return DB_OK;
    }

    cursor c;
    row r;
    for (cursor_first(d->s, &c); cursor_row(&c, &r); cursor_next(&c)) print_row(&r, out);
    return DB_OK;
}

int db_meta(db *d, const char *line, FILE *out) {
    (void)d;
    if (strcmp(line, ".exit") == 0) return DB_QUIT;
    if (strcmp(line, ".help") == 0) {
        fputs(".exit              leave the REPL\n", out);
        return DB_OK;
    }
    fprintf(out, "error: unknown command %s\n", line);
    return DB_OK;
}
DB_EOF
  cat > "$D/main.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "db.h"

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "tiny.db";
    db *d = db_open(path);
    if (!d) {
        fprintf(stderr, "cannot open %s\n", path);
        return 1;
    }

    bool tty = isatty(STDIN_FILENO);
    char *line = nullptr;
    size_t cap = 0;
    for (;;) {
        if (tty) {
            fputs("db> ", stdout);
            fflush(stdout);
        }
        ssize_t n = getline(&line, &cap, stdin);
        if (n < 0) break; /* end of input behaves like .exit */
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = '\0';
        if (n == 0) continue;

        int r = line[0] == '.' ? db_meta(d, line, stdout) : db_exec(d, line, stdout);
        fflush(stdout); /* a killed session must not lose answers it already gave */
        if (r == DB_QUIT) break;
    }
    free(line);
    return db_close(d) == 0 ? 0 : 1;
}
DB_EOF
  cat > "$D/store.h" <<'DB_EOF'
#ifndef STORE_H
#define STORE_H

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include "row.h"

/* The storage engine behind the REPL: rows in, rows out, in key order. */
typedef struct store store;

typedef enum { ST_OK, ST_DUP, ST_FULL, ST_IO } st_status;

/* A position in the table: a page and a cell within it. */
typedef struct {
    store *s;
    uint32_t page;
    uint32_t cell;
    bool end;
} cursor;

store *store_open(const char *path);
int store_close(store *s);
int store_commit(store *s);
st_status store_insert(store *s, const row *r);

void cursor_first(store *s, cursor *c);
bool cursor_row(const cursor *c, row *out);
void cursor_next(cursor *c);

#endif
DB_EOF
  cat > "$D/store.c" <<'DB_EOF'
#include <stdlib.h>
#include <string.h>
#include "store.h"

#define MAX_ROWS 1000

struct store {
    row rows[MAX_ROWS];
    uint32_t n;
};

store *store_open(const char *path) {
    (void)path; /* everything lives in memory until lesson 2 */
    return calloc(1, sizeof(store));
}

int store_close(store *s) {
    free(s);
    return 0;
}

st_status store_insert(store *s, const row *r) {
    if (s->n == MAX_ROWS) return ST_FULL;
    s->rows[s->n++] = *r;
    return ST_OK;
}

void cursor_first(store *s, cursor *c) {
    c->s = s;
    c->page = 0;
    c->cell = 0;
    c->end = s->n == 0;
}

bool cursor_row(const cursor *c, row *out) {
    if (c->end) return false;
    *out = c->s->rows[c->cell];
    return true;
}

void cursor_next(cursor *c) {
    if (!c->end && ++c->cell >= c->s->n) c->end = true;
}



int store_commit(store *s) {
    (void)s; /* nothing is written until the pager closes; lesson 9 changes that */
    return 0;
}
DB_EOF
  if [ ! -f "$D/repl.c" ]; then
    if [ -f "$D/later/repl.c" ]; then mv "$D/later/repl.c" "$D/repl.c"; else
    cat > "$D/repl.c" <<'DB_EOF'
#include "repl.h"

/* Not written yet: every line is an unknown command. */
prep_result prepare(const char *line, statement *st) {
    (void)line;
    (void)st;
    return PREP_UNKNOWN;
}
DB_EOF
    fi
  fi
}
