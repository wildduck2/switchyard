---
id: traps
title: Traps and interrupts
summary: Point stvec at an entry stub that saves every register, handle an illegal instruction in C, and return to the code that faulted.
minutes: 35
objectives:
  - Explain what a trap is and read scause, sepc and stval
  - Save and restore the full register set in a trap entry stub
  - Handle an exception in C by stepping sepc past the faulting instruction
sources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
resources:
  - title: RISC-V ISA manual, volume II (privileged)
    url: https://github.com/riscv/riscv-isa-manual
    kind: spec
    note: Chapter 12, Supervisor-Level ISA, defines every CSR used here.
---

Up to now the kernel has run one straight line of instructions. A real kernel is mostly code that
runs because something *happened*: a program divided by nothing, a timer fired, a user program
asked for a service. The CPU's answer to all of these is the same mechanism, the **trap**, and the
kernel is largely the code that answers it. This lesson builds the answer for faults; the timer
lesson reuses it for interrupts, and the system-call lesson for requests from user programs.

## What a trap does

A trap is the CPU abandoning the current instruction stream and starting another. There are two
kinds. An **exception** is caused by the instruction that is running: an illegal instruction, a load
from an address that cannot be read, an `ecall`. An **interrupt** comes from outside the instruction
stream: a timer, a device. In both, the hardware does the same few things, all of them to CSRs
(control and status registers):

```text
         running code                                trap handler
  ... ──▶ instruction at sepc ──── trap ───────────▶ pc = stvec
                                                       (the address you set)
  hardware writes:
    sepc    = address of the instruction that trapped
    scause  = why (top bit: 1 interrupt, 0 exception; low bits: the code)
    stval   = extra detail (the bad address, the bad instruction)
    sstatus = SPP remembers the previous mode, SPIE remembers whether interrupts were on
```

Nothing else. The CPU does not save a single general-purpose register: not `ra`, not `a0`, not even
`sp`. If the handler uses a register, the program that was interrupted finds it changed. That is the
job of the **trap entry stub**: save everything on the way in, restore everything on the way out,
and finish with `sret`, which sets `pc = sepc` and restores the previous mode and interrupt state.

The `scause` values you will meet:

| scause | meaning |
| --- | --- |
| `0x2` | illegal instruction |
| `0x8` | `ecall` from user mode |
| `0xd` | load page fault |
| `0xf` | store page fault |
| `0x8000000000000005` | supervisor timer interrupt (top bit set) |

## The trap frame

The saved registers form a struct in memory, the **trap frame**. Its layout is a contract between
the assembly that fills it and the C that reads it, so `kernel.h` fixes the order:

```c
struct trap_frame {
    uint64_t ra, gp, tp, t0, t1, t2, s0, s1;
    uint64_t a0, a1, a2, a3, a4, a5, a6, a7;
    uint64_t s2, s3, s4, s5, s6, s7, s8, s9, s10, s11;
    uint64_t t3, t4, t5, t6;
    uint64_t sp;
    uint64_t sepc, sstatus, pad;
};
```

That is 31 registers (everything except `zero`), then `sepc` and `sstatus`, then padding to 34 words
so the frame is 272 bytes, a multiple of 16 as the ABI wants for `sp`. The stub below
stores each register at `8 * its index`, so `f->a0` in C is the `a0` the interrupted code had.

```text
 high addresses   the interrupted code's stack
                  ───────────────────────────  sp on entry
                  ra   (slot 0)
                  gp   (slot 1)
                  ...
                  sp   (slot 30)   the sp the code had
                  sepc (slot 31)
                  sstatus (slot 32)
                  pad
                  ───────────────────────────  sp inside handle_trap, passed as f
 low addresses
```

## The entry stub

`trap.S` is written for you this lesson, and it is worth reading once, because it is the one place
where C is not available: there is no stack frame yet, and every register still belongs to someone
else. This is its shape, trimmed:

```asm
trap_entry:
    csrw sscratch, sp          # stash the old sp: we need a free register to do anything
    addi sp, sp, -8*34         # carve the frame out of the stack
    SAVE ra, 0                 # sd ra, 0(sp)
    SAVE gp, 1
    ...                        # every register except zero and sp
    csrr a0, sscratch
    SAVE a0, 30                # the old sp, parked in sscratch, goes in slot 30
    csrr a0, sepc
    SAVE a0, 31
    csrr a0, sstatus
    SAVE a0, 32

    mv a0, sp                  # argument: a pointer to the frame
    call handle_trap

    LOAD a0, 31
    csrw sepc, a0              # handle_trap may have changed it
    LOAD a0, 32
    csrw sstatus, a0
    LOAD ra, 0
    ...                        # every register back
    LOAD sp, 30                # the old sp comes back last
    sret
```

The trick is `sscratch`, a CSR the kernel can use as scratch space. `csrw sscratch, sp` frees `sp`
to be adjusted. And `sepc` and `sstatus` go through the frame too, which looks fussy but is the
reason a handler can **change** where the program resumes: it edits `f->sepc`, and the stub writes
that back before `sret`.

## The handler in C

`stvec` holds the address of the stub. Its low two bits select the mode; the address is 4-byte
aligned, so writing the plain address selects **direct** mode: every trap goes to that one address.
`w_csr(stvec, trap_entry)` is one `csrw stvec, ...`; the macro is in `kernel.h`.

The handler gets a pointer to the frame and reads the other CSRs it needs:

```c
#include "kernel.h"

void trap_init(void) {
    w_csr(stvec, trap_entry);
}

void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    uint64_t stval = r_csr(stval);
    puts("trap: scause="); put_hex(scause);
    puts(" sepc="); put_hex(f->sepc);
    puts(" stval="); put_hex(stval);
    puts("\n");
    f->sepc += 4;
}
```

The line that matters is `f->sepc += 4`. When an exception traps, `sepc` points at the instruction
that *caused* it. If the handler just returns, `sret` goes back to that same instruction, it faults
again, and the machine loops forever. The handler has to decide where to resume. For a fault the
kernel chooses to ignore, that is the next instruction. Every instruction in this build is 4 bytes
because the build left out the compressed extension, so `+ 4` is exact.

The demo `kmain` triggers a fault on purpose with `.word 0`: an all-zero word is not a valid
instruction on any RISC-V CPU, so it is the shortest possible illegal instruction.

```console
$ sh run.sh < /dev/null
before the trap
trap: scause=0x2 sepc=0x8020004c stval=0x0
survived the trap
$ llvm-objdump -d --no-show-raw-insn kernel.elf | grep -B3 -A3 "8020004c:"
80200040:      	auipc	a0, 0x0
80200044:      	addi	a0, a0, 0x524
80200048:      	jal	0x802000bc <puts>
8020004c:      	<unknown>
8020004e:      	<unknown>
```

`scause=0x2` is an illegal instruction. `sepc=0x8020004c` is exactly the address of the all-zero
word, right after the call that printed `before the trap`, and the disassembler agrees that it
cannot decode it. `stval` is zero because that is the faulting instruction's bits. The line that
follows, `survived the trap`, only appears because the handler stepped over the word and the stub
restored every register so `kmain` could carry on.

```quiz
id: traps-scause
question: "Which `scause` value is an interrupt rather than an exception?"
options:
  - text: "`0x8000000000000005`"
    correct: true
    why: "The top bit of `scause` is set for interrupts. The low bits, 5, name the supervisor timer."
  - text: "`0x2`"
    why: "A clear top bit means exception; 2 is an illegal instruction."
  - text: "`0xd`"
    why: "A load page fault, an exception."
  - text: "`0x8`"
    why: "An `ecall` from user mode, an exception. The 8 is the code, not the top bit."
explain: "Bit 63 of scause separates interrupts from exceptions. The handler tests `(int64_t)scause < 0`."
```

```quiz
id: traps-nostep
question: "A handler prints one line and returns without changing `f->sepc`. The kernel executes a single illegal instruction. What do you see?"
options:
  - text: "The same trap line printed over and over: `sret` returns to the faulting instruction, which traps again."
    correct: true
    why: "`sepc` still points at the instruction that faulted, so `sret` re-executes it."
  - text: "One trap line, then the kernel continues."
    why: "It would continue only if `sepc` pointed past the instruction."
  - text: "The CPU skips the instruction for you on `sret`."
    why: "`sret` goes to exactly `sepc`; skipping is the handler's job."
  - text: "A double fault that powers the machine off."
    why: "RISC-V has no double-fault machinery here; it just traps again."
explain: "A trap on an instruction that cannot succeed has to be resolved or stepped over, or it repeats forever."
```

```command
id: traps-stvec
question: "Write the C statement, using the course's `w_csr` macro, that makes `trap_entry` the trap vector."
accept: ["w_csr(stvec, trap_entry);", "w_csr(stvec, trap_entry)"]
pattern: '^w_csr\(\s*stvec\s*,\s*(\(uint64_t\)\s*)?trap_entry\s*\);?$'
placeholder: "w_csr(...)"
explain: "`stvec` is the supervisor trap-vector base address; the macro expands to `csrw stvec, ...`."
```

## Your turn

`trap.S` and the `kmain` that triggers the fault are written. The stub `trap.c` sets nothing and
handles nothing, so the first trap goes to address 0 and the kernel never gets past it.

```task
id: handle-a-trap
title: Install a trap handler
goal: |
  In `~/lab/project-kernel/kernel/trap.c`:

  - `trap_init` points `stvec` at `trap_entry`;
  - `handle_trap` prints one line `trap: scause=0x.. sepc=0x.. stval=0x..` (use `put_hex`), then
    moves `f->sepc` past the 4-byte faulting instruction.

  `kmain` runs an illegal instruction in the middle and prints `survived the trap` afterwards.
hints:
  - "`r_csr(scause)` and `r_csr(stval)` read the CSRs; `sepc` is already saved in `f->sepc`."
  - "Do not forget `puts(\"\\n\")`: `put_hex` prints the digits only."
  - "Change `f->sepc`, not the CSR: the stub writes the frame's copy back before `sret`."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_3
checks:
  - name: The fault reaches handle_trap as an illegal instruction
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^trap: scause=0x2 sepc=0x[0-9a-f]* stval=0x0'
    expect: "1"
  - name: The kernel resumes after the fault
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c 'survived the trap'
    expect: "1"
  - name: The handler runs exactly once, so sepc was advanced
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^trap:'
    expect: "1"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > trap.c <<'C'
  #include "kernel.h"

  void trap_init(void) {
      w_csr(stvec, trap_entry);
  }

  void handle_trap(struct trap_frame *f) {
      uint64_t scause = r_csr(scause);
      uint64_t stval = r_csr(stval);
      puts("trap: scause="); put_hex(scause);
      puts(" sepc="); put_hex(f->sepc);
      puts(" stval="); put_hex(stval);
      puts("\n");
      f->sepc += 4;
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **Not stepping over the instruction.** Delete `f->sepc += 4` and the run never ends: `trap: scause=0x2 sepc=0x8020004c stval=0x0` is printed again and again until `qemu-system-riscv64: terminating on signal 15 from pid 134323 (timeout)`.
- **Never setting `stvec`.** Without `w_csr(stvec, trap_entry)` the handler never runs: there is no `trap:` line at all, and `before the trap` appears over and over instead of `survived the trap`.
- **Writing the CSR instead of the frame.** `w_csr(sepc, ...)` inside the handler is overwritten when the stub reloads `sepc` from the frame. Edit `f->sepc`.
- **Compressed instructions.** If you build with `-march=rv64gc` an instruction can be 2 bytes, and `+ 4` skips half of the next one. The module's `build.sh` leaves the C extension out so a step of 4 is always right.
```

## What you have

The kernel survives an illegal instruction: the CPU saved where it was, the stub saved who it was,
C decided what to do, and `sret` carried on. The same path will carry a timer interrupt in the next
lesson, with one new branch in `handle_trap`.
