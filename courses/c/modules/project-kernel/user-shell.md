---
id: user-shell
title: A user shell
summary: Write the user program that reads commands over the serial line and runs them through system calls, and boot the finished kernel.
minutes: 40
objectives:
  - Write a freestanding user program that talks to the kernel only through ecall
  - Read a line with a polling system call and dispatch commands by comparing strings
  - Describe how the pieces of the finished kernel cooperate when one command runs
sources:
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
resources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
    kind: spec
    note: The privilege and trap machinery every lesson here used.
---

The kernel is finished. This lesson writes no kernel code. It writes the first program that is not
part of the kernel at all: a shell that prints a prompt, reads a line you typed over the serial
line, and runs it. Because the kernel offers four system calls, the shell is built from exactly
those: a loop of `ecall`s with some string handling. That makes it the best test the kernel could
ask for, since a bug anywhere in the stack shows up as a command that does not work.

## No libc, again

The shell runs in U-mode on the page `kmain` mapped, with the stack page below `USER_STACK_TOP`. It
has no `printf`, no `strcmp`, no `memcpy`, and no runtime to call `main`. You met this model in the
freestanding module; the only change is where the syscalls go. Everything the shell needs is
four wrappers over one `ecall`:

```c
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static long ticks(void) { return syscall(3, 0); }
static void exit(void) { syscall(4, 0); }

static int getchar(void) {
    long c;
    while ((c = syscall(2, 0)) < 0) ;
    return (int)c;
}
```

`getchar` is where the kernel's non-blocking design pays off. `SYS_GETCHAR` returns `-1` at once when
nothing has arrived, and the *program* loops. The loop runs in user mode with interrupts on, so the
timer keeps ticking while the shell waits, and `uptime` stays honest.

The kernel never echoes what you type; that is the shell's job, and the reason typed characters
appear on screen at all is that `read_line` sends each back with `putchar`.

## The shape of the shell

A shell is a loop of four steps: prompt, read a line, match it against a command, act.

```text
         ┌─────────────────────────────────────────────┐
         ▼                                             │
   puts("$ ") ─▶ read_line ─▶ command? ─▶ run it ──────┘
                      │
                getchar loop: ecall(2) until a byte
```

Each step is a few lines of C you have written before, without the library. Comparing strings is a
loop that walks both until a byte differs. A prefix test for `echo ` is the same loop that stops
when the prefix ends. Printing a number is the digit-by-digit conversion from `print.c`, done in
user space with `putchar`. A fixed buffer on the stack holds the line, and the reader never writes
past `max - 1`: the shell has a security boundary of its own, because whatever you pipe into it is
input from outside.

The four commands exercise the four system calls:

| command | what it does | system calls |
| --- | --- | --- |
| `help` | print the command list | `putchar` |
| `echo text` | print the text | `putchar` |
| `uptime` | print `ticks * 10` ms | `ticks`, `putchar` |
| `exit` | say `bye` and end | `putchar`, `exit` |

Anything else prints `unknown command: ...`. The finished program, with every helper:

```c
static long syscall(long n, long arg) {
    register long a0 asm("a0") = arg;
    register long a7 asm("a7") = n;
    asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
    return a0;
}

static void putchar(char c) { syscall(1, c); }
static long ticks(void) { return syscall(3, 0); }
static void exit(void) { syscall(4, 0); }

static int getchar(void) {
    long c;
    while ((c = syscall(2, 0)) < 0) ;
    return (int)c;
}

static void puts(const char *s) {
    while (*s) putchar(*s++);
}

static void put_dec(unsigned long v) {
    char buf[20];
    int n = 0;
    do { buf[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) putchar(buf[--n]);
}

static int starts_with(const char *s, const char *prefix) {
    while (*prefix) if (*s++ != *prefix++) return 0;
    return 1;
}

static int same(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

static void read_line(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = getchar();
        if (c == '\r' || c == '\n') break;
        if (n < max - 1) { buf[n++] = (char)c; putchar((char)c); }
    }
    buf[n] = 0;
    putchar('\n');
}

__attribute__((section(".text.start"))) void start(void) {
    char line[64];
    puts("kernel shell ready\n");
    for (;;) {
        puts("$ ");
        read_line(line, sizeof line);
        if (same(line, "help")) {
            puts("commands: help echo uptime exit\n");
        } else if (starts_with(line, "echo ")) {
            puts(line + 5);
            putchar('\n');
        } else if (same(line, "uptime")) {
            puts("uptime: ");
            put_dec(ticks() * 10);
            puts(" ms\n");
        } else if (same(line, "exit")) {
            puts("bye\n");
            exit();
        } else if (line[0]) {
            puts("unknown command: ");
            puts(line);
            putchar('\n');
        }
    }
}
```

Notice what is not here. There is no call to `exit` at the end of `start`: the `for (;;)` never
ends, and the only way out is the `exit` command. A user program that falls off the end of `start`
returns to whatever `ra` happens to hold.

## Boot it

Everything in the project now runs in one boot. The `uptime` value is the number of ticks the timer
interrupt has counted, so it changes from run to run:

```console
$ printf 'help\necho hi there\nuptime\nfoo\nexit\n' | sh run.sh
kernel shell ready
$ help
commands: help echo uptime exit
$ echo hi there
hi there
$ uptime
uptime: 10 ms
$ foo
unknown command: foo
$ exit
bye
user program exited
```

Trace what one of those lines cost. You type `echo hi there`. Each byte arrives in the UART's
receive register. The shell, in U-mode, executes `ecall` with `a7 = 2`; the CPU traps, and
`trap_entry` swaps onto the kernel stack and builds a frame. `handle_trap` sees `scause = 8` and calls
`handle_syscall`, which reads the UART line status register and the byte, stores it in `f->a0`, and
returns. `sret` goes back to the user program with the byte in `a0`, which the shell echoes with
`ecall` number 1, which writes it to the UART through `uart_putc`. That round trip happens once for
every character in every line. When `exit` arrives, `SYS_EXIT` calls `proc_exit`, the process
becomes a zombie, `yield` runs `kmain`'s loop, which sees no live process, prints
`user program exited` and asks OpenSBI to power off.

## The whole kernel

That is the kernel: nine pieces, written in one folder, in a few hundred lines.

```console
$ wc -l boot.S switch.S trap.S console.c print.c sbi.c trap.c timer.c pmm.c vm.c proc.c syscall.c kernel.c shell.c
 13 boot.S
 33 switch.S
 95 trap.S
 38 console.c
 20 print.c
 21 sbi.c
 29 trap.c
 20 timer.c
 34 pmm.c
 29 vm.c
 46 proc.c
 20 syscall.c
 42 kernel.c
 74 shell.c
514 total
```

Compare it with what a real kernel has and what is missing is mostly breadth. There is one hart, one
user process and no preemption between processes (the timer ticks, but only counts). There is no
file system, no way to load more than one program, no `fork`, no protection between two user
processes because there is only one. The design is the real one: every mechanism here is in xv6 and
in Linux, at a larger scale. Adding a second user process means a page table per process and a
`satp` write in the switch; adding preemption is calling `yield` from the timer branch of
`handle_trap`. Neither needs a new idea.

```quiz
id: shell-echo
question: "Who is responsible for showing you the characters you type into the shell?"
options:
  - text: "The shell itself: `read_line` calls `putchar` for every byte it keeps."
    correct: true
    why: "`SYS_GETCHAR` only reads a byte. Nothing in the kernel echoes, and the serial line has no terminal driver doing it."
  - text: "The kernel's `handle_syscall`, which echoes on every `SYS_GETCHAR`."
    why: "It returns the byte in `a0` and does not print it."
  - text: "QEMU, which echoes every byte it forwards."
    why: "When stdin is a pipe there is no terminal echo at all."
  - text: "The UART hardware, which loops received bytes back."
    why: "The ns16550a does that only in loopback mode, which is off."
explain: "In this machine a program sees only what it asks for. If the shell wants a typed character on screen, it prints it."
```

```quiz
id: shell-trace
question: "You type `echo hi` and press Enter. Counting only `SYS_PUTCHAR` calls made by the shell while it reads that line (not the output), how many are there?"
options:
  - text: "Seven: one per typed byte, and the newline is not printed by the shell."
    why: "`read_line` ends the line with `putchar('\\n')`, so there is an eighth call."
  - text: "Eight: seven for `echo hi`, one for the newline `read_line` prints when the line ends."
    correct: true
    why: "`read_line` echoes each of the 7 bytes it keeps, and then `putchar('\\n')` once when Enter arrives."
  - text: "Ten: the two prompt bytes count too."
    why: "The prompt `$ ` is printed before the line is read, and the question counts only the reading."
  - text: "Zero: the kernel echoes input."
    why: "The kernel never echoes."
explain: "Seven bytes kept and echoed, plus one newline."
```

## Your turn

The stub `shell.c` prints `kernel shell ready` and exits. Write the program: the prompt, the line
reader and the four commands. The kernel, the loader and `build.sh` are final: the build compiles
`shell.c` as the user program from now on.

```task
id: kernel-shell
title: Write the user shell
goal: |
  In `~/lab/project-kernel/kernel/shell.c`, after printing `kernel shell ready`, loop forever:

  - print `$ ` and read a line with `getchar` (stop on `'\r'` or `'\n'`, echo each kept byte, bound
    the buffer, print a newline when the line ends);
  - `help` prints `commands: help echo uptime exit`;
  - `echo TEXT` prints `TEXT`;
  - `uptime` prints `uptime: N ms` with `N = ticks() * 10`;
  - `exit` prints `bye` and calls `exit()`;
  - an empty line does nothing; anything else prints `unknown command: ` and the line.

  The checks pipe commands into the booted kernel.
hints:
  - "`getchar` loops until `SYS_GETCHAR` returns a non-negative byte; the syscall itself never waits."
  - "Write small helpers: `same(a, b)` for equality and `starts_with(s, prefix)` for `echo `, and `put_dec` that converts digit by digit."
  - "The `exit` command must call `exit()`: a `start` that returns leaves user mode through a fault."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_9
checks:
  - name: help lists the commands
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'help\nexit\n' | sh run.sh | grep -c '^commands: help echo uptime exit'
    expect: "1"
  - name: echo prints its argument
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'echo hi there\nexit\n' | sh run.sh | grep -c '^hi there'
    expect: "1"
  - name: uptime reads the kernel's tick count through a system call
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'uptime\nexit\n' | sh run.sh | grep -c '^uptime: [0-9][0-9]* ms'
    expect: "1"
  - name: Unknown commands are reported and exit ends the program cleanly
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'foo\nexit\n' | sh run.sh | tr -d '\r' | grep -c -E '^(unknown command: foo|bye|user program exited)$'
    expect: "3"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > shell.c <<'C'
  static long syscall(long n, long arg) {
      register long a0 asm("a0") = arg;
      register long a7 asm("a7") = n;
      asm volatile("ecall" : "+r"(a0) : "r"(a7) : "memory");
      return a0;
  }

  static void putchar(char c) { syscall(1, c); }
  static long ticks(void) { return syscall(3, 0); }
  static void exit(void) { syscall(4, 0); }

  static int getchar(void) {
      long c;
      while ((c = syscall(2, 0)) < 0) ;
      return (int)c;
  }

  static void puts(const char *s) {
      while (*s) putchar(*s++);
  }

  static void put_dec(unsigned long v) {
      char buf[20];
      int n = 0;
      do { buf[n++] = '0' + v % 10; v /= 10; } while (v);
      while (n) putchar(buf[--n]);
  }

  static int starts_with(const char *s, const char *prefix) {
      while (*prefix) if (*s++ != *prefix++) return 0;
      return 1;
  }

  static int same(const char *a, const char *b) {
      while (*a && *a == *b) { a++; b++; }
      return *a == *b;
  }

  static void read_line(char *buf, int max) {
      int n = 0;
      for (;;) {
          int c = getchar();
          if (c == '\r' || c == '\n') break;
          if (n < max - 1) { buf[n++] = (char)c; putchar((char)c); }
      }
      buf[n] = 0;
      putchar('\n');
  }

  __attribute__((section(".text.start"))) void start(void) {
      char line[64];
      puts("kernel shell ready\n");
      for (;;) {
          puts("$ ");
          read_line(line, sizeof line);
          if (same(line, "help")) {
              puts("commands: help echo uptime exit\n");
          } else if (starts_with(line, "echo ")) {
              puts(line + 5);
              putchar('\n');
          } else if (same(line, "uptime")) {
              puts("uptime: ");
              put_dec(ticks() * 10);
              puts(" ms\n");
          } else if (same(line, "exit")) {
              puts("bye\n");
              exit();
          } else if (line[0]) {
              puts("unknown command: ");
              puts(line);
              putchar('\n');
          }
      }
  }
  C
  sh build.sh && printf 'help\necho hi there\nuptime\nexit\n' | sh run.sh
```

```mistakes Common mistakes
- **Falling off the end of `start`.** If the `exit` command does `return;` instead of calling `exit()`, `start` returns through `ra`, straight into the kernel's address space: `bye`, then `trap: scause=0xc sepc=0x80200138 stval=0x80200138`, then `user process killed`. `scause=0xc` is an instruction page fault: a user program fetched from a page without the `U` bit.
- **Waiting in the kernel instead of the program.** If `SYS_GETCHAR` blocked, the timer would stop (interrupts are off in a trap) and `uptime` would freeze. The shell's `getchar` loop is the right place.
- **Sending input before OpenSBI is done.** Bytes piped straight into QEMU can be lost; the shell shows its prompt and sits there. `run.sh` waits for the banner to finish.
- **An unbounded line buffer.** A line longer than the buffer overruns the user stack. Keep `n < max - 1`.
```

## What you have

A kernel that boots, fields interrupts, owns its memory, runs a process in an address space with a
privilege boundary, and serves a program that you type commands to. Every line of it you either
wrote or read in this module, and every address in the output above can be traced back to a
register, a table or a pointer you set up yourself.
