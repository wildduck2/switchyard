---
id: undo-redo
title: "Undo and redo"
summary: "Record every edit as a reversible operation on two stacks, so the editor can walk changes back with undo and forward again with redo, returning the buffer to exactly its earlier states."
minutes: 18
objectives:
  - Record each edit as the small fact needed to invert it
  - Undo by applying inverses onto a redo stack, and redo by replaying
  - Clear the redo history when a fresh edit happens
sources:
  - title: "Modern C, 3rd edition: pointers and dynamic allocation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: realloc"
    url: https://en.cppreference.com/w/c/memory/realloc
  - title: "Effective C, 2nd edition: dynamic memory management"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "The command pattern (reversible operations)"
    url: https://en.wikipedia.org/wiki/Command_pattern
    kind: article
    note: The idea behind recording each edit as an object that can undo itself.
---

This is where the editor goes past the kilo model it started from, with undo and redo. The
buffer already has exactly four edits, and each one has an obvious inverse. If every edit records
which of the four happened and where, undo is replaying the inverses in reverse order, and redo
is replaying the originals. The whole thing is two stacks and a handful of cases, and because it
depends only on the buffer, it is tested by returning the buffer to earlier states exactly.

## An edit as a reversible fact

Each edit is stored as a tiny record of which operation, where, and for a deleted byte, what
byte. The inverses are the symmetry you already built:

```text
insert c at (row,col)   undo: delete the byte at (row,col)
delete byte at (row,col)   undo: insert that byte back at (row,col)
split row at (row,col)   undo: join row back onto row
join row at row          undo: split at the old boundary (the length before the join)
```

The undo module keeps that behind an *opaque type*. Callers hold an `undo *` and never see its
fields. `editor.h` declares:

```c
typedef struct undo undo;   /* defined in undo.c; callers never look inside */

void undo_insert_char(undo *u, buffer *b, size_t row, size_t col, int c);
void undo_delete_char(undo *u, buffer *b, size_t row, size_t col);
void undo_split_row(undo *u, buffer *b, size_t row, size_t col);
void undo_join_row(undo *u, buffer *b, size_t row);

bool undo_undo(undo *u, buffer *b);
bool undo_redo(undo *u, buffer *b);
```

Each wrapper performs the edit on the buffer and pushes its record onto a "done" stack. Those are
the same wrappers `main.c` has been calling since the editing lesson, when the module was a
pass-through, and now they remember.

## Two stacks

`undo_undo` pops the last record from the done stack, applies its inverse to the buffer, and
pushes it onto a "redo" stack. `undo_redo` does the reverse, replaying the record and moving it
back. One rule keeps the two honest. A new edit clears the redo stack, because once you type
something after undoing, there is nothing left to redo. In the finished `undo.c`:

```c
static void record(undo *u, op o) {
    push(&u->done, &u->ndone, &u->cap_done, o);
    u->nredo = 0;   /* a fresh edit invalidates the redo history */
}

bool undo_undo(undo *u, buffer *b) {
    if (u->ndone == 0) return false;
    op o = u->done[--u->ndone];
    apply_inverse(b, o);
    push(&u->redo, &u->nredo, &u->cap_redo, o);
    return true;
}
```

Capturing the byte a delete removed is why `undo_delete_char` reads it before deleting, because
the inverse needs it to put it back. Capturing the join boundary, the length of the row before the
join, is why `undo_join_row` records a column to split at later.

## Returning to earlier states exactly

Undo and redo depend only on the buffer and the recorded edits, so the task's second check does a
run of edits, undoes them all, and checks the buffer is byte-for-byte what it started as, then
redoes them all and checks the final state. It feeds its test to `cy-test`, which prints `ok`
when it passes. Behind that `ok`, starting from `cat`, the test inserts `s`, splits into `ca` and
`ts`, and deletes to `a` and `ts`. Undoing every step returns the single row `cat`, and redoing
every step returns `a` and `ts`. Exactly there, exactly back.

```quiz
id: redo-cleared
question: Why does recording a new edit clear the redo stack?
options:
  - text: After you undo and then make a different edit, the undone edits can no longer be meaningfully replayed, so keeping them would redo the wrong thing.
    correct: true
    why: A new edit creates a new history branch, and the old redo entries belonged to a future that no longer exists.
  - text: To free memory as quickly as possible.
    why: Memory is incidental. The reason is correctness, because redoing a stale branch would corrupt the text.
  - text: Because the redo stack can only hold one entry.
    why: It can hold many, and it is cleared on a new edit for correctness, not capacity.
  - text: So that undo stops working after an edit.
    why: Undo still works on the new edit, and only the stale redo entries are discarded.
explain: 'Undoing moves edits to the redo stack so they can be replayed. A fresh edit starts a new branch of history, and the previously undone edits no longer lead anywhere valid, so they are discarded.'
```

```quiz
id: delete-records-byte
question: Why does `undo_delete_char` read the byte being removed before it deletes it?
options:
  - text: The inverse of a delete is inserting that exact byte back, so the record must remember what was removed.
    correct: true
    why: Without the byte, undo could not reconstruct the deleted character.
  - text: To check the byte is not a NUL terminator.
    why: The reason is to store it for the inverse, not to validate it.
  - text: Because `buf_delete_char` needs the byte passed to it.
    why: '`buf_delete_char` takes only a position, so the byte is read for the undo record, not for the delete.'
  - text: To move the cursor to the right place.
    why: The cursor is handled in `main.c`, and the read is so undo can insert the byte again.
explain: 'Undoing a deletion means putting the deleted byte back, so the record has to hold it. `undo_delete_char` reads the byte at the position before calling `buf_delete_char`, then stores it for the inverse.'
```

## Write undo and redo

```task
id: undo-module
title: Record edits and walk them back
goal: |
  In the project's `undo.c`, the wrappers perform edits but record nothing, so `undo_undo` and
  `undo_redo` do nothing. Implement the recording. Each wrapper pushes a record of its edit onto
  a done stack, and a fresh edit clears the redo stack. `undo_undo` pops a record, applies its
  inverse, and pushes it to the redo stack, and `undo_redo` replays a record and moves it back. The
  test undoes a run of edits back to the start and redoes it to the end.
hints:
  - "Store `{kind, row, col, ch}` per edit. `undo_delete_char` must read the byte before deleting, and `undo_join_row` the row length before joining."
  - "Insert and delete at the same spot undo each other, and so do split and join. Apply the inverse on undo and the original on redo."
  - "Grow each stack with `realloc` when it is full, and a fresh edit through `record` resets the redo count to 0."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/undo-redo.sh
  prepare_undo_redo
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: undo returns to the start and redo to the end, exactly
    run: |
      cy-test /home/learner/lab/project-editor/editor <<'T'
      #include <cy/assert.h>
      #include "editor.h"
      CY_TEST(undo_then_redo) {
          buffer b = buf_new();
          undo *u = undo_new();
          buf_insert_row(&b, 0, "cat", 3);
          undo_insert_char(u, &b, 0, 3, 's');
          undo_split_row(u, &b, 0, 2);
          undo_delete_char(u, &b, 0, 0);
          CY_ASSERT_STR(buf_text(&b, 0), "a");
          CY_ASSERT_STR(buf_text(&b, 1), "ts");
          while (undo_undo(u, &b)) {}
          CY_ASSERT_EQ(buf_nrows(&b), 1);
          CY_ASSERT_STR(buf_text(&b, 0), "cat");
          while (undo_redo(u, &b)) {}
          CY_ASSERT_STR(buf_text(&b, 0), "a");
          CY_ASSERT_STR(buf_text(&b, 1), "ts");
          undo_free(u); buf_free(&b);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-editor/editor
  cat > undo.c <<'C'
  #include <stdlib.h>
  #include "editor.h"

  /* Each edit is recorded as the small fact needed to undo it, and to redo it after an undo.
   * An inserted char undoes by deleting at the same place; a deleted char undoes by inserting
   * the byte back; a split undoes by joining; a join undoes by splitting at the old boundary. */
  typedef enum { OP_INSERT, OP_DELETE, OP_SPLIT, OP_JOIN } op_kind;

  typedef struct {
      op_kind kind;
      size_t  row;
      size_t  col;
      int     ch;
  } op;

  struct undo {
      op    *done;   size_t ndone; size_t cap_done;   /* edits that have happened */
      op    *redo;   size_t nredo; size_t cap_redo;   /* edits undone, waiting to redo */
  };

  static void push(op **arr, size_t *n, size_t *cap, op o) {
      if (*n == *cap) {
          *cap = *cap ? *cap * 2 : 16;
          *arr = realloc(*arr, *cap * sizeof(op));
      }
      (*arr)[(*n)++] = o;
  }

  undo *undo_new(void) { return calloc(1, sizeof(struct undo)); }

  void undo_free(undo *u) {
      if (!u) return;
      free(u->done);
      free(u->redo);
      free(u);
  }

  /* A fresh edit clears the redo stack: once you type after undoing, there is nothing to redo. */
  static void record(undo *u, op o) {
      push(&u->done, &u->ndone, &u->cap_done, o);
      u->nredo = 0;
  }

  void undo_insert_char(undo *u, buffer *b, size_t row, size_t col, int c) {
      buf_insert_char(b, row, col, c);
      record(u, (op){ OP_INSERT, row, col, c });
  }

  void undo_delete_char(undo *u, buffer *b, size_t row, size_t col) {
      int ch = (unsigned char)buf_text(b, row)[col];
      buf_delete_char(b, row, col);
      record(u, (op){ OP_DELETE, row, col, ch });
  }

  void undo_split_row(undo *u, buffer *b, size_t row, size_t col) {
      buf_split_row(b, row, col);
      record(u, (op){ OP_SPLIT, row, col, 0 });
  }

  void undo_join_row(undo *u, buffer *b, size_t row) {
      size_t col = buf_len(b, row);
      buf_join_row(b, row);
      record(u, (op){ OP_JOIN, row, col, 0 });
  }

  static void apply_inverse(buffer *b, op o) {
      switch (o.kind) {
          case OP_INSERT: buf_delete_char(b, o.row, o.col); break;
          case OP_DELETE: buf_insert_char(b, o.row, o.col, o.ch); break;
          case OP_SPLIT:  buf_join_row(b, o.row); break;
          case OP_JOIN:   buf_split_row(b, o.row, o.col); break;
      }
  }

  static void apply_forward(buffer *b, op o) {
      switch (o.kind) {
          case OP_INSERT: buf_insert_char(b, o.row, o.col, o.ch); break;
          case OP_DELETE: buf_delete_char(b, o.row, o.col); break;
          case OP_SPLIT:  buf_split_row(b, o.row, o.col); break;
          case OP_JOIN:   buf_join_row(b, o.row); break;
      }
  }

  bool undo_undo(undo *u, buffer *b) {
      if (u->ndone == 0) return false;
      op o = u->done[--u->ndone];
      apply_inverse(b, o);
      push(&u->redo, &u->nredo, &u->cap_redo, o);
      return true;
  }

  bool undo_redo(undo *u, buffer *b) {
      if (u->nredo == 0) return false;
      op o = u->redo[--u->nredo];
      apply_forward(b, o);
      push(&u->done, &u->ndone, &u->cap_done, o);
      return true;
  }

  bool undo_can_undo(const undo *u) { return u->ndone > 0; }
  bool undo_can_redo(const undo *u) { return u->nredo > 0; }
  C
  cy-build .
```

````mistakes
Each stack is a growable array, and the growth is easy to get wrong. Change line 22 of the
finished `undo.c`, the growth test in `push`, to a condition that never fires:

```c
    if (*n > *cap) {        /* wrong: never true */
```

The count only ever reaches the capacity, so the block inside never runs, and the first push
stores through a pointer that was never allocated. The task's second check stops on it:

```console
undo.c:26:20: runtime error: store to null pointer of type 'struct op'
```

Line 26 is `(*arr)[(*n)++] = o;`. With the capacity stuck at zero, `realloc` was never called, so
the array pointer is still null and the store has nowhere to go. Leave the growth out altogether
and the same error comes from the same store, four lines higher. The fix is the growth check the
push is built around. When the count reaches the capacity, `realloc` to a larger block, doubling
from a small start, before writing. UBSan reports the null store the moment it happens, which is
why the undefined-behaviour sanitizer runs on every test, not just the ones that crash.
````
