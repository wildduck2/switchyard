---
id: resource-limits
title: Resource limits
summary: "Cap what a process may take. Read soft and hard limits with ulimit, prlimit and /proc, watch processes meet them by a signal or an error, lower and raise them, change a running process's with prlimit, make them last with pam_limits and limits.d, and see why a service takes its limits from systemd instead."
minutes: 50
objectives:
  - Say what a soft and a hard limit are, read them with `ulimit -a`, `-S`, `-H` and `/proc/PID/limits`, and say which unit each limit is counted in
  - Watch a process meet a limit, by a signal, `SIGXFSZ`, `SIGXCPU` or `SIGKILL`, or by an error, `EMFILE` or `ENOMEM`, and tell which from its status or its message
  - Lower and raise limits with `ulimit`, and say why a user may raise a soft limit up to the hard one but never raise a hard one
  - Read and change another process's limits with `prlimit --pid`, and run a command under limits with `prlimit` in front of it
  - Make limits last with `pam_limits`, `/etc/security/limits.conf` and `limits.d`, say which logins read them and which line wins, and give a service its limits with `LimitNOFILE=`
sources:
  - title: "getrlimit(2)"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
  - title: "bash(1): ulimit"
    url: https://man7.org/linux/man-pages/man1/bash.1.html
  - title: "dash(1): ulimit"
    url: https://man7.org/linux/man-pages/man1/dash.1.html
  - title: "prlimit(1)"
    url: https://man7.org/linux/man-pages/man1/prlimit.1.html
  - title: "proc_pid_limits(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html
  - title: "proc_sys_fs(5): nr_open and file-max"
    url: https://man7.org/linux/man-pages/man5/proc_sys_fs.5.html
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
  - title: "errno(3)"
    url: https://man7.org/linux/man-pages/man3/errno.3.html
  - title: "limits.conf(5)"
    url: https://man7.org/linux/man-pages/man5/limits.conf.5.html
  - title: "pam_limits(8)"
    url: https://man7.org/linux/man-pages/man8/pam_limits.8.html
  - title: "systemd.exec(5): Process properties"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
  - title: "systemd-system.conf(5): DefaultLimitNOFILE="
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html
resources:
  - title: "Lennart Poettering: File Descriptor Limits"
    url: https://0pointer.net/blog/file-descriptor-limits.html
    kind: article
    note: "Why the open-files soft limit is still 1024 and the hard one 524288: `select()` cannot handle a descriptor above 1023, so a program that never calls it raises its own soft limit at start."
---

## Two machines, two limits

A **resource limit** caps how much of one thing a process may take: open files, file size, processor time, memory, processes. The kernel keeps a set of them in every process, a child gets a copy of its parent's when it is forked, and `exec` keeps them, so a whole login inherits what its first process was given. Ask the node's shell how many files it may open:

```console runnable
$ ulimit -Sn; ulimit -Hn
1048576
1048576
```

**`ulimit`** is a shell builtin, since a limit must be set in the shell's own process to reach the commands it starts. **`-n`** is the open-files limit, **`-S`** asks for the soft limit and **`-H`** for the hard one: both are 1048576 here. The node is a container, and it got its limits from the container engine that started it. A stock Ubuntu login gets others. The lab machine is one:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/processes/resource-limits; cd ~/lab/processes/resource-limits
$ ulimit -Sn; ulimit -Hn
1024
524288
```

Every command below runs in `lab1`, until the last `exit`.

1024 and 524288 are systemd's defaults, and every login on an installed Ubuntu starts with them. The **soft limit** is the one the kernel enforces: this shell, and every command it starts, may have 1024 files open. The **hard limit** is the ceiling: getrlimit(2) lets any process raise its soft limit up to the hard one, and only a process with `CAP_SYS_RESOURCE`, root's processes, may raise a hard limit. Why the soft limit is so low is history: `select()`, an old way for a program to wait on many files, cannot handle a descriptor above 1023, so a program that never calls it raises its own soft limit to 524288 when it starts.

## Every limit

```console runnable
$ ulimit -a
real-time non-blocking time  (microseconds, -R) unlimited
core file size              (blocks, -c) 0
data seg size               (kbytes, -d) unlimited
scheduling priority                 (-e) 0
file size                   (blocks, -f) unlimited
pending signals                     (-i) 7881
max locked memory           (kbytes, -l) 8192
max memory size             (kbytes, -m) unlimited
open files                          (-n) 1024
pipe size                (512 bytes, -p) 8
POSIX message queues         (bytes, -q) 819200
real-time priority                  (-r) 0
stack size                  (kbytes, -s) 8192
cpu time                   (seconds, -t) unlimited
max user processes                  (-u) unlimited
virtual memory              (kbytes, -v) unlimited
file locks                          (-x) unlimited
```

**`-a`** prints every soft limit, with the option that reads or sets each one, and its unit in brackets:

- **`-R`**, real-time non-blocking time: how long a real-time process from *Priorities* may run without blocking, in microseconds. Unlimited.
- **`-c`**, core file size: the largest core dump a crash may write, in blocks of 1024 bytes. 0, so a crash writes none; [[inside-a-process]] turns them on.
- **`-d`**, data segment size: the heap a process may grow, in KiB. Unlimited.
- **`-e`**, scheduling priority, the nice limit of *Priorities*: 0 allows no lowering of a nice value.
- **`-f`**, file size: the largest file a process may write, in blocks. Unlimited.
- **`-i`**, pending signals: how many signals may wait for this user's processes at once, 7881, the second number of `SigQ` in *The /proc filesystem*.
- **`-l`**, max locked memory: memory a process may lock so that it is never swapped out, 8192 KiB.
- **`-m`**, max memory size: the resident set, which Linux has not enforced since 2.6, so it does nothing.
- **`-n`**, open files: one more than the highest file descriptor a process may open, 1024.
- **`-p`**, pipe size: 8 blocks of 512 bytes, the 4096 bytes a write to a pipe is guaranteed to land whole. It is printed, not a limit: it cannot be set.
- **`-q`**, POSIX message queues: bytes this user's message queues may hold, 819200.
- **`-r`**, real-time priority, the real-time limit of *Priorities*: 0.
- **`-s`**, stack size: 8192 KiB, the 8 MiB a process's main stack may grow to.
- **`-t`**, cpu time: processor seconds a process may use. Unlimited.
- **`-u`**, max user processes: how many processes this user may have at once. Unlimited here.
- **`-v`**, virtual memory: the address space a process may map, in KiB. Unlimited.
- **`-x`**, file locks: how many file locks a process may hold. Unlimited.

`ulimit` with no `-S` and no `-H` prints the soft limit:

```console runnable
$ ulimit -n; ulimit -Sn; ulimit -Hn
1024
1024
524288
$ grep -E 'open files|processes|core' /proc/$$/limits
Max core file size        0                    unlimited            bytes
Max processes             unlimited            unlimited            processes
Max open files            1024                 524288               files
```

**`/proc/PID/limits`**, from *The /proc filesystem*, prints both, and its units are the kernel's: the core file size is in bytes there, where `ulimit` counts blocks. Bash's own help says which unit each option takes:

```console runnable
$ help ulimit | sed -n '/^    If LIMIT/,$p'
    If LIMIT is given, it is the new value of the specified resource; the
    special LIMIT values `soft', `hard', and `unlimited' stand for the
    current soft limit, the current hard limit, and no limit, respectively.
    Otherwise, the current value of the specified resource is printed.  If
    no option is given, then -f is assumed.

    Values are in 1024-byte increments, except for -t, which is in seconds;
    -p, which is in increments of 512 bytes; -R, which is in microseconds;
    -b, which is in bytes; and -e, -i, -k, -n, -q, -r, -u, -x, and -P,
    which accept unscaled values.

    When in posix mode, values supplied with -c and -f are in 512-byte
    increments.

    Exit Status:
    Returns success unless an invalid option is supplied or an error occurs.
```

`ulimit` with no option is `ulimit -f`, the file size. `soft`, `hard` and `unlimited` are values too: `ulimit -Sn hard` raises the soft limit to the hard one. The last paragraph matters to scripts, since `sh`, which is dash, counts `-f` and `-c` in blocks of 512 bytes, as POSIX says, and Bash in 1024:

```console runnable
$ sh -c 'ulimit -f 1024; grep "Max file size" /proc/self/limits'
Max file size             524288               524288               bytes
$ bash -c 'ulimit -f 1024; grep "Max file size" /proc/self/limits'
Max file size             1048576              1048576              bytes
```

The same line gives 512 KiB under `#!/bin/sh` and 1 MiB under `#!/bin/bash`.

Two files in `/proc/sys/fs` cap the open-files limit itself:

```console runnable
$ cat /proc/sys/fs/nr_open /proc/sys/fs/file-max
1048576
201432
```

- **`nr_open`**, 1048576, is the highest open-files limit any process may have, root's too. The node's limits were exactly that.
- **`file-max`**, 201432, counts something else: the open files of the whole machine together, every process's. The kernel sizes it from the memory it has.

## Meeting a limit

A limit is met in one of two ways: the kernel sends a signal, or the system call that asked fails with an error. Each example below sets a limit inside `( … )`, a subshell, a child process of this shell, so the limit goes with it and this shell keeps its own.

**File size.** A limit of 1 block, 1024 bytes, then `head` tries to write 4096:

```console runnable
$ ( ulimit -f 1; head -c 4096 /dev/zero > big.bin; echo "status $?" ); ls -l big.bin
status 153
-rw-rw-r-- 1 learner learner 1024 Oct 29 10:30 big.bin
$ kill -l 153
XFSZ
```

The file stopped at exactly 1024 bytes. A status above 128 is 128 plus the number of the signal that ended the command, and **`kill -l STATUS`** names it: 153 is 128 plus 25, **`SIGXFSZ`**, file size exceeded. Its default action ends the process. A program that catches it gets the error `EFBIG` from the write instead, and decides for itself.

**Processor time.** `-St 1` gives a loop one second of processor time, as the soft limit:

```console runnable
$ ( ulimit -St 1; while :; do :; done ); echo "status $?"
CPU time limit exceeded    ( ulimit -St 1; while :; do
    :;
done )
status 152
$ ( ulimit -t 1; while :; do :; done ); echo "status $?"
Killed                     ( ulimit -t 1; while :; do
    :;
done )
status 137
$ kill -l 152; kill -l 137
XCPU
KILL
```

At the soft limit the kernel sends **`SIGXCPU`**, 24, and Bash says `CPU time limit exceeded`. getrlimit(2) says a process that catches it is sent it again each second, until it reaches the hard limit, and then **`SIGKILL`**, which nothing catches. Plain `-t 1` set both limits to 1, so the loop met the hard one at once, and was `Killed`. The subshell is the process that ran out: the loop is Bash's own `while`, so the subshell's shell ran it, and the time counted is that process's.

**Open files.** The next two run out of descriptors:

```console runnable
$ ( ulimit -n 20; python3 -c 'f = [open("/etc/hostname") for i in range(50)]' ); echo "status $?"
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    f = [open("/etc/hostname") for i in range(50)]
         ~~~~^^^^^^^^^^^^^^^^^
OSError: [Errno 24] Too many open files: '/etc/hostname'
status 1
$ ( ulimit -n 3; cat /etc/hostname ); echo "status $?"
cat: error while loading shared libraries: libc.so.6: cannot open shared object file: Error 24
status 127
$ ( ulimit -n 4; ls /proc/self/fd )
0  1  2  3
```

No signal this time. `open` failed with error 24, **`EMFILE`**, which errno(3) calls "Too many open files", and Python turned it into an `OSError` and exited with 1. With `-n 3`, descriptors 0, 1 and 2 were taken, and `cat` could not even start: the loader opens the libraries a program needs before the program runs, and it needed a fourth descriptor for `libc.so.6`. The loader's `Error 24` is the same `EMFILE`, and 127 is its status. With `-n 4` there was a descriptor 3, for the loader and then for `ls` to read the folder.

**Memory.** `-v` caps the address space, in KiB:

```console runnable
$ ( ulimit -v 50000; python3 -c 'x = bytearray(100 * 1024 * 1024)'; echo "status $?" )
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    x = bytearray(100 * 1024 * 1024)
MemoryError
status 1
```

50000 KiB is about 49 MiB, and the program asked for 100 MiB at once. The kernel refused the mapping with **`ENOMEM`**, and Python raised `MemoryError`. A limit that ends in an error is the program's to handle: a server that meets `EMFILE` may refuse one connection and serve the rest, and one that does not check may fail in ways that never say "limit".

## Lowering and raising

A user may move a soft limit anywhere up to the hard one, and may lower a hard limit, but not raise it again:

```console runnable
$ ( ulimit -Sn 512; ulimit -Sn 1024; ulimit -Sn; ulimit -Sn 999999; echo "status $?" )
1024
bash: ulimit: open files: cannot modify limit: Invalid argument
status 1
$ ( ulimit -n 512; ulimit -Hn; ulimit -n 1024; echo "status $?" )
512
bash: ulimit: open files: cannot modify limit: Operation not permitted
status 1
$ ( ulimit -Hn 2048; ulimit -Hn 4096; echo "status $?" )
bash: ulimit: open files: cannot modify limit: Operation not permitted
status 1
```

- The soft limit went down to 512 and back up to 1024. 999999 is above the hard limit, 524288, and a soft limit above the hard one is **`EINVAL`**, `Invalid argument`.
- **`ulimit -n 512`**, with neither `-S` nor `-H`, set both. The hard limit was 512 after it, so going back to 1024 was **`EPERM`**, `Operation not permitted`: raising a hard limit takes root.
- `-Hn 2048` lowered the hard limit, and `-Hn 4096` could not take it back up. Lowering a hard limit is for good, for this process and everything it starts. That is the point of it: a script that lowers its hard limits before it runs something it does not trust knows the command cannot raise them.

Root may raise a hard limit, up to `nr_open`:

```console runnable
$ sudo bash -c 'ulimit -Hn 2000000; echo "status $?"; ulimit -Hn 1048576; ulimit -Hn'
bash: line 1: ulimit: open files: cannot modify limit: Operation not permitted
status 1
1048576
```

2000000 is above `nr_open`, so even root got `EPERM`. 1048576 was allowed. The limit belongs to the `bash` that `sudo` started, and went with it.

## Another process: `prlimit`

`ulimit` can only change its own shell. **`prlimit`**, from util-linux, reads and changes any process's, through the `prlimit` system call. Start a sleep to work on:

```console runnable
$ sleep 600 &
[1] 342
$ prlimit --pid $!
RESOURCE   DESCRIPTION                             SOFT      HARD UNITS
AS         address space limit                unlimited unlimited bytes
CORE       max core file size                         0 unlimited bytes
CPU        CPU time                           unlimited unlimited seconds
DATA       max data size                      unlimited unlimited bytes
FSIZE      max file size                      unlimited unlimited bytes
LOCKS      max number of file locks held      unlimited unlimited locks
MEMLOCK    max locked-in-memory address space   8388608   8388608 bytes
MSGQUEUE   max bytes in POSIX mqueues            819200    819200 bytes
NICE       max nice prio allowed to raise             0         0
NOFILE     max number of open files                1024    524288 files
NPROC      max number of processes            unlimited unlimited processes
RSS        max resident set size              unlimited unlimited bytes
RTPRIO     max real-time priority                     0         0
RTTIME     timeout for real-time tasks        unlimited unlimited microsecs
SIGPENDING max number of pending signals           7881      7881 signals
STACK      max stack size                       8388608 unlimited bytes
```

**`--pid PID`** picks the process; `$!` is the PID of the last job. Each row is one limit, with both values, in the kernel's own units, bytes where `ulimit` said KiB or blocks. The `RESOURCE` names are the kernel's `RLIMIT_` names without the prefix, and each is also an option of `prlimit`, in lower case:

```console runnable
$ prlimit --pid $! --nofile
RESOURCE DESCRIPTION              SOFT   HARD UNITS
NOFILE   max number of open files 1024 524288 files
$ prlimit --pid $! --nofile=256:512; prlimit --pid $! --nofile
RESOURCE DESCRIPTION              SOFT HARD UNITS
NOFILE   max number of open files  256  512 files
$ grep 'open files' /proc/$!/limits
Max open files            256                  512                  files
```

**`--nofile`** alone prints that one row. **`--nofile=SOFT:HARD`** sets both, while the process runs, and `/proc/PID/limits` shows the new values at once. The sleep never noticed: the next file it opens is counted against 256. A user may do this to their own processes, with the same rules as `ulimit`:

```console runnable
$ prlimit --pid $! --nofile=1024:2048; echo "status $?"
prlimit: failed to set the NOFILE resource limit: Operation not permitted
status 1
$ sudo prlimit --pid $! --nofile=1024:2048; prlimit --pid $! --nofile
RESOURCE DESCRIPTION              SOFT HARD UNITS
NOFILE   max number of open files 1024 2048 files
$ prlimit --pid $! --nofile=100: ; prlimit --pid $! --nofile
RESOURCE DESCRIPTION              SOFT HARD UNITS
NOFILE   max number of open files  100 2048 files
```

Raising the hard limit from 512 to 2048 took `sudo`. **`--nofile=100:`**, with nothing after the colon, sets the soft limit and leaves the hard one as it is; **`:HARD`** sets only the hard one. A single number, `--nofile=100`, would have set both, the same trap as `ulimit -n`.

Other users' processes are not yours to read this way, but their `limits` file is:

```console runnable
$ prlimit --pid 1 --nofile; echo "status $?"
prlimit: failed to get the NOFILE resource limit: Operation not permitted
status 1
$ grep 'open files' /proc/1/limits
Max open files            1048576              1048576              files
$ kill %1
[1]+  Terminated                 sleep 600
```

getrlimit(2) lets the `prlimit` system call reach a process only when its user IDs all match the caller's, or with `CAP_SYS_RESOURCE`, so PID 1, root's systemd, said no even to reading. `/proc/1/limits` is readable by everyone, and shows that systemd gave itself the most `nr_open` allows.

With a command and no `--pid`, `prlimit` sets the limits and then runs the command, which inherits them, as `nice` does in *Priorities*:

```console runnable
$ prlimit --fsize=1024 head -c 4096 /dev/zero > big.bin; echo "status $?"; ls -l big.bin
File size limit exceeded   prlimit --fsize=1024 head -c 4096 /dev/zero > big.bin
status 153
-rw-rw-r-- 1 learner learner 1024 Oct 29 10:30 big.bin
```

`--fsize=1024` is 1024 bytes, since `prlimit` counts in bytes, and `head` met `SIGXFSZ` at the same place as before. A single number sets soft and hard.

## Limits that last: `pam_limits`

Everything so far ends with the process. A limit for every login of a user is set where a login starts, by **`pam_limits`**, a PAM module: when a program that logs users in opens a session, the module reads its files and sets the session's first process's limits, as root, before it becomes the user. Its main file says how it reads:

```console runnable
$ cat /etc/security/limits.conf
# /etc/security/limits.conf
#
#This file sets the resource limits for the users logged in via PAM.
#It does not affect resource limits of the system services.
#
#Also note that configuration files in /etc/security/limits.d directory,
#which are read in alphabetical order, override the settings in this
#file in case the domain is the same or more specific.
#That means, for example, that setting a limit for wildcard domain here
#can be overridden with a wildcard setting in a config file in the
#subdirectory, but a user specific setting here can be overridden only
#with a user specific setting in the subdirectory.
#
#Each line describes a limit for a user in the form:
#
#<domain>        <type>  <item>  <value>
#
#Where:
#<domain> can be:
#        - a user name
#        - a group name, with @group syntax
#        - the wildcard *, for default entry
#        - the wildcard %, can be also used with %group syntax,
#                 for maxlogin limit
#        - NOTE: group and wildcard limits are not applied to root.
#          To apply a limit to the root user, <domain> must be
#          the literal username root.
#
#<type> can have the two values:
#        - "soft" for enforcing the soft limits
#        - "hard" for enforcing hard limits
#
#<item> can be one of the following:
#        - core - limits the core file size (KB)
#        - data - max data size (KB)
#        - fsize - maximum filesize (KB)
#        - memlock - max locked-in-memory address space (KB)
#        - nofile - max number of open file descriptors
#        - rss - max resident set size (KB)
#        - stack - max stack size (KB)
#        - cpu - max CPU time (MIN)
#        - nproc - max number of processes
#        - as - address space limit (KB)
#        - maxlogins - max number of logins for this user
#        - maxsyslogins - max number of logins on the system
#        - priority - the priority to run user process with
#        - locks - max number of file locks the user can hold
#        - sigpending - max number of pending signals
#        - msgqueue - max memory used by POSIX message queues (bytes)
#        - nice - max nice priority allowed to raise to values: [-20, 19]
#        - rtprio - max realtime priority
#        - chroot - change root to directory (Debian-specific)
#
#<domain>      <type>  <item>         <value>
#

#*               soft    core            0
#root            hard    core            100000
#*               hard    rss             10000
#@student        hard    nproc           20
#@faculty        soft    nproc           20
#@faculty        hard    nproc           50
#ftp             hard    nproc           0
#ftp             -       chroot          /ftp
#@student        -       maxlogins       4

# End of file
```

Every line is a comment: an Ubuntu limits nothing here. The header says two things the rest of this lesson shows: the file is for users who log in through PAM, and "does not affect resource limits of the system services"; and the files in `limits.d` are read after it, and override it for the same domain or a more specific one. A line has four fields, separated by spaces or tabs:

- **domain**: who it is for, a user name, `@group` for the members of a group, or `*` for everyone. The note matters: `@group` and `*` lines never reach root, and only a line that names `root` does.
- **type**: `soft`, `hard`, or `-` for both at once.
- **item**: which limit, by name. The units are not `ulimit`'s: `fsize`, `core`, `data`, `stack`, `as` and `memlock` are in KiB, and `cpu` is in minutes. `nofile` and `nproc` are counts. `nice` is the lowest nice value allowed, from -20 to 19, not the `ulimit -e` number. `maxlogins` and `maxsyslogins` are not kernel limits at all: the module counts logins and refuses one too many.
- **value**: a number, or `unlimited`, which for `nofile` means `nr_open`.

The examples at the end show the use: students may have 20 processes, so that a fork bomb, a program that forks without end, stops at 20.

Files of your own go in **`/etc/security/limits.d`**, as `NAME.conf`, so that a package update to `limits.conf` never meets your edits. pam_limits(8) says it reads `limits.conf` first, then every `*.conf` there, in name order, as if they were one file. One is there already:

```console runnable
$ ls -l /etc/security/limits.d
total 4
-rw-r--r-- 1 root root 182 Jul 20 17:04 10-coredump-debian.conf
$ dpkg -S /etc/security/limits.d/10-coredump-debian.conf
systemd: /etc/security/limits.d/10-coredump-debian.conf
$ cat /etc/security/limits.d/10-coredump-debian.conf
*               soft    core            0
root            soft    core            0
*               hard    core            infinity
root            hard    core            infinity
```

`dpkg -S`, which [[software-and-packages]] meets, says the `systemd` package put it there: core dumps off as the soft limit, which a user may raise for a shell, and no hard ceiling. A login reads it, which is why `ulimit -c` was 0 and `/proc/$$/limits` said `unlimited` for the hard core size. It names root twice, since `*` alone would not reach it.

Which programs read the files is the other half: those whose PAM configuration has the module.

```console runnable
$ grep -rl pam_limits /etc/pam.d | sort
/etc/pam.d/atd
/etc/pam.d/cron
/etc/pam.d/login
/etc/pam.d/remote
/etc/pam.d/runuser
/etc/pam.d/sshd
/etc/pam.d/su
/etc/pam.d/sudo
/etc/pam.d/sudo-i
$ grep pam_limits /etc/pam.d/login
session    required   pam_limits.so
```

**`/etc/pam.d`** has a file for each program that uses PAM, named after it, and these nine have the module: `login`, the console login, and the lab machine's, which `lab` opens; `remote`, a login over telnet; `sshd`, an SSH login; `su`, `sudo`, `sudo -i` and `runuser`, a switch to another user; and `cron` and `atd`, the jobs of [[automation]], each started as a session of its own. **`session required pam_limits.so`** runs the module when a session opens, and `required` means the session fails if it fails. A program that is not on the list, a service systemd starts, or the node's own terminal, never reads `limits.conf`.

Give learner more open files, and let them lower a nice value to -5. `sudo tee` writes as root, as in [[automation]]:

```console runnable
$ printf '%s\n' 'learner soft nofile 4096' 'learner hard nofile 8192' 'learner - nice -5' | sudo tee /etc/security/limits.d/learner.conf
learner soft nofile 4096
learner hard nofile 8192
learner - nice -5
$ ulimit -Sn; ulimit -Hn; ulimit -e
1024
524288
0
```

Nothing changed in this shell. The module runs when a session opens, and this session opened before the file existed. **`runuser -u USER CMD`** runs `CMD` as `USER` in a session of its own, and `runuser` is on the list, so it shows what a new login would get:

```console runnable
$ sudo runuser -u learner -- prlimit --nofile --nice
RESOURCE DESCRIPTION                    SOFT HARD UNITS
NOFILE   max number of open files       4096 8192 files
NICE     max nice prio allowed to raise   25   25
```

`--` ends `runuser`'s options, so `--nofile` goes to `prlimit`. `NICE` is 25: limits.conf(5) takes the nice value, -5, and the kernel's limit is 20 minus it, the formula from *Priorities*. Log out of the machine and in again, and the new login has them:

```console runnable
$ exit
logout

$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/processes/resource-limits
$ ulimit -Sn; ulimit -Hn; ulimit -e; nice -n -5 nice
4096
8192
25
-5
$ sudo bash -c 'ulimit -Sn; ulimit -Hn'
4096
8192
```

`nice -n -5 nice` ran `nice` at -5, as learner, which *Priorities* could not do. Root, through `sudo`, has learner's numbers: `sudo` ran the module for root, no line names root, so root's session kept the limits it inherited from this shell.

### Which line wins

Make three lines for learner, one by name, one by group and one for everyone, the last one last:

```console runnable
$ sudo rm /etc/security/limits.d/learner.conf
$ printf '%s\n' '@learner soft nofile 5000' 'learner soft nofile 6000' '* soft nofile 7000' | sudo tee /etc/security/limits.d/50-order.conf
@learner soft nofile 5000
learner soft nofile 6000
* soft nofile 7000
$ sudo runuser -u learner -- prlimit --nofile --noheadings --output=SOFT,HARD
6000 8192
```

**`--noheadings`** drops the header and **`--output=SOFT,HARD`** keeps two columns. The line with the user's name won, though it came second: a line for the user beats one for a group, and one for a group beats `*`, wherever they stand. The hard limit, 8192, is this shell's, from the file just removed: no line sets one now, and a session keeps the limits of the process that opened it wherever no line says otherwise. Between two lines of the same kind, the later one wins, and that is where the file names come in:

```console runnable
$ echo 'learner soft nofile 3000' | sudo tee /etc/security/limits.d/90-late.conf
learner soft nofile 3000
$ echo 'learner soft nofile 2500' | sudo tee -a /etc/security/limits.conf
learner soft nofile 2500
$ echo 'learner soft nofile 2000' | sudo tee /etc/security/limits.d/99-last
learner soft nofile 2000
$ sudo runuser -u learner -- prlimit --nofile --noheadings --output=SOFT,HARD
3000 8192
```

`90-late.conf` sorts after `50-order.conf`, so its 3000 was read later and beat 6000. The 2500 at the end of `limits.conf` lost to both: that file is read first. `99-last` would sort last, but its name does not end in `.conf`, so it was never read. A number at the front of a name says where a file stands, and it is compared character by character, so `90-late.conf` would sort before a file named `order.conf`, and lose to it. To win over a package's file, sort after it.

A mistake in a line costs only that line:

```console runnable
$ echo 'learner soft openfiles 99' | sudo tee -a /etc/security/limits.d/90-late.conf
learner soft openfiles 99
$ sudo runuser -u learner -- prlimit --nofile --noheadings --output=SOFT,HARD
3000 8192
$ sudo journalctl -b --no-pager -t runuser | grep pam_limits
Oct 29 10:30:46 lab1 runuser[754]: pam_limits(runuser:session): unknown limit item 'openfiles'
```

`openfiles` is not an item, so the module skipped the line, and said so in the journal, which [[logs]] reads. **`-t runuser`** keeps the lines `runuser` wrote. The login went on as if the line were not there, which is how a typo goes unnoticed: after a change, start a new session and read the limits, before you log out of the one that works.

## Services: systemd's limits

A service is started by systemd, not by a login, so no PAM session opens and `limits.d` never reaches it. systemd sets its limits from the unit, and from its own defaults:

```console runnable
$ systemctl show -p DefaultLimitNOFILE -p DefaultLimitNOFILESoft
DefaultLimitNOFILE=524288
DefaultLimitNOFILESoft=1024
$ systemctl show systemd-journald -p LimitNOFILE -p LimitNOFILESoft
LimitNOFILE=524288
LimitNOFILESoft=524288
$ grep 'open files' /proc/$(pgrep -x systemd-journal)/limits
Max open files            524288               524288               files
```

**`systemctl show -p PROPERTY`** prints one of systemd's settings. **`DefaultLimitNOFILE`** and **`DefaultLimitNOFILESoft`** are the hard and soft open-files limits every unit starts with, 524288 and 1024, the numbers this lesson began with: the lab login is a session that systemd started too. `systemd-journald`'s unit asks for more, **`LimitNOFILE=524288`**, both values, and its process has them.

**`systemd-run`** starts a command as a service, a unit of its own, which [[systemd]] shows in full. Start one as learner, and one with a limit:

```console runnable
$ sudo systemd-run --unit=plain --uid=learner sleep 600
Running as unit: plain.service; invocation ID: fc82999aa41840d1918ba78f12ea165a
$ grep 'open files' /proc/$(systemctl show -p MainPID --value plain)/limits
Max open files            1024                 524288               files
$ sudo systemd-run --unit=capped -p LimitNOFILE=200 sleep 600
Running as unit: capped.service; invocation ID: 77b73bb517844cc4a0215a54ff213513
$ systemctl show capped -p MainPID -p LimitNOFILE -p LimitNOFILESoft
MainPID=843
LimitNOFILE=200
LimitNOFILESoft=200
$ grep 'open files' /proc/$(systemctl show -p MainPID --value capped)/limits
Max open files            200                  200                  files
$ sudo systemctl stop plain capped
```

- **`--unit=NAME`** names the unit, **`--uid=learner`** runs it as learner, and **`-p PROPERTY=VALUE`** sets a property, as a line in a unit file would.
- **`MainPID`** is the service's process, and **`--value`** prints the value without the name, ready for `$( )`.
- `plain` runs as learner and got 1024 and 524288, systemd's defaults, though `90-late.conf` gives learner 3000: no session, no `limits.d`.
- `capped` got 200 for both. **`LimitNOFILE=SOFT:HARD`** sets them apart, and systemd.exec(5) has a `Limit…=` property for every `RLIMIT_`, `LimitCPU=`, `LimitFSIZE=`, `LimitNPROC=`, `LimitCORE=` and the rest.
- **`systemctl stop`** stops both units, and their sleeps with them.

A service that runs out of files is fixed in its unit, never in `limits.conf`:

```text
[Service]
LimitNOFILE=65536
```

[[systemd]] writes that as a drop-in, a small file that changes a unit without editing it. `DefaultLimitNOFILE=` in `/etc/systemd/system.conf` changes the default for every unit.

That is the lesson's work. Leave the machine and stop it, which throws `limits.d` and every change away:

```console runnable
$ exit
logout

$ lab stop
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `ulimit -a` | every soft limit of this shell, with its option and unit |
| `ulimit -n`, `-Sn`, `-Hn` | the soft open-files limit; the soft one; the hard one |
| `ulimit -n N`, `-Sn N`, `-Hn N` | set both; set the soft one; set the hard one, for this shell and what it starts |
| `ulimit -f`, `-t`, `-v`, `-u`, `-c` | file size, processor seconds, address space, processes, core size |
| `( ulimit … ; CMD )` | run `CMD` under a limit in a subshell, and keep this shell's |
| `kill -l STATUS` | the signal that a status above 128 stands for |
| `cat /proc/PID/limits` | any process's soft and hard limits, in the kernel's units |
| `cat /proc/sys/fs/nr_open` | the highest open-files limit a process may have |
| `prlimit --pid PID` | every limit of a process |
| `prlimit --pid PID --nofile=SOFT:HARD`, `=SOFT:`, `=:HARD` | change a running process's limits; only the soft one; only the hard one |
| `prlimit --fsize=BYTES CMD` | run `CMD` under a limit |
| `prlimit --nofile --noheadings --output=SOFT,HARD` | the two numbers, alone |
| `/etc/security/limits.conf`, `/etc/security/limits.d/NAME.conf` | `pam_limits`'s files: `DOMAIN TYPE ITEM VALUE` |
| `grep -rl pam_limits /etc/pam.d` | the programs whose sessions read them |
| `sudo runuser -u USER -- CMD` | run `CMD` as `USER` in a new session |
| `systemctl show -p DefaultLimitNOFILE`, `UNIT -p LimitNOFILE` | systemd's default open-files limit; a unit's |
| `sudo systemd-run --unit=NAME -p LimitNOFILE=N CMD` | run `CMD` as a service with a limit |

```quiz
id: rl-both
question: "Your shell's open-files limits are 1024 soft and 524288 hard. You run `ulimit -n 2048`, then `ulimit -n 4096`, and the second says `Operation not permitted`. Why?"
options:
  - text: "With neither `-S` nor `-H`, `ulimit -n 2048` set both limits, so the hard limit was 2048, and only root raises a hard limit"
    correct: true
  - "A shell may change a limit only once"
  - "4096 is above `nr_open`"
  - "`ulimit -n` adds to the limit, and 2048 plus 4096 is too many"
explanation: "Bash and dash both set the soft and the hard limit when neither option is given. `ulimit -Sn 2048` would have left the hard limit at 524288, and `ulimit -Sn 4096` would then have worked."
```

```quiz
id: rl-status
question: "A backup script runs `( ulimit -f 1048576; tar -cf /backup/home.tar /home )`, and the job's status is 153. What happened?"
options:
  - text: "`tar` was killed by `SIGXFSZ`, 128 plus 25: the archive reached the file-size limit, 1 GiB in Bash's 1024-byte blocks"
    correct: true
  - "`tar` met an error and chose to exit with 153"
  - "The disk was full"
  - "`tar` ran out of processor time"
explanation: "`kill -l 153` says `XFSZ`. A full disk is the error `ENOSPC`, which `tar` reports with a message and status 2; processor time is `SIGXCPU`, status 152."
```

```quiz
id: rl-session
question: "You add `learner soft nofile 4096` to `/etc/security/limits.d/learner.conf` and run `ulimit -n` in the same terminal. It still says 1024. What is wrong?"
options:
  - text: "Nothing: `pam_limits` sets limits when a session opens, so a new login, or `sudo runuser -u learner -- prlimit --nofile`, shows 4096"
    correct: true
  - "The file must be named `limits.conf`"
  - "A soft limit in `limits.d` needs a hard line too"
  - "The change needs a reboot"
explanation: "Your shell got its limits when you logged in, and a running process keeps them. `prlimit --pid` could raise this shell's now; a new session reads the file."
```

```quiz
id: rl-service
question: "nginx, started by systemd, logs `Too many open files`. You add `www-data hard nofile 65536` and `www-data soft nofile 65536` to `limits.conf` and restart it. Why does nothing change?"
options:
  - text: "A service is started by systemd, with no PAM session, so `pam_limits` never reads `limits.conf` for it: `LimitNOFILE=65536` in its unit does"
    correct: true
  - "`nofile` cannot go above 1024"
  - "`limits.conf` only takes group names"
  - "nginx reads its limits once, at install"
explanation: "systemd gives each unit `DefaultLimitNOFILE`, or the unit's own `LimitNOFILE=`. `systemctl show nginx -p LimitNOFILE` and `/proc/PID/limits` show what it has."
```

```quiz
id: rl-prlimit
question: "A running server has 256 soft and 8192 hard. You run `prlimit --pid 812 --nofile=4096`. What are its limits now?"
options:
  - text: "4096 soft and 4096 hard: one number sets both, so the hard limit went down"
    correct: true
  - "4096 soft and 8192 hard"
  - "256 soft and 4096 hard"
  - "Unchanged: a running process's limits cannot be changed"
explanation: "`--nofile=4096:` changes only the soft limit. Lowering the hard limit to 4096 was allowed, and raising it back takes root."
```

```mistakes
- **`ulimit -n N` to raise the soft limit.** It sets the hard limit too, and you cannot raise that again. Write `ulimit -Sn N`.
- **`prlimit --nofile=N` on a running process.** The same trap: both limits. Write `--nofile=N:` for the soft one.
- **`ulimit` in the terminal for a running program.** It changes your shell and what it starts from now on. A program already running needs `prlimit --pid`.
- **Counting `ulimit -f` in bytes.** Bash counts 1024-byte blocks, dash 512, `prlimit` bytes, and `limits.conf` KiB. `ulimit -f 1048576` is 1 GiB in Bash.
- **`limits.conf` for a service.** No PAM session, no `limits.conf`: set `LimitNOFILE=` in the unit.
- **A typo in an item name.** The line is skipped and the login goes on. Read `journalctl -t sudo` or `-t runuser` for `unknown limit item`, and test in a new session.
- **A soft value above the hard one in `limits.d`.** The soft limit came out equal to the hard one: `soft nofile 8192` with `hard nofile 4096` gave 4096 and 4096.
- **A hard `nofile` above `nr_open`.** The module cannot set it, logs `Could not set limit for 'nofile'`, and the session keeps the old limits, soft and hard. `unlimited` is allowed, and means `nr_open`.
- **`*` for root.** `*` and `@group` lines never reach root. Name `root` in a line of its own.
- **A file in `limits.d` without `.conf`.** Only `*.conf` files are read.
- **Logging out after a change you have not tried.** A wrong `limits.conf` reaches every new login. Keep the working session open until a new one shows the limits you meant.
```

## Practice

The first task works in the node, in `~/lab/processes/resource-limits`. The other two work in the lab machine, and each one's setup stops it first, so it starts fresh: make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: rl-capped
title: A command on a short leash
goal: |
  Write `~/lab/processes/resource-limits/capped.sh`, a Bash script that runs the command it is given, with its arguments as they were given, under three limits, each one soft and hard: files of at most 1 MiB, 1048576 bytes; 10 seconds of processor time; and 64 open files. The command takes the script's place, as `exec` does, so it keeps the script's PID, and its exit status is the script's.
setup: |
  mkdir -p /home/learner/lab/processes/resource-limits
  cd /home/learner/lab/processes/resource-limits
  rm -f capped.sh
hints:
  - '`ulimit -f`, `-t` and `-n` with neither `-S` nor `-H` set both limits. In Bash, `-f` counts 1024-byte blocks, so 1 MiB is 1024.'
  - '`exec "$@"` after the limits puts the command in the script''s process, with every argument as it was.'
  - '`prlimit` counts in bytes and runs the command it is given, so one line does it too: `exec prlimit --fsize=1048576 --cpu=10 --nofile=64 "$@"`.'
checks:
  - name: the command runs under the three limits, soft and hard
    run: |
      cd /tmp
      timeout 5 /home/learner/lab/processes/resource-limits/capped.sh cat /proc/self/limits 2>&1 | awk '/^Max file size/ { f = $4 " " $5 } /^Max cpu time/ { c = $4 " " $5 } /^Max open files/ { n = $4 " " $5 } END { print "file size " f ", cpu time " c ", open files " n }'
    expect: file size 1048576 1048576, cpu time 10 10, open files 64 64
  - name: the command takes the script's place
    run: |
      cd /tmp
      /home/learner/lab/processes/resource-limits/capped.sh sleep 43 > /dev/null 2>&1 &
      p=$!
      for i in $(seq 30); do [ "$(ps -o comm= -p "$p")" = sleep ] && break; sleep 0.1; done
      c=$(ps -o comm= -p "$p")
      if [ "$c" = sleep ]; then echo "PID $p is the command"; else echo "PID $p is ${c:-gone}: the command did not take the script's place"; fi
      kill "$p" 2> /dev/null; pkill -u learner -f '^sleep 43$'
    match: 'PID [0-9]+ is the command'
  - name: it keeps the arguments and the exit status
    run: |
      cd /tmp
      timeout 5 /home/learner/lab/processes/resource-limits/capped.sh printf '[%s]\n' 'two words' '*' 2>&1
      timeout 5 /home/learner/lab/processes/resource-limits/capped.sh sh -c 'exit 7' > /dev/null 2>&1
      echo "status $?"
    expect: |
      [two words]
      [*]
      status 7
solution: |
  cat > ~/lab/processes/resource-limits/capped.sh <<'EOF'
  #!/bin/bash
  # capped.sh COMMAND [ARG]...: runs COMMAND with files of at most 1 MiB, 10 s of processor time and 64 open files
  ulimit -f 1024
  ulimit -t 10
  ulimit -n 64
  exec "$@"
  EOF
  chmod +x ~/lab/processes/resource-limits/capped.sh
  ~/lab/processes/resource-limits/capped.sh prlimit --fsize --cpu --nofile
```

```task
id: rl-raise
title: More files for a running server
goal: |
  In the lab machine, `server.sh` runs as learner from `~/lab/processes/resource-limits`. It was started with an open-files limit of 256, soft, and 8192, hard, and it needs 4096. Raise its soft limit to 4096 while it runs, without starting it again, and leave its hard limit at 8192.
setup: |
  lab stop
  mkdir -p /home/learner/lab/processes/resource-limits
  cd /home/learner/lab/processes/resource-limits
  rm -f server.log
  printf '%s\n' '#!/bin/bash' '# server.sh: a server that needs many open files' 'echo started >> server.log' 'sleep 3600 &' 'wait' > server.sh
  chmod 755 server.sh
  lab run 'cd /home/learner/lab/processes/resource-limits && setsid -f runuser -u learner -- prlimit --nofile=256:8192 ./server.sh < /dev/null > /dev/null 2>&1'
  for i in $(seq 50); do [ -n "$(lab run 'pgrep -u learner -x server.sh')" ] && [ -s server.log ] && break; sleep 0.2; done
hints:
  - '`lab` opens a shell in the machine, where `pgrep -x server.sh` finds its PID. The node has a process table of its own, without it.'
  - '`prlimit --pid PID --nofile` shows its limits, and `--nofile=SOFT:` sets the soft one alone.'
  - '`--nofile=4096`, one number, sets the hard limit to 4096 too.'
checks:
  - name: the server is still the one that started
    run: |
      cd /home/learner/lab/processes/resource-limits
      p=$(lab run 'pgrep -u learner -x server.sh')
      [ "$(echo "$p" | grep -c .)" = 1 ] || { echo "server.sh running in lab1: $(echo $p)"; exit; }
      n=$(grep -c '^started' server.log)
      [ "$n" = 1 ] && echo "the server is still the one that started" || echo "server.log shows $n starts: the server was started again"
    expect: the server is still the one that started
  - name: its open-files limits are 4096 soft and 8192 hard
    run: |
      lab run 'p=$(pgrep -u learner -x server.sh) && grep "^Max open files" /proc/$p/limits' | awk '{ print "soft " $4 ", hard " $5 } END { if (NR == 0) print "server.sh is not running in lab1" }'
    expect: soft 4096, hard 8192
solution: |
  lab run 'prlimit --pid "$(pgrep -u learner -x server.sh)" --nofile=4096:'
  lab run 'prlimit --pid "$(pgrep -u learner -x server.sh)" --nofile'
```

```task
id: rl-login
title: More files at every login
goal: |
  In the lab machine, give learner an open-files limit of 4096, soft, and 8192, hard, at every login, with a file of your own in `/etc/security/limits.d`. Other users keep the defaults, and `/etc/security/limits.conf` stays as it is.
setup: |
  lab stop
hints:
  - 'A line is `DOMAIN TYPE ITEM VALUE`: `learner soft nofile 4096`. The hard limit is a second line.'
  - 'Only files ending in `.conf` are read. `printf ''%s\n'' LINE LINE | sudo tee /etc/security/limits.d/learner.conf` writes one.'
  - 'A new session shows the result: `sudo runuser -u learner -- prlimit --nofile`, or leave with `exit` and come back with `lab`.'
checks:
  - name: a login as learner gets 4096 soft and 8192 hard
    run: |
      lab run 'systemd-run --quiet --pipe --wait --uid=learner -p PAMName=login prlimit --nofile --noheadings --output=SOFT,HARD' 2>&1 | awk '{ print "soft " $1 ", hard " $2 }'
    expect: soft 4096, hard 8192
  - name: another user keeps the defaults
    run: |
      lab run 'systemd-run --quiet --pipe --wait --uid=nobody -p PAMName=login prlimit --nofile --noheadings --output=SOFT,HARD' 2>&1 | awk '{ print "soft " $1 ", hard " $2 }'
    expect: soft 1024, hard 524288
  - name: limits.conf is as it was
    run: |
      lab run 'cat /etc/security/limits.conf' | cmp -s - /etc/security/limits.conf && echo "limits.conf is as it was" || echo "limits.conf was changed"
    expect: limits.conf is as it was
solution: |
  printf '%s\n' 'learner soft nofile 4096' 'learner hard nofile 8192' | lab run 'cat > /etc/security/limits.d/learner.conf'
  lab run 'runuser -u learner -- prlimit --nofile'
```
