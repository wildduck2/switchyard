---
id: tracing-with-bpf
title: "Tracing with BPF"
summary: "Asking the running kernel questions: what BPF is, finding probes with bpftrace -l, one-liners that trace system calls and file opens across the whole machine, histograms of sizes and latencies, kprobes, and why this costs so much less than strace."
minutes: 40
objectives:
  - Say what BPF does, and how tracing with it differs from `strace`
  - Find probes with `bpftrace -l`, and read a probe's arguments
  - Trace system calls and file opens across the whole system with one-liners
  - Build histograms of sizes and latencies with `hist()`
  - Write a small script, and end it after a chosen time
sources:
  - title: "bpftrace(8)"
    url: https://man7.org/linux/man-pages/man8/bpftrace.8.html
  - title: "bpftrace language documentation"
    url: https://bpftrace.org/docs/latest/language
  - title: "BPF Documentation"
    url: https://docs.kernel.org/bpf/index.html
resources:
  - title: "bpftrace one-liner tutorial"
    url: https://bpftrace.org/tutorial-one-liners
    kind: guide
    note: "Twelve lessons, one line each."
  - title: "BPF Performance Tools"
    url: https://www.brendangregg.com/bpf-performance-tools-book.html
    kind: book
    note: "The book on the subject, with hundreds of ready tools."
---

## A question for the kernel

`strace` tells you what one program is doing, and it slows that program badly: every system call stops, twice. `perf`, in the last lesson, only sees what's on a CPU right now. Neither one answers questions like these:

- Which program, anywhere on this machine, keeps opening a file that doesn't exist?
- How long do disk reads take, as a picture rather than an average?
- Who is calling `fsync`?

**BPF** answers them. It's a small virtual machine inside the Linux kernel. You give it a little program, the kernel checks that it's safe and can't crash or hang, compiles it to machine code, and attaches it to an event. When the event happens, your code runs, there in the kernel, then and there. It keeps its counts in kernel memory, so nothing has to cross to user space until you ask for the result. The same mechanism does the tracing here, and Cilium's networking and much else besides.

**`bpftrace`** is a small language over it, like `awk` for kernel events, and it's what's in this lesson:

```console runnable
$ vm

$ bpftrace --version
bpftrace v0.24.2

$ sudo bpftrace -e 'BEGIN { printf("hello from the kernel\n"); exit(); }'
Attaching 1 probe...
hello from the kernel
```

A program is a list of `probe { action }`, and `BEGIN` is a probe that fires once, at the start. This has to happen in the virtual machine since it reaches the whole of a kernel, and it needs root for the same reason.

## Finding probes

There are thousands of places to attach, and `-l` lists them. A wildcard narrows that down:

```console runnable
$ sudo bpftrace -l | wc -l
78412

$ sudo bpftrace -l 'tracepoint:syscalls:sys_enter_open*'
tracepoint:syscalls:sys_enter_open
tracepoint:syscalls:sys_enter_open_by_handle_at
tracepoint:syscalls:sys_enter_open_tree
tracepoint:syscalls:sys_enter_openat
tracepoint:syscalls:sys_enter_openat2
```

The first word is the kind of probe:

| Kind | Fires | Stable? |
| --- | --- | --- |
| `tracepoint:` | At a point the kernel's developers marked | Yes, so prefer these |
| `kprobe:`, `kretprobe:` | When a kernel function starts, or returns | No: functions change between kernels |
| `uprobe:`, `uretprobe:` | When a function in a program or library starts, or returns | With that program |
| `interval:s:N` | Every N seconds, on one CPU | Yes |
| `profile:hz:99` | 99 times a second, on every CPU | Yes |
| `BEGIN`, `END` | At the start and end of the trace | Yes |

`-lv` shows what a tracepoint gets as arguments:

```console runnable
$ sudo bpftrace -lv tracepoint:syscalls:sys_enter_openat
tracepoint:syscalls:sys_enter_openat
    int __syscall_nr
    int dfd
    const char * filename
    int flags
    umode_t mode
```

## Who opens what

Here's the first useful one. Every file opened by any program, while it runs. Ctrl-C ends it:

```console runnable
$ sudo timeout 3 bpftrace -e 'tracepoint:syscalls:sys_enter_openat { printf("%-14s %s\n", comm, str(args.filename)); }' & sleep 1; cat /etc/hostname > /dev/null; wait
Attaching 1 probe...
systemd-journal /proc/1422/cmdline
systemd-journal /proc/1422/status
cat            /etc/ld.so.cache
cat            /lib/x86_64-linux-gnu/libc.so.6
cat            /usr/lib/locale/locale-archive
cat            /etc/hostname
```

`comm` is the name of the current program, `args.filename` is the tracepoint's argument, and `str()` reads a string from the program's memory. `pid`, `tid`, `uid`, `cpu`, `nsecs` and `kstack` are available in the same way. You can see the `cat` from another shell, and it had no idea it was being traced.

`timeout` is what stops each of these on its own in this lesson. Typing Ctrl-C does the same. A **filter**, between slashes, keeps only some events:

```console
$ sudo bpftrace -e 'tracepoint:syscalls:sys_enter_openat /comm == "nginx"/ { printf("%s\n", str(args.filename)); }'
```

Failed opens are a good one, as a program that keeps looking for a file that isn't there can be costly and is otherwise invisible. The result is only known on the way out of the call, in `sys_exit_openat`, as `args.ret`:

```console runnable
$ sudo timeout 3 bpftrace -e 'tracepoint:syscalls:sys_exit_openat /args.ret < 0/ { printf("%s failed: %d\n", comm, args.ret); }' & sleep 1; cat /no/such/file 2> /dev/null; wait
Attaching 1 probe...
cat failed: -2
```

-2 is `ENOENT`, no such file. Knowing that it failed, you'd then want the name, which is only known on the way in. That's what's next.

## Counting

`@` starts a **map**, a variable that lives in the kernel. `@[key] = count()` counts per key, and it prints when the trace ends. So this is every system call, per program, across the machine:

```console runnable
$ sudo timeout 5 bpftrace -e 'tracepoint:raw_syscalls:sys_enter { @[comm] = count(); }'
Attaching 1 probe...

@[systemd-timesyn]: 3
@[sudo]: 62
@[timeout]: 91
@[systemd-journal]: 110
@[sshd]: 240
@[bpftrace]: 1120
```

Which system calls, for one program, in the same way:

```console runnable
$ sudo timeout 4 bpftrace -e 'tracepoint:syscalls:sys_enter_* /comm == "sshd"/ { @[probe] = count(); }' | tail -n 4
@[tracepoint:syscalls:sys_enter_close]: 12
@[tracepoint:syscalls:sys_enter_write]: 38
@[tracepoint:syscalls:sys_enter_read]: 41
@[tracepoint:syscalls:sys_enter_ppoll]: 41
```

The whole work is done in the kernel. Those counts cost one small increment per event, and nothing's printed until the end. This is why it's so different from `strace -c`: the numbers are about the same, and the cost isn't, as the end of this lesson measures.

## Histograms

Averages hide the interesting part. `hist()` puts values into power-of-two buckets, and draws them:

```console runnable
$ sudo timeout 4 bpftrace -e 'tracepoint:syscalls:sys_exit_read /args.ret > 0/ { @bytes = hist(args.ret); }' & sleep 1; dd if=/dev/zero of=/dev/null bs=4k count=100 status=none; dd if=/dev/zero of=/dev/null bs=64 count=200 status=none; wait
Attaching 1 probe...

@bytes:
[1]                    2 |                                                    |
[2, 4)                 0 |                                                    |
[4, 8)                 4 |@                                                   |
[8, 16)                6 |@                                                   |
[16, 32)              10 |@@                                                  |
[32, 64)              12 |@@@                                                 |
[64, 128)            200 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[128, 256)            14 |@@@                                                 |
[256, 512)             8 |@@                                                  |
[512, 1K)              9 |@@                                                  |
[1K, 2K)               6 |@                                                   |
[2K, 4K)               1 |                                                    |
[4K, 8K)             106 |@@@@@@@@@@@@@@@@@@@@@@@@@@@                         |
```

The two `dd` runs stand out at once, with everything else as background.

Latency is the classic use. That needs a start time and an end, and `@start[tid]` holds a time per thread, from the entry of a call to its exit. `delete` removes it once it's been used, so that the map doesn't keep growing. A script of more than one line is easier as a file. Here's how long reads through the filesystem take:

```sh runnable
mkdir -p ~/lab/bpf && cd ~/lab/bpf
cat > readlat.bt <<'EOD'
kprobe:vfs_read
{
    @start[tid] = nsecs;
}

kretprobe:vfs_read
/@start[tid]/
{
    @usecs[comm] = hist((nsecs - @start[tid]) / 1000);
    delete(@start[tid]);
}

interval:s:5
{
    exit();
}

END
{
    clear(@start);
}
EOD
```

```console runnable
$ cd ~/lab/bpf

$ sudo bpftrace readlat.bt & sleep 1; dd if=/etc/passwd of=/dev/null status=none; cat /etc/hostname /etc/os-release > /dev/null; wait
Attaching 4 probes...

@usecs[cat]:
[1]                    2 |@@@@@@@@@@@@@@@@@@@@@@@@@@                          |
[2, 4)                 4 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[4, 8)                 2 |@@@@@@@@@@@@@@@@@@@@@@@@@@                          |

@usecs[dd]:
[2, 4)                 2 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[4, 8)                 1 |@@@@@@@@@@@@@@@@@@@@@@@@@@                          |
```

`interval:s:5` ends it after five seconds, so no Ctrl-C is needed, and the `/@start[tid]/` filter skips any read that started before tracing did. Those are microseconds: reads from memory. A latency histogram of a real disk often has two humps, a fast one for cache hits, and a slow one for those that went to the disk, and that's something no average could tell you.

Because it uses a `kprobe`, that script depends on the kernel having a function named `vfs_read`, with this shape. It's a stable name, in practice, but others aren't. Prefer tracepoints when one exists.

## Who's calling

`kstack` is the kernel's call stack at that moment, and `ustack` is the program's. Using them as a key shows what led to an event:

```console runnable
$ sudo timeout 4 bpftrace -e 'kprobe:vfs_fsync_range { @[comm, kstack(3)] = count(); }' & sleep 1; sync /etc/hostname; python3 -c 'import os; f=open("/tmp/x","w"); f.write("a"); f.flush(); os.fsync(f)'; wait
Attaching 1 probe...

@[python3,
    vfs_fsync_range+1
    __x64_sys_fsync+52
    do_syscall_64+126
]: 1
@[sync,
    vfs_fsync_range+1
    __x64_sys_fsync+52
    do_syscall_64+126
]: 1
```

## How much it costs

Run the same work bare, under `strace`, and under `bpftrace` counting the same thing. `dd` with a one-byte block is about as hard on a tracer as anything can be:

```console runnable
$ time dd if=/dev/zero of=/dev/null bs=1 count=200000 status=none

real	0m0.412s
user	0m0.118s
sys	0m0.292s

$ time strace -c -o /dev/null dd if=/dev/zero of=/dev/null bs=1 count=200000 status=none

real	0m29.140s
user	0m7.201s
sys	0m20.122s

$ sudo timeout 20 bpftrace -e 'tracepoint:raw_syscalls:sys_enter /comm == "dd"/ { @ = count(); } interval:s:6 { exit(); }' > /dev/null & sleep 2; time dd if=/dev/zero of=/dev/null bs=1 count=200000 status=none; wait

real	0m0.611s
user	0m0.122s
sys	0m0.488s
```

| Run | Time |
| --- | --- |
| Bare | 0.4 s |
| `strace -c` | 29 s, or 70 times slower |
| `bpftrace` | 0.6 s, or 1.5 times slower |

Your numbers will differ, and the shape won't. `strace` stops the program at every call and switches to another process and back, and on a machine in production that alone can be an outage. BPF handles the event right there, in the kernel. That's the reason to reach for it on anything that matters. `strace` is still easier for one program on a machine you can afford to slow down.

There's more ready-made than `bpftrace` here. The `bpfcc-tools` and `bpftrace` packages come with dozens of finished tools, such as `execsnoop`, `opensnoop`, `biolatency` and `tcpconnect`. Before writing a script, see if somebody has already written it.

## Limits

| Limit | What it means |
| --- | --- |
| Needs root | Or `CAP_BPF` and `CAP_PERFMON`. In a locked-down kernel, it may be refused |
| The kernel's version matters | A `kprobe` on a function that was renamed doesn't attach |
| Maps can grow | A map keyed by something unbounded costs memory until the trace ends |
| A verifier checks each program | It rejects anything it can't prove safe: unbounded loops, for example |
| `printf` from a very busy probe can lose lines | Prefer counting and histograms |

## The commands

| Command | What it does |
| --- | --- |
| `bpftrace -l 'PATTERN'` | Finds probes |
| `bpftrace -lv PROBE` | Shows a tracepoint's arguments |
| `bpftrace -e 'PROGRAM'` | Runs a one-liner |
| `bpftrace FILE` | Runs a script |
| `@[comm] = count()` | Counts per program |
| `@ = hist(VALUE)` | A histogram |
| `/comm == "NAME"/` | A filter |
| `@start[tid] = nsecs` | Remembers the time for each thread |
| `interval:s:5 { exit(); }` | Stops after 5 seconds |
| `kstack`, `ustack` | The call stack, in the kernel or in the program |

```quiz
id: bt-strace
question: "Why does `bpftrace` slow a program far less than `strace`?"
options:
  - "It samples only one call in a hundred"
  - text: "Its code runs inside the kernel at each event, while `strace` stops the program and switches to another process at each call"
    correct: true
  - "It only works on idle machines"
  - "It runs on a different CPU"
explain: "Each traced call under `strace` costs several context switches. A BPF count costs a small increment."
```

```quiz
id: bt-kinds
question: "Which kind of probe should you prefer, and why, when both exist?"
options:
  - "`kprobe:`, because it's faster"
  - text: "`tracepoint:`, because it's a stable point the kernel's developers keep, while a `kprobe` on a function can break with a new kernel"
    correct: true
  - "`uprobe:`, because it's in user space"
  - "`interval:`, because it's regular"
explain: "A kprobe can attach to nearly any function, but those change names and shapes between versions."
```

```quiz
id: bt-map
question: "What does `@[comm] = count()` do?"
options:
  - "Prints each program's name as it runs"
  - text: "Keeps a count per program name in a map in the kernel, printed when the trace ends"
    correct: true
  - "Counts how many programs are installed"
  - "Writes a file per program"
explain: "`@` is a map, `[comm]` its key, and `count()` adds one each time the probe fires."
```

```quiz
id: bt-lat
question: "How does a script measure how long a kernel function takes?"
options:
  - "It calls `time`"
  - text: "It stores `nsecs` per thread in a `kprobe`, then subtracts in the matching `kretprobe`"
    correct: true
  - "It reads `/proc/uptime` twice"
  - "`hist()` works it out alone"
explain: "`@start[tid]` holds the start for that thread, and `delete` removes it to keep the map small."
```

```quiz
id: bt-hist
question: "Why use a histogram for disk latency, rather than an average?"
options:
  - "An average can't be computed in the kernel"
  - text: "It shows the shape: often two humps for cache hits and real disk reads, and a long slow tail, which one number hides"
    correct: true
  - "A histogram uses less memory than a number"
  - "It's always more accurate for each read"
explain: "An average of 1 ms and 10 ms requests describes a request that never happened."
```

```mistakes
- **Using `strace` in production on something busy.** It can slow a program by a factor of 50 or more. Trace with BPF.
- **Writing a `kprobe` when a tracepoint exists.** Your script stops working with the next kernel.
- **Printing from every event on a busy probe.** Count in the kernel, and print at the end. Lines get lost, and it costs far more.
- **Forgetting `delete()` in a latency script.** The map grows for as long as the trace runs.
- **Keying a map by something unbounded.** Per-PID or per-filename maps can grow large on a long trace.
- **Writing a script that already exists.** `execsnoop`, `opensnoop`, and `biolatency` are ready to run.
```

## Practice

Both tasks are scripts for the virtual machine that must stop themselves, since the checks run them while something else is happening.

```task
id: bt-opens
title: Count file opens per program
goal: |
  In the virtual machine, write a `bpftrace` script, `/home/learner/opens.bt`, that counts `openat` calls per program, for 3 seconds, then exits by itself and prints the counts.
setup: |
  vm stop
hints:
  - '`tracepoint:syscalls:sys_enter_openat { @[comm] = count(); }`.'
  - '`interval:s:3 { exit(); }` ends it.'
  - 'Try it with `sudo bpftrace /home/learner/opens.bt`, and run something else meanwhile.'
checks:
  - name: it counts a program that opens files
    run: |
      vm run 'bpftrace /home/learner/opens.bt > /tmp/opens.out 2>&1 & sleep 1.5; cat /etc/hostname > /dev/null; wait; grep -c "^@\[cat\]:" /tmp/opens.out'
    expect: |
      1
    timeout: 300
  - name: it stops by itself
    run: |
      vm run 'timeout 12 bpftrace /home/learner/opens.bt > /dev/null 2>&1; echo $?'
    expect: |
      0
solution: |
  vm run 'printf "%s\n" "tracepoint:syscalls:sys_enter_openat { @[comm] = count(); }" "interval:s:3 { exit(); }" > /home/learner/opens.bt'
```

```task
id: bt-missing
title: Catch failed opens
goal: |
  In the virtual machine, write `/home/learner/missing.bt`, which counts **failed** `openat` calls per program, for 3 seconds, then exits by itself.

  Check it against `cat /no/such/file`.
setup: |
  vm stop
hints:
  - 'The result is in `tracepoint:syscalls:sys_exit_openat`, as `args.ret`.'
  - 'A filter: `/args.ret < 0/`.'
checks:
  - name: it counts a failed open
    run: |
      vm run 'bpftrace /home/learner/missing.bt > /tmp/m.out 2>&1 & sleep 1.5; cat /no/such/file 2> /dev/null; wait; grep -c "^@\[cat\]:" /tmp/m.out'
    expect: |
      1
    timeout: 300
  - name: it ignores a successful open
    run: |
      vm run 'bpftrace /home/learner/missing.bt > /tmp/m2.out 2>&1 & sleep 1.5; true; wait; grep -c "^@\[tail\]:" /tmp/m2.out'
    expect: |
      0
  - name: it filters on the result
    run: |
      vm run 'grep -c "sys_exit_openat" /home/learner/missing.bt'
    expect: |
      1
solution: |
  vm run 'printf "%s\n" "tracepoint:syscalls:sys_exit_openat /args.ret < 0/ { @[comm] = count(); }" "interval:s:3 { exit(); }" > /home/learner/missing.bt'
```
