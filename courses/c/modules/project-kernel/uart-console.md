---
id: uart-console
title: A UART console
summary: Turn the write-only serial port into a console that waits for the transmitter, reads keystrokes, and collects a line.
minutes: 30
objectives:
  - Poll the ns16550a line status register before writing or reading a byte
  - Translate newlines for a serial terminal and handle backspace
  - Feed input to a QEMU kernel from a script and read its reply
sources:
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
resources:
  - title: PC16550D UART datasheet
    url: https://www.ti.com/lit/ds/symlink/pc16550d.pdf
    kind: reference
    note: The register map and the line status bits this lesson polls.
---

Last lesson the kernel could only talk. A console is a conversation: the kernel has to wait until
the serial port will take another byte, notice when a byte arrives from the keyboard, and turn a run
of keystrokes into a line. Every later piece of the kernel reports through this one: the trap
handler prints the cause of a fault with it, and the shell at the end reads commands with it.

## The registers behind one address

The UART is not one byte, it is a small bank of byte-wide registers starting at `0x10000000`.
Only two matter here:

```text
offset  reading it              writing it
0       RBR: received byte      THR: byte to transmit
5       LSR: line status        (read only)

LSR bit 0 (0x01)  DR    a received byte is waiting in RBR
LSR bit 5 (0x20)  THRE  the transmitter can take another byte
```

Offset 0 is two registers sharing an address: a read returns the oldest received byte, a write
queues a byte to send. Last lesson's `uart_putc` ignored the status register and wrote straight
away. QEMU's virtual UART is fast enough that it works, but real hardware sends bits at the baud
rate, a byte takes about a tenth of a millisecond at 115200, and a write while the transmitter is
busy is lost. The honest loop reads LSR until THRE is set, then writes.

This is *polling*: the CPU spends cycles asking a device the same question until the answer
changes. It is wasteful and it is the simplest thing that works. The interrupt lessons later let
the CPU do something else while it waits; for the console, polling stays.

Reading is the mirror image. If DR is clear there is nothing to read, so `uart_getc` returns
`-1` instead of blocking. A function that blocks forever would be the wrong primitive: the shell
at the end polls it from user mode.

```c
static volatile uint8_t *const uart = (volatile uint8_t *)UART0;

int uart_getc(void) {
    if (!(uart[LSR] & LSR_RX_READY)) return -1;
    return uart[0];
}
```

`const` on the pointer, not the data: the address is fixed and the bytes behind it change under
you, so every `uart[...]` must be a real load. The `volatile` makes it so.

## Newlines and backspace

A serial line is a terminal, and a terminal wants *CR LF*, carriage return then line feed, to
start a new line. C's `'\n'` is only the line feed, so the staircase effect appears if you print it
raw: each line starts where the last one ended. The fix belongs in `uart_putc`: when it is given
`'\n'`, send `'\r'` first. Input goes the other way: Enter arrives as `'\r'` from a real terminal
and `'\n'` from a pipe, so `readline` accepts both.

Backspace arrives as byte `0x7f` (DEL) or `0x08` (`\b`). A terminal does not erase a character
because you sent a backspace; the kernel has to rewind the cursor, overwrite with a space and
rewind again. That is the three-byte sequence `"\b \b"`.

The reference `readline` collects into the caller's buffer, echoing each character back so you can
see what you typed (there is no tty line discipline in this machine), and returns the length:

```c
int readline(char *buf, int max) {
    int n = 0;
    for (;;) {
        int c = uart_getc();
        if (c < 0) continue;
        if (c == '\r' || c == '\n') { uart_putc('\n'); break; }
        if (c == 0x7f || c == '\b') {
            if (n > 0) { n--; puts("\b \b"); }
            continue;
        }
        if (n < max - 1) { buf[n++] = c; uart_putc(c); }
    }
    buf[n] = 0;
    return n;
}
```

Everything is bounded by `max - 1` so a long line cannot overrun the buffer: a kernel that trusts
its input is a kernel with an exploit.

## What this lesson's setup gives you

The pieces are now split across files, the way a real kernel is. The setup writes four of them and
you write `console.c`:

- `kernel.h`: one header with every declaration in the module, including the CSR macros the later
  lessons use. It declares functions that do not exist yet; that is fine until something calls them.
- `sbi.c`: the `ecall` wrapper from last lesson, now a function.
- `print.c`: `put_hex` and `put_dec`, so the kernel can print numbers without a `printf`.
- `kernel.c`: a `kmain` that prints a prompt, reads a line, and echoes it back with its length.

`build.sh` now compiles all of them. There is also `run.sh`, which boots the kernel and *feeds
its own stdin to the serial port*, so a check can type for you:

```sh
timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < $d/in > $d/out &
```

The script waits until OpenSBI's banner is complete before it sends anything. Bytes that arrive
earlier are lost: run the kernel with the input already waiting and the prompt appears, then nothing
happens, because the firmware reset the UART after the keystrokes were queued.

```console
$ printf 'hello world\n' | sh run.sh
console ready
> hello world
you typed: hello world (11 bytes)
$ printf 'abc\177\177d\n' | sh run.sh | cat -v
console ready^M
> abc^H ^H^H ^Hd^M
you typed: ad (2 bytes)^M
```

The second run shows the bytes the terminal really sees. `^M` is the CR that `uart_putc` added in
front of each newline, and each `^H ^H` is a backspace, a space, a backspace: two DELs removed `c`
and `b`, and `d` replaced them.

```quiz
id: uart-thre
question: "`uart_putc` loops on `uart[LSR] & LSR_TX_EMPTY` before it stores the byte. What is that bit telling the kernel?"
options:
  - text: "The transmit holding register is empty, so it will accept another byte."
    correct: true
    why: "THRE is bit 5 of the line status register. Writing before it is set can overwrite a byte still waiting to go out."
  - text: "A byte has arrived and is waiting to be read."
    why: "That is bit 0, DR, and `uart_getc` tests it."
  - text: "The cable is unplugged."
    why: "The line status register has no such bit."
  - text: "The kernel holds the UART lock."
    why: "There is no lock, and one hart polls the device."
explain: "Polling THRE is how a driver paces itself to a device slower than the CPU."
```

```quiz
id: uart-readline-trace
question: "`readline` is given these bytes, one per `uart_getc`: `a`, `b`, `0x7f`, `c`, `\\n`. What does the buffer hold and what does it return?"
options:
  - text: "`\"ac\"` and 2."
    correct: true
    why: "`a`, `b` stored (n=2), and the DEL rewinds to n=1, dropping `b`. `c` is stored at index 1, and the newline ends the line."
  - text: "`\"abc\"` and 3."
    why: "The DEL is not stored as a character. It moves `n` back by one."
  - text: "`\"a\"` and 1."
    why: "`c` is stored after the DEL, so the line is two characters."
  - text: "`\"ab\\x7fc\"` and 4."
    why: "A line discipline would not keep the DEL byte. This `readline` interprets it."
explain: "Backspace undoes one stored character, so the stream ab, DEL, c is the line ac."
```

## Your turn

The stub `console.c` writes bytes with no waiting, reads nothing and returns an empty line. Write
the four functions. The checks type into the kernel through `run.sh`.

```task
id: console
title: Write a polling UART console
goal: |
  In `~/lab/project-kernel/kernel/console.c`, make the console work:

  - `uart_putc` turns `'\n'` into `"\r\n"`, waits for `LSR_TX_EMPTY`, then writes the byte;
  - `uart_getc` returns `-1` if `LSR_RX_READY` is clear, otherwise the received byte;
  - `puts` writes a string;
  - `readline` reads until `'\r'` or `'\n'`, echoes what it keeps, deletes on `0x7f` or `'\b'` (and
    writes `"\b \b"`), never stores past `max - 1`, NUL-terminates and returns the length.

  The checks boot the kernel with `sh run.sh` and type lines into it.
hints:
  - "For the newline, call `uart_putc('\\r')` from inside `uart_putc` when `c == '\\n'`."
  - "`uart_getc` must not wait. The busy loop belongs in `readline`: `if (c < 0) continue;`."
  - "When the byte is backspace and `n > 0`, do `n--` and `puts(\"\\b \\b\")`, and when `n == 0`, do nothing."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_2
checks:
  - name: A typed line is read and echoed back with its length
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'hello world\n' | sh run.sh | grep -c 'you typed: hello world (11 bytes)'
    expect: "1"
  - name: Backspace removes the previous character
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'abc\177d\n' | sh run.sh | grep -c 'you typed: abd (3 bytes)'
    expect: "1"
  - name: Output lines end in CR LF
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && printf 'x\n' | sh run.sh | head -n 1 | od -An -c | grep -c '\\r'
    expect: "1"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > console.c <<'C'
  #include "kernel.h"

  #define LSR 5
  #define LSR_RX_READY 0x01
  #define LSR_TX_EMPTY 0x20

  static volatile uint8_t *const uart = (volatile uint8_t *)UART0;

  void uart_putc(char c) {
      if (c == '\n') uart_putc('\r');
      while (!(uart[LSR] & LSR_TX_EMPTY)) ;
      uart[0] = c;
  }

  int uart_getc(void) {
      if (!(uart[LSR] & LSR_RX_READY)) return -1;
      return uart[0];
  }

  void puts(const char *s) {
      while (*s) uart_putc(*s++);
  }

  int readline(char *buf, int max) {
      int n = 0;
      for (;;) {
          int c = uart_getc();
          if (c < 0) continue;
          if (c == '\r' || c == '\n') { uart_putc('\n'); break; }
          if (c == 0x7f || c == '\b') {
              if (n > 0) { n--; puts("\b \b"); }
              continue;
          }
          if (n < max - 1) { buf[n++] = c; uart_putc(c); }
      }
      buf[n] = 0;
      return n;
  }
  C
  sh build.sh && printf 'hello world\n' | sh run.sh
```

```mistakes Common mistakes
- *Forgetting the header.* A `kernel.c` without `#include "kernel.h"` fails with `error: call to undeclared function 'puts'; ISO C99 and later do not support implicit function declarations [-Wimplicit-function-declaration]`, once for each function it calls (`readline`, `put_dec` and `sbi_shutdown` as well). Clang treats a missing prototype as an error, which is what you want in a kernel.
- *Blocking in `uart_getc`.* If it spins until a byte arrives, the shell lesson cannot poll it from a user program. Keep it non-blocking and loop in the caller.
- *Typing before the firmware is done.* Piping input straight into `qemu` loses it: the run prints `console ready` and `> ` and then waits until `timeout` kills it (`qemu-system-riscv64: terminating on signal 15 from pid 133513 (timeout)`). `run.sh` waits for the banner first.
- *No `\r`.* Without the carriage return each line begins where the last one ended, which on a real terminal looks like a staircase.
```

## What you have

A kernel with a conversation: bytes out with flow control, bytes in without blocking, and a line
editor with backspace. It is polled, so the CPU is busy the whole time it waits. The next lesson
makes the CPU able to be interrupted, starting with the machinery that lets it recover from a
fault at all.
