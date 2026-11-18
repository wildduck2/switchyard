---
id: bytecode-vm
title: "The bytecode VM"
summary: "Compile a parsed statement into a flat program of instructions, and write the virtual machine that runs the program over a cursor on the tree."
minutes: 35
objectives:
  - "Describe a bytecode program as an array of instructions over registers, with a program counter and jumps"
  - "Read a compiled program, with .explain, and trace which instructions run for a given table"
  - "Write the dispatch loop of a VM in C, with one exit path that releases what it holds"
sources:
  - title: "SQLite: The SQLite bytecode engine"
    url: https://www.sqlite.org/opcode.html
  - title: "SQLite: the Virtual Database Engine"
    url: https://www.sqlite.org/vdbe.html
  - title: "Let's Build a Simple Database: Part 2, World's Simplest SQL Compiler and Virtual Machine"
    url: https://cstack.github.io/db_tutorial/parts/part2.html
  - title: "GCC: Warning options (-Wswitch)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "SQLite: EXPLAIN"
    url: https://www.sqlite.org/lang_explain.html
    kind: reference
    note: "The same view of a program that this project's .explain gives, on the real engine."
---

The parser gave you a tree describing what a statement means. The simplest way to run it is to walk the tree: for every row, evaluate the WHERE tree recursively and print the columns. Many small databases do exactly that. SQLite does not, and neither does this project, for a reason that shows up once you want a second kind of statement or a second way to read the table: a tree walker mixes the decisions (which columns? which rows? in what order?) with the work (read a row, compare, print), and every change touches both.

A **bytecode VM** splits them. A **compiler** looks at the statement once and writes a flat **program**: a list of small instructions. The **VM** is a loop that executes them. The compiler decides, the VM does, and the program between them is something you can print and read. This lesson gives you the compiler for the two statements the parser produces, and you write the VM.

## The machine

The VM has three pieces of state. A small set of **registers**, each holding one number or one short string, which are where values wait between instructions. A **program counter** `pc`, the index of the next instruction. And a **cursor** on the table, the same cursor the REPL used in lesson 1. An **instruction** is an opcode plus a few small operands:

```c
#ifndef VM_H
#define VM_H

#include <stdio.h>
#include "sql.h"
#include "store.h"

/* One instruction: an opcode, three small operands (registers or column numbers), a jump
 * target, and room for one number or one short string.
 *
 *   HALT                       stop
 *   INT     a=reg  num         regs[a] = num
 *   TEXT    a=reg  text        regs[a] = text
 *   REWIND  jump               cursor to the first row; if there is none, go to jump
 *   COLUMN  a=col  b=reg       regs[b] = column a of the row under the cursor
 *   NEXT    jump               cursor to the next row; if there is one, go to jump
 *   RESULT  a=first b=count    emit regs[a .. a+b-1] as one result row
 *   INSERT  a b c              insert the row (regs[a], regs[b], regs[c]) = (id, name, age)
 */
typedef enum {
    OP_HALT, OP_INT, OP_TEXT, OP_REWIND, OP_COLUMN, OP_NEXT, OP_RESULT, OP_INSERT,
} opcode;

typedef struct {
    opcode op;
    int a, b, c;
    int jump;
    int64_t num;
    char text[NAME_MAX_LEN + 1];
} insn;

typedef struct {
    insn *code;
    int n, cap;
} program;

#define NREGS 8

/* program.c */
void prog_init(program *p);
void prog_free(program *p);
int prog_emit(program *p, opcode op, int a, int b, int c); /* the new instruction's address, or -1 */
const char *op_name(opcode op);
void prog_print(const program *p, FILE *out);

/* compile.c: a statement into a program. False, with a message, if it cannot be compiled. */
bool compile(const sql_stmt *s, program *p, char *err, size_t errsz);

/* vm.c: run a program over the store, writing result rows to out. 0, or -1 with a message. */
int vm_run(const program *p, store *s, FILE *out, char *err, size_t errsz);

#endif
```

`a`, `b` and `c` are registers or column numbers, `jump` is an instruction address, and `num` or `text` carries a constant. The operand fields are the same for every opcode; each opcode says which it reads. The opcodes of this lesson are eight:

```text
HALT                      stop
INT     a=reg   num       regs[a] = num
TEXT    a=reg   text      regs[a] = text
REWIND  jump              cursor to the first row; if the table is empty, go to jump
COLUMN  a=col   b=reg     regs[b] = column a of the row under the cursor
NEXT    jump              cursor to the next row; if there is one, go to jump
RESULT  a=first b=count   output regs[a .. a+b-1] as one row
INSERT  a b c             insert the row (regs[a], regs[b], regs[c]) = (id, name, age)
```

A program for `insert into users values (1, 'ada', 36)` is five instructions: three constants loaded into registers 0 to 2, an `INSERT` that reads them, and `HALT`. A `select` is a loop. The compiler writes its jumps as plain addresses, the way an assembler would.

## What the compiler writes

`compile.c` is given for this lesson. The part that matters is the loop it writes for `select name, age from users`:

```c
static bool compile_select(const sql_stmt *s, program *p, char *err, size_t errsz) {
    if (s->where || s->has_order) {
        snprintf(err, errsz, "WHERE and ORDER BY are not compiled yet");
        return false;
    }
    int rewind = prog_emit(p, OP_REWIND, 0, 0, 0);
    int top = p->n;
    emit_row_output(p, s);
    int next = prog_emit(p, OP_NEXT, 0, 0, 0);
    p->code[next].jump = top;
    p->code[rewind].jump = p->n; /* an empty table skips to the Halt */
    prog_emit(p, OP_HALT, 0, 0, 0);
    return true;
}
```

It emits `REWIND`, remembers where the loop body starts (`top`), emits a `COLUMN` for each requested column into registers 4 and up and a `RESULT` for them, and ends with `NEXT` jumping back to the top. `REWIND`'s jump, which the compiler could not know until the loop was written, is patched afterwards to the address just past the loop, where `HALT` is. That patching is a pattern you will use again in lesson 8 for WHERE. The `.explain` command prints a program, as SQLite's `EXPLAIN` does:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf ".explain insert into users values (1, 'ada', 36)\n.explain select name, age from users\n.exit\n" | ./prog tiny.db
addr  opcode     a  b  c  jump  value
0     Int        0  0  0        1
1     Text       1  0  0        'ada'
2     Int        2  0  0        36
3     Insert     0  1  2
4     Halt       0  0  0
addr  opcode     a  b  c  jump  value
0     Rewind     0  0  0     5
1     Column     1  4  0
2     Column     2  5  0
3     Result     4  2  0
4     Next       0  0  0     1
5     Halt       0  0  0
```

Read the second program as the loop it is. Address 0 is `Rewind`: position the cursor, and if the table is empty jump to 5. Addresses 1 and 2 load the name and age of the current row into registers 4 and 5, address 3 emits them, and address 4 is `Next`: move on, and if a row remains, jump back to 1. When the cursor runs off the end, `Next` falls through to address 5, `Halt`.

## The loop you write

`vm_run` is that reading made executable. It fetches `p->code[pc++]`, switches on the opcode, and does what the table above says. Here is the file:

```c
#include <string.h>
#include "vm.h"

static value column_value(const row *r, int col) {
    value v = {0};
    if (col == COL_ID) v.num = r->id;
    else if (col == COL_AGE) v.num = r->age;
    else {
        v.is_text = true;
        strcpy(v.text, r->name);
    }
    return v;
}

static void print_value(const value *v, FILE *out) {
    if (v->is_text) fputs(v->text, out);
    else fprintf(out, "%lld", (long long)v->num);
}

static void emit_result(FILE *out, const value *first, int count) {
    fputc('(', out);
    for (int i = 0; i < count; i++) {
        if (i) fputs(", ", out);
        print_value(&first[i], out);
    }
    fputs(")\n", out);
}

int vm_run(const program *p, store *s, FILE *out, char *err, size_t errsz) {
    value regs[NREGS] = {0};
    cursor cur = {.s = s, .end = true};
    int rc = 0, pc = 0;

    while (rc == 0) {
        if (pc < 0 || pc >= p->n) {
            snprintf(err, errsz, "program ran off its end");
            rc = -1;
            break;
        }
        const insn *in = &p->code[pc++];
        switch (in->op) {
        case OP_HALT:
            goto done;
        case OP_INT:
            regs[in->a] = (value){.num = in->num};
            break;
        case OP_TEXT:
            regs[in->a] = (value){.is_text = true};
            strcpy(regs[in->a].text, in->text);
            break;
        case OP_REWIND:
            cursor_first(s, &cur);
            if (cur.end) pc = in->jump;
            break;
        case OP_COLUMN: {
            row r;
            if (!cursor_row(&cur, &r)) {
                snprintf(err, errsz, "Column with no row under the cursor");
                rc = -1;
                break;
            }
            regs[in->b] = column_value(&r, in->a);
            break;
        }
        case OP_NEXT:
            cursor_next(&cur);
            if (!cur.end) pc = in->jump;
            break;
        case OP_RESULT:
            emit_result(out, &regs[in->a], in->b);
            break;
        case OP_INSERT: {
            row r = {.id = (uint32_t)regs[in->a].num, .age = (uint32_t)regs[in->c].num};
            strcpy(r.name, regs[in->b].text);
            switch (store_insert(s, &r)) {
            case ST_OK: break;
            case ST_DUP: snprintf(err, errsz, "duplicate key %u", r.id); rc = -1; break;
            case ST_FULL: snprintf(err, errsz, "table full"); rc = -1; break;
            case ST_IO: snprintf(err, errsz, "I/O error"); rc = -1; break;
            }
            break;
        }
        }
    }
done:
    return rc;
}
```

Four decisions are worth a second look.

**One exit.** Every opcode that can fail sets `rc` and breaks, and the `while (rc == 0)` loop ends. `HALT` jumps to the `done` label. In this version there is nothing to release at `done`, but lesson 8 adds a sorter that owns heap memory, and putting the cleanup after one label now means no instruction ever has to remember it. This is the same single-exit pattern as `goto cleanup` in the earlier memory lessons.

**Fetch first, then advance.** `pc` is incremented as the instruction is fetched, so an instruction that wants to jump just assigns `pc`, and one that does not needs no code at all. A bounds check at the top turns a program that runs off the end, a bug in the compiler, into an error message instead of a read past the array.

**Values are structs.** `value` is a number and a short text, with a flag for which is meant. A register assignment copies it whole. `regs[in->a] = (value){.num = in->num}` zeroes every other field, which matters later: the text part of an integer register is not left holding the last string.

**`INSERT` is the only opcode that reaches the tree.** It builds a `row` from three registers and calls `store_insert`, and maps its four possible answers (`ST_OK`, `ST_DUP`, `ST_FULL`, `ST_IO`) onto an error message. Everything else about storing a row, sorted placement, splits, the pager, is below the line this call crosses. `db.c` calls `store_commit` after a successful insert, once the VM has returned.

Compare how little `vm_run` knows about SQL. It has no notion of a column name, a table or a WHERE clause: it moves values between registers and calls a cursor. That is the point of the layer.

## Hand-written programs

Because the VM is independent of the parser, a test can build a program by hand and run it with no SQL at all, which is how this lesson's checks exercise it. The instruction array is just data:

```c
program p;
prog_init(&p);
int at = prog_emit(&p, OP_INT, 0, 0, 0);   /* r0 = 9 */
p.code[at].num = 9;
```

`prog_emit` appends an instruction and returns its address, and a jump is written by assigning `p.code[addr].jump` afterwards, the way the compiler does.

## Running it

```console
$ printf "insert into users values (2, 'bo', 20)\ninsert into users values (1, 'ada', 36)\ninsert into users values (1, 'dup', 99)\nselect * from users\nselect age, name from users\n.exit\n" | ./prog tiny.db
ok
ok
error: duplicate key 1
(1, ada, 36)
(2, bo, 20)
(36, ada)
(20, bo)
```

The duplicate comes back as `duplicate key 1`, the message `vm_run` formatted from `ST_DUP`, and `db_exec` printed it with `error:` in front. The two selects use the same compiled shape with different columns in different order.

```quiz
id: vm-trace-count
question: "The program for `select name, age from users` is 6 instructions (Rewind, Column, Column, Result, Next, Halt). The table has 2 rows. How many instructions does the VM execute, and how many times does Result run?"
options:
  - text: "10 instructions, and Result runs twice"
    correct: true
    why: "Rewind once, then Column, Column, Result, Next for each of the 2 rows (8), then the Next of the last row falls through to Halt: 1 + 8 + 1 = 10."
  - text: "6 instructions, and Result runs once"
    why: "That counts the program's length, not its execution. The loop body runs once per row."
  - text: "12 instructions, and Result runs twice"
    why: "That would run all six instructions per row. Rewind and Halt run once, outside the loop."
  - text: "9 instructions, and Result runs twice"
    why: "Count Rewind and Halt as well as the 8 instructions of the two loop iterations: Rewind, then 4 + 4, then Halt is 10."
explain: "Instructions before and after the loop run once, the four in the loop run once per row: 1 + 4 * 2 + 1 = 10."
```

```quiz
id: vm-empty-table
question: "The same program runs on an empty table. What happens, instruction by instruction?"
options:
  - text: "Rewind finds no row and jumps to Halt: two instructions run, and nothing is printed"
    correct: true
    why: "REWIND's jump is the address after the loop. With no rows the cursor is already at its end, so the VM jumps there and the loop body never runs."
  - text: "Column fails with an error, because there is no row under the cursor"
    why: "That would be so if the loop started without checking. Rewind is the check: it skips the body on an empty table."
  - text: "Rewind falls through, Column reads zeros, and Result prints (, 0)"
    why: "The VM never invents a row. An empty table skips the loop."
  - text: "The VM runs forever, because Next never reaches the end"
    why: "Next is inside the loop, and the loop is never entered. On a non-empty table, Next ends the loop when the cursor passes the last row."
explain: "REWIND is both the start of the scan and the empty-table test: its jump is the exit."
```

```quiz
id: vm-switch-enum
question: "A `switch` over the `opcode` enum has a `case` for every opcode but one, and no `default`. What does GCC with `-Wall` do, and why is that the behaviour you want here?"
options:
  - text: "It warns with -Wswitch that an enumeration value is not handled, so a new opcode cannot be forgotten silently"
    correct: true
    why: "With no default, GCC checks the cases against the enum and names the missing value. A VM with no default turns 'add an opcode' into a list of places the compiler says to update."
  - text: "It reports nothing, because an enum is just an int"
    why: "-Wswitch exists for exactly this case: a switch on an enum type with no default must cover every enumerator."
  - text: "It refuses to compile the file"
    why: "It is a warning, not an error. This project's build treats warnings as failures, because cy-build reports the flag."
  - text: "It adds a default that does nothing"
    why: "The compiler never adds code. An unhandled opcode would simply be skipped at run time, which is why the warning matters."
explain: "Leave `default:` out of a switch over an enum, and the compiler checks it for completeness every time the enum grows."
```

```task
id: write-vm
title: Write the VM
goal: |
  In `~/lab/project-database/db`, `vm.c` is a stub: no program runs. Write `vm_run` for the eight
  opcodes of this lesson: `HALT`, `INT`, `TEXT`, `REWIND` (cursor to the first row, jump if
  empty), `COLUMN` (a column of the current row into a register, an error if there is no row),
  `NEXT` (advance, jump back if a row remains), `RESULT` (print `(a, b, c)` for the registers) and
  `INSERT` (build a row from three registers and call `store_insert`, turning `ST_DUP`,
  `ST_FULL` and `ST_IO` into the messages `duplicate key N`, `table full` and `I/O error`). Return
  0, or -1 with the message in `err`. The compiler, `.explain` and the REPL are already written.
hints:
  - "`value regs[NREGS] = {0};` and `cursor cur = {.s = s, .end = true};` are a good start; `cursor_first(s, &cur)` is REWIND."
  - "`RESULT a b` prints `(`, the registers `a` to `a + b - 1` separated by `, `, then `)` and a newline: a number with `%lld`, a text with `fputs`."
  - "An opcode that fails sets `rc = -1` and breaks out of the switch; the `while (rc == 0)` condition ends the loop."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/bytecode-vm.sh
  prepare_bytecode_vm
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: SQL statements run end to end
    run: |
      rm -f /tmp/pd-vm.db
      printf "insert into users values (2, 'bo', 20)\ninsert into users values (1, 'ada', 36)\ninsert into users values (1, 'dup', 99)\nselect * from users\nselect age, name from users\n.exit\n" | cy-run /home/learner/lab/project-database/db /tmp/pd-vm.db
    expect: |
      ok
      ok
      error: duplicate key 1
      (1, ada, 36)
      (2, bo, 20)
      (36, ada)
      (20, bo)
  - name: a hand-written program runs, and an empty table prints nothing
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #define _POSIX_C_SOURCE 200809L
      #include <cy/assert.h>
      #include <stdio.h>
      #include <string.h>
      #include "vm.h"
      CY_TEST(insert_then_scan) {
          remove("/tmp/pd-vm2.db");
          store *s = store_open("/tmp/pd-vm2.db");
          CY_ASSERT(s != nullptr);
          char err[128] = "";
          char *buf = nullptr;
          size_t len = 0;
          FILE *out = open_memstream(&buf, &len);

          program scan;
          prog_init(&scan);
          int rw = prog_emit(&scan, OP_REWIND, 0, 0, 0);
          prog_emit(&scan, OP_COLUMN, COL_NAME, 4, 0);
          prog_emit(&scan, OP_COLUMN, COL_AGE, 5, 0);
          prog_emit(&scan, OP_RESULT, 4, 2, 0);
          int nx = prog_emit(&scan, OP_NEXT, 0, 0, 0);
          scan.code[nx].jump = 1;
          scan.code[rw].jump = scan.n;
          prog_emit(&scan, OP_HALT, 0, 0, 0);
          CY_ASSERT_EQ(vm_run(&scan, s, out, err, sizeof err), 0);
          fflush(out);
          CY_ASSERT_EQ(len, 0);

          program ins;
          prog_init(&ins);
          int at = prog_emit(&ins, OP_INT, 0, 0, 0);
          ins.code[at].num = 9;
          at = prog_emit(&ins, OP_TEXT, 1, 0, 0);
          strcpy(ins.code[at].text, "kay");
          at = prog_emit(&ins, OP_INT, 2, 0, 0);
          ins.code[at].num = 52;
          prog_emit(&ins, OP_INSERT, 0, 1, 2);
          prog_emit(&ins, OP_HALT, 0, 0, 0);
          CY_ASSERT_EQ(vm_run(&ins, s, out, err, sizeof err), 0);
          CY_ASSERT_EQ(vm_run(&scan, s, out, err, sizeof err), 0);
          fflush(out);
          CY_ASSERT_STR(buf, "(kay, 52)\n");
          CY_ASSERT_EQ(vm_run(&ins, s, out, err, sizeof err), -1);
          CY_ASSERT_STR(err, "duplicate key 9");

          prog_free(&scan);
          prog_free(&ins);
          fclose(out);
          free(buf);
          store_close(s);
          remove("/tmp/pd-vm2.db");
      }
      C
    expect: ok
solution: |
  @include shared/bytecode-vm-solve.sh
  solve_bytecode_vm
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
The `switch` is the whole VM, and a case that is missing does not crash anything: the opcode is
simply skipped, and the program does something plausible and wrong. With no `default:` GCC does the
checking for you, and `cy-build` reports the flag it raised:

```console
$ sed -i '/case OP_NEXT:/,/break;/d' vm.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog 2>&1 | head -4
vm.c: In function 'vm_run':
vm.c:41:9: warning: enumeration value 'OP_NEXT' not handled in switch [-Wswitch]
   41 |         switch (in->op) {
      |         ^~~~~~
```

Without the warning, the loop would run its body once and fall through to `HALT` after the first
row: `select` would print one row and exit cleanly. Keep `default:` out of an opcode switch. A
`default` that ignores unknown opcodes silences exactly this message, and trades a compile-time
list of omissions for a run-time puzzle.
````
