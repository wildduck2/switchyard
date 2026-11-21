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

GDB is not the only debugger. *LLDB* is the debugger from the LLVM project, the same
project as Clang, and on macOS it is often the only one installed. It does everything the
last three lessons did, with different command names and a tidier default output. Knowing
both costs little, because the ideas are identical and only the words change. This lesson
does familiar work in LLDB and gives you a table to translate between the two.

The programs are the ones from the GDB lessons, built with `-g` under their own names. The
null pointer crash is `crash.c`, the short total is `sizes.c` and the leaking tank is
`fuel.c`, each built as `gcc -std=c23 -g -Wall -Wextra crash.c -o crash` and so on. The
runs below come from the sandbox on an Apple silicon Mac, so LLDB reports `aarch64`, and on
an x86-64 machine the addresses differ.

## The same launch model, new words

LLDB starts the program itself too. In batch form you pass each command with `-o` and end
with `--` before the program. LLDB echoes each command after an `(lldb)` prompt, starting
with the `target create` it runs for the program you named. On a crash, `run` launches the
program, and LLDB stops at the fault, printing the signal, the line and the source around
it:

```console
$ lldb -b -o run -o bt -- ./crash
(lldb) target create "./crash"
Current executable set to '/home/learner/debug/crash' (aarch64).
(lldb) run
Process 21352 launched: '/home/learner/debug/crash' (aarch64)
Process 21352 stopped
* thread #1, name = 'crash', stop reason = signal SIGSEGV: address not mapped to object (fault address=0x1)
    frame #0: 0x0000aaaaaaaa07d0 crash`main at crash.c:8:5
   5   	
   6   	int main(void) {
   7   	    struct packet *p = NULL;        /* forgot to allocate */
-> 8   	    strcpy(p->label, "PING");       /* writes through a null pointer */
    	    ^
   9   	    printf("%u\n", p->ttl);
   10  	    return 0;
   11  	}
```

Where GDB printed one line for the stopping point, LLDB marks the exact line with `->`,
shows the surrounding source and gives the column, as in `crash.c:8:5`. The
`fault address=0x1` is the address of `p->label`, one byte past the null pointer, where the
`ttl` byte ends. `stop reason = signal SIGSEGV` is LLDB's wording for the same fault GDB
called `Program received signal SIGSEGV`. The `-o bt` did not run. In batch mode LLDB
stops working through the commands when the program crashes and returns to its prompt at
the crash, which ends the session here because there is no terminal to type in.

## Break, inspect, step

Breaking and inspecting map directly. `b sum_sizes` sets a breakpoint, `frame variable`
prints this frame's arguments and locals, GDB's `info args` and `info locals` in one, and
`bt` prints the call stack:

```console
$ lldb -b -o "b sum_sizes" -o run -o "frame variable sizes n" -o bt -o "p sizes[0]" -- ./sizes
(lldb) target create "./sizes"
Current executable set to '/home/learner/debug/sizes' (aarch64).
(lldb) b sum_sizes
Breakpoint 1: where = sizes`sum_sizes + 12 at sizes.c:5:10, address = 0x0000000000000874
(lldb) run
Process 21369 launched: '/home/learner/debug/sizes' (aarch64)
Process 21369 stopped
* thread #1, name = 'sizes', stop reason = breakpoint 1.1
    frame #0: 0x0000aaaaaaaa0874 sizes`sum_sizes(sizes=0x0000fffffffffa28, n=4) at sizes.c:5:10
   2   	
   3   	/* Total of the packet sizes in a batch. */
   4   	static long sum_sizes(const int *sizes, int n) {
-> 5   	    long total = 0;
    	         ^
   6   	    for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */
   7   	        total += sizes[i];
   8   	    return total;
(lldb) frame variable sizes n
(const int *) sizes = 0x0000fffffffffa28
(int) n = 4
(lldb) bt
* thread #1, name = 'sizes', stop reason = breakpoint 1.1
  * frame #0: 0x0000aaaaaaaa0874 sizes`sum_sizes(sizes=0x0000fffffffffa28, n=4) at sizes.c:5:10
    frame #1: 0x0000aaaaaaaa091c sizes`main at sizes.c:13:5
    frame #2: 0x0000fffff7e02f1c libc.so.6`__libc_start_call_main(main=(sizes`main at sizes.c:11:16), argc=1, argv=0x0000fffffffffbd8) at libc_start_call_main.h:59:16
    frame #3: 0x0000fffff7e0305c libc.so.6`__libc_start_main_impl(main=(sizes`main at sizes.c:11:16), argc=1, argv=0x0000fffffffffbd8, init=<unavailable>, fini=<unavailable>, rtld_fini=<unavailable>, stack_end=<unavailable>) at libc-start.c:360:3
    frame #4: 0x0000aaaaaaaa0770 sizes`_start + 48
(lldb) p sizes[0]
(const int) 64
```

The backtrace reads newest first, just like GDB's, with the innermost call as `frame #0`.
Below `main`, LLDB also lists the C library's start-up frames, `__libc_start_call_main`,
`__libc_start_main_impl` and `_start`, which GDB's `bt` leaves out. `frame variable` tells
you that `sizes` and `n` came in as `0x0000fffffffffa28` and `4`, and `p sizes[0]` prints
`64`, the element the buggy loop skips. Stepping uses nearly the same words. `next` steps
over, `step` steps into, `continue` resumes, and `finish` runs the frame to its return.

## Watching a value

LLDB has watchpoints too, under a longer name. `watchpoint set variable fuel` stops the
program whenever `fuel` changes, reporting the old and new value, the same idea as GDB's
`watch`:

```console
$ lldb -b -o "b burn" -o run -o "watchpoint set variable fuel" -o c -- ./fuel
(lldb) target create "./fuel"
Current executable set to '/home/learner/debug/fuel' (aarch64).
(lldb) b burn
Breakpoint 1: where = fuel`burn + 8 at fuel.c:6:10, address = 0x00000000000007b0
(lldb) run
Process 21384 launched: '/home/learner/debug/fuel' (aarch64)
Process 21384 stopped
* thread #1, name = 'fuel', stop reason = breakpoint 1.1
    frame #0: 0x0000aaaaaaaa07b0 fuel`burn(units=3) at fuel.c:6:10
   3   	static int fuel;             /* units remaining in the tank */
   4   	
   5   	static void burn(int units) {
-> 6   	    fuel -= units;
    	         ^
   7   	    fuel -= 1;               /* bug: a unit leaks on every burn */
   8   	}
   9
(lldb) watchpoint set variable fuel
Watchpoint created: Watchpoint 1: addr = 0xaaaaaaac0014 size = 4 state = enabled type = m
    declare @ '/home/learner/debug/fuel.c:3:12'
    watchpoint spec = 'fuel'
    watchpoint resources:
       #0: addr = 0xaaaaaaac0014 size = 4
Watchpoint 1 hit:
    
new value: 10
(lldb) c

Watchpoint 1 hit:
old value: 10
new value: 7
Process 21384 resuming
Process 21384 stopped
* thread #1, name = 'fuel', stop reason = watchpoint 1
    frame #0: 0x0000aaaaaaaa07d0 fuel`burn(units=3) at fuel.c:7:10
   4   	
   5   	static void burn(int units) {
   6   	    fuel -= units;
-> 7   	    fuel -= 1;               /* bug: a unit leaks on every burn */
    	         ^
   8   	}
   9   	
   10  	int main(void) {
```

Right after creating the watchpoint, LLDB 21 prints a first `hit` with only the current
value, 10. The real change comes after `c`. Like GDB, LLDB stops just after the write, so
the arrow points at line 7, the line about to run, and line 6 made the change from 10 to 7.

## The translation table

Keep this next to you until the names come naturally. Each row is the same action in both
debuggers, with LLDB's short aliases in parentheses:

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

The commands differ, but the method does not. Launch under the debugger, stop where it
matters, and read the frames and variables. If you can debug in one, the table makes you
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
    why: That is not the LLDB command, and LLDB uses `frame variable`.
  - text: "`register read`"
    why: That prints CPU registers, not the frame's named variables.
  - text: "`thread backtrace`"
    why: That prints the call stack, not this frame's variables.
explain: "`frame variable` is LLDB's one command for the current frame's arguments and locals, covering GDB's `info args` and `info locals`."
```

```quiz
id: lldb-crash-read
question: "LLDB prints `stop reason = signal SIGSEGV` with `-> 8   strcpy(p->label, \"PING\");` marked. What does the arrow mean?"
options:
  - text: Line 8 is where the program stopped, on the instruction that caused the fault.
    correct: true
    why: LLDB marks the stopped line with `->` and shows the surrounding source.
  - text: Line 8 is the next line that will run after the faulting one.
    why: A fault stops on the instruction that failed, so the arrow marks the faulting line itself.
  - text: Line 8 is a breakpoint you set earlier.
    why: The stop reason is a signal, not a breakpoint, and the arrow marks where it faulted.
  - text: Line 8 is where `main` was called from.
    why: It marks the current source line in the top frame, where the fault happened.
explain: "LLDB's `->` points at the current source line in the stopped frame. With `stop reason = signal SIGSEGV`, that line is where the segmentation fault happened."
```

```quiz
id: lldb-gdb-map
question: You know `bt` and `p` from GDB. In LLDB, which pair does the same jobs, a backtrace and printing an expression?
options:
  - text: "`thread backtrace`, aliased `bt`, and `print`, aliased `p`."
    correct: true
    why: LLDB keeps `bt` and `p` as aliases for these, so they transfer directly.
  - text: "`info stack` and `echo`."
    why: Those are not LLDB commands, and LLDB uses `thread backtrace` and `print`.
  - text: "`where` and `display`."
    why: "`display` sets an expression that prints automatically, not a single print, and the backtrace is `thread backtrace`."
  - text: "`stack` and `eval`."
    why: Neither is the LLDB command, and the aliases `bt` and `p` carry over from GDB.
explain: "LLDB defines `bt` for `thread backtrace` and `p` for `print`, so those two habits move straight across from GDB."
```

## Build it yourself

```task
id: find-the-null-walk
title: Walk a list without running off the end
goal: |
  `~/lab/debugging/list` sums a linked list of readings, but it never stops at the end of
  the list and crashes. Open it under LLDB with `lldb -b -o run -- ./prog` to see which line
  faults, then fix the loop to stop at the null terminator, so it prints

  ```
  sum = 30
  ```
hints:
  - "The loop `for (n = head; ; n = n->next)` has no stop condition, so it dereferences the null `next` at the end."
  - "A list walk ends when the pointer is null, so loop while `n != nullptr`."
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
The commonest LLDB slip for someone coming from GDB is asking for a backtrace before the
program is running. GDB answers `No stack.`, and LLDB is just as blunt:

```console
$ lldb -b -o bt -- ./sizes
(lldb) target create "./sizes"
Current executable set to '/home/learner/debug/sizes' (aarch64).
(lldb) bt
error: Command requires a current process.
```

`bt`, `frame variable` and `p` all need a stopped process, so they work only after `run`
has launched the program and something, a breakpoint or a signal, has stopped it. Put `run`
first, then inspect.
````
