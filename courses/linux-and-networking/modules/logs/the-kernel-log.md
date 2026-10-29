---
id: the-kernel-log
title: "The kernel log"
summary: "Read what the kernel says about the machine: its ring buffer with dmesg, who may read it, its times and levels, an out-of-memory kill read line by line, the same messages in the journal with journalctl -k and from an earlier boot, and the messages worth knowing on sight."
minutes: 35
objectives:
  - Read the kernel's ring buffer with `dmesg`, and say why it needs root on Ubuntu
  - Show its times as seconds since boot and as the clock's time with `-T`, and say when `-T` is wrong
  - Filter it by level and facility with `-l` and `-f`, and show them with `-x`
  - Read an out-of-memory kill in the kernel log, and find the unit and the program it killed
  - Read the kernel's messages in the journal with `journalctl -k`, the last boot's included
  - Name the kernel messages that mean a failing disk, a crash, a hung task or a lost link
sources:
  - title: "dmesg(1)"
    url: https://man7.org/linux/man-pages/man1/dmesg.1.html
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
  - title: "The Linux kernel: printk and log levels"
    url: https://docs.kernel.org/core-api/printk-basics.html
  - title: "The Linux kernel: /proc/sys/kernel, dmesg_restrict and printk"
    url: https://docs.kernel.org/admin-guide/sysctl/kernel.html
  - title: "The Linux kernel: Memory Resource Controller, out of memory"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
resources:
  - title: "The Linux kernel: /dev/kmsg"
    url: https://docs.kernel.org/admin-guide/abi-testing.html#abi-dev-kmsg
    kind: reference
    note: "The device journald and dmesg read the ring buffer through, and the format of each record."
  - title: "The Linux kernel: Bug hunting"
    url: https://docs.kernel.org/admin-guide/bug-hunting.html
    kind: guide
    note: "Reading an oops and its `Call Trace:` from the kernel log, and finding the line of the kernel's source it points to."
---

## The ring buffer

The kernel cannot write to a file: it runs before any file system is mounted, and under every program that could write one. It keeps its messages in memory instead, in a **ring buffer**: a fixed space that, once full, takes each new message in place of the oldest. A driver that finds a disk, a link that goes down, a process killed for memory: each is a line there.

This lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/the-kernel-log; cd ~/lab/logs/the-kernel-log
```

Every command below runs in `lab1`, until the last `exit`. **`dmesg`**, `/bin/dmesg` from the package `util-linux`, prints the ring buffer:

```console runnable
$ dmesg
dmesg: read kernel buffer failed: Operation not permitted

$ cat /proc/sys/kernel/dmesg_restrict
1
```

**`kernel.dmesg_restrict = 1`**: only root, or a process with the capability `CAP_SYSLOG`, may read it. The kernel's messages hold addresses in its memory, which help an attacker, so Ubuntu closes them. With `sudo`:

```console runnable
$ sudo dmesg | head -n 5
[    0.000000] Booting Linux on physical CPU 0x0000000000 [0x610f0000]
[    0.000000] Linux version 6.12.76-linuxkit (root@buildkitsandbox) (gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1) #1 SMP Sat Jul 11 11:18:11 UTC 2026
[    0.000000] OF: reserved mem: Reserved memory: No reserved-memory node in the DT
[    0.000000] Zone ranges:
[    0.000000]   DMA      [mem 0x0000000070000000-0x00000000efffffff]
dmesg: write error

$ uname -r
6.12.76-linuxkit

$ sudo dmesg | wc -l
1881
```

**`dmesg: write error`** is dmesg saying that `head` stopped reading after its five lines; it is harmless, and comes after each `| head` below. The first lines are the start of the kernel: its version, the one `uname -r` prints, the compiler that built it, the memory it found. The lab machine is a container, so this is the kernel of the machine under it, Docker's virtual machine, and its log holds every container's messages, this lab machine's among them: the network devices made for them, and the processes killed in them.

## Times

```console runnable
$ cat /proc/uptime
27537.18 103391.42

$ sudo dmesg -T | head -n 2
[Thu Oct 29 09:41:13 2026] Booting Linux on physical CPU 0x0000000000 [0x610f0000]
[Thu Oct 29 09:41:13 2026] Linux version 6.12.76-linuxkit (root@buildkitsandbox) (gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1) #1 SMP Sat Jul 11 11:18:11 UTC 2026
dmesg: write error
```

- **`[    0.000000]`**: seconds since the kernel started, to the microsecond. `/proc/uptime`'s first number is the same clock now, so a line at `[ 25000.5]` came about that many seconds into it.
- **`-T`** prints the clock's time. dmesg works it out from the time now and the seconds since the start, so it is wrong on a machine that has slept: the seconds stop while it sleeps and the clock does not. The journal, below, keeps the real time of each line.
- **`-t`** leaves the time out, and **`--since`** and **`--until`** take a time, as `journalctl` does: `dmesg --since -10min`.

## Levels

Each message has a level, the eight of syslog, `emerg` to `debug`, and a facility, `kern` for the kernel's own:

```console runnable
$ sudo dmesg -x | head -n 3
kern  :info  : [    0.000000] Booting Linux on physical CPU 0x0000000000 [0x610f0000]
kern  :notice: [    0.000000] Linux version 6.12.76-linuxkit (root@buildkitsandbox) (gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1) #1 SMP Sat Jul 11 11:18:11 UTC 2026
kern  :info  : [    0.000000] OF: reserved mem: Reserved memory: No reserved-memory node in the DT
dmesg: write error

$ sudo dmesg -l err,warn | head -n 4
[    0.044250] pci-host-generic 40000000.pci: Memory resource size exceeds max for 32 bits
[    0.489448] netlink: 'initd': attribute type 4 has an invalid length.
[    0.811588] fakeowner: loading out-of-tree module taints kernel.
[16570.898915] python3 invoked oom-killer: gfp_mask=0xcc0(GFP_KERNEL), order=0, oom_score_adj=0
dmesg: write error

$ cat /proc/sys/kernel/printk
4	4	1	7
```

- **`-x`** prints the facility and the level in front of each line.
- **`-l LEVELS`** keeps those levels, a list, and **`-f FACILITIES`** those facilities.
- **`/proc/sys/kernel/printk`**: the first number is the console's level. A message more serious than 4, `warning`, is also printed on the console, the screen of a machine with no desktop; the kernel's `loglevel=` at boot sets it.

The warnings here are the virtual machine's: a device it describes oddly, `pci-host-generic`; a module from outside the kernel's tree, `fakeowner`, which **taints** the kernel, marks it as running code the kernel's makers have not checked, so a crash report says so; and `invoked oom-killer`, from a kill before this lesson, of the kind the next section makes. Most lines of most machines are like the first three, and worth reading only when something fails.

## An out-of-memory kill

The kernel's most useful message to most people is the one it writes when it kills a process for memory. Make one, with a service that may use 20M and asks for 200M:

```console runnable
$ sudo systemd-run --wait --unit=hog -p MemoryMax=20M -p MemorySwapMax=0 python3 -c 'b = bytearray(200 * 1024 * 1024)'
Running as unit: hog.service; invocation ID: 6d0dc43b8fa546fbadeb33de5c4191a0
          Finished with result: oom-kill
Main processes terminated with: code=killed, status=9/KILL
               Service runtime: 47ms
             CPU time consumed: 20ms
                   Memory peak: 20M (swap: 0B)
```

`systemd-run --wait` reports how the service ended: **`oom-kill`**, killed by the kernel's **out-of-memory killer**, the OOM killer, with `SIGKILL`. The kernel's side of it:

```console runnable
$ sudo dmesg | grep -E 'invoked oom-killer|memory: usage|Killed process' | tail -n 3
[27537.971444] python3 invoked oom-killer: gfp_mask=0xcc0(GFP_KERNEL), order=0, oom_score_adj=0
[27537.971532] memory: usage 20480kB, limit 20480kB, failcnt 42
[27537.971629] Memory cgroup out of memory: Killed process 1753420 (python3) total-vm:221400kB, anon-rss:20096kB, file-rss:5400kB, shmem-rss:0kB, UID:0 pgtables:104kB oom_score_adj:0

$ sudo dmesg | grep 'oom-kill:' | tail -n 1 | tr ',' '\n'
[27537.971603] oom-kill:constraint=CONSTRAINT_MEMCG
nodemask=(null)
cpuset=payload
mems_allowed=0
oom_memcg=/docker/067634444f9e26e61665579553a72b540d514ab4cb7dc0c6b72df9160fd05a18/lab/payload/system.slice/hog.service
task_memcg=/docker/067634444f9e26e61665579553a72b540d514ab4cb7dc0c6b72df9160fd05a18/lab/payload/system.slice/hog.service
task=python3
pid=1753420
uid=0
```

The kernel writes a report of many lines for each kill; `grep` keeps the ones that say the most, and `tail` the newest, as the buffer keeps the kills of every container on the virtual machine, and of the lab machines before this one. `tr` puts each field of the long `oom-kill:` line on a line of its own. From the top:

- **`python3 invoked oom-killer`**: the process that asked for memory when there was none left; often, not always, the one that gets killed.
- **`memory: usage 20480kB, limit 20480kB`**: the cgroup's use and its limit, `MemoryMax=20M`. A kill for the whole machine's memory says `Out of memory` and shows the machine's memory instead.
- **`Killed process N (python3)`**: the process killed, with what it used. Its number is the one the virtual machine knows it by, not the lab machine's: the kernel prints a process's ID as its outermost PID namespace sees it.
- **`oom-kill:constraint=CONSTRAINT_MEMCG`**: the limit was a memory cgroup's. **`oom_memcg=`** is the cgroup whose limit it was, and **`task_memcg=`** the killed process's, both paths in the cgroup tree of *Transient units and resource control*: they end in `hog.service`, under the lab machine's own tree, `lab/payload`, under the node's container in `/docker`.

systemd saw it too, and says so in the service's journal:

```console runnable
$ sudo journalctl -u hog -o cat
Started hog.service - [systemd-run] /usr/bin/python3 -c "b = bytearray(200 * 1024 * 1024)".
hog.service: The kernel OOM killer killed some processes in this unit.
hog.service: Main process exited, code=killed, status=9/KILL
hog.service: Failed with result 'oom-kill'.
```

A machine whose services restart for no reason often has this line in its kernel log; `sudo dmesg | grep -i 'killed process'` is the first thing to look for.

## In the journal

journald reads the kernel's ring buffer too, through the device **`/dev/kmsg`**, and keeps its messages with the rest, under the identifier `kernel`. **`journalctl -k`**, or `--dmesg`, shows them:

```console runnable
$ sudo journalctl -k -n 3
-- No entries --

$ ls -l /dev/kmsg
ls: cannot access '/dev/kmsg': No such file or directory
```

This lab machine is a container with no `/dev/kmsg` of its own, so its journal has no kernel lines: `-- No entries --`. On a machine of its own, `journalctl -k` shows what `dmesg` shows, with three things more:

- **earlier boots**: the ring buffer is in memory and starts empty at each boot, the journal on the disk keeps them, so **`journalctl -k -b -1`** is the kernel log of the boot before, the one that crashed;
- **the real time** of each line, which `-T` only guesses;
- **every filter** of the journal: `journalctl -k -p err -b`, `journalctl -k -S "10 min ago"`, `journalctl -k -g 'usb|sd[a-z]'`.

**`dmesg -w`** follows the ring buffer as new lines arrive, as `journalctl -f` does; it reads them from `/dev/kmsg` too, so on this lab machine it prints what is there and ends. `journalctl -kf` follows the same on a machine of its own.

## Messages worth knowing

| A line with | Means |
|---|---|
| `Out of memory: Killed process`, `Memory cgroup out of memory` | the OOM killer ended a process |
| `segfault at ... ip ... error` | a program used memory it had no right to, and crashed |
| `I/O error, dev sda, sector`, `EXT4-fs error` | a disk, or the file system on it, is failing |
| `task ... blocked for more than 120 seconds` | a process waited two minutes for the kernel, often on a disk or a network share |
| `link is not ready`, `Link is Down`, `Link is Up` | a network cable or a virtual link changed |
| `new high-speed USB device` | a device was plugged in |
| `Call Trace:` | the kernel's own trace of where something went wrong, under the line that says what |

**`dmesg -c`** prints the buffer and clears it. Never on a machine others use, the lab's included: the buffer is the kernel's, and it is everyone's.

Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **`dmesg` as a user, and taking `Operation not permitted` for an empty log.** `sudo dmesg`.
- **Trusting `dmesg -T` on a laptop or a virtual machine that has slept.** The times drift. `journalctl -k` has the real ones.
- **Looking for last night's crash with `dmesg`.** The ring buffer starts empty at each boot. `journalctl -k -b -1`.
- **Reading a container's kernel log as the container's alone.** A container shares the host's kernel, and its log is the host's.
- **Taking `python3 invoked oom-killer` for the process that was killed.** It asked for memory; `Killed process` names the one the kernel ended.
- **`dmesg -c` to see only new lines.** It clears the buffer for everyone. `dmesg --since` or `journalctl -k -f`.
```

```quiz
id: tk-ring
question: "Why does the kernel keep its messages in a ring buffer in memory and not in a file?"
options:
  - text: "It writes them before any file system is mounted and under every program that could write one"
    correct: true
  - "Files are too slow for the kernel"
  - "To keep them secret from root"
  - "Because journald forbids it"
explanation: "The kernel logs from its first microsecond. The buffer has a fixed size, and the oldest lines give way to new ones; journald and dmesg read it, and journald keeps a copy on the disk."
```

```quiz
id: tk-restrict
question: "On Ubuntu, `dmesg` as an ordinary user says `read kernel buffer failed: Operation not permitted`. Why?"
options:
  - text: "`kernel.dmesg_restrict` is 1: only root or `CAP_SYSLOG` may read the buffer"
    correct: true
  - "The buffer is empty"
  - "The user is not in the group `systemd-journal`"
  - "dmesg works only on the console"
explanation: "The kernel's messages can show addresses in its memory, which help an attacker. `sudo dmesg` reads it, or `journalctl -k` for a member of `systemd-journal` or `adm` on a machine whose journal has the kernel's lines."
```

```quiz
id: tk-boot
question: "A server rebooted itself at night. Where is the kernel's log from before the reboot?"
options:
  - text: "In the journal on the disk: `journalctl -k -b -1`"
    correct: true
  - "In `dmesg`, at the top"
  - "In `/proc/kmsg`"
  - "Nowhere: the kernel's log is in memory only"
explanation: "The ring buffer starts empty at each boot. journald copied its lines into the journal as they came, and a journal on the disk keeps the boots before."
```

```quiz
id: tk-oom
question: "In an OOM report, `nginx invoked oom-killer` is followed by `Killed process 812 (java)`. What happened?"
options:
  - text: "nginx asked for memory there was none of, and the kernel killed java to free some"
    correct: true
  - "nginx killed java"
  - "The kernel killed nginx, then java"
  - "java invoked nginx, which ran out of memory"
explanation: "The process that asks for memory triggers the OOM killer; the killer picks the process whose death frees the most, by its `oom_score`. They are often the same process, and not always."
```

```quiz
id: tk-time
question: "What do the numbers in `[ 3605.120001]` at the start of a `dmesg` line count?"
options:
  - text: "Seconds since the kernel started"
    correct: true
  - "Seconds since 1970"
  - "Lines since the buffer was cleared"
  - "Microseconds since the last message"
explanation: "It is the kernel's monotonic clock since boot, the clock `/proc/uptime` shows. `dmesg -T` turns it into a date, a guess on a machine that has slept."
```

```task
id: tk-unit
title: Which service ran out
goal: |
  On the lab machine, three services were started, `alpha`, `beta` and `gamma`, and the kernel killed the process of one of them for memory. Find out which one from the kernel log, and write its name, `alpha`, `beta` or `gamma`, into `/home/learner/lab/logs/oom-unit.txt`.
setup: |
  lab stop
  rm -f /home/learner/lab/logs/oom-unit.txt
  lab run 'u=$(shuf -n 1 -e alpha beta gamma); echo "$u" > /root/.oom-unit; for n in alpha beta gamma; do if [ "$n" = "$u" ]; then systemd-run --quiet --unit=$n -p MemoryMax=20M -p MemorySwapMax=0 python3 -c "import time; b = bytearray(200 * 1024 * 1024); time.sleep(3600)"; else systemd-run --quiet --unit=$n python3 -c "import time; time.sleep(3600)"; fi; done; sleep 2; mkdir -p /home/learner/lab/logs && chown learner: /home/learner/lab /home/learner/lab/logs' > /dev/null 2>&1
hints:
  - '`sudo dmesg | grep -i oom-kill` shows the line the kernel writes for each kill. The buffer keeps the kills of the lab machines before this one too: the newest is the one.'
  - '`task_memcg=` is the cgroup of the process it killed, and a service''s cgroup is named after it.'
  - '`systemctl --failed` and the service''s journal say the same, from systemd''s side.'
checks:
  - name: the file names the service the kernel killed
    run: |
      lab run 'a=$(cat /root/.oom-unit); b=$(cat /home/learner/lab/logs/oom-unit.txt 2>/dev/null); b=${b%.service}; if [ "$a" = "$b" ]; then echo "the one the kernel killed"; else echo "not the one: $b"; fi'
    expect: the one the kernel killed
solution: |
  lab run "dmesg | grep 'oom-kill:' | tail -n 1 | sed -E 's/.*task_memcg=[^,]*\/([a-z]+)\.service.*/\1/' > /home/learner/lab/logs/oom-unit.txt"
```

```task
id: tk-limit
title: The limit it hit
goal: |
  On the lab machine, the service `importer` was killed for memory. Write the memory limit it hit, as the kernel's OOM report gives it in kB, the number alone, into `/home/learner/lab/logs/limit.txt`.
setup: |
  lab stop
  rm -f /home/learner/lab/logs/limit.txt
  lab run 'm=$(shuf -n 1 -e 16 24 32); echo $((m * 1024)) > /root/.oom-limit; systemd-run --quiet --wait --unit=importer -p MemoryMax=${m}M -p MemorySwapMax=0 python3 -c "b = bytearray(300 * 1024 * 1024)"; mkdir -p /home/learner/lab/logs && chown learner: /home/learner/lab /home/learner/lab/logs' > /dev/null 2>&1
hints:
  - 'The kernel writes several lines for a kill: `sudo dmesg | grep -i -A2 "invoked oom-killer"`.'
  - 'One line starts `memory: usage`, and gives the limit after it.'
  - 'Keep the number before `kB`, of the newest report.'
checks:
  - name: the file has the limit in kB
    run: |
      lab run 'a=$(cat /root/.oom-limit); b=$(tr -d " \n" < /home/learner/lab/logs/limit.txt 2>/dev/null); if [ "$a" = "$b" ]; then echo "the limit"; else echo "not the limit: $b"; fi'
    expect: the limit
solution: |
  lab run "dmesg | grep 'memory: usage' | tail -n 1 | sed -E 's/.*limit ([0-9]+)kB.*/\1/' > /home/learner/lab/logs/limit.txt"
```

```task
id: tk-errors
title: The kernel's errors
goal: |
  Save the kernel's messages of level `err` and worse, `emerg`, `alert`, `crit` and `err`, as they are in the ring buffer now, without their times, into `/home/learner/lab/logs/kernel-errors.txt` on the lab machine. A service, `scanner`, was just killed for memory, so there is at least one.
setup: |
  lab stop
  rm -f /home/learner/lab/logs/kernel-errors.txt
  lab run 'mkdir -p /home/learner/lab/logs && chown learner: /home/learner/lab /home/learner/lab/logs; systemd-run --quiet --wait --unit=scanner -p MemoryMax=16M -p MemorySwapMax=0 python3 -c "b = bytearray(300 * 1024 * 1024)"; dmesg -l emerg,alert,crit,err | wc -l > /root/.err-count' > /dev/null 2>&1
hints:
  - '`dmesg` needs root on Ubuntu.'
  - '`-l` takes a list of levels, with commas. A kill is reported in lines of several levels, and `invoked oom-killer` is a warning.'
  - '`-t` leaves the times out.'
checks:
  - name: the file has no times
    run: |
      lab run 'f=/home/learner/lab/logs/kernel-errors.txt; if [ ! -s "$f" ]; then echo "no file, or an empty one"; elif grep -q "^\[" "$f"; then echo "lines with times"; else echo "no times"; fi'
    expect: no times
  - name: the file has the errors and no warnings
    run: |
      lab run 'f=/home/learner/lab/logs/kernel-errors.txt; if grep -q "invoked oom-killer" "$f" 2>/dev/null; then echo "warnings in it"; elif grep -q "Killed process" "$f" 2>/dev/null; then echo "errors only"; else echo "no errors in it"; fi'
    expect: errors only
  - name: the file has every error in the ring buffer
    run: |
      lab run 'f=/home/learner/lab/logs/kernel-errors.txt; n=$(cat "$f" 2>/dev/null | wc -l); if [ "$n" -ge "$(cat /root/.err-count)" ] && dmesg -l emerg,alert,crit,err -t | head -n "$n" | cmp -s - "$f"; then echo "every error"; else echo "not the errors in the ring buffer"; fi'
    expect: every error
solution: |
  lab run "dmesg -l emerg,alert,crit,err -t > /home/learner/lab/logs/kernel-errors.txt"
```
