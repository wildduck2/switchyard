---
id: processes
title: Processes and context switch
summary: Give each thread of control its own kernel stack, and switch between two by saving and restoring callee-saved registers.
minutes: 40
objectives:
  - Represent a process as a saved stack pointer, a state and a private kernel stack
  - Write the context switch that swaps stacks by saving the callee-saved registers
  - Build a first stack frame so a new process starts in its entry function, and schedule round-robin
sources:
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
resources:
  - title: RISC-V calling convention
    url: https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc
    kind: reference
    note: Which registers a called function must preserve; the switch relies on it.
---

The kernel so far runs exactly one thing: `kmain`. A **process** is the kernel's answer to wanting
more: a thread of control with its own stack, so that one can be paused in the middle of a
function and another run, and the first resumed later exactly where it stopped. This lesson builds
that for two cooperating kernel threads. The next two make one of them run in user mode.

## A process is a stack and a state

What is the minimum you need to pause a computation? Its registers and its stack. The registers
are the easy part, because a stack can hold them. So a process is little more than a private
stack, a place to remember where its stack pointer was, and a state so the scheduler knows whether
to run it:

```c
struct proc {
    int pid;
    int state;                    /* P_FREE, P_RUNNABLE or P_ZOMBIE */
    uint64_t sp;                  /* saved kernel stack pointer while not running */
    uint8_t stack[8192] __attribute__((aligned(16)));
};
```

A fixed table of four, `procs[MAX_PROCS]`, holds them all; slot 0 is `kmain` itself, already
running, so it is `P_RUNNABLE` from the start and its stack is the boot stack. `current` points at
whichever one has the CPU.

## What a switch must save

A switch happens inside a function call: `yield` calls `switch_context(&prev->sp, &next->sp)`. From
the C compiler's point of view that is an ordinary call, and the RISC-V calling convention says what
an ordinary call may destroy: the **caller-saved** registers (`a0-a7`, `t0-t6`) are free for the
callee to trash, so the compiler already assumed they are gone across the call. Only the
**callee-saved** registers must come back unchanged: `s0-s11`, `ra` and `sp`. That is 13 values:

```text
 prev's kernel stack                           next's kernel stack
 ┌───────────────────┐                         ┌───────────────────┐
 │ ...               │                         │ ...               │
 │ s11               │                         │ s11               │
 │ ...               │                         │ ...               │
 │ s0                │                         │ s0                │
 │ ra                │ ◀── prev->sp            │ ra                │ ◀── next->sp
 └───────────────────┘   (saved)               └───────────────────┘   (loaded into sp)
```

The switch pushes those 13 registers onto the **old** stack, stores `sp` into `prev->sp`, loads
`sp` from `next->sp`, pops 13 registers from the **new** stack and executes `ret`. The `ret` jumps
to the new stack's saved `ra`, which is wherever that process was when it called `switch_context`.
After the `ld sp` the CPU is a different process:

```asm
.global switch_context
switch_context:
    addi sp, sp, -13*8
    sd ra,  0*8(sp)
    sd s0,  1*8(sp)
    sd s1,  2*8(sp)
    sd s2,  3*8(sp)
    sd s3,  4*8(sp)
    sd s4,  5*8(sp)
    sd s5,  6*8(sp)
    sd s6,  7*8(sp)
    sd s7,  8*8(sp)
    sd s8,  9*8(sp)
    sd s9, 10*8(sp)
    sd s10, 11*8(sp)
    sd s11, 12*8(sp)
    sd sp, (a0)
    ld sp, (a1)
    ld ra,  0*8(sp)
    ld s0,  1*8(sp)
    ld s1,  2*8(sp)
    ld s2,  3*8(sp)
    ld s3,  4*8(sp)
    ld s4,  5*8(sp)
    ld s5,  6*8(sp)
    ld s6,  7*8(sp)
    ld s7,  8*8(sp)
    ld s8,  9*8(sp)
    ld s9, 10*8(sp)
    ld s10, 11*8(sp)
    ld s11, 12*8(sp)
    addi sp, sp, 13*8
    ret
```

The `sd sp, (a0)` and `ld sp, (a1)` pair is the whole trick. Everything before them belongs to the
old process, everything after to the new one, and neither function knows.

## The first frame

A process that has never run has no saved registers. But `switch_context` will pop 13 words from
its stack and `ret`, so `create_process` forges the frame it expects: 13 zeros at the top of the new
stack, with the slot that becomes `ra` holding the process's **entry function**:

```text
 stack[8192] of a new process
 ┌─────────────────────┐  <- high end
 │ s11 = 0             │
 │ ...                 │
 │ s0  = 0             │
 │ ra  = entry         │  <- p->sp
 └─────────────────────┘
```

The first time the scheduler switches to it, `ret` jumps to `entry` with an empty stack and every
register zero, as if the function had just been called. There is nowhere to return to, so an entry
function must never return: it ends by calling `proc_exit`, which marks the process `P_ZOMBIE` and
switches away for good.

## The scheduler

`yield` picks the next runnable process after the current one, wrapping around the table. That is
**round-robin**: everyone gets a turn in order. It needs no timer because the processes are
**cooperative**: each calls `yield` when it chooses to. Preempting them from the timer interrupt is
a small extension of the same switch; this project keeps it cooperative so the output is
deterministic.

```c
#include "kernel.h"

/* slot 0 is the boot thread: kmain itself, already running on its own stack */
static struct proc procs[MAX_PROCS] = {[0] = {.pid = 0, .state = P_RUNNABLE}};
struct proc *current = &procs[0];

struct proc *create_process(void (*entry)(void)) {
    for (int i = 1; i < MAX_PROCS; i++) {
        struct proc *p = &procs[i];
        if (p->state != P_FREE) continue;
        uint64_t *sp = (uint64_t *)(p->stack + sizeof p->stack);
        sp -= 13;                           /* room for ra and s0..s11 */
        for (int r = 0; r < 13; r++) sp[r] = 0;
        sp[0] = (uint64_t)entry;            /* switch_context's ret jumps here */
        p->pid = i;
        p->sp = (uint64_t)sp;
        p->state = P_RUNNABLE;
        return p;
    }
    return 0;
}

void yield(void) {
    struct proc *prev = current;
    for (int i = 1; i <= MAX_PROCS; i++) {
        struct proc *next = &procs[(prev->pid + i) % MAX_PROCS];
        if (next->state != P_RUNNABLE) continue;
        if (next == prev) return;
        current = next;
        switch_context(&prev->sp, &next->sp);
        return;
    }
}

void proc_exit(void) {
    current->state = P_ZOMBIE;
    yield();
    for (;;) asm volatile("wfi");
}

int procs_alive(void) {
    int n = 0;
    for (int i = 1; i < MAX_PROCS; i++)
        if (procs[i].state == P_RUNNABLE) n++;
    return n;
}
```

`create_process` fills slot 1, then 2. `yield` scans from `prev->pid + 1`, so with three live
processes the order is 0, 1, 2, 0, ... and a process whose state is not `P_RUNNABLE` is skipped.
Two things to notice: `current` is updated *before* the switch, so the new process sees itself as
current the moment it resumes; and `yield` returns normally when it comes back, because by then it
has been switched to again and `switch_context` returns into it.

The demo `kmain` creates two processes that print a letter and a counter and yield three times each,
while the boot thread yields until none is left:

```console
$ sh run.sh
paging is on
A1 B1 A2 B2 A3 B3 
all processes finished
```

The order is the scheduler's: `kmain` yields to A, A prints and yields to B, B prints and yields to
`kmain`, which yields to A again. The kernel is running with paging on, so each stack is a frame
from the allocator range the identity mapping covers.

```quiz
id: proc-callee-saved
question: "`switch_context` saves only `ra` and `s0-s11`, not `a0-a7` or `t0-t6`. Why is that enough?"
options:
  - text: "It is called like any C function, so the compiler has already treated the caller-saved registers as clobbered across the call."
    correct: true
    why: "The calling convention lets any callee destroy a0-a7 and t0-t6, so code that calls `switch_context` never expects them to survive. Only the callee-saved ones must be preserved."
  - text: "The caller-saved registers are saved by the trap hardware."
    why: "No trap is involved in a cooperative yield; the CPU saves nothing."
  - text: "The other registers do not hold program state."
    why: "They do, but only between calls; across a call they are dead by convention."
  - text: "`ret` restores them from the stack."
    why: "`ret` only jumps to `ra`."
explain: "A context switch is a function call that returns to a different caller, so it need save only what a callee must preserve."
```

```quiz
id: proc-trace
question: "Processes 1 (A) and 2 (B) are runnable and slot 0 is `kmain`. A just printed `A1` and called `yield()`. Which runs next?"
options:
  - text: "B, process 2: `yield` scans from `pid + 1`."
    correct: true
    why: "`prev->pid` is 1, so the scan starts at slot 2, which is runnable."
  - text: "`kmain`, process 0, because it is the oldest."
    why: "The scan starts after the current slot, not at 0; it only wraps around when slots 2 and 3 are not runnable."
  - text: "A again, because it just ran."
    why: "`yield` only returns to the same process if no other one is runnable."
  - text: "Whichever has the smallest saved sp."
    why: "The scheduler never looks at `sp`; it walks the table in order."
explain: "Round-robin means the next slot after the current one that is runnable."
```

## Your turn

`switch.S` is written. The stub `proc.c` has the table and an empty `create_process`, `yield` and
`proc_exit`.

```task
id: two-processes
title: Switch between two processes
goal: |
  In `~/lab/project-kernel/kernel/proc.c`:

  - `create_process(entry)` finds a `P_FREE` slot after slot 0, forges the 13-word first frame at the
    top of its stack with `entry` in the `ra` slot, sets `p->sp`, `p->pid` and `P_RUNNABLE`, and
    returns it (or `0` when the table is full);
  - `yield` finds the next `P_RUNNABLE` process after `current` (wrapping, scanning at most
    `MAX_PROCS` slots), sets `current` and calls `switch_context(&prev->sp, &next->sp)`;
  - `proc_exit` marks the current process `P_ZOMBIE` and yields away.
hints:
  - "The first frame is 13 `uint64_t` words just below `p->stack + sizeof p->stack`: `ra` first, then `s0-s11`."
  - "Set `current = next` before the call to `switch_context`, not after: the new process resumes inside it."
  - "A slot is next if `(prev->pid + i) % MAX_PROCS` has state `P_RUNNABLE`; if it is `prev` itself, just return."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_7
checks:
  - name: The two processes alternate, round-robin
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^A1 B1 A2 B2 A3 B3'
    expect: "1"
  - name: Both finish and the boot thread gets control back
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | tr -d '\r' | tr '\n' '|' | grep -c 'B3 |all processes finished'
    expect: "1"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > proc.c <<'C'
  #include "kernel.h"

  /* slot 0 is the boot thread: kmain itself, already running on its own stack */
  static struct proc procs[MAX_PROCS] = {[0] = {.pid = 0, .state = P_RUNNABLE}};
  struct proc *current = &procs[0];

  struct proc *create_process(void (*entry)(void)) {
      for (int i = 1; i < MAX_PROCS; i++) {
          struct proc *p = &procs[i];
          if (p->state != P_FREE) continue;
          uint64_t *sp = (uint64_t *)(p->stack + sizeof p->stack);
          sp -= 13;                           /* room for ra and s0..s11 */
          for (int r = 0; r < 13; r++) sp[r] = 0;
          sp[0] = (uint64_t)entry;            /* switch_context's ret jumps here */
          p->pid = i;
          p->sp = (uint64_t)sp;
          p->state = P_RUNNABLE;
          return p;
      }
      return 0;
  }

  void yield(void) {
      struct proc *prev = current;
      for (int i = 1; i <= MAX_PROCS; i++) {
          struct proc *next = &procs[(prev->pid + i) % MAX_PROCS];
          if (next->state != P_RUNNABLE) continue;
          if (next == prev) return;
          current = next;
          switch_context(&prev->sp, &next->sp);
          return;
      }
  }

  void proc_exit(void) {
      current->state = P_ZOMBIE;
      yield();
      for (;;) asm volatile("wfi");
  }

  int procs_alive(void) {
      int n = 0;
      for (int i = 1; i < MAX_PROCS; i++)
          if (procs[i].state == P_RUNNABLE) n++;
      return n;
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **An entry function that returns.** When the demo's first `proc_exit();` is replaced by `return;`, nothing stops the function: `ret` jumps to the `ra` register, which still holds the entry address, so the function starts over. The run prints `A1 B1 A2 B2 A3 B3 A1 A2 A3 A1 A2 A3 ...` forever until `qemu-system-riscv64: terminating on signal 15 from pid 138694 (timeout)`. End every process with `proc_exit()`.
- **Setting `current` after the switch.** The code after `switch_context` runs later, as a different process, so `current` is wrong for everyone who resumes.
- **A frame of the wrong size.** `switch_context` pops exactly 13 words. A frame of 12 or 14 puts `ra` in the wrong slot and the first `ret` jumps into garbage.
- **A misaligned stack.** The RISC-V ABI wants `sp` 16-byte aligned. The struct's `stack` is `aligned(16)` and its size is a multiple of 16, so the top is aligned, and `switch_context` pops its 13 words before the entry function runs, leaving `sp` exactly at that top.
```

## What you have

Two threads of control that take turns on one CPU, each with its own stack and its own idea of where
it is. This is the part of an operating system that looks like magic and is really a pointer swap.
So far everything runs in supervisor mode. The next lesson builds the door between the privileged
kernel and an unprivileged program: the system call.
