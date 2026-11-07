---
id: system-calls-with-strace
title: "System calls with strace"
summary: "Watch a program talk to the kernel. Read a trace line by line, filter it by call and by class, time it and count it, follow a program's children, attach to one already running, and find the file a program wanted when its error message does not say."
minutes: 45
objectives:
  - "Say what a system call is, and read a line of `strace` output: the call, its arguments, its return value and its error"
  - Filter a trace with `-e trace=`, by name and by class, and shape it with `-o`, `-s`, `-y`, `-T` and `-tt`
  - Count a program's calls with `-c`, and follow its children with `-f` and `-ff`, merging the logs with `strace-log-merge`
  - Attach to a running process with `-p`, and say when the kernel refuses
  - Find which file a program could not open, and why, from `ENOENT` and `EACCES` in a trace
sources:
  - title: "strace(1)"
    url: https://man7.org/linux/man-pages/man1/strace.1.html
  - title: "syscalls(2)"
    url: https://man7.org/linux/man-pages/man2/syscalls.2.html
  - title: "open(2)"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "ptrace(2)"
    url: https://man7.org/linux/man-pages/man2/ptrace.2.html
  - title: "errno(3)"
    url: https://man7.org/linux/man-pages/man3/errno.3.html
resources:
  - title: "strace on GitHub"
    url: https://github.com/strace/strace
    kind: reference
    note: "The project's source and its changes from version to version, including the newer filters this lesson does not cover."
---

## The one door

A program can add numbers on its own. It cannot read a file, write to a terminal, open a socket or start another program on its own: only the kernel can touch those. So it asks. Each request is a **system call**, and there are a few hundred of them, each with a name and a man page in section 2.

Every process goes through this one door. **`strace`** stands in the doorway and prints every call: what was asked, and what the kernel answered. You do not need the program's source, or even to know what language it is in.

Everything here runs in the node. Make a folder:

```console runnable
$ mkdir -p ~/lab/inside/strace; cd ~/lab/inside/strace
```

## A first trace

`cat` is about the smallest real program there is. `-o` sends the trace to a file, so that it stays apart from what `cat` prints:

```console runnable
$ strace -o trace.txt cat /etc/hostname
node1

$ wc -l trace.txt
114 trace.txt
```

That is 114 system calls to print one word, and most of them are `cat` looking for its language files, since this terminal sets `LANG=C.UTF-8`. They are real, and they are in the way. `LC_ALL=C` in front of a command sets the plain locale for that one command, so that there is nothing to look for, and this lesson does that from here on to keep each trace short:

```console runnable
$ LC_ALL=C strace -o trace.txt cat /etc/hostname
node1

$ wc -l trace.txt
43 trace.txt
```

43 system calls now. The first line is the call that started it all:

```console runnable
$ sed -n 1p trace.txt
execve("/usr/bin/cat", ["cat", "/etc/hostname"], 0xffffe33a2b88 /* 21 vars */) = 0
```

Every line has the same shape, the name of the call, its arguments in brackets, then `=` and what it returned:

- **`execve`** replaces this process with a program. It is how every program starts.
- **`"/usr/bin/cat"`**: the file to run. The shell found it through `PATH`.
- **`["cat", "/etc/hostname"]`**: the arguments, the words the program will see.
- **`0xffffe33a2b88 /* 21 vars */`**: the address of the environment. `strace` says there are 21 variables and leaves them out.
- **`= 0`**: it worked. The number means something different for each call, and the section 2 man page says what.

The last lines are the work you asked for:

```console runnable
$ tail -n 9 trace.txt
fadvise64(3, 0, 0, POSIX_FADV_SEQUENTIAL) = 0
read(3, "node1\n", 262144)              = 6
write(1, "node1\n", 6)                  = 6
read(3, "", 262144)                     = 0
close(3)                                = 0
close(1)                                = 0
close(2)                                = 0
exit_group(0)                           = ?
+++ exited with 0 +++
```

- **`read(3, "node1\n", 262144) = 6`**: read from file descriptor 3, into a buffer of up to 262144 bytes. It got 6, and `strace` shows you them.
- **`write(1, "node1\n", 6) = 6`**: write 6 bytes to descriptor 1, the standard output. That is the word you saw.
- **`read(3, "", 262144) = 0`**: a read that returns 0 is the end of the file. `cat` learns it is done only by asking again.
- **`close`**: it gives back the descriptors.
- **`exit_group(0) = ?`**: the process ends with status 0. It never returns, so `strace` prints `?`.
- **`+++ exited with 0 +++`** is not a call. It is `strace` telling you how the process ended.

So what are the other 35 lines? They are the program getting ready: the dynamic linker finding and mapping its libraries, which *Shared libraries* takes apart. Most traces start with this same noise. Skip it.

## A call that fails

A failed call returns `-1`, and `strace` adds the error's name and its text:

```console runnable
$ grep ENOENT trace.txt
faccessat(AT_FDCWD, "/etc/ld.so.preload", R_OK) = -1 ENOENT (No such file or directory)
```

The linker asked whether `/etc/ld.so.preload` exists, and it does not. This failure is normal: the linker looks, finds nothing, and carries on. **A failed call in a trace is not always a problem.** Many programs try several places and expect most of them to fail.

The names are from `man 3 errno`. You will meet these most:

| Error | Text | It usually means |
|---|---|---|
| `ENOENT` | No such file or directory | a wrong path, or a file not made yet |
| `EACCES` | Permission denied | the file's mode, or a directory on the way to it |
| `EPERM` | Operation not permitted | you need a privilege you do not have |
| `EAGAIN` | Resource temporarily unavailable | nothing to read yet on a non-blocking descriptor: normal |
| `EINTR` | Interrupted system call | a signal arrived during the call: normal |
| `ECONNREFUSED` | Connection refused | nothing is listening on that port |

```quiz
id: st-read
question: "A trace ends with `read(3, \"\", 4096) = 0`. What did the program learn?"
options:
  - text: "It reached the end of the file on descriptor 3"
    correct: true
  - "The read failed, since it returned nothing"
  - "Descriptor 3 is closed"
explain: "A read that returns 0 is the end of the file. A failure returns `-1` and names an error, such as `-1 EBADF` for a descriptor that is closed."
```

```quiz
id: st-enoent
question: "A program works, yet its trace holds three lines ending in `-1 ENOENT`. What does that say?"
options:
  - text: "Probably nothing: programs often try several paths and expect most to be missing"
    correct: true
  - "The program has a bug it has not noticed yet"
  - "`strace` itself caused the errors"
explain: "The linker's look for `/etc/ld.so.preload` fails on every program. Look at a failed call when the program is misbehaving, and read the last few before it gives up."
```

## Only the calls you want

**`-e trace=`** keeps the calls you name:

```console runnable
$ LC_ALL=C strace -e trace=openat,read,write,close cat /etc/hostname
openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
close(3)                                = 0
openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
read(3, "\177ELF\2\1\1\3\0\0\0\0\0\0\0\0\3\0\267\0\1\0\0\0\3101\2\0\0\0\0\0"..., 832) = 832
close(3)                                = 0
openat(AT_FDCWD, "/etc/hostname", O_RDONLY) = 3
read(3, "node1\n", 262144)              = 6
write(1, "node1\n", 6node1
)                  = 6
read(3, "", 262144)                     = 0
close(3)                                = 0
close(1)                                = 0
close(2)                                = 0
+++ exited with 0 +++
```

With no `-o`, the trace goes to the standard error, in the same terminal as the program's own output. That is why `node1` lands in the middle of the `write` line: `strace` had printed the start of the line when the program's word arrived.

**`openat`** opens a file. It is what `open()` in a program becomes on a current kernel, and it returns the new descriptor, here 3. Each `close(3)` frees that number, so the next `openat` gets 3 again. A path on x86-64 reads `/usr/lib/x86_64-linux-gnu/libc.so.6`: the course's outputs show the machine they were captured on.

A name with `%` is a **class** of calls. `%file` is every call that takes a file name, whatever it is called:

```console runnable
$ LC_ALL=C strace -e trace=%file ls -d /etc
execve("/usr/bin/ls", ["ls", "-d", "/etc"], 0xffffc8040420 /* 21 vars */) = 0
faccessat(AT_FDCWD, "/etc/ld.so.preload", R_OK) = -1 ENOENT (No such file or directory)
openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libselinux.so.1", O_RDONLY|O_CLOEXEC) = 3
openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libpcre2-8.so.0", O_RDONLY|O_CLOEXEC) = 3
statfs("/sys/fs/selinux", 0xffffd2337e90) = -1 ENOENT (No such file or directory)
statfs("/selinux", 0xffffd2337e90)      = -1 ENOENT (No such file or directory)
openat(AT_FDCWD, "/proc/filesystems", O_RDONLY|O_CLOEXEC) = 3
faccessat(AT_FDCWD, "/etc/selinux/config", F_OK) = -1 ENOENT (No such file or directory)
…
/etc
+++ exited with 0 +++
```

You can read a good part of `ls` from this: it links the SELinux library, and that library looks for SELinux, finds it missing on this machine, and carries on. The other classes you will use are `%process` (starting and ending processes), `%network` (sockets), `%memory`, `%signal`, `%ipc` and `%desc` (anything that takes a descriptor).

## Reading a trace more easily

Four small options change what each line says.

**`-y`** prints the path behind each descriptor, so you need not track which file 3 is at the moment:

```console runnable
$ LC_ALL=C strace -y -e trace=read,close cat /etc/hostname
close(3</etc/ld.so.cache>)              = 0
read(3</usr/lib/aarch64-linux-gnu/libc.so.6>, "\177ELF\2\1\1\3\0\0\0\0\0\0\0\0\3\0\267\0\1\0\0\0\3101\2\0\0\0\0\0"..., 832) = 832
close(3</usr/lib/aarch64-linux-gnu/libc.so.6>) = 0
read(3</etc/hostname>, "node1\n", 262144) = 6
node1
read(3</etc/hostname>, "", 262144)      = 0
close(3</etc/hostname>)                 = 0
close(1</dev/pts/7>)                    = 0
close(2</dev/pts/7>)                    = 0
+++ exited with 0 +++
```

**`-s N`** sets how much of each string to print, 32 bytes by default. `...` after the closing quote says there was more:

```console runnable
$ LC_ALL=C strace -s 5 -e trace=read cat /etc/os-release > /dev/null
read(3, "\177ELF\2"..., 832)            = 832
read(3, "PRETT"..., 262144)             = 410
read(3, "", 262144)                     = 0
+++ exited with 0 +++
```

Raise it, with `-s 500`, when the interesting part is further along, as a long query or a request's body often is.

**`-tt`** adds the time of each call to the microsecond, and **`-T`** adds how long the kernel took over it, in angle brackets at the end:

```console runnable
$ LC_ALL=C strace -T -tt -e trace=openat cat /etc/hostname
04:47:13.928122 openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3 <0.000050>
04:47:13.928699 openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3 <0.000044>
04:47:13.930767 openat(AT_FDCWD, "/etc/hostname", O_RDONLY) = 3 <0.000041>
node1
04:47:13.931698 +++ exited with 0 +++
```

The last field answers "what is this program waiting for?" A `read` or a `connect` taking `<4.002113>` is four seconds in that call, and very often the reason a program feels slow.

## Counting

**`-c`** prints no trace, and a table when the program ends:

```console runnable
$ LC_ALL=C strace -c ls / > /dev/null
% time     seconds  usecs/call     calls    errors syscall
------ ----------- ----------- --------- --------- ----------------
 16.41    0.000107          53         2           getdents64
 16.26    0.000106           6        17           mmap
 12.27    0.000080           8         9           mprotect
  9.05    0.000059           7         8           close
  7.36    0.000048           9         5           read
  6.44    0.000042           7         6           openat
  5.67    0.000037           5         7           fstat
  5.37    0.000035           5         6           munmap
  3.83    0.000025          12         2         2 statfs
  2.76    0.000018           6         3           brk
  2.45    0.000016           8         2         2 ioctl
  2.15    0.000014          14         1           getrandom
  1.69    0.000011           5         2         2 faccessat
  1.53    0.000010          10         1           statx
  1.38    0.000009           9         1           write
  1.38    0.000009           9         1           set_robust_list
  1.38    0.000009           9         1           prlimit64
  1.38    0.000009           9         1           rseq
  1.23    0.000008           8         1           set_tid_address
  0.00    0.000000           0         1           execve
------ ----------- ----------- --------- --------- ----------------
100.00    0.000652           8        77         6 total
```

- **`calls`** and **`errors`**: how many of each, and how many of those failed. `ls` made 77 calls, and 6 failed.
- **`seconds`**, **`usecs/call`**, **`% time`**: time in the kernel, for that call in all and on average. These numbers change every run, and are often all zeros on a call this fast.
- **`getdents64`** is the call that reads a directory's entries, and the one `ls` exists for.

A program making 40,000 `stat` calls, or a loop of `read` calls that each return one byte, stands out at once in this table. The table measures only time spent in the kernel, not in the program's own code: for that, *Profiling with perf* comes later.

```quiz
id: st-slow
question: "Which option shows you that one `connect` call took four seconds?"
options:
  - text: "`-T`, which prints the time spent in each call in angle brackets at the end of its line"
    correct: true
  - "`-c`, which prints the time of each call"
  - "`-s`, which sets the size of each call"
explain: "`-T` times each call. `-c` gives totals per call name, not per call, and `-s` sets how many bytes of each string to print."
```

## Why a program will not start

This is what you will use `strace` for most. Here is a program with a poor error message:

```sh runnable
cat > report.c <<'C'
#include <stdio.h>
#include <stdlib.h>
int main(void) {
  char path[256];
  snprintf(path, sizeof path, "%s/.config/report/settings.ini", getenv("HOME"));
  FILE *f = fopen(path, "r");
  if (!f) { fputs("report: cannot start\n", stderr); return 1; }
  char line[128];
  if (fgets(line, sizeof line, f)) printf("report: %s", line);
  return 0;
}
C
gcc -o report report.c
```

```console runnable
$ ./report; echo "status $?"
report: cannot start
status 1
```

It does not say why. Trace the files it opens:

```console runnable
$ LC_ALL=C strace -e trace=openat ./report
openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
openat(AT_FDCWD, "/usr/lib/aarch64-linux-gnu/libc.so.6", O_RDONLY|O_CLOEXEC) = 3
openat(AT_FDCWD, "/home/learner/.config/report/settings.ini", O_RDONLY) = -1 ENOENT (No such file or directory)
report: cannot start
+++ exited with 1 +++
```

Read from the bottom up. The last call before the error message failed, and it names the file. Make it:

```console runnable
$ mkdir -p ~/.config/report; echo "rows=10" > ~/.config/report/settings.ini; ./report
report: rows=10
```

Take the permission away, and the same line says something else, while the program's own message does not change:

```console runnable
$ chmod 000 ~/.config/report/settings.ini; strace -e trace=openat ./report 2>&1 | tail -3
openat(AT_FDCWD, "/home/learner/.config/report/settings.ini", O_RDONLY) = -1 EACCES (Permission denied)
report: cannot start
+++ exited with 1 +++

$ rm -rf ~/.config/report
```

`ENOENT` says make the file or fix the path, and `EACCES` says fix the mode. The program's message says neither.

## A program's children

A trace follows one process. Shells, build tools and servers do their work in children, so give `strace` **`-f`**, to follow them:

```console runnable
$ LC_ALL=C strace -f -e trace=execve sh -c "ls / | wc -l"
execve("/usr/bin/sh", ["sh", "-c", "ls / | wc -l"], 0xffffefcff9c8 /* 21 vars */) = 0
strace: Process 16752 attached
[pid 16752] execve("/usr/bin/ls", ["ls", "/"], 0xaaab008cf928 /* 21 vars */strace: Process 16753 attached
) = 0
[pid 16753] execve("/usr/bin/wc", ["wc", "-l"], 0xaaab008cf958 /* 21 vars */) = 0
[pid 16752] +++ exited with 0 +++
[pid 16751] --- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=16752, si_uid=1000, si_status=0, si_utime=0, si_stime=0} ---
18
[pid 16753] +++ exited with 0 +++
--- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=16753, si_uid=1000, si_status=0, si_utime=0, si_stime=0} ---
+++ exited with 0 +++
```

- **`strace: Process 16752 attached`**: a child appeared, and from here on `strace` watches it too.
- **`[pid 16752]`**: which process each line came from, needed once there are several.
- **`---  SIGCHLD … ---`** is a signal arriving rather than a call. The shell's child ended, and the kernel told it so, as *Signals* showed.

With several processes running at once, their lines interleave and cut each other in two, as the `execve` of `ls` was. **`-ff -o NAME`** writes one file per process instead, and **`strace-log-merge`** puts them in order of time. It needs the times from `-tt`:

```console runnable
$ LC_ALL=C strace -ff -tt -o sub -e trace=execve sh -c "ls / | wc -l"; strace-log-merge sub | cut -c1-90
18
16765 04:47:15.194847 execve("/usr/bin/sh", ["sh", "-c", "ls / | wc -l"], 0xffffcf1932e0 /
16766 04:47:15.200710 execve("/usr/bin/ls", ["ls", "/"], 0xaaaad09bf928 /* 21 vars */) = 0
16767 04:47:15.201104 execve("/usr/bin/wc", ["wc", "-l"], 0xaaaad09bf958 /* 21 vars */) =
16766 04:47:15.204051 +++ exited with 0 +++
16765 04:47:15.204071 --- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=16766, si_
16767 04:47:15.204194 +++ exited with 0 +++
16765 04:47:15.204231 --- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=16767, si_
16765 04:47:15.204521 +++ exited with 0 +++
```

## A process already running

**`-p PID`** attaches to a running process. Here is one that writes the time once a second:

```sh runnable
rm -f sub.*
cat > ticker.sh <<'B'
#!/bin/sh
while :; do date +%T >> ticks; sleep 1; done
B
chmod +x ticker.sh; setsid -f ./ticker.sh < /dev/null > /dev/null 2>&1
```

Attach to it for a little over two seconds. `timeout -s INT` sends the `INT` that Ctrl-C would, and `strace` detaches and leaves the program running:

```console runnable
$ timeout -s INT 2.5 strace -p "$(pgrep -f ticker.sh)" -e trace=clone,wait4
strace: Process 6379 attached
wait4(-1, [{WIFEXITED(s) && WEXITSTATUS(s) == 0}], 0, NULL) = 6382
--- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=6382, si_uid=1000, si_status=0, si_utime=0, si_stime=0} ---
wait4(-1, 0xfffff77906f4, WNOHANG, NULL) = -1 ECHILD (No child processes)
clone(child_stack=0xfffff77907d0, flags=CLONE_VM|CLONE_VFORK|SIGCHLD) = 6392
wait4(-1, [{WIFEXITED(s) && WEXITSTATUS(s) == 0}], 0, NULL) = 6392
…
strace: Process 6379 detached
```

The shell spends its life in `wait4`, waiting for `sleep` and `date` to end, and `clone` starts the next one. So an attached trace that sits still on a single call, such as `read(` or `futex(`, tells you what a hung program is waiting for. On a real hang, that is often the first thing to look at.

The kernel allows this through **`ptrace`**, and it has rules. You may attach to your own processes and not to another user's:

```console runnable
$ LC_ALL=C strace -p 1
strace: attach: ptrace(PTRACE_SEIZE, 1): Operation not permitted
```

Root may attach to anything, so `sudo strace -p 1` works. On a stock Ubuntu, a further setting, Yama's `kernel.yama.ptrace_scope`, is 1, and then only a process's parent or root may attach, even to your own process. If `strace -p` says `Operation not permitted` on a process that is yours, that is why, and `sudo` is the answer. The kernel of this node does not have Yama.

Tracing is slow. Each call stops the program twice, once on the way in and once on the way out, so a program making many calls can run a hundred times slower. Use it on a production server for seconds at a time, with a tight `-e trace=` filter, and never leave it attached.

**`peekfd`** does a small part of the same job: it attaches to a process and prints the bytes that pass through its descriptors. `peekfd PID 1` shows what a program in the background is writing to its standard output, which is otherwise lost. `strace -e trace=write -e write=1` does the same and more, and shows the bytes in hex as well:

```console runnable
$ LC_ALL=C strace -e trace=write -e write=1 echo hello 2>&1 | head -5
write(1, "hello\n", 6hello
)                  = 6
 | 00000  68 65 6c 6c 6f 0a                                 hello.           |
+++ exited with 0 +++
```

```sh runnable
pkill -f ticker.sh; rm -f ticks
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `strace CMD` | runs `CMD` and prints every system call it makes |
| `strace -o FILE` | writes the trace to a file |
| `strace -e trace=a,b` | keeps only those calls; `%file`, `%process`, `%network` keep a class |
| `strace -y` | prints the path behind each descriptor |
| `strace -s N` | prints up to `N` bytes of each string |
| `strace -T`, `-tt` | the time in each call; the time of day of each call |
| `strace -c` | a table of counts and times, with no trace |
| `strace -f`, `-ff -o NAME` | follows children; one file per process |
| `strace-log-merge NAME` | merges `-ff -tt` logs in order of time |
| `strace -p PID` | attaches to a running process |
| `peekfd PID FD` | prints what passes through a process's descriptor |

```mistakes
- **Reading a trace from the top.** The cause of a failure is usually the last few calls before the program gives up, so read up from the end.
- **Blaming the first `ENOENT`.** Programs try many paths. Look for the failure that matches what went wrong, not the first one.
- **`strace ./a | grep open`.** The trace goes to the standard error, which a pipe does not carry. Write `2>&1 |`, or use `-o` and read the file.
- **No `-f` on a shell script or a server.** The trace stops at the parent, and the failing call is in a child you never see.
- **Leaving `strace` attached in production.** Each call stops the program twice. Filter tightly, and detach after seconds.
- **`-p` refused on your own process.** That is Yama's `ptrace_scope` on a stock Ubuntu: use `sudo`.
- **`strace-log-merge` saying the logs "do not look like" its own.** It needs each line's time: run `-ff -tt -o NAME`.
```

## Practice

```task
id: st-reader
title: Make it start
goal: |
  `~/lab/inside/strace/reader` fails with `reader: cannot start`, and says no more. Find what it is looking for, and make it print `reader: ok`. The program wants the file it looks for to hold one line, `ready`.
setup: |
  mkdir -p /home/learner/lab/inside/strace
  cd /home/learner/lab/inside/strace
  rm -rf /home/learner/lab/inside/strace/.state
  printf '%s\n' '#include <stdio.h>' '#include <string.h>' 'int main(void) {' '  char p[128], l[32] = "";' '  sprintf(p, "/home/%s/lab/inside/strace/.%s/%s.%s", "learner", "state", "reader", "conf");' '  FILE *f = fopen(p, "r");' '  if (!f) { fputs("reader: cannot start\n", stderr); return 1; }' '  fgets(l, sizeof l, f);' '  if (strcmp(l, "ready\n")) { fputs("reader: cannot start\n", stderr); return 1; }' '  puts("reader: ok");' '  return 0;' '}' > reader.c
  gcc -o reader reader.c
hints:
  - '`strace -e trace=openat ./reader` shows the last file it tried.'
  - 'The folder it wants does not exist either: `mkdir -p`.'
  - '`echo ready > PATH`.'
checks:
  - name: reader starts and says ok
    run: |
      cd /home/learner/lab/inside/strace
      ./reader 2>&1
    expect: "reader: ok"
solution: |
  cd ~/lab/inside/strace
  strace -e trace=openat ./reader
  mkdir -p .state
  echo ready > .state/reader.conf
  ./reader
```

```task
id: st-missing
title: Everything it looked for
goal: |
  `~/lab/inside/strace/scan` looks for its plugins in several places, and prints only how many it found. Write every path it tried to open and could not, in the order it tried them, one to a line, to `~/lab/inside/strace/missing.txt`.
setup: |
  mkdir -p /home/learner/lab/inside/strace
  cd /home/learner/lab/inside/strace
  rm -f missing.txt
  printf '%s\n' '#include <stdio.h>' '#include <fcntl.h>' 'int main(void) {' '  const char *p[] = { "/opt/scan/plugins.d", "/usr/local/lib/scan/plugins", "/home/learner/.scan-plugins", 0 };' '  int n = 0;' '  for (int i = 0; p[i]; i++) if (open(p[i], O_RDONLY) >= 0) n++;' '  printf("%d plugins\n", n);' '  return 0;' '}' > scan.c
  gcc -o scan scan.c
hints:
  - '`strace -e trace=openat ./scan` prints them, among the lines from the linker.'
  - 'The trace is on the standard error: `2>&1` before the pipe. Keep the lines with `ENOENT`.'
  - 'The path is the second field when `"` is the delimiter: `cut -d''"'' -f2`.'
checks:
  - name: missing.txt holds the three paths, in order
    run: |
      cat /home/learner/lab/inside/strace/missing.txt 2>&1
    expect: |
      /opt/scan/plugins.d
      /usr/local/lib/scan/plugins
      /home/learner/.scan-plugins
solution: |
  cd ~/lab/inside/strace
  strace -e trace=openat ./scan 2>&1 | grep ENOENT | cut -d'"' -f2 > missing.txt
  cat missing.txt
```

```task
id: st-attach
title: Where is it writing?
goal: |
  A program called `worker` is already running in the background, and writes to a file you have not been told about. Attach to it, find the file, and write its full path to `~/lab/inside/strace/target.txt`.
setup: |
  mkdir -p /home/learner/lab/inside/strace /home/learner/lab/inside/.w7
  cd /home/learner/lab/inside/strace
  rm -f target.txt
  pkill -x worker
  printf '%s\n' '#!/bin/bash' 'exec 7>> /home/learner/lab/inside/.w7/out.dat' 'while :; do echo x >&7; sleep 0.3; done' > worker
  chmod 755 worker
  setsid -f ./worker < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do pgrep -x worker > /dev/null && break; sleep 0.1; done
hints:
  - '`pgrep -x worker` gives its PID, and `strace -p` attaches to it.'
  - '`-y` prints the path behind each descriptor, and `-e trace=write` keeps the lines you want.'
  - 'It runs for ever, so stop `strace` with `timeout -s INT 2`.'
checks:
  - name: target.txt names the file worker writes to
    run: |
      cat /home/learner/lab/inside/strace/target.txt 2>&1
    expect: /home/learner/lab/inside/.w7/out.dat
solution: |
  cd ~/lab/inside/strace
  timeout -s INT 2 strace -y -e trace=write -p "$(pgrep -x worker)" 2>&1 | grep -m 1 -o '/home[^>]*' > target.txt
  cat target.txt
```
