---
id: core-dumps-and-crashes
title: "Core dumps and crashes"
summary: "What is left when a program crashes: the exit status of a signal, turning core files on with ulimit, finding the crash's function and line with gdb, taking a core of a running process, and where cores go on a machine with systemd-coredump."
minutes: 40
objectives:
  - Read a crash's exit status, and name the signals behind segmentation faults and aborts
  - Turn core files on with `ulimit -c`, read `core_pattern`, and list the reasons a core does not appear
  - Open a core in `gdb`, read `bt`, and move between frames with `frame` and `print`
  - Run a program under `gdb` without any core, and take a core or stack of a live process with `gcore` and `gstack`
  - Explain what `systemd-coredump` and `coredumpctl` do, and turn an address into a line with `addr2line`
sources:
  - title: "core(5)"
    url: https://man7.org/linux/man-pages/man5/core.5.html
  - title: "gdb(1)"
    url: https://man7.org/linux/man-pages/man1/gdb.1.html
  - title: "Debugging with GDB"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb/
  - title: "coredumpctl(1)"
    url: https://man7.org/linux/man-pages/man1/coredumpctl.1.html
  - title: "systemd-coredump(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-coredump.8.html
  - title: "addr2line(1)"
    url: https://man7.org/linux/man-pages/man1/addr2line.1.html
resources:
  - title: "Beej's Quick Guide to GDB"
    url: https://beej.us/guide/bggdb/
    kind: guide
    note: "A short walk through gdb for someone who has never used it."
---

## A crash

When a program does something the hardware or kernel will not allow, the kernel sends it a signal, and the default action is to end it. Here is a program that follows a null pointer, three functions down:

```sh runnable
mkdir -p ~/lab/inside/crash; cd ~/lab/inside/crash
cat > crash.c <<'C'
#include <stdio.h>
#include <string.h>
struct rec { char name[16]; int count; };
int total(struct rec *r) { return r->count + 1; }
int report(struct rec *r) { return total(r) * 2; }
int main(void) {
  struct rec *r = NULL;
  puts("starting");
  fflush(stdout);
  printf("%d\n", report(r));
  return 0;
}
C
gcc -g -O0 -o crash crash.c
```

**`-g`** keeps the function and variable names, and the line numbers, in the program. **`-O0`** turns off the optimiser, so the code stays close to the source. Run it:

```console runnable
$ ./crash; echo "status $?"
starting
Segmentation fault         ./crash
status 139
```

- **`Segmentation fault`** is the shell's report, not the program's. The program never got to say anything.
- **`139`** is 128 + 11, and signal 11 is `SEGV`. The rule from *Exit codes*: 128 + the signal's number.

| Signal | Status | What it usually means |
|---|---|---|
| `SEGV` (11) | 139 | a bad address: a null pointer, a use after free |
| `ABRT` (6) | 134 | the program gave up: `abort`, a failed `assert`, a corrupt heap |
| `BUS` (7) | 135 | an address that cannot be read, such as a mapped file that shrank |
| `FPE` (8) | 136 | integer division by zero |
| `ILL` (4) | 132 | an instruction this CPU does not have |

The default action of each one is to end the program and **dump core**: to write its whole memory and registers to a file, for a post-mortem. It did not say `(core dumped)`, so something stopped it.

## Turning core files on

Two settings decide. The first is a resource limit, as in *Resource limits*, and it is usually 0:

```console runnable
$ ulimit -c; ulimit -Hc
0
unlimited

$ cat /proc/sys/kernel/core_pattern
core
```

`ulimit -c` is the largest core file allowed, in blocks, so 0 means none. The hard limit, `-Hc`, says you may raise it. The second is **`core_pattern`**, which says where it goes, and `core` means a file by that name, in the program's current folder. Raise the limit, which lasts for this shell, and run it again:

```console runnable
$ ulimit -c unlimited; ./crash; echo "status $?"
starting
Segmentation fault         (core dumped) ./crash
status 139

$ ls -l core
-rw------- 1 learner learner 2158592 Nov  7 04:45 core
```

The mode is 600, for a good reason: **a core holds the program's whole memory**, passwords and keys included, so it deserves the care a secret does. **`file`** says what it is, and which program left it:

```console runnable
$ file core | cut -c1-110
core: ELF 64-bit LSB core file, ARM aarch64, version 1 (SYSV), SVR4-style, from './crash', real uid: 1000, eff

$ readelf -h core | grep -E "Type|Machine"; readelf -n core | head -n 8 | cut -c1-80
  Type:                              CORE (Core file)
  Machine:                           AArch64

Displaying notes found at file offset 0x00000430 with length 0x00000c48:
  Owner                Data size 	Description
  CORE                 0x00000188	NT_PRSTATUS (prstatus structure)
  CORE                 0x00000088	NT_PRPSINFO (prpsinfo structure)
  CORE                 0x00000080	NT_SIGINFO (siginfo_t data)
  CORE                 0x00000150	NT_AUXV (auxiliary vector)
  CORE                 0x00000296	NT_FILE (mapped files)
```

These notes are what a debugger reads: the registers, the signal and the list of files mapped.

`core_pattern` belongs to the whole kernel, so a container shares its host's. You read it, and you **do not change it** here. If yours starts with `|`, the kernel gives the core to a program instead of writing a file, as the last section of this lesson shows, and the next section's way of running under `gdb` needs no core at all.

## Reading a core with gdb

**`gdb`** is the GNU debugger. Give it the program, then the core. It normally opens a prompt of its own, and you type commands at it:

```console
$ gdb -q ./crash core
Core was generated by `./crash'.
Program terminated with signal SIGSEGV, Segmentation fault.
#0  0x0000aaaabf8a0874 in total (r=0x0) at crash.c:4
4	int total(struct rec *r) { return r->count + 1; }
(gdb) bt
#0  0x0000aaaabf8a0874 in total (r=0x0) at crash.c:4
#1  0x0000aaaabf8a0898 in report (r=0x0) at crash.c:5
#2  0x0000aaaabf8a08d4 in main () at crash.c:10
(gdb) quit
```

In this lesson you run the same commands from the command line, each with `-ex`, and **`-batch`** makes it exit at the end. `-q` drops the welcome, and `-iex "set debuginfod enabled off"` stops it asking whether to download debug files from the internet:

```console runnable
$ gdb -q -batch -iex "set debuginfod enabled off" -ex bt ./crash core 2>&1 | cut -c1-90
[New LWP 14403]
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
Core was generated by `./crash'.
Program terminated with signal SIGSEGV, Segmentation fault.
#0  0x0000aaaae4020874 in total (r=0x0) at crash.c:4
4	int total(struct rec *r) { return r->count + 1; }
#0  0x0000aaaae4020874 in total (r=0x0) at crash.c:4
#1  0x0000aaaae4020898 in report (r=0x0) at crash.c:5
#2  0x0000aaaae40208d4 in main () at crash.c:10
```

That is most of what you ever need. **`bt`**, for **backtrace**, reads the stack from the crash outward, and each line is a **frame**:

- **`#0`** is the function that crashed, `total`, at line 4 of `crash.c`, called with `r=0x0`. The value of `r` already says it: null.
- **`#1`** is the caller, `report`, at the line that called it.
- **`#2`** is `main`, line 10.

**`frame N`** moves to one of those, and **`info locals`** and **`list`** read what is there. To see what the code tried to read, `print`:

```console runnable
$ gdb -q -batch -iex "set debuginfod enabled off" -ex 'frame 2' -ex 'info locals' -ex 'list 8,11' ./crash core 2>&1 | tail -n 8 | cut -c1-90
4	int total(struct rec *r) { return r->count + 1; }
#2  0x0000aaaae40208d4 in main () at crash.c:10
10	  printf("%d\n", report(r));
r = 0x0
8	  puts("starting");
9	  fflush(stdout);
10	  printf("%d\n", report(r));
11	  return 0;

$ gdb -q -batch -iex "set debuginfod enabled off" -ex 'print r->count' ./crash core 2>&1 | tail -n 1
Cannot access memory at address 0x10
```

So `main` set `r` to null and passed it down, and `total` tried to read `count`. Address 0x10 is the 16 bytes of `name` past a null pointer. A small address like that nearly always means a field of a null pointer, and it tells you which field.

`gdb` needs the same program file that crashed. **Move the core to another machine, and you need the program and its libraries too.**

## Without a core

You do not need a core if you can make it crash again. **`run`** starts the program inside `gdb`, which stops when the signal arrives:

```console runnable
$ gdb -q -batch -iex "set debuginfod enabled off" -ex run -ex bt ./crash 2>&1 | cut -c1-90
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
starting

Program received signal SIGSEGV, Segmentation fault.
0x0000aaaaaaaa0874 in total (r=0x0) at crash.c:4
4	int total(struct rec *r) { return r->count + 1; }
#0  0x0000aaaaaaaa0874 in total (r=0x0) at crash.c:4
#1  0x0000aaaaaaaa0898 in report (r=0x0) at crash.c:5
#2  0x0000aaaaaaaa08d4 in main () at crash.c:10
```

The answer is the same, wherever `core_pattern` points. **`gdb -tui`**, or the `gdbtui` command, is the same debugger with the source in a window above the prompt, once you start to step through a program.

## With no symbols

A program as shipped has been optimised and stripped, and has no names to show:

```console runnable
$ gcc -O2 -o crash2 crash.c; strip crash2; ./crash2; gdb -q -batch -iex "set debuginfod enabled off" -ex bt ./crash2 core 2>&1 | tail -n 4 | cut -c1-100
starting
Segmentation fault         (core dumped) ./crash2
#0  0x0000aaaab6730728 in ?? ()
#1  0x0000ffffa40d2f1c in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#2  0x0000ffffa40d305c [PAC] in __libc_start_main () from /usr/lib/aarch64-linux-gnu/libc.so.6
#3  0x0000aaaab6730770 [PAC] in ?? ()
```

`??` is an address with no name to go with it, and the optimiser has also put `report` and `total` inside `main`, so those frames are gone. This is why distributions ship separate debug packages, and why you keep the `-g` build of anything you release. With the symbols, a raw address still works. **`nm`** gives each function's address, **`objdump -d`** shows its machine code, and **`addr2line`** turns an address back into a line:

```console runnable
$ nm crash | grep -E " T (main|report|total)"
00000000000008a4 T main
0000000000000884 T report
0000000000000868 T total

$ objdump -d --no-show-raw-insn --disassemble=total crash | tail -n 7 | cut -c1-60
 870:	ldr	x0, [sp, #8]
 874:	ldr	w0, [x0, #16]
 878:	add	w0, w0, #0x1
 87c:	add	sp, sp, #0x10
 880:	ret

Disassembly of section .fini:

$ addr2line -f -e crash 0x874
total
/home/learner/lab/inside/crash/crash.c:4
```

The crash address, ending `874`, is the `ldr` that reads from `x0` plus 16: `r->count`, with `r` in the `x0` register. So a raw address from a log, once you subtract where the program was loaded, leads you to a line.

**AddressSanitizer** is the compiler's version of all this. Build with **`-fsanitize=address`**, and the program reports where it crashed, without any core or debugger. It also catches overruns that a plain program would not notice until much later:

```console runnable
$ gcc -g -fsanitize=address -o crash3 crash.c; ./crash3 2>&1 | head -n 9 | cut -c1-90
starting
AddressSanitizer:DEADLYSIGNAL
=================================================================
==14581==ERROR: AddressSanitizer: SEGV on unknown address 0x000000000010 (pc 0xaaaade6a0c9
==14581==The signal is caused by a READ memory access.
==14581==Hint: address points to the zero page.
    #0 0xaaaade6a0c98 in total /home/learner/lab/inside/crash/crash.c:4
    #1 0xaaaade6a0cb8 in report /home/learner/lab/inside/crash/crash.c:5
    #2 0xaaaade6a0d18 in main /home/learner/lab/inside/crash/crash.c:10
```

```quiz
id: cd-bt
question: "`bt` prints `#0 total (r=0x0) at crash.c:4`, `#1 report`, `#2 main`. Where does the crash happen, and where do you look for the cause?"
options:
  - text: "It crashes in `total`, and the null came from further up, so read `report` and `main`"
    correct: true
  - "It crashes in `main`, since that frame is the last"
  - "It crashes in `total`, and that function must be where the bug is"
explain: "Frame 0 is where the signal happened. `r=0x0` was passed in, so the line that crashed is only the first place that noticed. Read upward until you find where the bad value came from."
```

```quiz
id: cd-addr
question: "A crash is at address `0x10`, on a program that was reading a struct. What is the likely reason?"
options:
  - text: "A null pointer: 0x10 is a field 16 bytes into a struct at address 0"
    correct: true
  - "Memory ran out"
  - "The kernel reserves the first 16 bytes"
explain: "The first pages of an address space are never mapped, to catch this mistake. A small address nearly always means a field of a null pointer, and the number says which field."
```

## A live process

**`gcore`** writes a core of a process that is still running, by attaching with `gdb`, and the process carries on. That is how to get a look at something stuck, without ending it:

```console runnable
$ sleep 300 &
[1] 14593

$ gcore -o snap $! 2>&1 | tail -n 3 | cut -c1-90
0x0000ffffadb08460 in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
Saved corefile snap.14593
[Inferior 1 (process 14593) detached]

$ ls -l snap.* | cut -c1-80; rm snap.*
-rw-r--r-- 1 learner learner 788184 Nov  7 04:45 snap.14593

$ ps -o pid,stat,comm -p $!
    PID STAT COMMAND
  14593 S    sleep
```

The process is still there. It paused for as long as the write took, which on a large program can matter. **`gstack`**, from the last lesson, is the quick version, printing only the stacks:

```console runnable
$ gstack $! 2>/dev/null | cut -c1-100
Thread 1 (Thread 0xffffadc8ff40 (LWP 14593) "sleep"):
#0  0x0000ffffadb08460 in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#1  0x0000ffffadb456fc in clock_nanosleep () from /usr/lib/aarch64-linux-gnu/libc.so.6
#2  0x0000ffffadb50480 [PAC] in nanosleep () from /usr/lib/aarch64-linux-gnu/libc.so.6
#3  0x0000aaaad5d122c4 [PAC] in ?? ()
#4  0x0000ffffadaa2f1c [PAC] in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#5  0x0000ffffadaa305c [PAC] in __libc_start_main () from /usr/lib/aarch64-linux-gnu/libc.so.6
#6  0x0000aaaad5d12430 [PAC] in ?? ()

$ kill $!
[1]+  Terminated                 sleep 300
```

## Why there is no core

When a program crashes and leaves nothing, go through these in order:

| Check | What to look for |
|---|---|
| `ulimit -c` | 0 in the shell or service that started it. For a service, it is `LimitCORE=` in its unit |
| `cat /proc/sys/kernel/core_pattern` | a `\|` means a program takes it, and any other path must exist and be writable |
| the current folder | a plain pattern needs write permission in the program's folder |
| a setuid program | `/proc/sys/fs/suid_dumpable` of 0 means no core, to protect its secrets |
| `/proc/PID/coredump_filter` | a bit mask of which kinds of memory go into the core, as with a huge shared segment left out |
| disk space | a full disk gives a cut-off core, or none |

## systemd-coredump

On most machines with systemd, `core_pattern` does not name a file. It looks like this, and the `|` hands each core to a program:

```text
|/usr/lib/systemd/systemd-coredump %P %u %g %s %t %c %h
```

The `%` codes are the PID, the user, the group, the signal, the time, the size limit and the hostname. **`systemd-coredump`** compresses each core, stores it in **`/var/lib/systemd/coredump`**, and logs an entry to the journal. On Ubuntu with Apport installed, the pattern starts `|/usr/share/apport/apport` instead, and crash reports appear in `/var/crash`.

**`coredumpctl`** is how you read them. It is not installed here, and this is what it looks like on a machine that has it:

```console
$ coredumpctl list
TIME                           PID  UID  GID SIG     COREFILE EXE               SIZE
Sat 2026-11-07 04:33:10 UTC  11050 1000 1000 SIGSEGV present  /usr/local/bin/app 54.2K

$ coredumpctl info 11050
$ coredumpctl debug 11050
```

- **`list`**: every crash the journal knows about, and `present` says the core is still stored.
- **`info PID`**: the details, with a stack if it can work one out.
- **`debug PID`**: opens `gdb` on it. You do not have to find the file.

**`/etc/systemd/coredump.conf`** sets what is kept: `Storage=external`, `none` or `journal`, `Compress=`, and `MaxUse=` for how much disk they may use. Old ones are cleared by `systemd-tmpfiles`, so a core you want should be copied with `coredumpctl dump PID -o FILE`.

## The commands in this lesson

| Command | What it does |
|---|---|
| `ulimit -c`, `ulimit -c unlimited` | reads and raises the core limit, for this shell |
| `cat /proc/sys/kernel/core_pattern` | where cores go |
| `file core`, `readelf -n core` | what a core is, and which program left it |
| `gdb PROGRAM core` | opens a core |
| `gdb -batch -ex CMD` | runs commands and exits |
| `bt`, `frame N`, `info locals`, `print X`, `list` | stack, move, locals, a value, the source |
| `run`, in `gdb` | runs the program under the debugger |
| `gdb -tui`, `gdbtui` | the same in a split screen |
| `gcore -o NAME PID` | a core of a running process |
| `gstack PID` | the stacks of a running process |
| `nm`, `objdump -d`, `addr2line -f -e FILE ADDR` | symbols, machine code, address to line |
| `gcc -g`, `-fsanitize=address` | keeps debug names; reports bad memory use |
| `coredumpctl list`, `info`, `debug`, `dump` | cores kept by `systemd-coredump` |

```mistakes
- **Setting `ulimit -c` in one terminal, and crashing it in another.** A limit belongs to a shell and what it starts. A service needs `LimitCORE=` in its unit.
- **Looking for a `core` file when `core_pattern` starts with `|`.** It went to a program. Check `coredumpctl`, or `/var/crash`.
- **Sending a core to someone without thinking.** It holds the program's memory, with whatever secrets it had.
- **Opening a core with a newer build of the program.** The addresses no longer match, and the backtrace is nonsense. Keep each release's `-g` build.
- **Stopping at frame 0.** That is where the crash was noticed. The cause is usually further up.
- **Reading `Segmentation fault` as the program's own message.** The shell printed it, from the exit status. A service's log may only say `status=11/SEGV`.
- **Leaving cores on a small disk.** Each is as large as the program's memory. Remove them, or set a limit.
```

## Practice

```task
id: cd-where
title: Find the line
goal: |
  `~/lab/inside/crash/parser` crashes when it runs. Find the function it crashes in, and the line of `parser.c`, and write them to `~/lab/inside/crash/where.txt` as one line: the function's name, a space, and the line number.
setup: |
  mkdir -p /home/learner/lab/inside/crash
  cd /home/learner/lab/inside/crash
  rm -f where.txt core
  printf '%s\n' '#include <stdio.h>' '#include <string.h>' 'static char *next_field(char *p) {' '  return strchr(p, 58);' '}' 'static int parse_line(char *line) {' '  char *f = next_field(line);' '  *f = 0;' '  return (int)strlen(line);' '}' 'int main(void) {' '  char buf[] = "no colon here";' '  printf("%d\n", parse_line(buf));' '  return 0;' '}' > parser.c
  gcc -g -O0 -o parser parser.c
hints:
  - '`gdb -q -batch -iex "set debuginfod enabled off" -ex run -ex bt ./parser` runs it and prints the stack.'
  - 'Frame `#0` is where it crashed, with its file and line at the end.'
  - 'The line holds `parse_line 8`, or whatever you find.'
checks:
  - name: where.txt names the function and the line
    run: |
      cat /home/learner/lab/inside/crash/where.txt 2>&1
    expect: parse_line 8
solution: |
  cd ~/lab/inside/crash
  gdb -q -batch -iex "set debuginfod enabled off" -ex run -ex bt ./parser 2>&1 | grep '^#0'
  echo "parse_line 8" > where.txt
  cat where.txt
```

```task
id: cd-status
title: Which signal ended it?
goal: |
  `~/lab/inside/crash/mystery` ends with an exit status of 128 and something. Run it, and write to `~/lab/inside/crash/signal.txt` the name of the signal that ended it, in capitals with no `SIG`, such as `SEGV`.
setup: |
  mkdir -p /home/learner/lab/inside/crash
  cd /home/learner/lab/inside/crash
  rm -f signal.txt
  printf '%s\n' '#include <assert.h>' 'int main(void) { int ready = 0; assert(ready); return 0; }' > mystery.c
  gcc -g -O0 -o mystery mystery.c
hints:
  - '`echo $?` right after it runs gives the status.'
  - 'Subtract 128, and `kill -l NUMBER` names the signal.'
checks:
  - name: signal.txt names the signal
    run: |
      cat /home/learner/lab/inside/crash/signal.txt 2>&1
    expect: ABRT
solution: |
  cd ~/lab/inside/crash
  ./mystery
  kill -l $(($? - 128)) > signal.txt
  cat signal.txt
```

```task
id: cd-gcore
title: A core of something still running
goal: |
  A program called `steady` is running. Without stopping it, write a core of it to a file whose name starts with `~/lab/inside/crash/steady-core`.
setup: |
  mkdir -p /home/learner/lab/inside/crash
  cd /home/learner/lab/inside/crash
  rm -f steady-core*
  pkill -u learner -x steady
  printf '%s\n' '#include <unistd.h>' 'int main(void) { for (;;) sleep(100); }' > steady.c
  gcc -g -O0 -o steady steady.c
  setsid -f ./steady < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do pgrep -u learner -x steady > /dev/null && break; sleep 0.1; done
hints:
  - '`gcore -o NAME PID` writes `NAME.PID`.'
  - '`pgrep -x steady` gives the PID.'
checks:
  - name: a core file is there
    run: |
      f=$(ls /home/learner/lab/inside/crash/steady-core* 2>/dev/null | head -n 1)
      if [ -z "$f" ]; then echo no steady-core file; else file "$f" | grep -o 'core file'; fi
    expect: core file
  - name: steady is still running
    run: |
      ls /home/learner/lab/inside/crash/steady-core* > /dev/null 2>&1 && pgrep -c -u learner -x steady
    expect: "1"
solution: |
  cd ~/lab/inside/crash
  gcore -o steady-core "$(pgrep -u learner -x steady)"
  ls steady-core*
```
