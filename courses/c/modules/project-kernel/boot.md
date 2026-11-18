---
id: boot
title: Booting on QEMU
summary: Write the smallest kernel that runs, link it at the address the firmware jumps to, and make it greet you over the serial port.
minutes: 30
objectives:
  - Lay out a kernel image with a linker script and a boot stub that sets the stack and clears bss
  - Write a byte to the UART at 0x10000000 through a volatile pointer
  - Ask the firmware to power the machine off with an SBI call
sources:
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
resources:
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
    kind: book
    note: The book this project is scoped down from; chapter 2 covers the boot.
---

Every program you have written so far had a floor under it: a kernel that loaded it, gave it a
stack, zeroed its globals, and handed it `main`. This module removes the floor. You will write the
kernel, nine pieces in nine lessons, into **one** folder, `~/lab/project-kernel/kernel`, and by the
end it boots, takes interrupts, manages memory, runs a user program in user mode and answers
commands you type. This first piece does the least a kernel can do: start, say hello, stop.

The target is **RISC-V 64**, running under **QEMU**'s `virt` machine. The node you work on is x86-64,
so you will cross-compile with `clang` and run the result with `qemu-system-riscv64`. Nothing in
this module touches real hardware, and everything the kernel prints is real output from that
emulated machine.

## What happens before your first instruction

You never power on a bare CPU and jump into your code. On the `virt` machine the first thing to run
is **OpenSBI**, a small firmware in the most privileged mode, **M-mode**. It sets up the machine,
prints its banner, and then jumps to your kernel in **S-mode** (supervisor mode), the mode an
operating system lives in. Where it jumps is a convention: `0x80200000`, the start of RAM plus 2 MiB
so the firmware keeps the first 2 MiB for itself.

```text
physical address   what is there
0x00100000         test finisher (writing here powers the machine off)
0x10000000         UART (ns16550a), the serial port
0x80000000         RAM starts; OpenSBI lives here
0x80200000         your kernel: the first instruction is here
0x80xxxxxx         your stack, then free RAM
```

None of those are virtual addresses. There is no paging yet: a pointer is a physical address, and
`*(volatile uint8_t *)0x10000000 = 'A'` is a store to a device, not to memory. That is **MMIO**,
memory-mapped input and output, and it is how a kernel talks to every device.

The firmware also gives you something for free: **SBI**, the supervisor binary interface. An
`ecall` from S-mode traps into OpenSBI, which does what you ask. You will use it twice: now, to power
the machine off, and in the timer lesson, to ask for a timer interrupt.

## The image: a linker script and a boot stub

The earlier course showed linker scripts. Here one decides where the kernel lives. This is the whole
script, `kernel.ld`; the setup writes it for you.

```ld
ENTRY(boot)

SECTIONS {
    . = 0x80200000;
    __kernel_base = .;

    .text : { KEEP(*(.text.boot)) *(.text .text.*) }
    .rodata : ALIGN(8) { *(.rodata .rodata.*) }
    .data : ALIGN(8) { *(.data .data.*) }
    .bss : ALIGN(8) {
        __bss = .;
        *(.bss .bss.* COMMON)
        __bss_end = .;
    }

    . = ALIGN(16);
    . += 64 * 1024;
    __stack_top = .;

    . = ALIGN(4096);
    __free_ram = .;
    . += 4 * 1024 * 1024;
    __free_ram_end = .;
}
```

`. = 0x80200000` sets the location counter, so the first section starts where OpenSBI jumps. `KEEP(*(.text.boot))`
puts the boot stub first in `.text`, so the entry address is the first byte of the image. After
`.bss` the script reserves a 64 KiB stack and names its top `__stack_top`, then 4 MiB of **free RAM**
that the physical-memory lesson will hand out in pages. These names are not variables: a linker
symbol *is* its address, which is why C code will take `__free_ram` as an array and never read it.

Now the boot stub, `boot.S`. It is the only code that runs before C can, so it does what a C
runtime would have done:

```asm
.section .text.boot
.global boot
boot:
    la sp, __stack_top
    la t0, __bss
    la t1, __bss_end
1:  bgeu t0, t1, 2f
    sd zero, 0(t0)
    addi t0, t0, 8
    j 1b
2:  call kmain
3:  wfi
    j 3b
```

It sets the stack pointer (a C function cannot run without a stack, and nothing else will set it),
zeroes `.bss` one 8-byte word at a time (the C promise that globals start at zero is a promise a
loader keeps, and here you are the loader), calls `kmain`, and parks the CPU with `wfi` if `kmain`
ever returns. Assembled and linked, the start of the image is exactly that:

```console
$ llvm-objdump -d --no-show-raw-insn kernel.elf | sed -n '5,17p'
0000000080200000 <boot>:
80200000:      	auipc	sp, 0x10
80200004:      	addi	sp, sp, 0x90

0000000080200008 <.Lpcrel_hi1>:
80200008:      	auipc	t0, 0x0
8020000c:      	addi	t0, t0, 0x88

0000000080200010 <.Lpcrel_hi2>:
80200010:      	auipc	t1, 0x0
80200014:      	addi	t1, t1, 0x80
80200018:      	bgeu	t0, t1, 0x80200028 <.Lpcrel_hi2+0x18>
8020001c:      	sd	zero, 0x0(t0)
```

`la` became an `auipc`/`addi` pair that computes an address relative to the program counter, which
works wherever the image sits.

## Compiling for a machine you are not on

The build is one `clang` line per file, kept in `build.sh` so you do not retype it:

```sh
clang --target=riscv64 -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany \
      -ffreestanding -nostdlib -fno-stack-protector -fno-pic -O1 -Wall -c kernel.c -o kernel.c.o
ld.lld -T kernel.ld -nostdlib boot.S.o kernel.c.o -o kernel.elf
```

`--target=riscv64` makes clang a cross-compiler. `-march=rv64im_zicsr` is the base 64-bit
instruction set plus integer multiply and the CSR instructions; it leaves out the compressed
extension on purpose, so every instruction is exactly 4 bytes and the trap lesson can step over one
with `+ 4`. `-mcmodel=medany` lets code reach any address in a 2 GiB window, which the kernel at
`0x80200000` needs. `-ffreestanding -nostdlib` is the model you know: no libc, no startup files.

```console
$ sh build.sh && echo built
built
$ readelf -h kernel.elf | grep -E "Machine|Entry"
  Machine:                           RISC-V
  Entry point address:               0x80200000
$ nm kernel.elf | sort | grep -E " (T|B) "
0000000080200000 T __kernel_base
0000000080200000 T boot
0000000080200034 T kmain
0000000080200090 B __bss
0000000080200090 B __bss_end
0000000080210090 B __stack_top
0000000080211000 B __free_ram
0000000080611000 B __free_ram_end
```

The kernel is 0x90 bytes. `__bss` equals `__bss_end`, so there is no uninitialized data and the
zeroing loop does nothing yet. The 64 KiB stack ends at `0x80210090` and free RAM is one 4 MiB block
from `0x80211000` to `0x80611000`.

## A kernel that speaks

The `virt` machine's UART is an **ns16550a**, the serial chip PCs used for decades. Its transmit
register is the byte at offset 0: store a character there and it appears on the serial line, which
`qemu -nographic` connects to your terminal. This is the whole `kernel.c`:

```c
#include <stdint.h>

#define UART0 0x10000000UL

static void uart_putc(char c) {
    *(volatile uint8_t *)UART0 = c;
}

static void puts(const char *s) {
    while (*s) uart_putc(*s++);
}

static void sbi_shutdown(void) {
    register long a0 asm("a0") = 0;      /* reset type: shutdown */
    register long a1 asm("a1") = 0;      /* reason: none */
    register long a6 asm("a6") = 0;      /* function 0: system_reset */
    register long a7 asm("a7") = 0x53525354;   /* extension "SRST" */
    asm volatile("ecall" : "+r"(a0), "+r"(a1) : "r"(a6), "r"(a7) : "memory");
}

void kmain(void) {
    puts("Hello, kernel!\n");
    sbi_shutdown();
    for (;;) asm volatile("wfi");
}
```

`uart_putc` stores through a `volatile uint8_t *`. `volatile` is not optional: without it the
compiler is free to merge or delete stores to an address it believes nobody reads, and the device
would see nothing. The `ecall` in `sbi_shutdown` follows the SBI calling convention: `a7` holds the
extension (`0x53525354` is the ASCII "SRST", system reset), `a6` the function, `a0` and `a1` the
arguments. Reset type 0 is shutdown.

Boot it. `-machine virt` picks the board, `-bios default` loads OpenSBI, `-kernel kernel.elf` loads
your image at its link address, and `-nographic` sends the serial port to your terminal. The
`timeout` is how you make sure a hung kernel never hangs your shell.

```console
$ timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null | head -n 3

OpenSBI v1.8
   ____                    _____ ____ _____
$ timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null | tail -n 3
Boot HART MIDELEG           : 0x0000000000001666
Boot HART MEDELEG           : 0x0000000000f4b509
Hello, kernel!
```

The banner is OpenSBI's; the last line is yours, and QEMU exited by itself because the SBI shutdown
worked. That `Domain0 Next Address : 0x0000000080200000` line a little further up the banner is the
firmware confirming where it jumped.

```quiz
id: boot-sp
question: "`boot` runs `la sp, __stack_top` before `call kmain`. What goes wrong if you remove that line?"
options:
  - text: "`kmain` runs with whatever `sp` the firmware left, so its stack frames land in memory the kernel does not own."
    correct: true
    why: "Nothing in a freestanding kernel sets `sp`. A C function pushes its frame the moment it runs, so a wrong `sp` corrupts memory or faults."
  - text: "The linker reports an undefined symbol."
    why: "`__stack_top` would simply be unused; the link would succeed."
  - text: "The compiler inserts a stack for you."
    why: "There is no runtime. Setting `sp` is the first job of the boot stub."
  - text: "Nothing: the CPU always starts with `sp` at the top of RAM."
    why: "Reset state is not defined that way, and OpenSBI uses its own stack."
explain: "The stack is the one thing C needs that only you can provide at boot. The stub sets it before any C code runs."
```

```quiz
id: boot-bss-trace
question: "The nm output shows `__bss` and `__bss_end` both at `0x80200090`. How many times does the zeroing loop store a word?"
options:
  - text: "None: `t0 >= t1` on the first test, so `bgeu` jumps straight to `call kmain`."
    correct: true
    why: "`t0` is `__bss` and `t1` is `__bss_end`. Equal addresses mean an empty section."
  - text: "Once, to write the first word."
    why: "The loop tests before it stores, so an empty range stores nothing."
  - text: "0x90 / 8 times."
    why: "0x90 is where the kernel ends, not the size of bss."
  - text: "Forever, because `__bss_end` is never reached."
    why: "`bgeu` is unsigned greater-or-equal; equal exits."
explain: "The check `bgeu t0, t1` is at the top of the loop. With an empty bss it falls out before the first store."
```

## Your turn

The stub is `kernel.c` with an empty `kmain`. Fill it in so the kernel prints `Hello, kernel!`
and powers the machine off. Everything else, `boot.S`, `kernel.ld` and `build.sh`, is in place.

```task
id: hello-kernel
title: Print a greeting and power off
goal: |
  In `~/lab/project-kernel/kernel`, `kernel.c` has the right includes and an empty `kmain`. Write the
  UART output and the shutdown:

  - `uart_putc(char c)` stores `c` through a `volatile uint8_t *` at `UART0`;
  - `puts` writes a NUL-terminated string with it;
  - `sbi_shutdown` makes the SRST `ecall` (`a7 = 0x53525354`, `a6 = 0`, `a0 = 0`, `a1 = 0`);
  - `kmain` prints `Hello, kernel!` and a newline, then shuts down.

  The check builds with `sh build.sh` and boots the image under QEMU.
hints:
  - "The `ecall` needs its arguments in specific registers: use `register long a7 asm(\"a7\") = ...` and pass them as inputs."
  - "Mark `a0` and `a1` as read-write (`+r`): the firmware returns an error code and a value in them."
  - "Only the stub's `kmain` needs to call `puts` and `sbi_shutdown`; the helper bodies are the rest of your work."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_1
checks:
  - name: The kernel builds and prints its greeting
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null | grep -c '^Hello, kernel!'
    expect: "1"
  - name: QEMU exits by itself, so the shutdown call worked
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null > /dev/null; echo $?
    expect: "0"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > kernel.c <<'C'
  #include <stdint.h>

  #define UART0 0x10000000UL

  static void uart_putc(char c) {
      *(volatile uint8_t *)UART0 = c;
  }

  static void puts(const char *s) {
      while (*s) uart_putc(*s++);
  }

  static void sbi_shutdown(void) {
      register long a0 asm("a0") = 0;      /* reset type: shutdown */
      register long a1 asm("a1") = 0;      /* reason: none */
      register long a6 asm("a6") = 0;      /* function 0: system_reset */
      register long a7 asm("a7") = 0x53525354;   /* extension "SRST" */
      asm volatile("ecall" : "+r"(a0), "+r"(a1) : "r"(a6), "r"(a7) : "memory");
  }

  void kmain(void) {
      puts("Hello, kernel!\n");
      sbi_shutdown();
      for (;;) asm volatile("wfi");
  }
  C
  sh build.sh && timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null | tail -n 1
```

```mistakes Common mistakes
- **Linking without the script.** `ld.lld -nostdlib boot.S.o kernel.c.o -o k2.elf` fails with `ld.lld: error: undefined symbol: __stack_top`, then the same for `__bss` and `__bss_end`, each `referenced by boot.S.o:(.text.boot+0x0)`. Those names are defined by `kernel.ld`, not by an object file; add `-T kernel.ld`.
- **Linking without `boot.S.o`.** `ld.lld -T kernel.ld -nostdlib kernel.c.o -o kernel.elf` only warns: `ld.lld: warning: cannot find entry symbol boot; not setting start address`. The image builds, QEMU loads it, and nothing prints.
- **A store the compiler removes.** Drop `volatile` from the UART pointer and an optimizing build may delete or merge the stores. The kernel then boots and stays silent.
- **No `timeout`.** A kernel that never shuts down leaves QEMU running until you press Ctrl-A then x. In scripts, always wrap it in `timeout 10`.
```

## What you have

A 144-byte kernel that owns the machine for as long as it runs: the firmware hands over at
`0x80200000`, your stub builds the one thing C needs, and a store to `0x10000000` is the only output
channel you have. Next the serial port stops being write-only.
