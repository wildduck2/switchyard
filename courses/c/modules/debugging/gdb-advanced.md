---
id: gdb-advanced
title: Watchpoints and the TUI
summary: "Stop the program the instant a value changes with a watchpoint, so an unexpected write names itself, and read source, registers and machine code together in GDB's full-screen TUI."
minutes: 15
objectives:
  - Set a watchpoint and read the old and new value each time it fires
  - Know a watchpoint's scope, and why a local one is deleted when its block exits
  - Read source, registers and disassembly in GDB's TUI and with info registers
sources:
  - title: "GDB: Setting Watchpoints"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/Set-Watchpoints.html
  - title: "GDB: TUI, the Text User Interface"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/TUI.html
  - title: "Effective C, 2nd edition: Debugging, Testing, and Analysis"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "GDB: Registers"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/Registers.html
    kind: reference
    note: How info registers names the CPU registers and the convenience names like $pc and $sp.
---

A breakpoint stops the program when execution reaches a line. Some bugs need the other
question, which is to stop when a value changes, wherever that happens. A variable holds the
right number here and the wrong one three functions later, and nothing in between looks
suspicious. A *watchpoint* is the tool for that. GDB stops the program as soon as a given
expression's value changes and tells you the old value, the new value and where it
stopped. This lesson adds watchpoints to the loop of breakpoints and `print` from the last
lesson, then opens GDB's full-screen view for reading code and the CPU's registers.

## A watchpoint catches the write

This program tracks fuel in a tank. Each `burn` should subtract the units requested, but
the tank ends up emptier than it should:

```c
#include <stdio.h>

static int fuel;             /* units remaining in the tank */

static void burn(int units) {
    fuel -= units;
    fuel -= 1;               /* bug: a unit leaks on every burn */
}

int main(void) {
    fuel = 10;
    burn(3);
    burn(3);
    printf("fuel = %d\n", fuel);
    return 0;
}
```

```console
$ ./prog
fuel = 2
```

Two burns of 3 from 10 should leave 4, but it prints 2. Instead of reading every line, ask
GDB to stop whenever `fuel` changes. `watch fuel` sets the watchpoint, and each `continue`
runs to the next change. From here on the start-up lines every run prints, the breakpoint's
address and the two about `libthread_db`, are left out:

```console
$ gdb -batch -ex "break burn" -ex run -ex "watch fuel" \
      -ex continue -ex "bt" -ex continue -ex "print fuel" ./prog
Breakpoint 1, burn (units=3) at main.c:6
6	    fuel -= units;
Hardware watchpoint 2: fuel

Hardware watchpoint 2: fuel

Old value = 10
New value = 7
burn (units=3) at main.c:7
7	    fuel -= 1;               /* bug: a unit leaks on every burn */
#0  burn (units=3) at main.c:7
#1  0x0000555555555191 in main () at main.c:12

Hardware watchpoint 2: fuel

Old value = 7
New value = 6
burn (units=3) at main.c:8
8	}
$1 = 6
```

GDB stops just after the instruction that stored the new value, and the line it shows is
the one about to run. So after each change, the line that made it is the one before. The
first change is the correct one. `fuel` goes from `10` to `7`, and GDB stops on line 7, so
line 6 made the change, and the backtrace confirms that `main` called `burn`. The second
change, `7` to `6`, stops on line 8, so line 7 made it, and that is the bug. A single burn
dropped the tank by four, not three, because line 7 subtracts an extra unit. The
watchpoint led you to the exact line that did the damage, which you could not see from the
final answer alone.

`watch` stops on a write that changes the value. GDB also has `rwatch` to stop when the
value is read and `awatch` for either. These are *hardware watchpoints*. The CPU itself
watches the address, so they cost nothing while the program runs. Watch a large region or
an expression the hardware cannot track, and GDB falls back to a software watchpoint,
which checks the value again after every instruction and is far slower.

## Watchpoints have a scope

`fuel` is a global, so its address is fixed for the whole run. A watchpoint on a local
variable can last only as long as that variable does. When the function it lives in
returns, the variable's storage is gone, so GDB deletes the watchpoint and says so. Watch
`total` in the `sum_sizes` program from the last lesson and continue until the function
returns. The last change and the end look like this:

```console
$ gdb -batch -ex "break sum_sizes" -ex run -ex "watch total" \
      -ex continue -ex continue -ex continue -ex continue -ex continue ./prog
…
Hardware watchpoint 2: total

Old value = 384
New value = 896
sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:6
6	    for (int i = 1; i < n; i++)      /* bug: skips sizes[0] */

Watchpoint 2 deleted because the program has left the block in
which its expression is valid.
0x00005555555551ff in main () at main.c:13
13	    printf("total = %ld\n", sum_sizes(sizes, 4));
```

This is not an error. GDB will not report changes to memory that no longer belongs to the
variable you named. If you need to watch a value across many calls, watch a global, a heap
object through its pointer with `watch *p`, or set the watchpoint again each time you enter
the function.

## Reading code and registers: the TUI

Everything so far printed one line at a time. GDB also has a *TUI*, a text user interface,
a full-screen split that shows your source with the current line marked while you step,
with optional panes for the disassembly and the CPU registers. You turn it on
inside an interactive session with <kbd>Ctrl</kbd>+<kbd>x</kbd> then <kbd>a</kbd>, or
with `layout src`, `layout asm` and `layout regs`. Laid out, the source pane looks like
this, the arrow marking where execution is stopped:

```text
   ┌──main.c───────────────────────────────────────────────┐
   │    4   static long sum_sizes(const int *sizes, int n) {│
   │    5       long total = 0;                              │
B+ │    6       for (int i = 1; i < n; i++)                  │
 > │    7           total += sizes[i];                       │
   │    8       return total;                                │
   └───────────────────────────────────────────────────────┘
   (gdb) next
```

Because the TUI is a live full-screen program, you drive it by hand, not from a batch
script. The information it shows, though, you can also print one command at a time.
`info registers` prints the CPU registers, and the convenience names `$pc`, the program
counter, and `$sp`, the stack pointer, work in any expression. On x86-64, with the
`sum_sizes` program:

```console
$ gdb -batch -ex "break sum_sizes" -ex run -ex "info registers rdi rsi rip" ./prog
…
Breakpoint 1, sum_sizes (sizes=0x7fffffffeba0, n=4) at main.c:5
5	    long total = 0;
rdi            0x7fffffffeba0      140737488350112
rsi            0x4                 4
rip            0x555555555178      0x555555555178 <sum_sizes+15>
```

On x86-64 the first two integer arguments arrive in `rdi` and `rsi`, which is why they hold
the array address and the count `4` here. The assembly module explains that calling
convention in full. On Arm64, which the sandbox runs on an Apple silicon Mac, those names do
not exist, and GDB answers that `rdi` is an invalid register. The first two arguments
arrive in `x0` and `x1` there, and the program counter is `pc`:

```console
$ gdb -batch -ex "break sum_sizes" -ex run -ex "info registers x0 x1 pc" ./prog
…
x0             0xfffffffffa48      281474976709192
x1             0x4                 4
pc             0xaaaaaaaa0874      0xaaaaaaaa0874 <sum_sizes+12>
```

`disassemble` shows the machine code for a function, and `x/i $pc` shows the one
instruction about to run, the same code the TUI's `asm` pane displays. The start of
`sum_sizes` on x86-64:

```console
$ gdb -batch -ex "disassemble sum_sizes" ./prog
Dump of assembler code for function sum_sizes:
   0x0000000000001169 <+0>:	endbr64
   0x000000000000116d <+4>:	push   %rbp
   0x000000000000116e <+5>:	mov    %rsp,%rbp
   0x0000000000001171 <+8>:	mov    %rdi,-0x18(%rbp)
   0x0000000000001175 <+12>:	mov    %esi,-0x1c(%rbp)
   0x0000000000001178 <+15>:	movq   $0x0,-0x8(%rbp)
…
```

On Arm64 the same function starts with `sub sp, sp, #0x20` and stores `x0` and `w1`
instead. You rarely need registers to fix a logic bug, but when a crash lands in code with
no source, inside the C library for example, the registers and the faulting instruction are
all you have, and this is how you read them.

## Check yourself

```quiz
id: what-watch-prints
question: You set `watch count` and `continue`. GDB stops and prints `Old value = 5` and `New value = 8`, followed by a line of source. What is that line?
options:
  - text: The line about to run, just after the write, so the change was made by the statement before it.
    correct: true
    why: GDB stops after the instruction that stored the new value and shows where execution is, which is usually the next line.
  - text: The line where `count` was first declared.
    why: The watchpoint reports a change, not a declaration.
  - text: The next line that will read `count`.
    why: "`watch` fires on writes, and reads need `rwatch`."
  - text: The line that made the change, before it runs.
    why: The write has already happened when GDB stops, so the line shown comes after it.
explain: "A write watchpoint stops right after the store, reporting the old value, the new value and the line about to run. The write itself is usually on the line before."
```

```quiz
id: watch-scope
question: "You `watch total`, a local in `sum_sizes`. The function returns and GDB prints `Watchpoint 2 deleted because the program has left the block in which its expression is valid.` Why?"
options:
  - text: "`total` is a local, so its storage ends when the function returns, and GDB cannot watch memory that is no longer the variable."
    correct: true
    why: A local lives only while its frame is on the stack, so the watchpoint cannot outlive it.
  - text: The watchpoint hit its limit of changes and expired.
    why: Watchpoints do not expire after a number of hits. Scope is what ends this one.
  - text: The value stopped changing, so GDB removed the watchpoint.
    why: GDB removes it because the variable left scope, not because it went quiet.
  - text: It is an error that means the build lacked `-g`.
    why: It is normal behaviour for a local and has nothing to do with `-g`.
explain: "A local's address is valid only inside its block. When the block exits, GDB deletes the watchpoint instead of reporting writes to reused stack memory. Watch a global or a heap object to follow a value across calls."
```

```quiz
id: hardware-watch
question: Why can a hardware watchpoint run at full speed while a software watchpoint is slow?
options:
  - text: The CPU itself watches the address for writes, so the program runs normally until one happens, while a software watchpoint checks the value after every instruction.
    correct: true
    why: Hardware debug registers trap the access directly, and software watchpoints single-step and compare.
  - text: A hardware watchpoint only checks once, at the end of the program.
    why: It checks on every access to the address, just without slowing the rest of the run.
  - text: A software watchpoint recompiles the program on each step.
    why: It does not recompile. It single-steps and reads the value again, which is the cost.
  - text: There is no speed difference, and the names are interchangeable.
    why: The difference is real, because single-stepping for a software watchpoint is orders of magnitude slower.
explain: "Hardware watchpoints use the CPU's debug registers to trap accesses to an address, so the program runs at speed. Software watchpoints single-step and compare, which is why GDB prefers hardware ones and warns when it cannot use them."
```

## Build it yourself

```task
id: find-the-leak-with-watch
title: Catch the extra subtraction with a watchpoint
goal: |
  `~/lab/debugging/fuel` has the tank program above. It should print

  ```
  fuel = 4
  ```

  but prints `fuel = 2`. Set a watchpoint on `fuel` and `continue` through the burns to
  see each change and find the line that subtracts too much. Remove the stray
  subtraction so every burn costs exactly its units, and the program prints `fuel = 4`.
hints:
  - "`gdb -batch -ex 'break burn' -ex run -ex 'watch fuel' -ex continue -ex continue ./prog` shows the two writes inside one burn."
  - "A burn should change `fuel` once, not twice, so one of the two `fuel -=` lines does not belong."
folder: /home/learner/lab/debugging/fuel
setup: |
  mkdir -p /home/learner/lab/debugging/fuel
  [ -f /home/learner/lab/debugging/fuel/main.c ] && exit 0
  cat > /home/learner/lab/debugging/fuel/main.c <<'C'
  #include <stdio.h>

  static int fuel;             /* units remaining in the tank */

  static void burn(int units) {
      fuel -= units;
      fuel -= 1;               /* bug: a unit leaks on every burn */
  }

  int main(void) {
      fuel = 10;
      burn(3);
      burn(3);
      printf("fuel = %d\n", fuel);
      return 0;
  }
  C
checks:
  - name: each burn costs exactly its units
    run: cy-run /home/learner/lab/debugging/fuel
    expect: "fuel = 4"
  - name: burn subtracts the units once, not twice
    run: grep -c 'fuel -=' /home/learner/lab/debugging/fuel/main.c
    expect: "1"
solution: |
  cd /home/learner/lab/debugging/fuel
  cat > main.c <<'C'
  #include <stdio.h>

  static int fuel;             /* units remaining in the tank */

  static void burn(int units) {
      fuel -= units;
  }

  int main(void) {
      fuel = 10;
      burn(3);
      burn(3);
      printf("fuel = %d\n", fuel);
      return 0;
  }
  C
  gcc -std=c23 -g -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A watchpoint on a local stops reporting once its function returns, which can look as if
the bug vanished. In the run above, `total` is watched, the writes are caught while
`sum_sizes` runs, and then GDB prints `Watchpoint 2 deleted` and lets the program run to
the end. If you expected to keep watching after the return, this is why. Watch something
that outlives the call, such as a global, or the object a pointer points at with
`watch *p`, whose storage does not end when one function returns.
````
