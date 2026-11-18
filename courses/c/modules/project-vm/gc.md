---
id: gc
title: "A mark-and-sweep GC"
summary: "Reclaim objects the program can no longer reach: mark from the roots, trace with a gray stack, drop dead interned strings, and sweep the rest."
minutes: 32
objectives:
  - "Explain reachability and name the VM's roots"
  - "Implement mark, trace and sweep over the intrusive list of objects"
  - "Find a missing root with a stress mode and a sanitizer"
sources:
  - title: "Crafting Interpreters: Garbage Collection"
    url: https://craftinginterpreters.com/garbage-collection.html
  - title: "Wikipedia: Tracing garbage collection"
    url: https://en.wikipedia.org/wiki/Tracing_garbage_collection
  - title: "valgrind Memcheck manual"
    url: https://valgrind.org/docs/manual/mc-manual.html
resources:
  - title: "The Garbage Collection Handbook"
    url: https://gchandbook.org/
    kind: book
    note: "The standard reference for everything this lesson skims: generations, incremental, concurrent."
---

The machine allocates heap objects constantly: every string concatenation, every function call that
creates a closure. Until now it freed all of them at the very end, in `vm_free`. A program
that runs for a long time needs the memory back **while it runs**, and the program never says "I
am done with this string". The VM has to work that out itself. That is **garbage collection**, and
the simplest correct way to do it is **mark and sweep**.

## Reachability

An object is **garbage** if the program can never use it again. The collector cannot see the future,
so it uses a safe stand-in: an object is **live** if it is **reachable**, meaning you can get to it
starting from a **root** by following references. Everything unreachable is garbage. A root is a
reference the VM itself holds:

- every value on the **stack** (locals, temporaries, arguments);
- every **global variable**;
- the **closure of every call frame** (the code that is running);
- every **open upvalue**;
- the functions the **compiler** is currently building, because compilation allocates too.

From those, the references fan out: a closure refers to its function and its upvalues, a function
to its name and the objects in its constant pool, an upvalue to its closed value. Strings and
natives refer to nothing.

```text
roots:  stack ─────────┐
        globals ───────┤
        frames ────────┼──►  closure ──► function ──► constants: "hi"
        open upvalues ─┤              └─► upvalue ──► closed value
        compiler ──────┘
        not reachable: the strings the loop built and dropped  ──►  swept
```

## Three colors, one pass

Marking uses a convention from the literature: every object is **white** (not yet reached),
**gray** (reached, but its own references not yet followed) or **black** (reached, and everything it
points at is gray or black). The collector starts all white, marks the roots gray, and repeatedly
takes a gray object and **blackens** it: marks everything it points at gray, then calls it black.
When no gray objects remain, white means unreachable. The header's `is_marked` flag is "not white"; the
**gray stack** is a separate worklist of objects waiting to be blackened.

```c
void gc_mark_object(Obj *o) {
  if (o == nullptr || o->is_marked) return;
  o->is_marked = true;
  if (vm.gray_capacity < vm.gray_count + 1) {
    vm.gray_capacity = GROW_CAPACITY(vm.gray_capacity);
    /* plain realloc: the worklist must never trigger a collection itself */
    vm.gray_stack = (Obj **)realloc(vm.gray_stack, sizeof(Obj *) * vm.gray_capacity);
    if (vm.gray_stack == nullptr) exit(1);
  }
  vm.gray_stack[vm.gray_count++] = o;
}
```

The check `o->is_marked` is what stops cycles: an object already marked is not pushed again. The
worklist uses plain `realloc`, not `reallocate`, because `reallocate` can start a collection, and
a collection that grows its own worklist would start another collection in the middle of itself.
Using an explicit gray stack instead of recursion also means a long linked chain of objects cannot
overflow the C stack.

```c
static void blacken(Obj *o) {
  switch (o->type) {
  case OBJ_UPVALUE: gc_mark_value(((ObjUpvalue *)o)->closed); break;
  case OBJ_FUNCTION: {
    ObjFunction *f = (ObjFunction *)o;
    gc_mark_object((Obj *)f->name);
    mark_array(&f->chunk.constants);
    break;
  }
  case OBJ_CLOSURE: {
    ObjClosure *c = (ObjClosure *)o;
    gc_mark_object((Obj *)c->function);
    for (int i = 0; i < c->upvalue_count; i++) gc_mark_object((Obj *)c->upvalues[i]);
    break;
  }
  case OBJ_NATIVE:
  case OBJ_STRING: break;
  }
}
```

## Sweeping, and the weak string table

After marking, every unmarked object is on the VM's list of all objects, which `allocate_object`
has been building since lesson 5. **Sweeping** walks that list. A marked object is kept and its mark
cleared for next time; an unmarked one is unlinked and freed with `object_free`:

```c
static void sweep(void) {
  Obj *prev = nullptr;
  Obj *o = vm.objects;
  while (o != nullptr) {
    if (o->is_marked) {
      o->is_marked = false;
      prev = o;
      o = o->next;
    } else {
      Obj *dead = o;
      o = o->next;
      if (prev != nullptr) prev->next = o;
      else vm.objects = o;
      object_free(dead);
    }
  }
}
```

There is one special case. The **string intern table** from lesson 6 refers to every string ever
made. If it counted as a root, no string would ever be freed. If it did not count and nothing cleaned
it, it would keep a pointer to a freed string, and the next `string_copy` of that text would
find the dangling pointer and return it. So the table is a **weak reference**: it is not a
root, and **after marking and before sweeping** the collector walks it and deletes every entry
whose string is still white (`table_remove_white`, already written). Reversing that order, or skipping
it, is the bug the sanitizer finds at the end of this lesson.

`collect_garbage` is the sequence: mark the roots, trace until the gray stack is empty, drop
the dead interned strings, sweep, and set the next threshold. The collector is triggered from
`reallocate`, which now counts bytes: when `bytes_allocated` passes `next_gc`, the next allocation
collects first. After a collection the threshold becomes **twice what survived**, so the cost of
collecting stays proportional to the live data.

```c
void collect_garbage(void) {
  mark_roots();
  trace_references();
  table_remove_white(&vm.strings);
  sweep();
  vm.next_gc = vm.bytes_allocated * GC_HEAP_GROW_FACTOR;
  vm.collections++;
}
```

## The rule that causes the bugs

The collector can run at **any allocation**. An object that exists only in a C local variable is
invisible to it, so if the code then allocates something else, the first object is swept out from under
it. The VM handles this with one habit: **push the object on the stack while you allocate again**.
`string_copy` pushes the new string while the intern table might grow; `chunk_add_constant` pushes the
constant while the array might grow; `define_native` pushes the name and the native while it fills the
globals table. Those are already written. Every time you add an allocation, ask: which objects
am I holding only in locals?

The VM has a **stress mode** that finds these: `--gc-stress` collects on *every* allocation, so an
unprotected object dies the first time anything allocates after it. Run the same program normally,
then in stress mode under a sanitizer or valgrind, and compare:

```console
$ ./prog ../gc2.ql
true
true
$ ./prog --gc-stress ../tour.ql
55
1
2
runtime
$ valgrind -q --leak-check=full ./prog --gc-stress ../tour.ql >/dev/null; echo "valgrind exit $?"
valgrind exit 0
```

`gc2.ql` builds 3000 strings of growing length, around nine megabytes in total; `collections()`
and `heap()` are natives that report how many collections ran and how many bytes are live. With
the collector, the program reports that collections happened and the heap stayed under a megabyte.

```quiz
id: gc-roots
question: "A closure's only reference is a value held in a C local variable inside `run`, which is between two calls that allocate. Why is that a bug?"
options:
  - text: "The collector scans only the stack, globals, frames, open upvalues and compiler state, so an object held only in a C local looks unreachable and is freed"
    correct: true
    why: "The roots are what the VM tells the collector about. A pointer in a C local is not among them."
  - text: "C locals are cleared when a function calls another function"
    why: "They are not cleared; the problem is that the collector never looks at them."
  - text: "The collector only frees objects larger than a threshold"
    why: "It frees every unmarked object regardless of size."
  - text: "Closures can never be freed once created"
    why: "They can and are, when unreachable; this one is wrongly considered unreachable."
explain: "Reachability starts from specific roots. The fix is to keep the object reachable, usually by pushing it on the VM stack while the next allocation happens, then popping it."
```

```quiz
id: gc-weak
question: "Why does `collect_garbage` call `table_remove_white(&vm.strings)` before `sweep`?"
options:
  - text: "The intern table is not a root, so it may hold unmarked strings; removing them first avoids leaving dangling pointers to strings the sweep is about to free"
    correct: true
    why: "After sweep those keys would be freed memory, and a later lookup would find them."
  - text: "To mark every string so none is freed"
    why: "That would make the table a root and nothing interned would ever be collected."
  - text: "To make the table smaller so the sweep is faster"
    why: "A side effect. The reason is correctness: no entry may point at a freed string."
  - text: "Because `sweep` calls `table_free`"
    why: "`sweep` frees objects through `object_free` and does not touch the tables."
explain: "A weak table must drop its dead entries after marking and before the objects are freed. Otherwise it holds dangling pointers."
```

```task
id: write-the-gc
title: Write the collector
goal: |
  In `~/lab/project-vm/vm`, `reallocate` counts bytes and triggers a collection, the table has
  `table_mark` and `table_remove_white`, and the compiler exposes `compiler_mark_roots`. `gc.c` is a
  stub whose `collect_garbage` does nothing. Write:

  - `gc_mark_object` and `gc_mark_value`: set `is_marked`, and push the object on `vm.gray_stack`
    (grown with plain `realloc`) unless it was already marked;
  - `blacken` for every object type, a root pass over the stack, the frames' closures, the open
    upvalues, `vm.globals` and the compiler, and a loop that drains the gray stack;
  - a sweep of `vm.objects` that unlinks and frees unmarked objects and clears the marks of the rest;
  - `collect_garbage`: roots, trace, `table_remove_white(&vm.strings)`, sweep, then
    `vm.next_gc = vm.bytes_allocated * 2` and `vm.collections++`.
hints:
  - "Mark a closure's function and each of its upvalues; mark a function's name and its constants."
  - "The roots are `vm.stack` up to `vm.stack_top`, `vm.frames[i].closure`, the `vm.open_upvalues` list, `table_mark(&vm.globals)` and `compiler_mark_roots()`."
  - "In the sweep, keep a `prev` pointer so you can unlink a dead object from the middle of the list."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/gc.sh
  prepare_gc
checks:
  - name: Unreachable objects are freed, reachable ones kept, and the intern table stays honest
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "memory.h"
      #include "object.h"
      #include "vm.h"
      static int count_objects(void) {
        int n = 0;
        for (Obj *o = vm.objects; o != nullptr; o = o->next) n++;
        return n;
      }
      CY_TEST(collect) {
        vm_init();
        int base = count_objects();
        ObjString *keep = string_copy("keep", 4);
        push(OBJ_VAL(keep));
        string_copy("junk1", 5);
        string_copy("junk2", 5);
        CY_ASSERT_EQ(count_objects(), base + 3);
        size_t before = vm.bytes_allocated;
        collect_garbage();
        CY_ASSERT_EQ(count_objects(), base + 1);
        CY_ASSERT(vm.bytes_allocated < before);
        CY_ASSERT_STR(keep->chars, "keep");
        CY_ASSERT(string_copy("keep", 4) == keep);
        string_copy("junk1", 5);
        CY_ASSERT_EQ(count_objects(), base + 2);
        pop();
        vm_free();
      }
      C
    expect: ok
  - name: A program that churns out garbage stays small and collects
    run: |
      printf 'var s = "";\nvar i = 0;\nwhile (i < 3000) {\n  s = s + "ab";\n  i = i + 1;\n}\nprint collections() > 0;\nprint heap() < 1000000;\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      true
      true
  - name: Collecting on every allocation changes nothing the program can see
    run: |
      D=/home/learner/lab/project-vm/vm
      cy-build "$D" >/dev/null
      printf 'fun fib(n) { if (n < 2) return n; return fib(n - 1) + fib(n - 2); }\nprint fib(10);\nfun counter() { var n = 0; fun next() { n = n + 1; return n; } return next; }\nvar a = counter();\nprint a();\nprint a();\nvar s = "run" + "time";\nprint s;\nprint s == "run" + "time";\nprint collections() > 0;\n' | "$D/prog" --gc-stress
    expect: |
      55
      1
      2
      runtime
      true
      true
  - name: Under valgrind in stress mode there is no invalid access and no leak
    run: |
      D=/home/learner/lab/project-vm/vm
      printf 'fun counter() { var n = 0; fun next() { n = n + 1; return n; } return next; }\nvar a = counter();\nprint a();\nvar s = "x" + "y";\nprint s + "z";\nprint collections() > 0;\n' > /tmp/gcvm.ql
      cy-mem "$D" --gc-stress /tmp/gcvm.ql
      "$D/prog" --gc-stress /tmp/gcvm.ql
      rm -f /tmp/gcvm.ql
    expect: |
      ok
      1
      xyz
      true
solution: |
  @include shared/gc-solve.sh
  solve_gc
  cd /home/learner/lab/project-vm/vm && printf 'var s = "";\nvar i = 0;\nwhile (i < 500) { s = s + "ab"; i = i + 1; }\nprint collections() > 0;\n' | cy-run .
```

````mistakes
A root the collector does not know about is a bug that stays invisible until something
allocates at the wrong moment, which is why `--gc-stress` exists. Here `mark_roots` forgot
`table_mark(&vm.globals)`. In normal mode the program may never trigger a collection and look
fine. In stress mode, under AddressSanitizer, the globals' name strings are swept while still in use:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o bad
$ ./bad --gc-stress tour.ql 2>&1 | head -6
=================================================================
==120703==ERROR: AddressSanitizer: heap-use-after-free on address 0x7b5b915e0054 at pc 0x55940045fdb3 bp 0x7ffdb4ba6d10 sp 0x7ffdb4ba6d00
READ of size 4 at 0x7b5b915e0054 thread T0
    #0 0x55940045fdb2 in find_entry /home/learner/cap/m9b/table.c:20
    #1 0x55940046043b in adjust_capacity /home/learner/cap/m9b/table.c:44
    #2 0x559400460e69 in table_set /home/learner/cap/m9b/table.c:63
```

`heap-use-after-free` means the table read a string key that the sweep had already freed.
The top frames are where the dead pointer was used, not where the mistake is: the mistake
is in `gc.c`, one root short. ASan also prints where the object was freed and where it was
allocated further down the report; read those two stacks to see which sweep killed it.
Treat any use-after-free under `--gc-stress` as a missing root until proven otherwise.
````
