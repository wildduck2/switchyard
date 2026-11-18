---
id: select-and-where
title: "SELECT, WHERE and ORDER BY"
summary: "Teach the compiler to emit tests for WHERE, a tree seek for WHERE id = n, and a sorter for ORDER BY, so that the VM runs real queries."
minutes: 35
objectives:
  - "Compile a WHERE tree into comparisons and jumps, with AND and OR short-circuited by jump addresses"
  - "Choose between a full scan and a seek on the key, and show the choice in .explain"
  - "Collect rows in a sorter for ORDER BY, keeping equal keys in arrival order"
sources:
  - title: "SQLite: The SQLite bytecode engine"
    url: https://www.sqlite.org/opcode.html
  - title: "SQLite: Query Planning"
    url: https://www.sqlite.org/queryplanner.html
  - title: "SQLite: The SQLite Query Optimizer Overview"
    url: https://www.sqlite.org/optoverview.html
  - title: "cppreference: strcmp"
    url: https://en.cppreference.com/w/c/string/byte/strcmp
resources:
  - title: "SQLite: EXPLAIN QUERY PLAN"
    url: https://www.sqlite.org/eqp.html
    kind: reference
    note: "How the real planner reports a scan versus a search on the key, the choice this lesson makes by hand."
---

The compiler from last lesson answers a `select` with a WHERE clause by refusing it: "not compiled yet". That is the whole task. The parser already builds the WHERE tree and the ORDER BY column, and the VM already runs a loop over a cursor. This lesson teaches the compiler to turn those two parts of the statement into instructions. The VM gains ten opcodes to run them; they are given, and they are short.

## WHERE is a test before the body

A scan that emits every row is a loop whose body is `Column ..., Result`. A WHERE clause adds a test in front of the body that skips the rest of the iteration when it fails. Skipping means jumping to `Next`, so the compiler's job is to produce, for any WHERE tree, code that **falls through when the condition is true and jumps to a known address when it is false**.

For a single comparison, `age > 25`, that is three instructions: load the column into a register, load the literal into another, and a conditional jump on the *opposite* relation. The jump is for the failing case, so `>` compiles to "jump if less than or equal":

```text
Column  age -> r0            the row's age
Int     r1 = 25              the literal
Jle     r0 r1 -> Next        if age <= 25, skip this row
...                          (the body: Column, Column, Result)
Next                         the jump target
```

The six comparison opcodes are `Jeq`, `Jne`, `Jlt`, `Jle`, `Jgt` and `Jge`, each comparing two registers and jumping when the relation holds. The compiler picks the inverse of the SQL operator, which is a six-entry table:

```c
static opcode jump_if_not(cmp_op op) {
    static const opcode inverse[] = {OP_JNE, OP_JEQ, OP_JGE, OP_JGT, OP_JLE, OP_JLT};
    return inverse[op];
}
```

An `AND` is two such tests in a row: both must fall through, and either one that fails jumps to the same place. An `OR` is the interesting case. The left side succeeding means the right side need not run, so there is a second kind of jump, an unconditional `Goto`, that skips over the right side's code:

```text
WHERE id = 1 OR age = 20

        Column id -> r0
        Int    r1 = 1
        Jne    r0 r1 -> L1         id != 1: try the right side
        Goto   body                id = 1: the row passes, skip the right side
L1:     Column age -> r0
        Int    r1 = 20
        Jne    r0 r1 -> Next       age != 20 as well: reject the row
body:   Column ..., Result
Next:
```

The difficulty is that the compiler writes `Jne` before it knows where `L1` or `Next` is. The solution is **backpatching**, the technique used by one-pass compilers: emit the jump with an empty target, remember its address in a list, and fill the targets in when they become known. The lists live in a small struct:

```c
static bool patch_add(patches *l, int at) {
    if (at < 0 || l->n == 32) return false;
    l->at[l->n++] = at;
    return true;
}
```

```c
static void patch_all(program *p, const patches *l, int target) {
    for (int i = 0; i < l->n; i++) p->code[l->at[i]].jump = target;
}
```

`emit_cond` writes the code for any WHERE tree. It takes the list where the "false" jumps go and falls through when the tree is true:

```c
static bool emit_cond(program *p, const expr *e, patches *f) {
    switch (e->kind) {
    case EX_AND:
        return emit_cond(p, e->l, f) && emit_cond(p, e->r, f);
    case EX_OR: {
        patches left_false = {0}, left_true = {0};
        if (!emit_cond(p, e->l, &left_false)) return false;
        if (!patch_add(&left_true, prog_emit(p, OP_GOTO, 0, 0, 0))) return false; /* l held: skip r */
        patch_all(p, &left_false, p->n);                                         /* l failed: try r */
        if (!emit_cond(p, e->r, f)) return false;
        patch_all(p, &left_true, p->n);
        return true;
    }
    case EX_CMP:
        prog_emit(p, OP_COLUMN, (int)e->col, 0, 0);
        emit_literal(p, &e->lit, 1);
        return patch_add(f, prog_emit(p, jump_if_not(e->op), 0, 1, 0));
    }
    return false;
}
```

`AND` is just two calls with the same false-list. `OR` needs its own local lists: the left side's false jumps are patched to the start of the right side's code (`p->n`, the next address to be written), and the `Goto` that skips the right side is patched to the address after it. Every jump is patched when its target is the next instruction to be emitted, which is why `p->n` is the only address the function ever needs.

The lists have a fixed size, 32 entries, because a fixed array on the stack is simpler than a growable one, and because the parser will happily accept a WHERE with a hundred ANDs. A fixed-size buffer fed by unbounded input needs a check, and `patch_add` is that check. The mistakes section shows what happens without it.

## A key lookup is not a scan

The scan of lesson 7 visits every row. For `WHERE id = 7`, that is silly: the rows are in a B+tree sorted by `id`, and the tree can go straight to the row in as many page reads as it has levels. The compiler recognises the case, a WHERE that is a single `=` on `id`, and emits a different loop that does not loop at all:

```text
Int    r0 = 7
Seek   r0 -> end             descend the tree to id 7; if it is not there, go to end
Column ..., Result           the one row
end:   Halt
```

`Seek` calls `cursor_seek`, which is the tree descent from lesson 4, then checks that the row it landed on really has that id: `cursor_seek` returns the first row with a key *at or above* the one asked for, so landing on 8 means 7 does not exist. The cost is the height of the tree (five pages for 600 rows here, a handful for millions) instead of the size of the table. This is also the first place the whole project pays off: the B+tree, the VM and the SQL meet in one instruction.

The rule is deliberately narrow, a `=` on `id` and nothing else, and the compiler falls back to the scan for everything it does not recognise. Real planners generalise this into a search over index choices; the structure, "recognise a pattern and emit a cheaper loop", is the same.

## ORDER BY needs memory

Rows leave the tree in `id` order. `ORDER BY id` is already satisfied, so the compiler emits no sorter for it, and any other order has to be made. A query cannot print a row before it has seen all rows that might sort before it, so the scan changes from "print each row" to "keep each row": the body ends in `SortAdd` instead of `Result`, and after the loop come `Sort` and a second loop that hands the rows back in order:

```text
Rewind -> after
top:   (WHERE test, if any)
       Column order_col -> r3        the sort key
       Column ... -> r4, r5          the shown columns
       SortAdd r4, count, key r3     keep the row
       Next -> top
after: Sort desc?
loop:  SortNext -> done, into r4..   the next row in order, or jump
       Result r4, count
       Goto loop
done:  Halt
```

The sorter is given, in `sorter.c`. It holds `(key, values)` pairs in a growing array, and it uses a hand-written merge sort. That choice is what the section is about: `qsort` is not stable, and when two rows have the same key, `ORDER BY age` over `bo` and `di`, both 20, a stable sort returns them in the order they arrived, which is `id` order. The output of a query should not change between runs or machines because a library function had a choice to make.

```c
#include <stdlib.h>
#include <string.h>
#include "vm.h"

/* Numbers compare as numbers, text byte by byte. */
int value_cmp(const value *x, const value *y) {
    if (x->is_text) return strcmp(x->text, y->text);
    return (x->num > y->num) - (x->num < y->num);
}

void sorter_init(sorter *s) { *s = (sorter){0}; }

void sorter_free(sorter *s) {
    free(s->rows);
    sorter_init(s);
}

bool sorter_add(sorter *s, const value *key, const value *vals, int width) {
    if (s->n == s->cap) {
        size_t cap = s->cap ? s->cap * 2 : 64;
        srow *grown = realloc(s->rows, cap * sizeof *grown);
        if (!grown) return false;
        s->rows = grown;
        s->cap = cap;
    }
    srow *r = &s->rows[s->n++];
    r->key = *key;
    memcpy(r->vals, vals, (size_t)width * sizeof(value));
    s->width = width;
    return true;
}

/* A merge sort, so rows with equal keys keep the order they were added in. */
static void msort(srow *a, srow *tmp, size_t n, bool desc) {
    if (n < 2) return;
    size_t mid = n / 2;
    msort(a, tmp, mid, desc);
    msort(a + mid, tmp, n - mid, desc);
    size_t i = 0, j = mid, k = 0;
    while (i < mid && j < n) {
        int c = value_cmp(&a[j].key, &a[i].key);
        bool take_right = desc ? c > 0 : c < 0;
        tmp[k++] = take_right ? a[j++] : a[i++];
    }
    while (i < mid) tmp[k++] = a[i++];
    while (j < n) tmp[k++] = a[j++];
    memcpy(a, tmp, n * sizeof *a);
}

void sorter_sort(sorter *s, bool desc) {
    s->next = 0;
    srow *tmp = malloc((s->n ? s->n : 1) * sizeof *tmp);
    if (!tmp) return;
    msort(s->rows, tmp, s->n, desc);
    free(tmp);
}

const srow *sorter_next(sorter *s) {
    return s->next < s->n ? &s->rows[s->next++] : nullptr;
}
```

The VM's cases for the new opcodes, also given, are nearly all one line:

```c
        case OP_SEEK: {
            row found;
            cursor_seek(s, (uint32_t)regs[in->b].num, &cur);
            if (!cursor_row(&cur, &found) || found.id != regs[in->b].num) pc = in->jump;
            break;
        }
        case OP_GOTO:
            pc = in->jump;
            break;
        case OP_JEQ: case OP_JNE: case OP_JLT: case OP_JLE: case OP_JGT: case OP_JGE: {
            int c = value_cmp(&regs[in->a], &regs[in->b]);
            bool take = in->op == OP_JEQ ? c == 0 : in->op == OP_JNE ? c != 0 : in->op == OP_JLT ? c < 0
                      : in->op == OP_JLE ? c <= 0 : in->op == OP_JGT ? c > 0 : c >= 0;
            if (take) pc = in->jump;
            break;
        }
        case OP_SORT_ADD:
            if (!sorter_add(&sort, &regs[in->c], &regs[in->a], in->b)) {
                snprintf(err, errsz, "out of memory");
                rc = -1;
            }
            break;
        case OP_SORT:
            sorter_sort(&sort, in->a != 0);
            break;
        case OP_SORT_NEXT: {
            const srow *r = sorter_next(&sort);
            if (!r) pc = in->jump;
            else memcpy(&regs[in->b], r->vals, (size_t)sort.width * sizeof(value));
            break;
```

The sorter owns heap memory, so the VM's single `done:` exit releases it on every path: a `HALT`, an error halfway, anything.

## The code you write

`compile.c` is your file this time; the stub is last lesson's version with the refusal. Everything from `emit_cond` down to the `compile` entry point is the compiler:

```c
#include <stdio.h>
#include <string.h>
#include "vm.h"

/* Jumps that cannot be filled in yet are remembered here and patched when the target is known. */
typedef struct {
    int at[32];
    int n;
} patches;

static bool patch_add(patches *l, int at) {
    if (at < 0 || l->n == 32) return false;
    l->at[l->n++] = at;
    return true;
}

static void patch_all(program *p, const patches *l, int target) {
    for (int i = 0; i < l->n; i++) p->code[l->at[i]].jump = target;
}

/* The jump that fires when `column op literal` is false: the opposite comparison. */
static opcode jump_if_not(cmp_op op) {
    static const opcode inverse[] = {OP_JNE, OP_JEQ, OP_JGE, OP_JGT, OP_JLE, OP_JLT};
    return inverse[op];
}

/* Load a literal into a register. */
static void emit_literal(program *p, const value *v, int reg) {
    int at = prog_emit(p, v->is_text ? OP_TEXT : OP_INT, reg, 0, 0);
    if (v->is_text) strcpy(p->code[at].text, v->text);
    else p->code[at].num = v->num;
}

/* Code that falls through when e is true and jumps (to be patched into f) when it is false. */
static bool emit_cond(program *p, const expr *e, patches *f) {
    switch (e->kind) {
    case EX_AND:
        return emit_cond(p, e->l, f) && emit_cond(p, e->r, f);
    case EX_OR: {
        patches left_false = {0}, left_true = {0};
        if (!emit_cond(p, e->l, &left_false)) return false;
        if (!patch_add(&left_true, prog_emit(p, OP_GOTO, 0, 0, 0))) return false; /* l held: skip r */
        patch_all(p, &left_false, p->n);                                         /* l failed: try r */
        if (!emit_cond(p, e->r, f)) return false;
        patch_all(p, &left_true, p->n);
        return true;
    }
    case EX_CMP:
        prog_emit(p, OP_COLUMN, (int)e->col, 0, 0);
        emit_literal(p, &e->lit, 1);
        return patch_add(f, prog_emit(p, jump_if_not(e->op), 0, 1, 0));
    }
    return false;
}

static void emit_columns(program *p, const sql_stmt *s) {
    for (int k = 0; k < s->ncols; k++) prog_emit(p, OP_COLUMN, (int)s->cols[k], 4 + k, 0);
}

static bool compile_select(const sql_stmt *s, program *p, char *err, size_t errsz) {
    const expr *w = s->where;
    /* Rows come out of the tree in id order, so only another order needs the sorter. */
    bool sort = s->has_order && !(s->order_col == COL_ID && !s->desc);
    /* WHERE id = 7 needs no scan: ask the tree for that one key. */
    bool point = w && !sort && w->kind == EX_CMP && w->col == COL_ID && w->op == CMP_EQ;
    patches skip = {0};
    int start, top = 0;

    if (point) {
        emit_literal(p, &w->lit, 0);
        start = prog_emit(p, OP_SEEK, 0, 0, 0);
    } else {
        start = prog_emit(p, OP_REWIND, 0, 0, 0);
        top = p->n;
        if (w && !emit_cond(p, w, &skip)) {
            snprintf(err, errsz, "WHERE is too complicated");
            return false;
        }
    }

    if (sort) {
        prog_emit(p, OP_COLUMN, (int)s->order_col, 3, 0); /* the sort key, then the shown columns */
        emit_columns(p, s);
        prog_emit(p, OP_SORT_ADD, 4, s->ncols, 3);
    } else {
        emit_columns(p, s);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
    }

    if (!point) {
        patch_all(p, &skip, p->n); /* a row that failed WHERE lands on Next */
        int next = prog_emit(p, OP_NEXT, 0, 0, 0);
        p->code[next].jump = top;
    }
    p->code[start].jump = p->n; /* empty table, or no such id: skip to what follows the loop */

    if (sort) {
        prog_emit(p, OP_SORT, s->desc, 0, 0);
        int again = prog_emit(p, OP_SORT_NEXT, 0, 4, 0);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
        int back = prog_emit(p, OP_GOTO, 0, 0, 0);
        p->code[back].jump = again;
        p->code[again].jump = p->n;
    }
    prog_emit(p, OP_HALT, 0, 0, 0);
    return true;
}

bool compile(const sql_stmt *s, program *p, char *err, size_t errsz) {
    if (s->kind == SQL_INSERT) {
        int at = prog_emit(p, OP_INT, 0, 0, 0);
        if (at >= 0) p->code[at].num = s->r.id;
        at = prog_emit(p, OP_TEXT, 1, 0, 0);
        if (at >= 0) strcpy(p->code[at].text, s->r.name);
        at = prog_emit(p, OP_INT, 2, 0, 0);
        if (at >= 0) p->code[at].num = s->r.age;
        prog_emit(p, OP_INSERT, 0, 1, 2);
        prog_emit(p, OP_HALT, 0, 0, 0);
    } else if (!compile_select(s, p, err, errsz)) {
        return false;
    }
    if (p->n == 0 || p->code[p->n - 1].op != OP_HALT) {
        snprintf(err, errsz, "out of memory");
        return false;
    }
    return true;
}
```

## Running it

Five rows, and queries that use each part:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\ninsert into users values (3, 'cy', 50)\ninsert into users values (4, 'di', 20)\ninsert into users values (5, 'ed', 41)\n" | ./prog tiny.db > /dev/null
$ printf "select name, age from users where age > 25 order by name desc\nselect id from users where age < 25 or name = 'cy'\nselect * from users where (age < 25 and id > 2) or name = 'ada'\nselect * from users where id = 3\nselect * from users where id = 9\nselect name from users order by age desc\n" | ./prog tiny.db
(ed, 41)
(cy, 50)
(ada, 36)
(2)
(3)
(4)
(1, ada, 36)
(4, di, 20)
(3, cy, 50)
(cy)
(ed)
(ada)
(bo)
(di)
```

The seek on a missing id (`id = 9`) prints nothing and is not an error. `order by age desc` puts 50 first, and the two 20s, `bo` and `di`, come last in arrival order, because the sort is stable. `.explain` shows the two shapes of a loop:

```console
$ printf ".explain select * from users where id = 3\n.explain select name from users where age > 25\n.exit\n" | ./prog tiny.db
addr  opcode     a  b  c  jump  value
0     Int        0  0  0        3
1     Seek       0  0  0     6
2     Column     0  4  0
3     Column     1  5  0
4     Column     2  6  0
5     Result     4  3  0
6     Halt       0  0  0
addr  opcode     a  b  c  jump  value
0     Rewind     0  0  0     7
1     Column     2  0  0
2     Int        1  0  0        25
3     Jle        0  1  0     6
4     Column     1  4  0
5     Result     4  1  0
6     Next       0  0  0     1
7     Halt       0  0  0
```

The first has no loop at all, only a `Seek`. The second is a scan with a `Jle` in front of the body. An `OR` is the shape from the diagram above, with the `Goto` over the right-hand test:

```console
$ printf ".explain select * from users where id = 1 or age = 20\n.exit\n" | ./prog tiny.db
addr  opcode     a  b  c  jump  value
0     Rewind     0  0  0    13
1     Column     0  0  0
2     Int        1  0  0        1
3     Jne        0  1  0     5
4     Goto       0  0  0     8
5     Column     2  0  0
6     Int        1  0  0        20
7     Jne        0  1  0    12
8     Column     0  4  0
9     Column     1  5  0
10    Column     2  6  0
11    Result     4  3  0
12    Next       0  0  0     1
13    Halt       0  0  0
```

```quiz
id: where-or-trace
question: "Use the `.explain` listing of `WHERE id = 1 OR age = 20` above (addresses 1 to 7 are the condition, 8 to 11 the body, 12 is Next). A row has id 3 and age 50. Which instruction addresses run in this iteration of the loop, from address 1?"
options:
  - text: "1, 2, 3, 5, 6, 7, then the jump to 12 (Next)"
    correct: true
    why: "The first test, `Jne` at 3, jumps to 5 because 3 != 1. The second test at 7 jumps to Next because 50 != 20. The Goto at 4 and the body at 8 to 11 are skipped."
  - text: "1, 2, 3, 4, 8, 9, 10, 11, 12"
    why: "That is the path for a row with id 1: the first test passes, the Goto at 4 skips the second test, and the body runs. This row fails the first test."
  - text: "1, 2, 3, 4, 5, 6, 7, 12"
    why: "Address 4 is a Goto to the body. It runs only when the first test passes, and it does not fall through to the second test."
  - text: "1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12"
    why: "The `Jne` at 7 is taken, since 50 != 20, so the body at 8 to 11 is skipped."
explain: "The failing path takes the first Jne to the right-hand side, then the second Jne to Next. Only a row that passes one test reaches the body."
```

```quiz
id: where-seek-missing
question: "`select * from users where id = 9` compiles to `Int r0 = 9`, `Seek`, the body and `Halt`. The table holds ids 1 to 5. What does `Seek` do?"
options:
  - text: "cursor_seek finds no row at or above 9, the cursor is at its end, so Seek jumps past the body and nothing prints"
    correct: true
    why: "The seek asks for the first key >= 9. There is none, so the cursor ends. If a row was found but its id was not 9 (say, 10), Seek also jumps, because the key is absent."
  - text: "Seek raises an error, because the row does not exist"
    why: "A missing row is a normal answer to a query: an empty result, not an error."
  - text: "Seek lands on id 5, the closest row, and prints it"
    why: "cursor_seek moves to the first key at or above the target, never below it, and the instruction then checks that the id is exactly the one asked for."
  - text: "Seek scans every row until it proves 9 is absent"
    why: "Seek descends the tree: one page per level. That is the point of using it over a scan."
explain: "Seek is `cursor_seek` plus an equality check on the key it landed on. A miss jumps to the end, and a miss is just a query with no rows."
```

```quiz
id: where-stable-sort
question: "`select name from users order by age` on the five rows above prints (bo), (di), (ada), (ed), (cy). Why do `bo` and `di`, both aged 20, come out in that order every time?"
options:
  - text: "The sorter is a stable merge sort, so rows with equal keys keep the order they were added in, which is id order"
    correct: true
    why: "Ties are broken by arrival, and rows arrive in id order. With an unstable sort like qsort the order of ties could differ between runs or libraries."
  - text: "Because the strings are compared and `bo` < `di`"
    why: "The sort key is age, not name. Both rows have the same key, so the names are never compared."
  - text: "Because the sorter sorts by id first and age second"
    why: "The sorter compares only the key column it was given. The order of ties is a property of the algorithm's stability."
  - text: "It is a coincidence; ties come out in any order"
    why: "With a stable sort, the order of ties is guaranteed. That guarantee is why this project hand-writes the sort."
explain: "A stable sort never reorders equal keys, so a query's output is the same on every run."
```

```task
id: write-select
title: Compile WHERE and ORDER BY
goal: |
  In `~/lab/project-database/db`, `compile.c` still refuses WHERE and ORDER BY. Extend
  `compile_select`. Emit the WHERE tree with `emit_cond` (falls through when true; each comparison
  is `Column`, a literal, and the inverse jump; AND is two tests; OR uses a `Goto` over the right
  side), with every failing jump landing on `Next`. A WHERE that is a single `id = n`, with no
  sort, becomes `Int`, `Seek` and the body, with no loop. ORDER BY any column but ascending `id`
  adds the sort key in register 3 and ends the body with `SortAdd`, then `Sort`, a `SortNext` loop
  with `Result` and `Goto`, and `Halt`. A WHERE with more than 32 comparisons is the error `WHERE is
  too complicated`. The new VM opcodes, the sorter and `.explain` are already in place.
hints:
  - "Patch lists: `patch_add(&list, prog_emit(...))` remembers a jump, and `patch_all(p, &list, p->n)` points all of them at the next instruction to be written."
  - "For OR, emit the left side into a local false-list, then a `Goto` into a local true-list, patch the false-list to `p->n`, emit the right side into the outer false-list, then patch the true-list to `p->n`."
  - "The `Seek` and `Rewind` jump is patched to the address after the loop, which is where the sorter loop, or `Halt`, begins."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/select-and-where.sh
  prepare_select_and_where
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: WHERE keeps the rows that pass, with AND, OR, parentheses and text
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-sel.db
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\ninsert into users values (3, 'cy', 50)\ninsert into users values (4, 'di', 20)\ninsert into users values (5, 'ed', 41)\n" > /tmp/pd-sel.in
      printf "select * from users where age = 20\nselect id from users where age < 25 or name = 'cy'\nselect * from users where (age < 25 and id > 2) or name = 'ada'\nselect name from users where age >= 41 and name != 'ed'\nselect name from users where name > 'b'\n" >> /tmp/pd-sel.in
      cy-run $D /tmp/pd-sel.db < /tmp/pd-sel.in | grep -v '^ok'
    expect: |
      (2, bo, 20)
      (4, di, 20)
      (2)
      (3)
      (4)
      (1, ada, 36)
      (4, di, 20)
      (cy)
      (bo)
      (cy)
      (di)
      (ed)
  - name: ORDER BY sorts, descending too, and ties keep arrival order
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-sel2.db
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\ninsert into users values (3, 'cy', 50)\ninsert into users values (4, 'di', 20)\ninsert into users values (5, 'ed', 41)\n" > /tmp/pd-sel2.in
      printf "select name, age from users where age > 25 order by name desc\nselect name from users order by age\nselect name from users order by age desc\nselect name from users order by id\nselect id from users where id >= 4 order by id desc\n" >> /tmp/pd-sel2.in
      cy-run $D /tmp/pd-sel2.db < /tmp/pd-sel2.in | grep -v '^ok'
    expect: |
      (ed, 41)
      (cy, 50)
      (ada, 36)
      (bo)
      (di)
      (ada)
      (ed)
      (cy)
      (cy)
      (ed)
      (ada)
      (bo)
      (di)
      (ada)
      (bo)
      (cy)
      (di)
      (ed)
      (5)
      (4)
  - name: WHERE id = n seeks the tree and everything else scans
    run: |
      D=/home/learner/lab/project-database/db
      printf ".explain select * from users where id = 3\n.exit\n" | cy-run $D /tmp/pd-sel3.db | grep -c Seek
      printf ".explain select * from users where id = 3\n.exit\n" | $D/prog /tmp/pd-sel3.db | grep -c Rewind
      printf ".explain select * from users where age = 3\n.exit\n" | $D/prog /tmp/pd-sel3.db | grep -c Seek
      printf ".explain select name from users order by id\n.exit\n" | $D/prog /tmp/pd-sel3.db | grep -c Sort
    expect: |
      1
      0
      0
      0
  - name: a WHERE too long for the patch lists is refused, and a session leaks nothing
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-sel4.db
      awk 'BEGIN { printf "select * from users where id > 0"; for (i = 0; i < 40; i++) printf " and id > 0"; print "" }' > /tmp/pd-sel4.in
      cy-run $D /tmp/pd-sel4.db < /tmp/pd-sel4.in
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\nselect name from users where age > 1 order by name desc\nselect * from users where id = 2\n" > /tmp/pd-sel4b.in
      cy-mem $D /tmp/pd-sel4.db < /tmp/pd-sel4b.in
    expect: |
      error: WHERE is too complicated
      ok
solution: |
  @include shared/select-and-where-solve.sh
  solve_select_and_where
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
A parser that accepts any number of `AND`s feeds a compiler with a fixed-size list of jumps to patch.
The compiler is the one that has to say no, and the check is one comparison in `patch_add`. Delete
that comparison and a WHERE with 41 conditions writes past the end of a 32-entry array on the stack.
With the check, the statement is refused with a message:

```console
$ awk 'BEGIN { printf "select * from users where id > 0"; for (i = 0; i < 40; i++) printf " and id > 0"; print "" }' > long.sql
$ ./prog tiny.db < long.sql
error: WHERE is too complicated
$ sed -i 's/ || l->n == 32//' compile.c
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ ./prog tiny.db < long.sql 2>&1 | grep -E 'ERROR|SUMMARY'
==100813==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x7affda0f00b4 at pc 0x5607af634c6c bp 0x7ffe5e35c420 sp 0x7ffe5e35c410
SUMMARY: AddressSanitizer: stack-buffer-overflow /home/learner/lab/project-database/db/compile.c:18 in patch_all
```

Without the sanitizer, the overflow lands on the neighbouring stack variables and the program
carries on with corrupted jump lists, sometimes for hours. Whenever fixed storage meets input of
unbounded length, the length check belongs at the point where the storage is filled, and the
failure belongs in a message the user can read.
````
