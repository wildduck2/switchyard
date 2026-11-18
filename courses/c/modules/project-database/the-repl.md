---
id: the-repl
title: "The REPL and the plan"
summary: "Lay out the layers of a small SQL database, then build the first one: a read-eval-print loop that turns lines of text into statements over an in-memory table."
minutes: 25
objectives:
  - "Name the layers of the database and the lesson that builds each"
  - "Read lines with getline and tell a dot-command from a statement"
  - "Turn a line into a statement with strtok_r and strtol, rejecting what does not fit the row"
sources:
  - title: "Let's Build a Simple Database: Part 1, Introduction and Setting up the REPL"
    url: https://cstack.github.io/db_tutorial/parts/part1.html
  - title: "Let's Build a Simple Database: Part 2, World's Simplest SQL Compiler and Virtual Machine"
    url: https://cstack.github.io/db_tutorial/parts/part2.html
  - title: "getline(3)"
    url: https://man7.org/linux/man-pages/man3/getline.3.html
  - title: "strtol(3)"
    url: https://man7.org/linux/man-pages/man3/strtol.3.html
resources:
  - title: "SQLite: the architecture of SQLite"
    url: https://www.sqlite.org/arch.html
    kind: reference
    note: "The real layering this project copies in miniature: tokenizer, parser, code generator, VM, B-tree, pager."
---

For eleven lessons you build one program: a small SQL database. You type `insert into users values (1, 'ada', 36)` at a prompt, it stores the row in a file, and when you kill the process in the middle of a write and start it again, the file is still consistent. Nothing is imported. The file format, the tree inside the file, the parser, the virtual machine and the crash recovery are all yours, in C, on top of the file descriptors, structs and pointers you already know. It follows Let's Build a Simple Database (the `db_tutorial` by Connor Stack) for the pager and the B+tree, and takes its bytecode VM from SQLite's design.

This first lesson draws the whole map and builds the outermost piece, the **REPL** (read, evaluate, print, loop): the loop that reads a line, runs it and prints the answer.

## The plan

A statement travels down a stack of layers, and each layer knows only the one below it:

```text
 "select name from users where age > 30"
              |
   REPL            main.c, db.c        lines in, answers out                  lesson 1
              |
   SQL frontend    sql.c               text into a statement tree             lesson 6
              |
   compiler        compile.c           statement into a bytecode program      lessons 7, 8
              |
   VM              vm.c                runs the program over cursors          lessons 7, 8
              |
   B+tree          tree.c leaf.c ...   rows sorted by id, in pages             lessons 3, 4, 5
              |
   pager           pager.c             512-byte pages, a cache, one file      lesson 2
              |
   log             wal.c recover.c     log a change before making it          lessons 9, 10
              |
   users.db  and  users.db.wal
```

The data is one table, `users(id, name, age)`: an unsigned 32-bit `id` that is the key, a `name` of at most 31 bytes, and an unsigned `age`. A real database has a schema catalog, many tables and many types; one hard-wired table keeps every on-disk detail small enough to read in one sitting, and the last lesson opens a file the real `sqlite3` wrote to show what the full version looks like.

You work in one folder, `~/lab/project-database/db`, the whole way through. Each lesson's **Prepare** step lays down the finished pieces from earlier lessons as a working reference and leaves one file for you to write, with a stub that compiles and does the wrong thing. Everything from earlier lessons is rewritten each time, so a mistake in lesson 3 cannot spoil lesson 4. The one file you write is kept if it already exists, so your work survives a return to the lesson.

## The loop

`main.c` is given, and short. It stays exactly like this for the rest of the project:

```c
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
```

Four details are worth the words, because each is a C decision.

`getline` reads a whole line into a heap buffer and grows the buffer itself; `line` and `cap` start as `nullptr` and `0` so the first call allocates, and the one `free` at the end releases it. It returns `-1` at end of input, which the loop treats like `.exit`, so `printf '...' | ./prog` works without a final command.

The prompt prints only when `isatty` says standard input is a terminal. A prompt in a pipe would be text in the output that no script wants.

`fflush(stdout)` runs after every line. When stdout is a pipe or a file, C buffers it in blocks, and a process killed with `kill -9` loses whatever is still in the buffer. Lesson 10 kills this program on purpose and counts the answers it gave before it died, so each answer is flushed as it is made.

Lines starting with `.` are **dot-commands** (`.exit`, and later `.btree`, `.explain`), handled by `db_meta`. Everything else is a statement for `db_exec`. Both live in `db.c`, behind the interface in `db.h`:

```c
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
```

## The row and the store

The one table's row is a struct with a name field of fixed size:

```c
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
```

`name[NAME_MAX_LEN + 1]` is 32 bytes: up to 31 characters and a terminating NUL, always, so `strlen` and `printf("%s")` are safe on a stored name. `ROW_SIZE` is 40: 4 for `id`, 4 for `age`, 32 for the name. It is written down as a constant now because lesson 2 puts exactly 40 bytes of each row into a file.

Below `db.c` sits the **store**, the engine that holds rows. Its interface, `store.h`, is the one the rest of the project keeps:

```c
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
```

A **cursor** is a position in the table: `cursor_first` puts it on the first row, `cursor_row` reads the row under it, and `cursor_next` moves on. Every query this database ever runs is a loop over a cursor. This lesson's store keeps rows in an array in memory, so everything is lost on exit; lesson 2 puts them in a file and lessons 3 to 5 sort them into a tree, without `store.h` changing:

```c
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
```

## From a line to a statement

`db_exec` calls `prepare`, the one function you write in this lesson. It takes a line such as `insert 1 ada 36` and fills in a `statement`: a kind (`STMT_INSERT` or `STMT_SELECT`) and, for an insert, the row. It returns a code saying whether the line was understood:

```c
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
```

Parsing here means cutting the line at spaces and converting two of the pieces to numbers. `strtok_r` cuts: each call returns the next space-separated piece, writing a NUL over the space as it goes, so it needs a **copy** of the line it can scribble on (the `buf`). The `_r` version keeps its position in `save` instead of in a hidden static variable. `strtol` converts, and it is the part that is easy to get wrong in C: it returns a `long`, and it stops at the first character that is not a digit without saying so. The only way to know it consumed the whole token is its second argument, the **end pointer**. After the call, `*end` must be the NUL that ends the token, and `end` must differ from the start, or `"12abc"` would be accepted as 12 and `""` as 0.

```c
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
```

Checks come in the order the cheapest failure is reported: wrong word, wrong count, bad number, negative number, name too long. The length check on the name comes before the `strcpy` into the row, and that ordering is the entire safety argument. A name field has room for 31 characters and a NUL; `strcpy` does not know that.

## Running it

Build with the sanitizers on, because everything this database does later is about bytes, and a one-byte overrun here would surface as a corrupt page there:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf 'insert 2 bo 20\ninsert 1 ada 36\nselect\n.exit\n' | ./prog tiny.db
ok
ok
(2, bo, 20)
(1, ada, 36)
```

The answers are in the order the rows arrived: `bo` first. A table that returned rows in key order would need more than an array, and that is what lessons 3 to 5 build. The error paths each get a message of their own:

```console
$ printf 'insert 1 ada\ninsert -1 ada 36\ninsert 1 averyveryveryveryveryveryverylongname 36\ninsert 12abc ada 36\nupdate users\n.exit\n' | ./prog tiny.db
error: expected: insert ID NAME AGE
error: id and age must not be negative
error: name is longer than 31 characters
error: expected: insert ID NAME AGE
error: unknown command 'update users'
```

`12abc` is reported as a syntax error and not stored as 12, because the end pointer was checked.

```quiz
id: repl-order
question: "With lesson 1's in-memory store, what does this session print after `ok` twice?\n\n    insert 2 bo 20\n    insert 1 ada 36\n    select"
options:
  - text: "(2, bo, 20) then (1, ada, 36), the order the rows arrived"
    correct: true
    why: "The store appends to an array and the cursor walks the array from the start; nothing sorts by id yet."
  - text: "(1, ada, 36) then (2, bo, 20), sorted by id"
    why: "Key order needs a sorted structure. The B+tree of lessons 3 to 5 provides it; this array does not."
  - text: "Only (1, ada, 36), because the newer row replaces the older"
    why: "Nothing replaces anything. Both rows are kept, and a duplicate id is not even detected yet."
  - text: "An error, because the ids are not in ascending order"
    why: "Nothing in this lesson checks order. Every well-formed insert is accepted."
explain: "The array keeps arrival order. Sorted output, duplicate detection and fast lookup all come with the tree."
```

```quiz
id: repl-strtol-end
question: "`parse_number(\"12abc\", &v)` returns `false`. Which part of the function is responsible?"
options:
  - text: "It checks that the end pointer `strtol` set is the terminating NUL, and here it points at the `a`"
    correct: true
    why: "strtol stops at the first non-digit and reports where through its second argument. Comparing that to the end of the token is how a caller learns the whole token was a number."
  - text: "strtol itself returns an error code for non-digits"
    why: "strtol returns the value it parsed (12) and sets errno only for range errors. Without the end-pointer check a caller cannot tell 12 from 12abc."
  - text: "The line is longer than the 256-byte buffer"
    why: "The buffer holds the whole line; length is a separate check that returns PREP_TOO_LONG, not this one."
  - text: "strtok_r rejected the token before strtol ran"
    why: "strtok_r only splits on spaces; it knows nothing about digits."
explain: "strtol is a prefix parser. The end pointer is the only evidence about what it did not consume, so a strict parser tests `*end == '\\0'` and `end != tok`."
```

```task
id: write-prepare
title: Write prepare
goal: |
  In `~/lab/project-database/db`, `repl.c` is a stub: `prepare` calls every line an unknown
  command. Write it. `select` is a select statement. `insert ID NAME AGE` is an insert: the id and
  age must be whole non-negative numbers (a syntax error if they are not numbers, `PREP_NEGATIVE`
  if they are negative), the name at most 31 characters (`PREP_TOO_LONG`), and a missing or extra
  word is `PREP_SYNTAX`. Anything else is `PREP_UNKNOWN`. Check the number with the `strtol` end
  pointer, and check the name length before copying it.
hints:
  - "`strtok_r(buf, \" \", &save)` returns the first piece; call it again with `nullptr` for each next piece, and one more time to prove nothing is left over."
  - "`end != tok && *end == '\\0'` after `strtol(tok, &end, 10)` says the whole token was a number."
  - "Copy with `strcpy` only after `strlen(name) > NAME_MAX_LEN` has been ruled out, and zero the row's name first so the bytes after the NUL are not garbage."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/the-repl.sh
  prepare_the_repl
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: inserts are stored and listed in arrival order
    run: printf 'insert 2 bo 20\ninsert 1 ada 36\nselect\n.exit\n' | cy-run /home/learner/lab/project-database/db /tmp/pd-repl.db
    expect: |
      ok
      ok
      (2, bo, 20)
      (1, ada, 36)
  - name: bad lines get the right error
    run: printf 'insert 1 ada\ninsert -1 ada 36\ninsert 1 averyveryveryveryveryveryverylongname 36\ninsert 12abc ada 36\nupdate users\n.exit\n' | cy-run /home/learner/lab/project-database/db /tmp/pd-repl.db
    expect: |
      error: expected: insert ID NAME AGE
      error: id and age must not be negative
      error: name is longer than 31 characters
      error: expected: insert ID NAME AGE
      error: unknown command 'update users'
  - name: prepare fills the statement and survives the sanitizers
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include "repl.h"
      CY_TEST(insert_fields) {
          statement st;
          CY_ASSERT_EQ(prepare("insert 7 grace 41", &st), PREP_OK);
          CY_ASSERT_EQ(st.kind, STMT_INSERT);
          CY_ASSERT_EQ(st.r.id, 7);
          CY_ASSERT_EQ(st.r.age, 41);
          CY_ASSERT_STR(st.r.name, "grace");
      }
      CY_TEST(select_and_errors) {
          statement st;
          CY_ASSERT_EQ(prepare("select", &st), PREP_OK);
          CY_ASSERT_EQ(st.kind, STMT_SELECT);
          CY_ASSERT_EQ(prepare("insert 7 grace", &st), PREP_SYNTAX);
          CY_ASSERT_EQ(prepare("insert 7 grace 41 9", &st), PREP_SYNTAX);
          CY_ASSERT_EQ(prepare("insert x grace 41", &st), PREP_SYNTAX);
          CY_ASSERT_EQ(prepare("insert 7 grace -1", &st), PREP_NEGATIVE);
          CY_ASSERT_EQ(prepare("insert 1 abcdefghijklmnopqrstuvwxyzabcdefg 3", &st), PREP_TOO_LONG);
          CY_ASSERT_EQ(prepare("drop users", &st), PREP_UNKNOWN);
      }
      C
    expect: ok
solution: |
  @include shared/the-repl-solve.sh
  solve_the_repl
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
Everything in `prepare` is about a buffer with a size, and the most natural bug is to copy first and
check afterwards, or not at all. Remove the length check and give the program a name that does not
fit in 32 bytes, and the sanitizer names the overrun before the data is stored anywhere:

```console
$ sed -i '/> NAME_MAX_LEN) return PREP_TOO_LONG;/d' repl.c
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf 'insert 1 averyveryveryveryveryveryverylongnameindeed 36\n.exit\n' | ./prog tiny.db 2>&1 | grep -E 'ERROR|WRITE|#1'
==88980==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x7b159bef00dc at pc 0x7f159ebc02a9 bp 0x7ffdfd4c0e20 sp 0x7ffdfd4c05d8
WRITE of size 44 at 0x7b159bef00dc thread T0
    #1 0x556ccb8282c3 in prepare /home/learner/lab/project-database/db/repl.c:40
```

Without the sanitizer the same line writes 12 bytes past the end of `st.r.name` into whatever is next
on the stack and the program may appear to work, which is worse. The rule for the rest of this
project: when a field has a size, check the length against it first, and copy second.
````
