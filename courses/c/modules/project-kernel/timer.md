---
id: timer
title: The timer
summary: Ask the firmware for a timer interrupt, take it through the trap path, and count ticks to keep time.
minutes: 30
objectives:
  - Program the next timer deadline from the time CSR through an SBI call
  - Enable a supervisor timer interrupt in sie and sstatus
  - Recognize an interrupt in scause and re-arm the timer in the handler
sources:
  - title: RISC-V privileged specification
    url: https://riscv.org/technical/specifications/
  - title: Operating System in 1,000 Lines
    url: https://operating-system-in-1000-lines.vercel.app/en/
  - title: QEMU RISC-V virt machine
    url: https://www.qemu.org/docs/master/system/riscv/virt.html
resources:
  - title: "xv6: a simple, Unix-like teaching operating system"
    url: https://pdos.csail.mit.edu/6.828/2023/xv6/book-riscv-rev3.pdf
    kind: book
    note: Chapter 4 covers traps from timer interrupts and why xv6 yields on them.
---

The last lesson handled something the running code did to itself. A **timer interrupt** is the
first trap that comes from outside it: the hardware decides, at a moment the code did not choose,
that it is time to run the kernel. It is how a kernel gets control back from code that never gives
it up, and it is what gives the kernel a sense of time at all. Here it only counts; the process
lesson will use the same tick to know a slice has passed.

## A clock and a comparator

The RISC-V machine has a free-running counter you read with the `time` CSR. On this machine it
ticks at a fixed rate, and the firmware says which in its banner:

```console
$ timeout 10 qemu-system-riscv64 -nographic -machine virt -bios default -kernel kernel.elf < /dev/null | grep -E "Timer Device|ISA Extensions"
Platform Timer Device       : aclint-mtimer @ 10000000Hz
Boot HART ISA Extensions    : sstc,zicntr,zihpm,zicboz,zicbom,sdtrig,svadu
```

10 MHz, so 100,000 counts are 10 ms. A **timer interrupt** fires when `time` reaches a value the
kernel stored in a comparator. The comparator is a machine-mode register an S-mode kernel cannot
write directly, so you ask the firmware: the SBI **TIME** extension (`0x54494D45`, function 0,
`set_timer`) takes the absolute deadline in `a0`. The firmware stores it, and when `time` passes it
the hart takes a supervisor timer interrupt.

The key detail is that the deadline is **absolute**. "Fire in 10 ms" is `now + 100000`, and the
firmware only ever sees the sum. That makes a periodic tick a one-liner: each time the interrupt
arrives, ask for `now + INTERVAL` again.

## Three switches

An interrupt reaches the trap handler only if every gate on the way is open:

```text
 timer fires ──▶ sip.STIP set ──▶ sie.STIE ? ──▶ sstatus.SIE ? ──▶ trap to stvec
   (firmware)     (pending)       (this source      (interrupts on
                                    enabled)          at all)
```

`sie` has one enable bit per interrupt source; `STIE`, bit 5, is the supervisor timer. `sstatus.SIE`,
bit 1, is the global switch for supervisor-mode interrupts. The hardware clears `SIE` when it takes
a trap, so a handler cannot be interrupted by the next tick, and `sret` puts it back from `SPIE`.
Nothing in this kernel turns interrupts on until the timer lesson does it, which is why the previous
lessons never saw one.

When the interrupt is taken, `scause` has its top bit set and the low bits say which source. The
supervisor timer is interrupt 5, so `scause = 0x8000000000000005`. The trap handler grows one
branch in front of the exception code:

```c
void handle_trap(struct trap_frame *f) {
    uint64_t scause = r_csr(scause);
    if ((int64_t)scause < 0) {              /* top bit set: an interrupt, not an exception */
        if ((scause & 0xff) == 5) timer_tick();
        return;
    }
    ...
```

Casting to `int64_t` turns "top bit set" into "negative", which is the cheapest test. This new
`trap.c` is written for you; the interrupt branch calls `timer_tick`, which is yours. An interrupt
needs no `sepc += 4`: unlike an exception, the interrupted instruction did not fail, so `sret`
should resume at it.

## The timer driver

`timer.c` has three jobs: arm the first deadline and enable the gates, count a tick, and re-arm.

```c
#include "kernel.h"

#define INTERVAL 100000      /* 10 ms at the virt machine's 10 MHz time base */

volatile uint64_t ticks;

static uint64_t now(void) {
    return r_csr(time);
}

void timer_init(void) {
    sbi_set_timer(now() + INTERVAL);
    w_csr(sie, r_csr(sie) | SIE_STIE);
    w_csr(sstatus, r_csr(sstatus) | SSTATUS_SIE);
}

void timer_tick(void) {
    ticks++;
    sbi_set_timer(now() + INTERVAL);
}
```

`ticks` is `volatile` because the interrupt handler writes it behind the back of the loop that
reads it. Without `volatile` the compiler can hoist the load out of `kmain`'s loop and spin forever
on a stale copy. The demo `kmain` waits with `wfi`, which sleeps the hart until an interrupt, and
prints each tick it sees:

```console
$ sh run.sh < /dev/null
tick 1
tick 2
tick 3
uptime: 30 ms
```

Three ticks at 10 ms each is 30 ms of **uptime**, computed as `ticks * 10`. That is all a kernel
clock is: a counter incremented by an interrupt at a known rate. Its resolution is the tick, and
it drifts only as much as the firmware's counter does.

```quiz
id: timer-absolute
question: "`sbi_set_timer(now() + INTERVAL)` is called in `timer_tick`. What happens if it is called with just `INTERVAL` instead?"
options:
  - text: "The deadline `100000` is already in the past, so the interrupt fires again immediately, over and over."
    correct: true
    why: "The deadline is an absolute value of the `time` counter. A small number is long past, so the comparator is already satisfied."
  - text: "The timer fires once, 10 ms from now."
    why: "That would be a relative deadline; `set_timer` takes an absolute one."
  - text: "The call is rejected with an error and no interrupt fires."
    why: "Any 64-bit value is accepted; a past one just fires at once."
  - text: "The timer fires every 100000 counts, as intended."
    why: "Only if the argument were added to the current time."
explain: "set_timer compares against the free-running counter, so a periodic timer must add the interval to the current time each time."
```

```quiz
id: timer-gates
question: "`timer_init` sets `STIE` in `sie` but forgets to set `SIE` in `sstatus`. What does the kernel print?"
options:
  - text: "Nothing: the interrupt is pending but never taken, so `ticks` stays 0 and the loop sleeps in `wfi` until `timeout` kills QEMU."
    correct: true
    why: "Both gates must be open. With the global `SIE` clear, `wfi` is woken by the pending interrupt but no trap happens, and the loop sees no new tick."
  - text: "`tick 1`, `tick 2`, `tick 3` as usual."
    why: "No trap happens without `sstatus.SIE`, so `timer_tick` never runs."
  - text: "A trap line with scause 0x8000000000000005."
    why: "That line would require the handler to run, which needs both gates open."
  - text: "A compile error."
    why: "It is valid code; the behaviour is the problem."
explain: "An interrupt needs its source enabled in sie and interrupts enabled in sstatus. The hardware ANDs the two."
```

## Your turn

The stub `timer.c` declares `ticks` and two empty functions. The trap handler, the demo `kmain`
and everything else are in place.

```task
id: tick-tock
title: Take timer interrupts
goal: |
  In `~/lab/project-kernel/kernel/timer.c`:

  - `timer_init` asks SBI for the first deadline (`time` plus `INTERVAL`), sets `STIE` in `sie`,
    and sets `SIE` in `sstatus`;
  - `timer_tick` increments `ticks` and asks for the next deadline.

  `kmain` waits for three ticks, prints each, then prints `uptime: 30 ms` and shuts down.
hints:
  - "`r_csr(time)` reads the counter; `sbi_set_timer(r_csr(time) + INTERVAL)` arms the comparator."
  - "`w_csr(sie, r_csr(sie) | SIE_STIE)` sets one bit without clearing the others."
  - "Without the re-arm in `timer_tick` there is exactly one interrupt, and then a storm of the same one."
folder: /home/learner/lab/project-kernel/kernel
setup: |
  @include shared/kernel.sh
  prepare_4
checks:
  - name: Three ticks are counted
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^tick [123]'
    expect: "3"
  - name: Uptime is three ticks of 10 ms
    run: |
      cd /home/learner/lab/project-kernel/kernel && sh build.sh && sh run.sh < /dev/null | grep -c '^uptime: 30 ms'
    expect: "1"
solution: |
  cd ~/lab/project-kernel/kernel
  cat > timer.c <<'C'
  #include "kernel.h"

  #define INTERVAL 100000      /* 10 ms at the virt machine's 10 MHz time base */

  volatile uint64_t ticks;

  static uint64_t now(void) {
      return r_csr(time);
  }

  void timer_init(void) {
      sbi_set_timer(now() + INTERVAL);
      w_csr(sie, r_csr(sie) | SIE_STIE);
      w_csr(sstatus, r_csr(sstatus) | SSTATUS_SIE);
  }

  void timer_tick(void) {
      ticks++;
      sbi_set_timer(now() + INTERVAL);
  }
  C
  sh build.sh && sh run.sh < /dev/null
```

```mistakes Common mistakes
- **Not re-arming.** Delete the `sbi_set_timer` call in `timer_tick` and the run prints nothing: the interrupt stays pending, `sret` takes it again at once, and `kmain` never gets to run. All you see is `qemu-system-riscv64: terminating on signal 15 from pid 135159 (timeout)`.
- **Forgetting `sstatus.SIE`.** With only `STIE` set the same silent hang appears (`terminating on signal 15 ... (timeout)`): the interrupt is pending but never taken.
- **A relative deadline.** `sbi_set_timer(INTERVAL)` is a time in the past, so the tick storm starts at once.
- **No `volatile` on `ticks`.** The handler's writes are invisible to an optimizing compiler looking at `kmain`'s loop in isolation.
```

## What you have

The kernel now has two sources of traps, a fault it caused and a tick it did not, one handler, and
a clock. It also has something quiet but important: sooner or later every piece of the kernel will
be running when a tick arrives, so the stub's save-everything discipline is no longer a nicety.
