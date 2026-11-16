---
id: storage-durations
title: Storage durations
summary: Tell C's four storage durations apart by where a value lives and how long, and use static and thread storage where an automatic variable would be gone too soon.
minutes: 15
objectives:
  - Name the four storage durations and say what decides each one
  - Keep a value alive across calls with a static local, and know it is one object
  - Place the heap (allocated storage) and thread storage in the same picture
sources:
  - title: "cppreference: Storage duration and linkage"
    url: https://en.cppreference.com/w/c/language/storage_duration
  - title: "Modern C, 3rd edition: Storage"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "C23 working draft N3220 (6.2.4, storage durations)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Beej's Guide to C: Variable Lifetime"
    url: https://beej.us/guide/bgc/html/split/scope.html
    kind: guide
    note: A second pass over scope and lifetime with small examples.
---

In the languages you came from, an object lives as long as something refers to it, and a
garbage collector decides when it is gone. C has no collector. Instead every object has a
fixed **storage duration**: a rule, decided when you write the declaration, that says when
the object is created and when it is destroyed. Get the duration wrong and you keep a
pointer to something the machine has already reused. This lesson names the four durations
and shows where each one's bytes live, because that picture is what the rest of the module
builds on.

## The four durations

C gives an object one of four storage durations.

- **Automatic**: a local variable inside a function. It is created when control reaches
  its block and destroyed when the block ends. Most variables you write are these.
- **Static**: declared with `static`, or at file scope. One copy exists for the whole run
  of the program, created before `main` starts and destroyed when the program exits.
- **Thread**: declared `thread_local`. One copy per thread, alive as long as that thread.
- **Allocated**: memory you ask for by hand with `malloc` and release with `free`. It
  lives from the call that hands it to you until you free it, and nothing else ends it.

The durations map onto different regions of a process's memory. Automatic objects live on
the **stack**, which grows and shrinks as calls come and go. Static and thread objects live
in fixed areas set up at load time. Allocated objects live on the **heap**, a region the
allocator carves up on request.

```text
high addresses
  +-----------------------------+
  |   stack                     |  automatic: locals, one frame per live call
  |     | grows down            |
  |     v                       |
  |            ...              |
  |     ^                       |
  |     | grows up              |
  |   heap                      |  allocated: malloc/free hand out blocks here
  +-----------------------------+
  |   static / thread data      |  static + thread_local objects, fixed for the run
  +-----------------------------+
  |   program code              |
  +-----------------------------+
low addresses
```

The next three lessons are about the two ends that move: the stack frame (automatic) and
the heap (allocated). This one settles the two that stay put.

## Static keeps one value across calls

An automatic local starts fresh every call. A `static` local is created once and keeps its
value between calls, because there is only one of it for the whole program. Here a counter
of packets seen is `static`, and a file-scope total is static too; the ordinary `local` is
automatic, so it resets each time.

```c
#include <stdio.h>

static int total_packets = 0;   // static storage: one copy, whole run

static int seen(void) {
    static int calls = 0;       // static: survives between calls
    int local = 0;              // automatic: fresh each call
    calls++;
    local++;
    total_packets++;
    return calls * 100 + local;
}

int main(void) {
    printf("%d\n", seen());
    printf("%d\n", seen());
    printf("%d\n", seen());
    printf("total=%d\n", total_packets);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
101
201
301
total=3
```

Read the output through the durations. `calls` climbs 1, 2, 3 because it is one static
object the three calls share. `local` is 1 every time, so the units digit never moves: a
new automatic object is born and dies with each call. `total_packets` reaches 3 for the
same reason `calls` does, from a different scope. The word `static` on a local does not
mean "constant"; it means "one object, static duration", and you may still write to it.

A static object you do not initialize starts at zero (`calls` would be 0 even without the
`= 0`), which is unlike an automatic object, as the mistakes block below shows.

## Thread and allocated, in one line each

`thread_local` gives each thread its own copy of an object, which is how a per-thread error
code or scratch buffer avoids a lock. You will not start threads until a later module, but
the duration belongs in this list:

```c
static thread_local int last_errno = 0;   // one per thread, not shared
```

Allocated storage is the subject of this whole module from the next lesson on. Its one
distinguishing fact fits here: unlike the other three, nothing in the language ends it. An
automatic object ends at its block, a static object at exit, a thread object with its
thread; an allocated object ends only when your code calls `free`, and if you forget, it
lives until the process dies. That asymmetry is why the heap needs the care the sanitizers
later help you keep.

## Check yourself

```quiz
id: which-duration
question: A local variable declared `int n;` inside a function, with no `static`, has which storage duration?
options:
  - text: "Automatic: created when the block is entered, destroyed when it ends."
    correct: true
    why: An ordinary local is automatic; it lives on the stack for the duration of its block.
  - text: "Static: one copy for the whole program."
    why: That needs the `static` keyword; without it the object is recreated each call.
  - text: "Allocated: it lives until you free it."
    why: Allocated storage comes from malloc, not from an ordinary declaration.
  - text: "Thread: one copy per thread."
    why: That needs `thread_local`; a plain local is automatic.
explain: With no storage-class keyword, a block-scope variable has automatic duration and is gone when its block ends.
```

```quiz
id: trace-static-local
question: "`static int f(void){ static int c = 0; c++; return c; } ` called three times prints `f()` each time. What are the three values?"
options:
  - text: "1, 2, 3"
    correct: true
    why: "`c` is one static object shared by every call, so it keeps climbing."
  - text: "1, 1, 1"
    why: A static local is not recreated each call; only an automatic one would reset.
  - text: "0, 1, 2"
    why: "`c++` increments before `return`, so the first call already returns 1."
  - text: "It is undefined, because `c` is read before being set."
    why: A static object is zero-initialized before the program starts, so the first read is defined.
explain: "A `static` local is created once and survives between calls; `c` becomes 1, 2, then 3."
```

```quiz
id: static-vs-auto-init
question: What is the initial value of an uninitialized `static int s;` versus an uninitialized automatic `int a;`?
options:
  - text: "`s` is 0; `a` is indeterminate (reading it is undefined)."
    correct: true
    why: Static objects are zero-initialized at startup; automatic objects are not initialized at all.
  - text: Both are 0.
    why: Only static (and thread) objects get zero-initialized; an automatic object holds whatever was there.
  - text: Both are indeterminate.
    why: A static object always starts at zero, even without an initializer.
  - text: "`s` is indeterminate; `a` is 0."
    why: "It is the other way round: static is zeroed, automatic is not."
explain: Static and thread objects start zeroed; an automatic object's initial value is indeterminate, so read it only after you set it.
```

## Build it yourself

```task
id: request-counter
title: Count across calls with static
goal: |
  In `~/lab/memory-and-lifetimes/counter`, `main.c` calls `next_id()` three times to
  stamp three requests, but every request comes out `1`: the counter is an automatic
  local that resets each call. Give the counter `static` storage so the calls share one
  object, and the program prints exactly:

  ```
  id 1
  id 2
  id 3
  ```
hints:
  - "An automatic local is recreated on every call; a `static` local is created once and kept."
  - "`static int count = 0;` inside `next_id` makes it one object for the whole run."
folder: /home/learner/lab/memory-and-lifetimes/counter
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/counter
  [ -f /home/learner/lab/memory-and-lifetimes/counter/main.c ] && exit 0
  cat > /home/learner/lab/memory-and-lifetimes/counter/main.c <<'C'
  #include <stdio.h>

  static int next_id(void) {
      int count = 0;     /* automatic: resets every call */
      count++;
      return count;
  }

  int main(void) {
      printf("id %d\n", next_id());
      printf("id %d\n", next_id());
      printf("id %d\n", next_id());
      return 0;
  }
  C
checks:
  - name: the counter climbs across calls
    run: cy-run /home/learner/lab/memory-and-lifetimes/counter
    expect: |-
      id 1
      id 2
      id 3
  - name: the counter has static storage
    run: grep -qE 'static[[:space:]]+int[[:space:]]+count' /home/learner/lab/memory-and-lifetimes/counter/main.c
solution: |
  cd /home/learner/lab/memory-and-lifetimes/counter
  cat > main.c <<'C'
  #include <stdio.h>

  static int next_id(void) {
      static int count = 0;   /* static: one object, survives between calls */
      count++;
      return count;
  }

  int main(void) {
      printf("id %d\n", next_id());
      printf("id %d\n", next_id());
      printf("id %d\n", next_id());
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The trap with automatic storage is reading a local before you set it. A static object is
zeroed for you; an automatic one is not, and holds whatever bytes were on the stack.

```console
$ gcc -std=c23 -Wall -Wextra -O1 main.c -o prog
main.c: In function 'main':
main.c:4:5: warning: 'retries' is used uninitialized [-Wuninitialized]
    4 |     printf("%d\n", retries);  // reads an indeterminate value
      |     ^~~~~~~~~~~~~~~~~~~~~~~
main.c:3:9: note: 'retries' was declared here
    3 |     int retries;              // automatic, not initialized
      |         ^~~~~~~
```

`-Wuninitialized` (on with `-Wall` once the optimizer can trace the value, hence the
`-O1`) caught that `retries` is read before any assignment. The value it prints is
whatever was in that stack slot, so the program's output is not reproducible. The fix is to
initialize at the declaration, `int retries = 0;`. A static object would not warn here,
because static duration carries a guaranteed zero start.
````
