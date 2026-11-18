---
id: gdb-basics
title: GDB
summary: "Run a program under GDB, stop it on a breakpoint, walk the call stack, and read and print variables and expressions, so a wrong answer or a crash shows you exactly where it went wrong."
minutes: 16
objectives:
  - Launch a program under GDB and read the backtrace at a crash
  - Set a breakpoint, step over and into lines, and let a function finish
  - Inspect frames, arguments and locals, and print any expression
sources:
  - title: "Debugging with GDB"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/
  - title: "GCC: Options for Debugging Your Program"
    url: https://gcc.gnu.org/onlinedocs/gcc/Debugging-Options.html
  - title: "Effective C, 2nd edition: Debugging, Testing, and Analysis"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "GDB: Running programs under GDB"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/Running.html
    kind: reference
    note: The run, start and set args commands, and how GDB launches your program.
---

When a C program gives the wrong number or crashes, you have two choices. You can
scatter `printf` through it and rebuild, guessing where to look, or you can stop the
program at any line and ask it what it holds. A **debugger** does the second: it runs
your program under its control, freezes it on demand, and lets you read every variable
and walk the chain of calls that led there. This course's debugger is **GDB**, the GNU
Debugger. This lesson is the core loop you will use in every one after it: launch, stop,
look.

## Build with symbols, then launch

GDB needs a map from machine addresses back to your source: variable names, line
numbers, types. The compiler writes that map only when you ask, with `-g`. Always build
the program you intend to debug with `-g`:

```console
$ gcc -std=c23 -g -Wall -Wextra main.c -o prog
```

In this sandbox GDB can only debug a program it starts itself, called the **launch
model**: `gdb ./prog` loads the program, and `run` starts it. (Attaching to a program
that is already running is turned off here, a security setting the lessons never need.)
The quickest way to see GDB earn its place is on a crash. Here a packet pointer was
never allocated:

```c
#include <stdio.h>
#include <string.h>

struct packet { unsigned char ttl; char label[8]; };

int main(void) {
    struct packet *p = NULL;        /* forgot to allocate */
    strcpy(p->label, "PING");       /* writes through a null pointer */
    printf("%u\n", p->ttl);
    return 0;
}
```

Run it under GDB in batch mode, which types a list of commands and exits. `run` starts
it and `bt` (backtrace) prints the call stack at the moment it stopped:

```console
$ gcc -std=c23 -g -Wall -Wextra main.c -o prog
$ gdb -batch -ex run -ex bt --args ./prog
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Program received signal SIGSEGV, Segmentation fault.
main () at main.c:7
7	    strcpy(p->label, "PING");       /* writes through a null pointer */
#0  main () at main.c:7
```

Bare `./prog` prints nothing and exits with a signal. Under GDB you get the exact line,
`main.c:7`, and the stack. That is the whole pitch: the program stops where it broke and
tells you where that is.

## Breakpoints, and reading the stack

A crash is the easy case, because the program stops on its own. More often the program
runs to the end and prints a wrong answer. Then you set a **breakpoint**, a line GDB
stops at before running it, and look around. This program means to total four packet
sizes but comes out short:

```c
#include <stdio.h>

/* Total of the packet sizes in a batch. */
static long sum_sizes(const int *sizes, int n) {
    long total = 0;
    for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */
        total += sizes[i];
    return total;
}

int main(void) {
    int sizes[4] = { 64, 128, 256, 512 };
    printf("total = %ld\n", sum_sizes(sizes, 4));
    return 0;
}
```

```console
$ ./prog
total = 896
```

The four sizes add up to 960, not 896. Stop at `sum_sizes`, then ask what it was called
with. `break sum_sizes` sets the breakpoint, `info args` prints the arguments, and `bt`
shows who called whom:

```console
$ gdb -batch -ex "break sum_sizes" -ex run -ex "info args" -ex "bt" ./prog
Breakpoint 1 at 0x1178: file main.c, line 5.

Breakpoint 1, sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
5	    long total = 0;
sizes = 0x7fffffffeba0
n = 4
#0  sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
#1  0x00005555555551ff in main () at main.c:13
```

`n` is 4, as expected. The backtrace reads top to bottom as newest to oldest: frame `#0`
is `sum_sizes`, where we stopped, and frame `#1` is `main`, which called it at line 13.
Each **frame** is one function's live call, with its own arguments and locals. The
addresses (`0x7fffffffeba0`) are real but differ every run, so never read meaning into a
particular one.

## Stepping and printing

The arguments are fine, so the bug is inside the loop. Step through it. `next` runs one
source line and stops at the next (stepping *over* any call); `step` does the same but
steps *into* a call. `print` (or `p`) evaluates any C expression in the current frame:

```console
$ gdb -batch -ex "break sum_sizes" -ex "run" -ex "next" -ex "next" \
      -ex "print i" -ex "print total" -ex "print sizes[0]" ./prog
Breakpoint 1, sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
5	    long total = 0;
6	    for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */
7	        total += sizes[i];
$1 = 1
$2 = 0
$3 = 64
```

Two `next`s land inside the loop body. `print i` says `1`: the loop started at index 1,
not 0, so `sizes[0]`, which `print sizes[0]` shows is 64, is never added. That is the
bug, and 960 minus 64 is 896. `print` takes whole expressions, not just names: `print
sizes[0] + sizes[1]`, `print n * 2`, `print p->label`. Each result is saved as `$1`,
`$2` and so on, which you can reuse in later expressions.

One more motion closes the loop. `finish` runs until the current function returns and
prints what it returned, so you can check a helper's result without stepping through it:

```console
$ gdb -batch -ex "break sum_sizes" -ex run -ex finish ./prog
Breakpoint 1, sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
5	    long total = 0;
Run till exit from #0  sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
main () at main.c:13
13	    printf("total = %ld\n", sum_sizes(sizes, 4));
Value returned is $1 = 896
```

In a real session you type these at GDB's `(gdb)` prompt one at a time and look between
each; `-batch -ex` just scripts the same commands so this page can show you the output.

## Check yourself

```quiz
id: why-dash-g
question: Why build with `-g` before debugging?
options:
  - text: It records the names, line numbers and types GDB needs to map addresses back to your source.
    correct: true
    why: Without it GDB can still stop and run, but it shows raw addresses instead of lines and variables.
  - text: It turns off optimization so the program is slower but correct.
    why: "`-g` adds debug info; it does not change optimization, which is `-O`."
  - text: It is required for the program to run at all.
    why: The program runs fine without it; only the debugger's view suffers.
  - text: It makes GDB attach to the running process.
    why: Attaching is a separate action, and it is disabled in this sandbox anyway.
explain: "`-g` writes the debug map (names, lines, types). Without it a backtrace shows bare addresses and `print` has no variables to name."
```

```quiz
id: trace-backtrace
question: "A backtrace shows `#0 parse (…) at main.c:12` then `#1 … in load () at main.c:30` then `#2 … in main () at main.c:44`. Where is the program stopped, and who called the stopped function?"
options:
  - text: "Stopped in `parse` at line 12; `load` (at line 30) called it."
    correct: true
    why: Frame 0 is the newest, innermost call; frame 1 is its caller.
  - text: "Stopped in `main` at line 44; it called `parse` directly."
    why: "`main` is the oldest frame, `#2`; it called `load`, not `parse`."
  - text: "Stopped in `load`; `parse` called it."
    why: "`parse` is frame 0, the innermost; `load` is its caller, not the reverse."
  - text: The order is unknowable from a backtrace.
    why: A backtrace is ordered newest (#0) to oldest; the chain is exactly readable.
explain: "Frame `#0` is where execution stopped, and each higher number is the caller of the one below. So `parse` is current and `load` called it."
```

```quiz
id: next-vs-step
question: Execution is stopped on a line that calls `checksum(buf, n)`. You type `next`. What happens?
options:
  - text: "`checksum` runs to completion and GDB stops on the following line in the current function."
    correct: true
    why: "`next` steps over a call, running it without descending into it."
  - text: GDB stops on the first line inside `checksum`.
    why: "That is `step`, which descends into the call; `next` steps over it."
  - text: The whole program runs to the end.
    why: "That is `continue`; `next` advances exactly one source line."
  - text: GDB prints `checksum`'s return value and stops.
    why: "That is roughly `finish` from inside the call; `next` just moves one line on."
explain: "`next` runs the current line, including any calls it makes, and stops at the next line in this function. `step` instead enters a called function."
```

## Build it yourself

```task
id: find-the-short-total
title: Find the missing byte with GDB
goal: |
  `~/lab/debugging/sizes` has the `sum_sizes` program above. It should print

  ```
  total = 960
  ```

  but prints `total = 896`. Open it under GDB, stop in `sum_sizes`, and print `i` on the
  first pass of the loop to see where it starts. Then fix the loop so it adds every
  element, and the program prints `total = 960`.
hints:
  - "`gdb -batch -ex 'break sum_sizes' -ex run -ex next -ex next -ex 'print i' ./prog` shows the first index used."
  - "An array of `n` elements is indexed `0` to `n - 1`; the loop must start at `0`."
folder: /home/learner/lab/debugging/sizes
setup: |
  mkdir -p /home/learner/lab/debugging/sizes
  [ -f /home/learner/lab/debugging/sizes/main.c ] && exit 0
  cat > /home/learner/lab/debugging/sizes/main.c <<'C'
  #include <stdio.h>

  /* Total of the packet sizes in a batch. */
  static long sum_sizes(const int *sizes, int n) {
      long total = 0;
      for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */
          total += sizes[i];
      return total;
  }

  int main(void) {
      int sizes[4] = { 64, 128, 256, 512 };
      printf("total = %ld\n", sum_sizes(sizes, 4));
      return 0;
  }
  C
checks:
  - name: the program totals every element
    run: cy-run /home/learner/lab/debugging/sizes
    expect: "total = 960"
  - name: the loop starts at the first element
    run: grep -qE 'i *= *0' /home/learner/lab/debugging/sizes/main.c
solution: |
  cd /home/learner/lab/debugging/sizes
  cat > main.c <<'C'
  #include <stdio.h>

  /* Total of the packet sizes in a batch. */
  static long sum_sizes(const int *sizes, int n) {
      long total = 0;
      for (int i = 0; i < n; i++)
          total += sizes[i];
      return total;
  }

  int main(void) {
      int sizes[4] = { 64, 128, 256, 512 };
      printf("total = %ld\n", sum_sizes(sizes, 4));
      return 0;
  }
  C
  gcc -std=c23 -g -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Forgetting `-g` is the first thing that bites. GDB still runs the program and stops, but
a backtrace has no line numbers, no arguments and no locals, only bare names and
addresses:

```console
$ gcc -std=c23 main.c -o prog        # no -g
$ gdb -batch -ex "break sum_sizes" -ex run -ex bt ./prog
Breakpoint 1 at 0x1171

Breakpoint 1, 0x0000555555555171 in sum_sizes ()
#0  0x0000555555555171 in sum_sizes ()
#1  0x00005555555551ff in main ()
```

The second trap is asking for a name GDB cannot see, either misspelled or out of the
current frame's scope:

```console
(gdb) print nosuchvar
No symbol "nosuchvar" in current context.
```

"In current context" is the clue: a local only exists while its function is on the
stack, so `print` a variable from `main` while stopped in a helper and GDB says this.
Select the frame that has it first, with `frame 1`, then print.
````
