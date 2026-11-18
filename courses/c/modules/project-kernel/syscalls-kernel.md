---
id: syscalls-kernel
title: System calls
summary: Run a program in user mode on the page you mapped, trap into the kernel with ecall, and answer with a result.
minutes: 45
objectives:
  - Enter user mode with sret and explain what sstatus, sepc and sscratch must hold first
  - Describe how the trap entry tells a user trap from a kernel trap and switches stacks
  - Implement a system call dispatch that reads the number from a7 and returns through a0
sources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
resources:
  - title: RISC-V ELF psABI
    url: https://github.com/riscv-non-isa/riscv-elf-psabi-doc
    kind: reference
    note: The calling convention user code follows when it makes a call.
---

Everything the kernel has done so far, a user program could not. Writing to the UART, changing
`satp`, reading `time` are privileged. A program running in **user mode** (U-mode) that tries any of
them traps. That is the point: the kernel is the only thing that touches the hardware, and a program
that wants a service has to ask. The request is a **system call**: an `ecall` instruction that is
deliberately an exception, with a number and arguments in registers. This lesson builds both
halves: the kernel's door, and a first user program that knocks.

## Three modes, one instruction

You have been in S-mode since OpenSBI handed over. A user program runs in U-mode, which differs in
two ways that matter. It cannot execute privileged instructions or touch CSRs, and it can only
reach pages whose page table entry has the `U` bit set (the kernel's own pages do not, so it
cannot even read them). A system call is `ecall` executed in U-mode: it traps with
`scause = 8`, `sepc` pointing at the `ecall` itself.

The calling convention is a contract between user programs and the kernel, written down nowhere but
in `kernel.h`:

```text
a7   the system call number
a0   the argument  (and, on return, the result)

SYS_PUTCHAR 1   write the byte in a0 to the console        returns 0
SYS_GETCHAR 2   read one byte, or -1 if none has arrived   returns the byte
SYS_TICKS   3   timer ticks since boot                     returns the count
SYS_EXIT    4   end this process                           does not return
```

## Two stacks, two kinds of trap

The trap entry from lesson 3 had a quiet assumption: the trap happened in the kernel, so `sp` is a
kernel stack and the stub may push onto it. A trap from U-mode breaks that. `sp` is the *user's*
stack, which the kernel must never trust (it could be anything, even a kernel address) and cannot
rely on being mapped. A trap from user mode must switch to a kernel stack before storing a thing.

The mechanism is `sscratch` again, with a convention: **`sscratch` is 0 while the CPU runs kernel
code, and holds the process's kernel stack top while it runs user code.** The new entry stub swaps
it with `sp` in one instruction and looks at what came out:

```asm
trap_entry:
    csrrw sp, sscratch, sp     # sp <-> sscratch, atomically
    bnez sp, 1f                # sp != 0: sscratch held a kernel stack, we came from user mode
    csrr sp, sscratch          # sp == 0: we came from the kernel, take our own sp back
1:  addi sp, sp, -8*34
    ...                        # save everything, as before; the original sp is still in sscratch
    csrw sscratch, zero        # we are in the kernel now
    mv a0, sp
    call handle_trap
    ...
    csrr a0, sstatus
    andi a0, a0, 0x100         # SPP: which mode are we returning to?
    bnez a0, 2f                # 1 = supervisor: leave sscratch at 0
    addi a0, sp, 8*34
    csrw sscratch, a0          # returning to user: the kernel stack top, for the next trap
2:  ...
```

After the swap, a kernel trap leaves `sp` as zero, which is how it knows. On the way out, if the
saved mode (`sstatus.SPP`) says user, the stub puts the kernel stack top back in `sscratch`: the
frame sits at the very top of the stack, so that is `sp` plus the frame size. This `trap.S` and the
updated `trap.c` are written for you. `trap.c` gains one branch:

```c
if (scause == 8) {                  /* ecall from U-mode */
    handle_syscall(f);
    f->sepc += 4;                   /* step past the ecall, or it traps forever */
    return;
}
```

and one more: an exception that arrives from user mode (`f->sstatus & SSTATUS_SPP` clear) prints
the usual trap line and ends the process with `proc_exit`, because a user program that faults is
not something to skip over.

## Building a user program

A user program is not part of the kernel. It is a separate image with its own link address, loaded
into pages the kernel maps with the `U` bit. The build does three things the earlier lessons did
not:

```text
user.c  --clang-->  user.o  --ld.lld -T user.ld-->  user.elf    (linked at 0x1000000)
                            --ld.lld --oformat binary-->  user.bin  (just the bytes)
user_bin.S:  .incbin "user.bin"   puts those bytes in the kernel's .rodata
```

`user.ld` places `.text.start` first at `0x1000000`, matching `USER_BASE` in `kernel.h`. The binary
format is a flat copy of the memory image, with no headers, so loading it is a copy loop:

```console
$ readelf -h user.elf | grep Entry
  Entry point address:               0x1000000
$ wc -c user.bin
78 user.bin
$ llvm-objdump -d --no-show-raw-insn user.elf | grep -B1 -A3 ecall | head -12
 1000014:      	li	a7, 0x1
 1000018:      	ecall
 100001c:      	lbu	a0, 0x0(a1)
 1000020:      	addi	a1, a1, 0x1
 1000024:      	bne	a1, a2, 0x1000018 <start+0x18>
```

That is the user program's `putchar` loop: load `a7 = 1`, `ecall`. No libc: the stubs are inline
assembly, exactly the raw-syscall shape from the freestanding module, only the destination is
`ecall` instead of Linux's `syscall`. This is the first user program, `user.c`:

```c
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static void exit(void) { syscall(4, 0); }

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

__attribute__((section(".text.start"))) void start(void) {
    puts("hello from user mode\n");
    while (syscall(3, 0) < 2) ;                 /* SYS_TICKS: wait for two timer ticks */
    puts("two ticks passed\n");
    long c;
    while ((c = syscall(2, 0)) < 0 && syscall(3, 0) < 30) ;   /* SYS_GETCHAR, for a while */
    if (c >= 0) {
        puts("getchar: ");
        putchar((char)c);
        putchar('\n');
    } else {
        puts("getchar: none\n");
    }
    exit();
}
```

`start` is in the `.text.start` section so the linker puts it first. The program waits for two
timer ticks by polling `SYS_TICKS`, which is also a proof that timer interrupts are taken in user
mode, then tries `SYS_GETCHAR` for a while and exits.

## Entering user mode

There is no instruction "go to user mode". You get there by *returning*: `sret` jumps to `sepc` and
sets the mode from `sstatus.SPP`. So `user_main` lies to the hardware, setting up the registers
as if a trap had just come from a user program:

```c
static void user_main(void) {
    uint64_t sstatus = (r_csr(sstatus) & ~(SSTATUS_SIE | SSTATUS_SPP)) | SSTATUS_SPIE;
    uint64_t ktop = (uint64_t)current->stack + sizeof current->stack;
    asm volatile(
        "csrw sstatus, %0\n"        /* SPP=0: sret lands in user mode; SPIE=1: interrupts on there */
        "csrw sscratch, %1\n"       /* trap_entry finds this process's kernel stack here */
        "csrw sepc, %2\n"
        "mv sp, %3\n"
        "sret"
        :: "r"(sstatus), "r"(ktop), "r"(USER_BASE), "r"(USER_STACK_TOP) : "memory");
    __builtin_unreachable();
}
```

`SIE` is cleared first so no timer tick can arrive between writing `sscratch` (non-zero means "from
user") and `sret`. `kmain` loads `user.bin` into a fresh frame at `USER_BASE` with
`R|W|X|U`, maps a user stack page ending at `USER_STACK_TOP`, and creates a process whose entry is
`user_main`. The process is the one from the last lesson; it just happens to end in `sret`.

## The dispatch

The last piece is yours. `handle_syscall` gets the trap frame, so `f->a7` is the number and `f->a0`
the argument. The result goes back by **writing `f->a0`**: the stub restores all registers from the
frame before `sret`, so the user program sees the value in its own `a0` when `ecall` completes.

```console
$ sh run.sh < /dev/null
hello from user mode
two ticks passed
getchar: none
user program exited
$ printf 'q' | sh run.sh
hello from user mode
two ticks passed
getchar: q
user program exited
```

```quiz
id: sys-trace
question: "A user program executes the `ecall` at address `0x1000018` with `a7 = 1` and `a0 = 'h'`. What is `f->sepc` when `handle_syscall` runs, and what does `handle_trap` do with it afterwards?"
options:
  - text: "`0x1000018`, the `ecall` itself. After the handler returns, `handle_trap` adds 4 so execution resumes at `0x100001c`."
    correct: true
    why: "`sepc` is the address of the trapping instruction. Without `+ 4` the same `ecall` runs again."
  - text: "`0x100001c`, the instruction after the `ecall`, already."
    why: "The hardware records the address of the instruction that trapped, not the next one."
  - text: "`0x1000000`, the program's entry."
    why: "`sepc` is the exact instruction, not the start of the program."
  - text: "`0`: `sepc` is only used for interrupts."
    why: "It is set by every trap, exceptions included."
explain: "ecall is an exception: sepc names the ecall, so the handler steps over it."
```

```quiz
id: sys-two-stacks
question: "Why does the trap entry swap `sp` with `sscratch` instead of just pushing onto the current `sp`?"
options:
  - text: "From user mode `sp` is the user's stack, which the kernel must not trust or write to. `sscratch` supplies a kernel stack."
    correct: true
    why: "The user could point `sp` at kernel memory or at nothing; using it would let user code corrupt the kernel."
  - text: "Because `sp` is read only in S-mode."
    why: "`sp` is an ordinary register."
  - text: "To make the trap faster."
    why: "The swap is for safety, not speed."
  - text: "Because the user stack is too small."
    why: "Size is not the issue; trust is."
explain: "A trap from user mode must switch to a kernel-owned stack before storing a single byte."
```

## Your turn

`handle_syscall` is an empty stub. The loader, the trap code and the user program are in place.

```task
id: syscall-dispatch
title: Answer system calls
goal: |
  In `~/lab/project-kernel/kernel/syscall.c`, `handle_syscall(f)` switches on `f->a7`:

  - `SYS_PUTCHAR`: `uart_putc` the byte in `f->a0`, return `0`;
  - `SYS_GETCHAR`: return `uart_getc()` (`-1` if nothing has arrived) without waiting;
  - `SYS_TICKS`: return `ticks`;
  - `SYS_EXIT`: `proc_exit()`;
  - anything else: return `-1`.

  The results are returned by writing `f->a0`.
hints:
  - "Sign-extend the `int` from `uart_getc` before storing it into the 64-bit `a0`: `(uint64_t)(int64_t)uart_getc()`."
  - "`SYS_EXIT` does not return, so it needs no `break`."
  - "The user program loops until `SYS_TICKS` reaches 2; a stub that leaves `a0` alone never gets there."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_8
checks:
  - name: The user program prints through SYS_PUTCHAR
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^hello from user mode'
    expect: "1"
  - name: SYS_TICKS advances, so timer interrupts reach user mode
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^two ticks passed'
    expect: "1"
  - name: SYS_GETCHAR returns a typed byte
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'q' | sh run.sh | grep -c '^getchar: q'
    expect: "1"
  - name: SYS_EXIT ends the process cleanly, with no fault
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | tr -d '\r' | tr '\n' '|' | grep -c 'getchar: none|user program exited|$'
    expect: "1"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > syscall.c <<'C'
  #include "kernel.h"

  void handle_syscall(struct trap_frame *f) {
      switch (f->a7) {
      case SYS_PUTCHAR:
          uart_putc((char)f->a0);
          f->a0 = 0;
          break;
      case SYS_GETCHAR:
          f->a0 = (uint64_t)(int64_t)uart_getc();     /* -1 when nothing has arrived */
          break;
      case SYS_TICKS:
          f->a0 = ticks;
          break;
      case SYS_EXIT:
          proc_exit();
      default:
          f->a0 = (uint64_t)-1;
      }
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **A user program that reads kernel memory.** Adding `*(volatile int *)0x80200000 = 1;` to `user.c` gives `trap: scause=0xf sepc=0x1000034 stval=0x80200000` then `user process killed`: a store page fault, because the kernel's pages have no `U` bit. The kernel survived; the program did not.
- **Not stepping over the `ecall`.** If `handle_trap` skips `f->sepc += 4` for system calls, the `ecall` runs again and again. The first run prints `h`; the handler then wrote `0` into `a0`, so the following repeats print NUL bytes forever, until `qemu-system-riscv64: terminating on signal 15 from pid 139565 (timeout)`.
- **Returning the result in a C variable.** The value must be stored into `f->a0`. A `return` from `handle_syscall` goes nowhere: the stub never reads it.
- **Waiting inside `SYS_GETCHAR`.** Interrupts are off inside a trap, so a wait loop in the kernel stalls the clock. Return `-1` and let the user program decide to poll.
```

## What you have

A real boundary: a program in U-mode that cannot touch the UART or the kernel's memory, and a
kernel that does both on its behalf when asked. Four system calls are enough for the last piece.
Nothing about the kernel needs to change for it: all that is left is a better user program.
