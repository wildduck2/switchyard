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
bpftrace v0.25.0

$ sudo bpftrace -e 'BEGIN { printf("hello from the kernel\n"); exit(); }'
Attached 1 probe
hello from the kernel
```

A program is a list of `probe { action }`, and `BEGIN` is a probe that fires once, at the start. This has to happen in the virtual machine since it reaches the whole of a kernel, and it needs root for the same reason.

## Finding probes

There are thousands of places to attach, and `-l` lists them. A wildcard narrows that down:

```console runnable
$ sudo bpftrace -l | wc -l
137021

$ sudo bpftrace -l 'tracepoint:syscalls:sys_enter_open*'
tracepoint:syscalls:sys_enter_open
tracepoint:syscalls:sys_enter_open_by_handle_at
tracepoint:syscalls:sys_enter_open_tree
tracepoint:syscalls:sys_enter_open_tree_attr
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
    __data_loc char[] __filename_val
```

`filename` is a pointer into the program's memory, not the name itself, which is why the next example needs `str()` to read it. Recent kernels add `__filename_val`, a copy of the name taken into the event.

## Who opens what

Here's the first useful one: every file opened by any program, while it runs. `-c` gives it a command to start once the probes are in place, and the trace ends when that command does. Without `-c`, a trace runs until you press Ctrl-C:

```console runnable
$ sudo bpftrace -e 'tracepoint:syscalls:sys_enter_openat { printf("%-14s %s\n", comm, str(args.filename)); }' -c 'cat /etc/hostname'
Attached 1 probe
cat            /etc/ld.so.cache
cat            /usr/lib/x86_64-linux-gnu/libsystemd.so.0
cat            /usr/lib/x86_64-linux-gnu/libselinux.so.1
cat            /usr/lib/x86_64-linux-gnu/libgcc_s.so.1
cat            /usr/lib/x86_64-linux-gnu/libm.so.6
cat            /usr/lib/x86_64-linux-gnu/libc.so.6
cat            /usr/lib/x86_64-linux-gnu/libpcre2-8.so.0
cat            /proc/filesystems
cat            /proc/self/maps
cat            /usr/share/coreutils/locales/uucore/en-US.ftl
cat            /usr/share/coreutils/locales/cat/en-US.ftl
cat            /etc/hostname
vm
```

`comm` is the name of the current program, `args.filename` is the tracepoint's argument, and `str()` reads a string from the program's memory. The last line, `vm`, is what `cat` printed: the machine's name. Nothing else opened a file in that time, or it would be listed too.

This `cat` opens more than you might expect, as it's the Rust one from uutils: six libraries, two files of English messages for anything it might have to say, `/proc/filesystems`, where the SELinux library checks for its filesystem, and `/proc/self/maps`, where the C library looks up where the main thread's stack is. `pid`, `tid`, `uid`, `cpu`, `nsecs` and `kstack` are available in the same way. You can see the `cat` from another shell, and it had no idea it was being traced.

`-c`, and `exit()` from a timer further on, are what stop each trace in this lesson on its own. A **filter**, between slashes, keeps only some events:

```console
$ sudo bpftrace -e 'tracepoint:syscalls:sys_enter_openat /comm == "nginx"/ { printf("%s\n", str(args.filename)); }'
```

Failed opens are a good one, as a program that keeps looking for a file that isn't there can be costly and is otherwise invisible. The result is only known on the way out of the call, in `sys_exit_openat`, as `args.ret`:

```console runnable
$ sudo bpftrace -e 'tracepoint:syscalls:sys_exit_openat /args.ret < 0/ { printf("%s failed: %d\n", comm, args.ret); }' -c 'cat /no/such/file'
Attached 1 probe
cat failed: -2
cat: /no/such/file: No such file or directory
```

-2 is `ENOENT`, no such file, and the line after is `cat`'s own complaint, on its standard error. Knowing that it failed, you'd then want the name, which is only known on the way in. That's what's next.

## Counting

`@` starts a **map**, a variable that lives in the kernel. `@[key] = count()` counts per key, and it prints when the trace ends. So this is every system call, per program, across the machine, for five seconds: `interval:s:5` fires once, five seconds after the probes are in place, and `exit()` ends the trace:

```console runnable
$ sudo bpftrace -e 'tracepoint:raw_syscalls:sys_enter { @[comm] = count(); } interval:s:5 { exit(); }'
Attached 2 probes


@[gmain]: 6
@[sudo]: 8
@[sshd-session]: 8
@[auditd]: 17
@[multipathd]: 29
@[bpftrace]: 65
```

`Attached 2 probes` counts the timer too. `bpftrace` itself is the busiest, reading its maps and checking its timer. `multipathd` and `auditd` are services that wake every so often, `sudo` is the one that started this, and `gmain` is the name of a thread rather than a program: the main loop that programs built on GLib start. `sshd-session` carries this terminal: since OpenSSH 9.8, each connection is handled by a process of that name, apart from the `sshd` that listens.

Which system calls, for one program, in the same way:

```console runnable
$ sudo bpftrace -e 'tracepoint:syscalls:sys_enter_* /comm == "sshd-session"/ { @[probe] = count(); } interval:s:4 { exit(); }' | tail -n 4
Attached 368 probes
@[tracepoint:syscalls:sys_enter_getrandom]: 1
@[tracepoint:syscalls:sys_enter_read]: 2
@[tracepoint:syscalls:sys_enter_ppoll]: 3
@[tracepoint:syscalls:sys_enter_rt_sigprocmask]: 6
```

`sys_enter_*` matches one probe per system call, 368 of them, which takes a while to attach. Four seconds of an idle terminal aren't much: `ppoll` is `sshd-session` waiting for something to arrive.

The whole work is done in the kernel. Those counts cost one small increment per event, and nothing's printed until the end. This is why it's so different from `strace -c`: the numbers are about the same, and the cost isn't, as the end of this lesson measures.

## Histograms

Averages hide the interesting part. `hist()` puts values into power-of-two buckets, and draws them. `-c` takes one command, split at its spaces, with no quotes or `;` of its own, so two commands go into a small script for it to run:

```console runnable
$ printf '%s\n' 'dd if=/dev/zero of=/dev/null bs=4k count=100 status=none' 'dd if=/dev/zero of=/dev/null bs=64 count=200 status=none' > /tmp/two-dds.sh

$ sudo bpftrace -e 'tracepoint:syscalls:sys_exit_read /args.ret > 0/ { @bytes = hist(args.ret); }' -c 'sh /tmp/two-dds.sh'
Attached 1 probe


@bytes:
[4, 8)                 1 |                                                    |
[8, 16)                0 |                                                    |
[16, 32)               2 |                                                    |
[32, 64)               0 |                                                    |
[64, 128)            201 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[128, 256)             0 |                                                    |
[256, 512)             4 |@                                                   |
[512, 1K)             13 |@@@                                                 |
[1K, 2K)              10 |@@                                                  |
[2K, 4K)               0 |                                                    |
[4K, 8K)             104 |@@@@@@@@@@@@@@@@@@@@@@@@@@                          |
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

END
{
    clear(@start);
}
EOD
```

```console runnable
$ cd ~/lab/bpf

$ printf '%s\n' 'dd if=/etc/passwd of=/dev/null status=none' 'cat /etc/hostname /etc/os-release > /dev/null' > reads.sh

$ sudo bpftrace readlat.bt -c 'sh reads.sh'
readlat.bt:10:5-24: WARNING: Return value discarded.
    delete(@start[tid]);
    ~~~~~~~~~~~~~~~~~~~
Attached 3 probes


@usecs[bpftrace]:
[512, 1K)              1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|

@usecs[sshd-session]:
[32, 64)               1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|

@usecs[sudo]:
[32, 64)               1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[64, 128)              1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|

@usecs[sh]:
[8, 16)                1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[16, 32)               1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[32, 64)               1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[64, 128)              1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[128, 256)             0 |                                                    |
[256, 512)             1 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|

@usecs[cat]:
[8, 16)                4 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@           |
[16, 32)               5 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[32, 64)               0 |                                                    |
[64, 128)              5 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[128, 256)             3 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@                     |
[256, 512)             1 |@@@@@@@@@@                                          |

@usecs[dd]:
[4, 8)                 2 |@@@@@@@@@@@@@@                                      |
[8, 16)                7 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[16, 32)               4 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@                       |
[32, 64)               4 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@                       |
[64, 128)              4 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@                       |
[128, 256)             3 |@@@@@@@@@@@@@@@@@@@@@@                              |
[256, 512)             1 |@@@@@@@                                             |
```

`-c` ends it when the script does, so no Ctrl-C is needed, and the `/@start[tid]/` filter skips any read that started before tracing did. `vfs_read` runs for every program, not only the script's, so `bpftrace`, `sudo` and `sshd-session` are there as well, each kept apart by `@usecs[comm]`. `sh` is reading `reads.sh`, and `dd` and `cat` count the reads their loader made of their libraries, as well as the files. Those are microseconds: reads from memory. A latency histogram of a real disk often has two humps, a fast one for cache hits, and a slow one for those that went to the disk, and that's something no average could tell you.

The warning above the histograms is about `delete`: in this version it returns a value, whether there was anything to delete, and the script doesn't use it. That's harmless here.

Because it uses a `kprobe`, that script depends on the kernel having a function named `vfs_read`, with this shape. It's a stable name, in practice, but others aren't. Prefer tracepoints when one exists.

## Who's calling

`kstack` is the kernel's call stack at that moment, and `ustack` is the program's. Using them as a key shows what led to an event:

```console runnable
$ printf '%s\n' 'gnusync /etc/hostname' 'gnusync -d /etc/hostname' > /tmp/syncs.sh

$ sudo bpftrace -e 'kprobe:ext4_sync_file { @[comm, kstack(3)] = count(); }' -c 'sh /tmp/syncs.sh'
Attached 1 probe


@[gnusync,
        ext4_sync_file+1
        __x64_sys_fsync+19
        x64_sys_call+4686
]: 1
@[gnusync,
        ext4_sync_file+1
        __x64_sys_fdatasync+22
        x64_sys_call+8087
]: 1
```

`kstack(3)` keeps three frames, the newest first: the probed function, where `+1` is how many bytes in, as the probe sits at its start; the system call it came from; and `x64_sys_call`, which picks the kernel's function for each system call number. `ext4_sync_file` is ext4's own code for writing a file out, and `/etc` is on ext4. GNU's `sync FILE` calls `fsync` on the file, and `sync -d` calls `fdatasync`, which may skip writing the file's times; both end up there, and the stack says which way each came in. It's GNU's, `gnusync`, because this Ubuntu's own `sync`, the uutils one, calls `sync()` for the whole machine even when it's given a file.

## How much it costs

Run the same work bare, under `strace`, and under `bpftrace` counting the same thing. `dd` with a one-byte block is about as hard on a tracer as anything can be:

```console runnable
$ time dd if=/dev/zero of=/dev/null bs=1 count=20000 status=none

real	0m0.264s
user	0m0.096s
sys	0m0.146s

$ time strace -c -o /dev/null dd if=/dev/zero of=/dev/null bs=1 count=20000 status=none

real	0m20.110s
user	0m1.468s
sys	0m11.811s

$ printf '%s\n' 'time dd if=/dev/zero of=/dev/null bs=1 count=20000 status=none' > /tmp/time-dd.sh

$ sudo bpftrace -e 'tracepoint:raw_syscalls:sys_enter /comm == "dd"/ { @ = count(); }' -c 'bash /tmp/time-dd.sh' > /dev/null
Attached 1 probe

real	0m0.521s
user	0m0.107s
sys	0m0.396s
```

The last one runs `time` from a script under `bash`, as `sh` has no `time` of its own and the other two used `bash`'s. `> /dev/null` hides the count, and `time` writes to standard error, so it still shows, after `bpftrace`'s own line about the probe.

| Run | Time |
| --- | --- |
| Bare | 0.26 s |
| `strace -c` | 20 s, or 76 times slower |
| `bpftrace` | 0.52 s, or twice as slow |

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
| `-c 'CMD ARGS'` | Starts a command once the probes are in, and stops when it ends |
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
      vm run 'bpftrace /home/learner/opens.bt > /tmp/opens.out 2>&1 & p=$!; while kill -0 $p 2> /dev/null; do cat /etc/hostname > /dev/null; sleep 0.5; done; grep -c "^@\[cat\]:" /tmp/opens.out'
    expect: |
      1
    timeout: 300
  - name: it stops by itself
    run: |
      vm run 'timeout 120 bpftrace /home/learner/opens.bt > /dev/null 2>&1; echo $?'
    expect: |
      0
    timeout: 300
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
      vm run 'bpftrace /home/learner/missing.bt > /tmp/m.out 2>&1 & p=$!; while kill -0 $p 2> /dev/null; do cat /no/such/file 2> /dev/null; sleep 0.5; done; grep -c "^@\[cat\]:" /tmp/m.out'
    expect: |
      1
    timeout: 300
  - name: it ignores a successful open
    run: |
      vm run 'cp /usr/bin/dash /tmp/opener; bpftrace /home/learner/missing.bt > /tmp/m2.out 2>&1 & p=$!; while kill -0 $p 2> /dev/null; do /tmp/opener -c "read -r x < /etc/hostname"; sleep 0.5; done; grep -c "^@\[opener\]:" /tmp/m2.out'
    expect: |
      0
    timeout: 300
  - name: it filters on the result
    run: |
      vm run 'grep -c "sys_exit_openat" /home/learner/missing.bt'
    expect: |
      1
solution: |
  vm run 'printf "%s\n" "tracepoint:syscalls:sys_exit_openat /args.ret < 0/ { @[comm] = count(); }" "interval:s:3 { exit(); }" > /home/learner/missing.bt'
```
