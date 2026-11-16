---
id: lldb
title: LLDB
summary: "Do the same debugging work in LLDB, the LLVM project's debugger: launch, break, step, inspect frames and variables, and watch a value, with a table mapping every command back to GDB's."
minutes: 13
objectives:
  - Launch a program under LLDB and read the stop and backtrace at a crash
  - Break, step, inspect frames and variables, and print expressions in LLDB
  - Map each LLDB command to its GDB equivalent
sources:
  - title: "LLDB: GDB to LLDB command map"
    url: https://lldb.llvm.org/use/map.html
  - title: "LLDB Tutorial"
    url: https://lldb.llvm.org/use/tutorial.html
  - title: "Effective C, 2nd edition: Debugging, Testing, and Analysis"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "lldb(1)"
    url: https://lldb.llvm.org/man/lldb.html
    kind: reference
    note: The LLDB command-line options, including the -b and -o flags used for batch sessions here.
---

GDB is not the only debugger. **LLDB** is the debugger from the LLVM project, the same
project as Clang, and on macOS it is often the only one installed. It does everything the
last three lessons did, with different command names and a tidier default output. Knowing
both costs little, because the ideas are identical, only the words change. This lesson
does familiar work in LLDB and gives you the table to translate between the two for good.

## The same launch model, new words

LLDB uses the same launch model: it starts the program itself. In batch form you pass
each command with `-o` and end with `--` before the program. On a crash, `run` launches
and LLDB stops at the fault, printing the signal, the line, and the source around it:

```console
$ gcc -std=c23 -g -Wall -Wextra crash.c -o crash
$ lldb -b -o run -o bt -- ./crash
(lldb) run
Process 14171 launched: './crash' (x86_64)
Process 14171 stopped
* thread #1, name = 'crash', stop reason = signal SIGSEGV: address not mapped to object (fault address=0x1)
    frame #0: 0x0000555555555165 crash`main at crash.c:6:5
   3   	struct packet { unsigned char ttl; char label[8]; };
   4   	int main(void) {
   5   	    struct packet *p = NULL;
-> 6   	    strcpy(p->label, "PING");
    	    ^
   7   	    printf("%u\n", p->ttl);
   8   	    return 0;
   9   	}
```

Where GDB printed one line for the stopping point, LLDB marks the exact line with `->`
and shows the surrounding source and the column (`crash.c:6:5`). `stop reason = signal
SIGSEGV` is LLDB's wording for the same fault GDB called `Program received signal
SIGSEGV`.

## Break, inspect, step

Breaking and inspecting map directly. `b sum_sizes` sets a breakpoint, `frame variable`
prints this frame's arguments and locals (GDB's `info args` and `info locals` in one), and
`bt` prints the call stack:

```console
$ lldb -b -o "b sum_sizes" -o run -o "frame variable sizes n" -o bt -o "p sizes[0]" -- ./prog
(lldb) b sum_sizes
Breakpoint 1: where = prog`sum_sizes + 15 at main.c:4:10, address = 0x0000000000001178
(lldb) run
Process 14217 launched: './prog' (x86_64)
Process 14217 stopped
* thread #1, name = 'prog', stop reason = breakpoint 1.1
    frame #0: 0x0000555555555178 prog`sum_sizes(sizes=0x00007fffffffebb0, n=4) at main.c:4:10
   3   	static long sum_sizes(const int *sizes, int n) {
-> 4   	    long total = 0;
    	         ^
   5   	    for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */
   6   	        total += sizes[i];
(lldb) frame variable sizes n
(const int *) sizes = 0x00007fffffffebb0
(int) n = 4
(lldb) bt
* thread #1, name = 'prog', stop reason = breakpoint 1.1
  * frame #0: 0x0000555555555178 prog`sum_sizes(sizes=0x00007fffffffebb0, n=4) at main.c:4:10
    frame #1: 0x00005555555551ff prog`main at main.c:12:5
(lldb) p sizes[0]
(const int) 64
```

The backtrace reads newest-first just like GDB's, with the innermost call as `frame #0`;
below `main` LLDB also lists the C runtime's startup frames, trimmed here. `frame
variable` tells you `sizes` and `n` came in as `0x…ebb0` and `4`, and `p sizes[0]` prints
`64`, the element the buggy loop skips. Stepping is nearly the same vocabulary: `next`
steps over, `step` steps into, `continue` resumes, and `finish` runs the frame to its
return.

## Watching a value

LLDB has watchpoints too, under a spelled-out name. `watchpoint set variable fuel` stops
the program whenever `fuel` changes, reporting the old and new value, the same idea as
GDB's `watch`:

```console
$ lldb -b -o "b burn" -o run -o "watchpoint set variable fuel" -o c -- ./prog
Watchpoint created: Watchpoint 1: addr = 0x555555558014 size = 4 state = enabled type = m
    declare @ '/home/learner/cap/ga2/main.c:3:12'
    watchpoint spec = 'fuel'
(lldb) c

Watchpoint 1 hit:
old value: 10
new value: 7
```

## The translation table

Keep this next to you until the names are automatic. Each row is the same action in both
debuggers; LLDB's short aliases are in parentheses.

```text
 purpose                 GDB                         LLDB
 ----------------------  --------------------------  ----------------------------------
 break at a function     break fn                    breakpoint set -n fn   (b fn)
 break at file:line      break file:line             breakpoint set -f f -l N  (b f:N)
 start the program       run                         run                    (r)
 continue                continue                    continue               (c)
 step over one line      next                        next                   (n)
 step into a call        step                        step                   (s)
 run until return        finish                      finish
 backtrace               bt                          thread backtrace       (bt)
 select frame N          frame N                     frame select N         (f N)
 arguments and locals    info args / info locals     frame variable
 print an expression     print expr                  print expr             (p expr)
 watch a write           watch var                   watchpoint set variable var
 CPU registers           info registers              register read
```

The commands differ, the method does not: launch under the debugger, stop where it
matters, read the frames and variables. If you can debug in one, the table makes you
productive in the other in minutes.

## Check yourself

```quiz
id: lldb-frame-variable
question: In GDB you type `info args` and `info locals` to see a function's parameters and local variables. What single LLDB command shows both?
options:
  - text: "`frame variable`"
    correct: true
    why: It prints the current frame's arguments and locals together.
  - text: "`info frame`"
    why: That is not the LLDB command; LLDB uses `frame variable`.
  - text: "`register read`"
    why: That prints CPU registers, not the frame's named variables.
  - text: "`thread backtrace`"
    why: That prints the call stack, not this frame's variables.
explain: "`frame variable` is LLDB's one command for the current frame's arguments and locals, covering GDB's `info args` and `info locals`."
```

```quiz
id: lldb-crash-read
question: "LLDB prints `stop reason = signal SIGSEGV` with `-> 6   strcpy(p->label, \"PING\");` marked. What does the arrow mean?"
options:
  - text: Line 6 is where the program stopped, the instruction that caused the fault.
    correct: true
    why: LLDB marks the stopped line with `->` and shows the surrounding source.
  - text: Line 6 is the next line that will run after you continue.
    why: The arrow marks the current, faulting line, not a future one.
  - text: Line 6 is a breakpoint you set earlier.
    why: The stop reason is a signal, not a breakpoint; the arrow marks where it faulted.
  - text: Line 6 is where `main` was called from.
    why: It marks the current source line in the top frame, where the fault happened.
explain: "LLDB's `->` points at the current source line in the stopped frame. With `stop reason = signal SIGSEGV`, that line is where the segmentation fault happened."
```

```quiz
id: lldb-gdb-map
question: You know `bt` and `p` from GDB. In LLDB, which pair does the same jobs (backtrace, and print an expression)?
options:
  - text: "`thread backtrace` (aliased `bt`) and `print` (aliased `p`)."
    correct: true
    why: LLDB keeps `bt` and `p` as aliases for these, so they transfer directly.
  - text: "`info stack` and `echo`."
    why: Those are not LLDB commands; LLDB uses `thread backtrace` and `print`.
  - text: "`where` and `display`."
    why: "`display` sets an auto-printing expression, not a one-off print; the backtrace is `thread backtrace`."
  - text: "`stack` and `eval`."
    why: Neither is the LLDB command; the aliases `bt` and `p` carry over from GDB.
explain: "LLDB defines `bt` for `thread backtrace` and `p` for `print`, so those two habits move straight across from GDB."
```

## Build it yourself

```task
id: find-the-null-walk
title: Walk a list without running off the end
goal: |
  `~/lab/debugging/list` sums a linked list of readings, but it never stops at the end of
  the list and crashes. Open it under LLDB (`lldb -b -o run -o bt -- ./prog`) to see which
  line faults, then fix the loop to stop at the null terminator, so it prints

  ```
  sum = 30
  ```
hints:
  - "The loop `for (n = head; ; n = n->next)` has no stop condition, so it dereferences the null `next` at the end."
  - "A list walk ends when the pointer is null: loop while `n != nullptr`."
folder: /home/learner/lab/debugging/list
setup: |
  mkdir -p /home/learner/lab/debugging/list
  [ -f /home/learner/lab/debugging/list/main.c ] && exit 0
  cat > /home/learner/lab/debugging/list/main.c <<'C'
  #include <stdio.h>

  struct node { int value; struct node *next; };

  static int sum_list(const struct node *head) {
      int total = 0;
      for (const struct node *n = head; ; n = n->next)   /* bug: never stops */
          total += n->value;
      return total;
  }

  int main(void) {
      struct node c = { 15, nullptr };
      struct node b = { 10, &c };
      struct node a = { 5, &b };
      printf("sum = %d\n", sum_list(&a));
      return 0;
  }
  C
checks:
  - name: the list sum is right and the program does not crash
    run: cy-run /home/learner/lab/debugging/list
    expect: "sum = 30"
  - name: the loop stops at the null terminator
    run: grep -q 'n != nullptr' /home/learner/lab/debugging/list/main.c
solution: |
  cd /home/learner/lab/debugging/list
  cat > main.c <<'C'
  #include <stdio.h>

  struct node { int value; struct node *next; };

  static int sum_list(const struct node *head) {
      int total = 0;
      for (const struct node *n = head; n != nullptr; n = n->next)
          total += n->value;
      return total;
  }

  int main(void) {
      struct node c = { 15, nullptr };
      struct node b = { 10, &c };
      struct node a = { 5, &b };
      printf("sum = %d\n", sum_list(&a));
      return 0;
  }
  C
  gcc -std=c23 -g -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The commonest LLDB slip coming from GDB is asking for a backtrace before the program is
running. GDB sometimes tolerates this; LLDB is blunt:

```console
$ lldb -b -o bt -- ./prog
(lldb) bt
error: Command requires a current process.
```

`bt`, `frame variable` and `p` all need a stopped process, so they only work after `run`
has launched the program and something, a breakpoint or a signal, has stopped it. Put
`run` first, then inspect.
````
