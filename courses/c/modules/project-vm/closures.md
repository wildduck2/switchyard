---
id: closures
title: "Closures and upvalues"
summary: "Let a function keep using a variable of the function that created it, even after that function has returned, with upvalues that start on the stack and move to the heap."
minutes: 32
objectives:
  - "Explain why a closure cannot simply point at a stack slot, and what an upvalue does instead"
  - "Keep a sorted list of open upvalues and close them when their variables leave the stack"
  - "Share one upvalue between every closure that captures the same variable"
sources:
  - title: "Crafting Interpreters: Closures"
    url: https://craftinginterpreters.com/closures.html
  - title: "Lua 5.4 reference manual: Closures and upvalues"
    url: https://www.lua.org/manual/5.4/manual.html#3.5
  - title: "cppreference: Pointers and the lifetime of objects"
    url: https://en.cppreference.com/w/c/language/lifetime
resources:
  - title: "The Implementation of Lua 5.0"
    url: https://www.lua.org/doc/jucs05.pdf
    kind: article
    note: "Where the open and closed upvalue design came from."
---

Here is a program the machine cannot yet run:

```text
fun makeCounter() {
  var i = 0;
  fun count() { i = i + 1; return i; }
  return count;
}
var a = makeCounter();
var b = makeCounter();
print a();   // 1
print a();   // 2
print b();   // 1
print a();   // 3
```

`count` uses `i`, which is a local of `makeCounter`, so `i` lives in a **stack slot**. But
`makeCounter` has returned by the time `count` runs, and `frame_return` has cut the stack back
past that slot. The variable should still exist, and `a` and `b` should each have their own. A function
that carries variables from its surrounding scope is a **closure**, and the variables it carries are
**upvalues**.

## Why a pointer to the stack is not enough

The obvious design is for the closure to hold a pointer to `i`'s stack slot. While `makeCounter`
runs, that works: the slot is real and both functions see the same variable. The moment
`makeCounter` returns, the slot is reused by the next call and the pointer **dangles**: it points
at memory that now holds something else. C readers know this bug well: it is the one that returns
the address of a local variable.

The fix has two states. An upvalue starts **open**, pointing at the live stack slot. Just before
the slot is about to disappear, the VM **closes** the upvalue: it copies the variable's value
into the upvalue object itself, on the heap, and repoints the upvalue at that copy.

```c
typedef struct ObjUpvalue {
  Obj obj;
  Value *location;   /* the stack slot while open; &closed after */
  Value closed;
  struct ObjUpvalue *next;   /* the VM's list of open upvalues */
} ObjUpvalue;
```

`location` is the trick. Code that reads a captured variable always goes through `*location`.
Open or closed, the code is the same, because only the pointer's target changes:

```text
open                              closed
stack                             stack                heap
+-----+                           +-----+              +-----------+
| ... |                           | ... |              | ObjUpvalue|
|  i  | <-- location              | (i's|              | closed: 1 | <-- location
+-----+                           | gone)|             +-----------+
```

A closure is a function together with its upvalues:

```c
typedef struct {
  Obj obj;
  ObjFunction *function;
  ObjUpvalue **upvalues;   /* an array of pointers */
  int upvalue_count;
} ObjClosure;
```

From this lesson on, **every** function value at run time is a closure, even one that captures
nothing, and a call frame holds an `ObjClosure *` instead of an `ObjFunction *`. The compiler
still emits one `ObjFunction` per declaration, as a constant; the new `OP_CLOSURE` instruction
wraps it in a closure at the moment the declaration is executed.

## Capturing

For each variable a function uses from outside itself, the compiler records an **upvalue
descriptor**: a pair of (is it a local of the immediately enclosing function, which slot or which
upvalue). It writes the pairs as bytes after `OP_CLOSURE`, and `resolve_upvalue` can chain through
several levels of nesting, so an inner-inner function can capture a variable two functions out
by having the middle one capture it too. The disassembler shows the descriptor under the instruction:

```console
$ ./prog --dis c1.ql | sed -n "/== makeCounter/,\$p"
== makeCounter ==
0000    2 OP_CONSTANT         0 '0'
0002    3 OP_CLOSURE          1 <fn count>
0004    |                     local 1
0006    4 OP_GET_LOCAL        2
0008    | OP_RETURN
0009    5 OP_NIL
0010    | OP_RETURN

== count ==
0000    3 OP_GET_UPVALUE      0
0002    | OP_CONSTANT         0 '1'
0004    | OP_ADD
0005    | OP_SET_UPVALUE      0
0007    | OP_POP
0008    | OP_GET_UPVALUE      0
0010    | OP_RETURN
0011    | OP_NIL
0012    | OP_RETURN
```

`count` captures `local 1`: slot 1 of `makeCounter`'s frame, which is `i` (slot 0 is the callee).
Inside `count`, the variable is not `OP_GET_LOCAL` but `OP_GET_UPVALUE 0`, the first slot of
the closure's upvalue array. When the VM runs `OP_CLOSURE`, it builds the closure and fills each
slot of its array: for a local capture, by calling `capture_upvalue` on that stack slot; for a
capture of the enclosing closure's own upvalue, by copying a pointer.

## The open list

The two functions you write are the whole mechanism. `capture_upvalue(local)` returns the upvalue
for a stack slot, creating one only if none exists. That last part matters: two closures that
capture the same variable must get **the same** upvalue, or one's assignment would not be
visible to the other. The VM keeps its open upvalues in a linked list, **sorted by stack address
from the top of the stack down**, which makes both the search and the closing cheap.

```c
ObjUpvalue *capture_upvalue(Value *local) {
  ObjUpvalue *prev = nullptr;
  ObjUpvalue *u = vm.open_upvalues;
  while (u != nullptr && u->location > local) {
    prev = u;
    u = u->next;
  }
  if (u != nullptr && u->location == local) return u;
  ObjUpvalue *created = upvalue_new(local);
  created->next = u;
  if (prev == nullptr) vm.open_upvalues = created;
  else prev->next = created;
  return created;
}
```

It walks down past upvalues for higher slots, returns an existing one for the same slot, or
splices a new one in at that position. `close_upvalues(last)` is called when everything at or above
`last` is leaving the stack: at the end of a block (`OP_CLOSE_UPVALUE` instead of `OP_POP` for a
captured local) and at `OP_RETURN`. Because the list is sorted from the top, closing is a loop
that peels from the front:

```c
void close_upvalues(Value *last) {
  while (vm.open_upvalues != nullptr && vm.open_upvalues->location >= last) {
    ObjUpvalue *u = vm.open_upvalues;
    u->closed = *u->location;
    u->location = &u->closed;
    vm.open_upvalues = u->next;
  }
}
```

The comparison of two `Value *` with `>` and `>=` is valid because both point into the one
`vm.stack` array. Comparing pointers into different arrays would not be.

```console
$ ./prog c1.ql
1
2
1
3
$ ./prog c2.ql
before
after
11
21
deep
3
```

The second program shares one variable between two closures after the function that made them
has returned (`before`, then `after`), updates a captured variable while it is still open (`11`,
`21`), captures through two levels (`deep`) and captures a block-local that has ended (`3`).

```quiz
id: upvalue-share
question: "Two closures capture the same local `v`. Why must `capture_upvalue` return the existing upvalue for `v` the second time, rather than a new one?"
options:
  - text: "So an assignment through one closure is visible through the other: they must share one variable"
    correct: true
    why: "Two upvalues would each close over their own copy of the value, and the closures would drift apart."
  - text: "To save memory, since upvalues are large"
    why: "Saving memory is a side effect. The reason is correctness: a variable is one variable."
  - text: "Because the open list may not contain duplicates, the compiler rejects them"
    why: "The list is the VM's own; nothing rejects duplicates. The code must avoid creating them."
  - text: "Because a new upvalue would be closed at the wrong time"
    why: "Timing is not the issue; two upvalues for one slot would simply hold separate values after closing."
explain: "A captured variable is one variable. Looking up the open list by stack address returns the same upvalue to every closure that captures it, so reads and writes are shared, before and after closing."
```

```quiz
id: upvalue-close
question: "`makeCounter` returns the function `count`, which captured `i` (slot 1 of `makeCounter`'s frame). What happens to the upvalue for `i` as `OP_RETURN` runs?"
options:
  - text: "It is closed: `i`'s value is copied into the upvalue and `location` is pointed at that copy"
    correct: true
    why: "`OP_RETURN` calls `close_upvalues(frame->slots)` before the frame goes away, so the variable survives on the heap."
  - text: "It is freed, because the function that owned `i` has returned"
    why: "Freeing it would break `count`, which the caller is about to use. Closing keeps it alive."
  - text: "It keeps pointing at the stack slot, which the next call overwrites"
    why: "That is the dangling pointer closing exists to prevent."
  - text: "Nothing: `count` has its own copy of `i` since it was created"
    why: "It has no copy until the upvalue closes. Until then every access goes through the stack slot."
explain: "Before the frame is popped, every open upvalue at or above the frame's first slot is closed. The value is moved to the heap, and the closure keeps working."
```

```task
id: write-the-upvalues
title: Write capture and close
goal: |
  In `~/lab/project-vm/vm`, the compiler finds upvalues, `OP_CLOSURE` builds closures, and
  `OP_GET_UPVALUE`, `OP_SET_UPVALUE`, `OP_CLOSE_UPVALUE` and the closing in `OP_RETURN` are wired
  in `run.c`. Every call frame holds an `ObjClosure`. In `upvalue.c` the two constructors are
  written; the two functions that matter are stubs. Write:

  - `capture_upvalue(local)`: return the open upvalue for that stack slot, creating one and
    inserting it into `vm.open_upvalues`, sorted from the highest address to the lowest, if there is
    none;
  - `close_upvalues(last)`: for every open upvalue at or above `last`, copy its variable into its
    `closed` field, point `location` at it, and remove it from the list.
hints:
  - "Walk the list while `u->location > local`, remembering `prev`, so you stop at the first slot at or below `local`."
  - "If `u->location == local`, return `u` instead of creating a new one."
  - "Closing is `u->closed = *u->location; u->location = &u->closed;`, then advance `vm.open_upvalues`."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/closures.sh
  prepare_closures
checks:
  - name: One upvalue per slot, and the list is sorted from the top down
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "vm.h"
      CY_TEST(share_and_order) {
        vm_init();
        Value slots[3] = {NUMBER_VAL(0), NUMBER_VAL(1), NUMBER_VAL(2)};
        ObjUpvalue *a = capture_upvalue(&slots[1]);
        ObjUpvalue *again = capture_upvalue(&slots[1]);
        CY_ASSERT(a == again);
        ObjUpvalue *c = capture_upvalue(&slots[2]);
        ObjUpvalue *z = capture_upvalue(&slots[0]);
        CY_ASSERT(c != a && z != a);
        CY_ASSERT(vm.open_upvalues == c);
        CY_ASSERT(c->next == a);
        CY_ASSERT(a->next == z);
        CY_ASSERT(z->next == nullptr);
        vm_free();
      }
      C
    expect: ok
  - name: Closing moves values to the heap, and only from the given slot up
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "object.h"
      #include "vm.h"
      CY_TEST(close_from) {
        vm_init();
        Value slots[3] = {NUMBER_VAL(10), NUMBER_VAL(11), NUMBER_VAL(12)};
        ObjUpvalue *u0 = capture_upvalue(&slots[0]);
        ObjUpvalue *u1 = capture_upvalue(&slots[1]);
        ObjUpvalue *u2 = capture_upvalue(&slots[2]);
        close_upvalues(&slots[1]);
        slots[1] = NUMBER_VAL(99);
        CY_ASSERT(u1->location == &u1->closed);
        CY_ASSERT(u2->location == &u2->closed);
        CY_ASSERT_EQ(AS_NUMBER(*u1->location), 11);
        CY_ASSERT_EQ(AS_NUMBER(*u2->location), 12);
        CY_ASSERT(u0->location == &slots[0]);
        CY_ASSERT(vm.open_upvalues == u0);
        close_upvalues(&slots[0]);
        CY_ASSERT(vm.open_upvalues == nullptr);
        vm_free();
      }
      C
    expect: ok
  - name: A counter keeps its own variable after the function returns
    run: |
      printf 'fun makeCounter() {\n  var i = 0;\n  fun count() { i = i + 1; return i; }\n  return count;\n}\nvar a = makeCounter();\nvar b = makeCounter();\nprint a();\nprint a();\nprint b();\nprint a();\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      1
      2
      1
      3
  - name: Closures share a variable, capture through levels, and capture block locals
    run: |
      printf 'var get;\nvar set;\nfun make() {\n  var v = "before";\n  fun g() { return v; }\n  fun s(x) { v = x; }\n  get = g;\n  set = s;\n}\nmake();\nprint get();\nset("after");\nprint get();\nfun outer() { var x = 1; fun mod() { x = x + 10; } mod(); print x; mod(); print x; }\nouter();\nfun a() { var x = "deep"; fun b() { fun c() { return x; } return c; } return b(); }\nprint a()();\nvar f;\n{ var q = 3; fun g() { return q; } f = g; }\nprint f();\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      before
      after
      11
      21
      deep
      3
solution: |
  @include shared/closures-solve.sh
  solve_closures
  cd /home/learner/lab/project-vm/vm && printf 'fun mk() { var n = 5; fun f() { return n; } return f; }\nprint mk()();\n' | cy-run .
```

````mistakes
`OP_CLOSURE` must fill every slot of the new closure's upvalue array. `closure_new` sets them all
to `nullptr` first, so a loop that forgets to fill them leaves null pointers that the first
`OP_GET_UPVALUE` dereferences. UBSan and AddressSanitizer both report it:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o bad
$ ./bad c1.ql 2>&1 | head -4
run.c:92:50: runtime error: member access within null pointer of type 'struct ObjUpvalue'
AddressSanitizer:DEADLYSIGNAL
=================================================================
==119917==ERROR: AddressSanitizer: SEGV on unknown address 0x000000000010 (pc 0x55c7eea8c2b8 bp 0x7ffc5775dbc0 sp 0x7ffc5775da00 T0)
```

The first line is the useful one: it says a member access on a null `ObjUpvalue`, which is
`->location` on an empty slot. The address `0x10` is the offset of that member inside the
struct, added to a null base: a small address near zero in a fault report means a null
pointer plus a field offset. `closure_new` initialising the array to `nullptr` is what turned a
random crash into this readable one.
````
