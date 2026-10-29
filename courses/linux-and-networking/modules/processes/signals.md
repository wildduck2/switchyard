---
id: signals
title: Signals
summary: "Tell a process something. Learn what a signal is and the ones you meet, read what a process does with each from /proc, send them with kill, pkill and killall and with the terminal's keys, see what the kernel sends, end a process with TERM before KILL, pause one with STOP and CONT, signal a whole group, and read an exit status over 128."
minutes: 50
objectives:
  - Name the signals you meet, their numbers and their default actions, and turn names, numbers and exit statuses into each other with `kill -l`
  - Send signals with `kill`, `pkill` and `killall`, to one process, to many by name, and to a whole process group
  - Read what a process does with each signal, the default, ignore it or catch it, from `/proc/PID/status`, and know that `KILL` and `STOP` cannot be caught or ignored
  - End a process with `TERM` before `KILL`, and pause and resume one with `STOP` and `CONT`
  - Tell which signals the terminal's keys, the kernel and `timeout` send, and read an exit status over 128 as the signal that ended a command
sources:
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
  - title: "kill(1)"
    url: https://man7.org/linux/man-pages/man1/kill.1.html
  - title: "killall(1)"
    url: https://man7.org/linux/man-pages/man1/killall.1.html
  - title: "pgrep(1), pkill and pidwait"
    url: https://man7.org/linux/man-pages/man1/pgrep.1.html
  - title: "skill(1) and snice"
    url: https://man7.org/linux/man-pages/man1/skill.1.html
  - title: "timeout(1)"
    url: https://man7.org/linux/man-pages/man1/timeout.1.html
  - title: "sigaction(2)"
    url: https://man7.org/linux/man-pages/man2/sigaction.2.html
  - title: "proc_pid_status(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
resources:
  - title: "Bash Reference Manual: Signals"
    url: https://www.gnu.org/software/bash/manual/html_node/Signals.html
    kind: docs
    note: "What bash does with each signal, in an interactive shell and in a script, and when it runs a trap."
---

## Something to signal

The last lesson found processes. This one tells them things: stop, carry on, read your configuration again, end. It works in the node. Make a folder:

```console runnable
$ mkdir -p ~/lab/processes/signals; cd ~/lab/processes/signals
```

## What a signal is

A **signal** is a number that the kernel delivers to a process, to tell it that something happened: a key was pressed on its terminal, one of its children ended, the program reading its pipe went away, or another process asked it to stop. The process does not have to be waiting for it. The kernel interrupts what it was doing.

For each signal, every process has a **disposition**, one of three:

- **the default**, the kernel's own action for that signal;
- **ignore** it, and nothing happens;
- **catch** it: the program has given the kernel a function of its own, a **handler**, and the kernel runs it when the signal arrives. The program then carries on, or ends, as the handler decides.

The default action is one of five, which `man 7 signal` lists for each signal:

| Action | What the kernel does |
|---|---|
| `Term` | ends the process |
| `Core` | ends it and writes a **core dump**, an image of its memory, where the limits allow one |
| `Ign` | nothing |
| `Stop` | pauses it |
| `Cont` | lets it carry on, if it was paused |

Two signals are not like the others. **`KILL`** and **`STOP`** cannot be caught, ignored or blocked: a program that asks the kernel to handle them gets an error, `EINVAL`, and the kernel always acts on them itself. `KILL` ends the process and `STOP` pauses it, whatever the program wanted.

```figure signals
Where signals come from, and what a process does with one. Three sources on the left: the terminal, where Ctrl-C sends INT, Ctrl-\ sends QUIT and Ctrl-Z sends TSTP; the kernel, which sends SEGV, PIPE, CHLD, ALRM, XCPU and XFSZ; and other processes, with kill, pkill, killall, timeout and systemd. Arrows lead from each to the process, whose disposition for that signal is one of three, on the right: the default, the kernel's own action, which is Term, Core, Stop, Cont or Ign; ignore, and nothing happens; or catch, and its handler runs and it carries on. Below: KILL and STOP skip the choice. The kernel itself ends the process or pauses it, and no program can catch, ignore or block them.
```

**`kill -l`** lists the signals by number:

```console runnable
$ kill -l
 1) SIGHUP	 2) SIGINT	 3) SIGQUIT	 4) SIGILL	 5) SIGTRAP
 6) SIGABRT	 7) SIGBUS	 8) SIGFPE	 9) SIGKILL	10) SIGUSR1
11) SIGSEGV	12) SIGUSR2	13) SIGPIPE	14) SIGALRM	15) SIGTERM
16) SIGSTKFLT	17) SIGCHLD	18) SIGCONT	19) SIGSTOP	20) SIGTSTP
21) SIGTTIN	22) SIGTTOU	23) SIGURG	24) SIGXCPU	25) SIGXFSZ
26) SIGVTALRM	27) SIGPROF	28) SIGWINCH	29) SIGIO	30) SIGPWR
31) SIGSYS	34) SIGRTMIN	35) SIGRTMIN+1	36) SIGRTMIN+2	37) SIGRTMIN+3
38) SIGRTMIN+4	39) SIGRTMIN+5	40) SIGRTMIN+6	41) SIGRTMIN+7	42) SIGRTMIN+8
43) SIGRTMIN+9	44) SIGRTMIN+10	45) SIGRTMIN+11	46) SIGRTMIN+12	47) SIGRTMIN+13
48) SIGRTMIN+14	49) SIGRTMIN+15	50) SIGRTMAX-14	51) SIGRTMAX-13	52) SIGRTMAX-12
53) SIGRTMAX-11	54) SIGRTMAX-10	55) SIGRTMAX-9	56) SIGRTMAX-8	57) SIGRTMAX-7
58) SIGRTMAX-6	59) SIGRTMAX-5	60) SIGRTMAX-4	61) SIGRTMAX-3	62) SIGRTMAX-2
63) SIGRTMAX-1	64) SIGRTMAX
```

Numbers 1 to 31 are the **standard signals**, each with its own meaning. 34 to 64 are the **real-time signals**, `SIGRTMIN` to `SIGRTMAX`, with no fixed meaning, which programs use among themselves. 32 and 33 are missing from the list because the C library keeps them for its threads.

Commands write a signal's name with the `SIG` or without it: `SIGTERM` and `TERM` are the same signal. `kill -l` turns a number into a name and a name into a number, and a number over 128 into the name of the signal it stands for, which *Who sends signals* uses:

```console runnable
$ kill -l 15; kill -l TERM; kill -l 143
TERM
15
TERM
```

The ones you will meet:

| Signal | Number | Default | Sent when |
|---|---|---|---|
| `HUP` | 1 | Term | the terminal hung up; a service takes it to mean "read your configuration again" |
| `INT` | 2 | Term | you pressed Ctrl-C |
| `QUIT` | 3 | Core | you pressed Ctrl-\\ |
| `KILL` | 9 | Term | someone wants it gone; it cannot be caught or ignored |
| `USR1`, `USR2` | 10, 12 | Term | a program's own purposes: `dd` prints its progress on `USR1` |
| `SEGV` | 11 | Core | it touched memory it may not |
| `PIPE` | 13 | Term | it wrote to a pipe that nobody reads |
| `ALRM` | 14 | Term | a timer it set ran out |
| `TERM` | 15 | Term | someone asks it to end; `kill`'s default |
| `CHLD` | 17 | Ign | one of its children ended or stopped |
| `CONT` | 18 | Cont | it may carry on after a stop |
| `STOP` | 19 | Stop | someone pauses it; it cannot be caught or ignored |
| `TSTP` | 20 | Stop | you pressed Ctrl-Z |
| `WINCH` | 28 | Ign | its terminal changed size |

These numbers are Linux's on the x86 and ARM processors that nearly every machine you meet has. A few differ on others: `USR1` is 30 on Alpha and SPARC, and 16 on MIPS. A script that names its signals works on all of them.

## Sending one: `kill`

**`kill PID`** sends a signal to the process `PID`, and `TERM` when you name none. Name another in any of three ways: **`kill -s USR1 PID`**, **`kill -USR1 PID`**, or **`kill -10 PID`**. In place of a PID, bash's `kill` takes a job, **`%1`**, which *Jobs and sessions* shows in full.

`dd` copies data, and prints how far it has got when it receives `USR1`. Start one that copies zeros to nowhere, and ask it:

```console runnable
$ dd if=/dev/zero of=/dev/null bs=1M &
[1] 39384
$ sleep 1; kill -USR1 %1; sleep 0.5
14826+0 records in
14826+0 records out
15546187776 bytes (16 GB, 14 GiB) copied, 1.0384 s, 15.0 GB/s
$ kill %1
[1]+  Terminated                 dd if=/dev/zero of=/dev/null bs=1M
```

`dd` caught `USR1`, printed its count to standard error, and carried on. `TERM` it did not catch, and the default ended it: bash says so with **`Terminated`**.

There are two `kill`s:

```console runnable
$ type -a kill
kill is a shell builtin
kill is /usr/bin/kill
kill is /bin/kill
```

The first is bash's own, a **builtin**, which `kill` runs. It knows the shell's jobs, and it still works when you have reached the limit on processes and cannot start another program. **`/usr/bin/kill`** is procps's, for a program that is not bash to run, and `/bin/kill` is the same file, because `/bin` leads to `/usr/bin` on Ubuntu. **`/usr/bin/kill -L`** prints its list as a table.

## Default, ignored or caught

A script catches a signal with bash's **`trap`**, which [[scripting-in-depth]] used for cleaning up. This one writes down each signal it catches, and ignores `INT`:

```sh runnable
cat > catcher.sh <<'EOF'
#!/bin/bash
# catcher.sh: writes each signal it catches to caught.log, and ignores INT
trap 'echo "caught HUP" >> caught.log' HUP
trap 'echo "caught USR1" >> caught.log' USR1
trap 'echo "caught TERM" >> caught.log' TERM
trap '' INT
while :; do
  sleep 1 &
  wait $!
done
EOF
chmod +x catcher.sh
```

It sleeps with **`sleep 1 &`** and **`wait`**, and not with a plain `sleep 1`, because bash runs a trap only when the command it is waiting for has ended. `wait` ends as soon as a signal arrives, so the trap runs at once.

Start it, and give it a moment to set its traps:

```console runnable
$ ./catcher.sh &
[1] 39455
$ sleep 1
```

The kernel keeps each process's dispositions, and **`/proc/PID/status`** shows them as three masks, in hexadecimal:

```console runnable
$ grep -E '^Sig(Blk|Ign|Cgt)' /proc/$!/status
SigBlk:	0000000000010000
SigIgn:	0000000000000006
SigCgt:	0000000000014201
```

- **`SigBlk`**, the signals it has **blocked**: held back, to be delivered when it unblocks them. Bash blocks `CHLD` while it waits for a child, and learns that the child ended from the wait itself.
- **`SigIgn`**, the signals it ignores.
- **`SigCgt`**, the signals it catches.

Each mask has a bit for each signal: the lowest bit is signal 1, the next signal 2, and so on. This script turns a mask into names:

```sh runnable
cat > sigs.sh <<'EOF'
#!/bin/bash
# sigs.sh MASK: the names of the signals in a hexadecimal mask from /proc/PID/status
m=$((16#$1))
for n in $(seq 1 64); do
  if (( (m >> (n - 1)) & 1 )); then
    printf '%s ' "$(kill -l "$n")"
  fi
done
echo
EOF
chmod +x sigs.sh
```

**`$((16#…))`** reads the mask as a number in base 16, and **`(m >> (n - 1)) & 1`** is bit `n - 1`. Ask it about the catcher:

```console runnable
$ ./sigs.sh $(awk '/^SigIgn/ { print $2 }' /proc/$!/status)
INT QUIT
$ ./sigs.sh $(awk '/^SigCgt/ { print $2 }' /proc/$!/status)
HUP USR1 TERM CHLD
```

It ignores `INT`, as its `trap ''` said, and `QUIT`, which every bash ignores, as its manual says, and gives back to the programs it runs. It catches the three it traps, and `CHLD` as well, which bash catches for itself, to learn when its `sleep` ends. Now send it each:

```console runnable
$ kill -HUP %1
$ kill -s USR1 %1
$ kill -2 %1
$ kill %1
$ cat caught.log
caught HUP
caught USR1
caught TERM
$ jobs
[1]+  Running                    ./catcher.sh &
```

`HUP`, `USR1` and `TERM` reached its handlers, each wrote its line, and it carried on: `jobs` says it is still **`Running`**. `INT`, number 2, it ignored, and wrote nothing. `KILL` it cannot catch:

```console runnable
$ kill -KILL %1
[1]+  Killed                     ./catcher.sh
$ cat caught.log
caught HUP
caught USR1
caught TERM
```

The kernel ended it without running anything of its own, so `caught.log` has no new line. Bash says **`Killed`**.

## Who may signal whom

You may signal your own processes, the ones that run as your user. **root** may signal any:

```console runnable
$ kill 1; echo "status $?"
bash: kill: (1) - Operation not permitted
status 1
$ sudo kill -0 1; echo "status $?"
status 0
```

**Signal 0** is not a signal. `kill -0` sends nothing, and checks only that the process exists and that you may signal it, so a script asks with it whether a process still runs:

```console runnable
$ kill -0 $$; echo "status $?"
status 0
$ kill -0 999999; echo "status $?"
bash: kill: (999999) - No such process
status 1
```

Status 0 when it does; 1, with **`No such process`**, when nothing has that PID. A **zombie**, a process that has ended and that its parent has not cleaned up yet, still answers 0: *Zombies and orphans* makes one.

## Who sends signals

Signals come from three places: the terminal, the kernel, and other processes.

### The terminal

The terminal turns three keys into signals, and sends them to the program in the foreground. **`stty -a`** lists the keys it uses:

```console runnable
$ stty -a | grep -o -E '(intr|quit|susp) = [^;]*'
intr = ^C
quit = ^\
susp = ^Z
```

**`intr`**, Ctrl-C, sends `INT`; **`quit`**, Ctrl-\\, sends `QUIT`; **`susp`**, Ctrl-Z, sends `TSTP`, which *Jobs and sessions* uses. Run a long `sleep` and press Ctrl-C:

```console runnable
$ sleep 100
^C
$ echo $?
130
```

The terminal shows the key as **`^C`**. A command that a signal ended has the status **128 plus the signal's number**: 130 is 128 + 2, `INT`. Now press Ctrl-\\:

```console runnable
$ sleep 200
^\Quit                       sleep 200
$ echo $?
131
```

131 is 128 + 3, `QUIT`, whose default is `Core`. Bash prints **`Quit`**, and would add `(core dumped)` had the kernel written a core dump, which the node's limits forbid: *Resource limits* shows that limit.

### The kernel

The kernel sends a signal when something happens to a process: **`SEGV`** when it touches memory it may not, **`FPE`** when it divides a whole number by zero, **`CHLD`** to its parent when it ends, **`ALRM`** when a timer it set runs out, **`XCPU`** and **`XFSZ`** when it passes a limit, and **`PIPE`** when it writes to a pipe whose reader has gone:

```console runnable
$ yes | head -n 2; echo "${PIPESTATUS[@]}"
y
y
141 0
$ kill -l 141
PIPE
```

**`PIPESTATUS`** holds the status of each command in the last pipeline. `head` printed two lines and ended, 0. `yes`'s next write found no reader, the kernel sent it `PIPE`, and the default ended it, with 141: 128 + 13. That is how every pipeline that ends early ends, quietly. A program that ignores `PIPE` gets an error from its write instead, and says so:

```console runnable
$ (trap '' PIPE; yes | head -n 1)
y
yes: standard output: Broken pipe
```

A disposition of ignore passes to the programs a shell runs, so `yes` ignored `PIPE` too, and its write failed with **`Broken pipe`**.

### Other processes

Anything that runs as your user, or as root, can send one: `kill`, `pkill` and `killall` below, a service manager stopping a service, which [[systemd]] does with `TERM`, and **`timeout`**, which runs a command and signals it when its time is up:

```console runnable
$ timeout 2 sleep 10; echo "status $?"
status 124
$ timeout -s KILL 2 sleep 10; echo "status $?"
Killed                     timeout -s KILL 2 sleep 10
status 137
```

`timeout` sends `TERM` after the time given, and exits with **124** when it had to. **`-s KILL`** sends `KILL` instead, which `timeout` sends to the whole group of processes it started, itself among them: it dies of it too, bash says **`Killed`**, and the status is 137, 128 + 9. **`timeout -k 5 30 COMMAND`** sends `TERM` after 30 seconds, and `KILL` 5 seconds later if the command still runs.

## `TERM` first, `KILL` last

`TERM` asks. A program can catch it and end properly: remove its temporary files and its lock, finish the line it was writing, tell its clients goodbye. `KILL` gives it no chance. This script holds a lock file while it runs, and removes it when it gets `TERM`:

```sh runnable
cat > tidy.sh <<'EOF'
#!/bin/bash
# tidy.sh: holds tidy.lock while it runs, and removes it when it gets TERM
touch tidy.lock
trap 'rm -f tidy.lock; exit 0' TERM
while :; do
  sleep 1 &
  wait $!
done
EOF
chmod +x tidy.sh
```

End it with `TERM`:

```console runnable
$ ./tidy.sh &
[1] 39826
$ sleep 1; ls tidy.lock
tidy.lock
$ kill %1; sleep 0.5; ls tidy.lock
[1]+  Done                       ./tidy.sh
ls: cannot access 'tidy.lock': No such file or directory
```

Its trap removed the lock and exited with 0, so bash says **`Done`**. Now with `KILL`:

```console runnable
$ ./tidy.sh &
[1] 39866
$ sleep 1; kill -KILL %1; sleep 0.5; ls tidy.lock
[1]+  Killed                     ./tidy.sh
tidy.lock
$ rm tidy.lock
```

The lock is left behind, and the next program that looks for it believes `tidy.sh` still runs. So send `TERM`, wait a few seconds, and send `KILL` only to a process that is still there. A service manager does the same: [[systemd]] waits 90 seconds by default between the two.

`KILL` is not always instant either. The kernel acts on it when the process next comes back from the kernel, and a process in state **`D`**, waiting for a disk or a network share in an uninterruptible sleep, comes back only when that I/O does. It ends then, and not before.

## Pause and resume: `STOP` and `CONT`

**`STOP`** pauses a process where it is, and **`CONT`** lets it carry on, as if no time had passed:

```console runnable
$ yes > /dev/null &
[1] 39905
$ sleep 1; kill -STOP %1

[1]+  Stopped                    yes > /dev/null
$ ps -o pid,stat,time,comm -p $!; sleep 2; ps -o pid,stat,time,comm -p $!
    PID STAT     TIME COMMAND
  39905 T    00:00:01 yes
    PID STAT     TIME COMMAND
  39905 T    00:00:01 yes
$ kill -CONT %1
$ ps -o pid,stat,comm -p $!
    PID STAT COMMAND
  39905 R    yes
$ kill %1
[1]+  Terminated                 yes > /dev/null
```

Stopped, `yes` is in state **`T`**, and the second of processor time it used before does not move in two more. Bash noticed the stop, and said **`Stopped`**. **`CONT`** makes it **`R`** again. Ctrl-Z sends **`TSTP`**, which pauses too, but which a program may catch: an editor catches it to put the terminal back before it stops. `STOP` it cannot catch.

## Many at once: `pkill`, `killall` and groups

Start three workers to signal:

```sh runnable
cat > worker.sh <<'EOF'
#!/bin/bash
# worker.sh NAME: works forever, a second at a time
while :; do
  sleep 1
done
EOF
chmod +x worker.sh
```

```console runnable
$ ./worker.sh one & ./worker.sh two & ./worker.sh three &
[1] 39997
[2] 39998
[3] 39999
```

### `pkill`

**`pkill`** is `pgrep` that signals what it finds, `TERM` unless you name another. It takes `pgrep`'s options, and **`-e`** prints each process it signals:

```console runnable
$ pkill -e -f 'worker.sh two'
worker.sh killed (pid 39998)
[2]-  Terminated                 ./worker.sh two
```

### `killall`

**`killall NAME`**, from psmisc, signals every process whose name is exactly `NAME`. **`-v`** prints what it did:

```console runnable
$ killall -v worker.sh
Killed worker.sh(39997) with signal 15
Killed worker.sh(39999) with signal 15
[1]-  Terminated                 ./worker.sh one
[3]+  Terminated                 ./worker.sh three
```

Its options are its own: **`-s SIGNAL`** or **`-SIGNAL`**, **`-u USER`** for one user's, **`-i`** to ask before each, **`-w`** to wait until they have ended, **`-o 10m`** and **`-y 10m`** for those older or younger than ten minutes, and **`-r`** to take a regular expression. Like `pkill`, it tries every process that matches, whoever runs it:

```console runnable
$ sleep 300 &
[1] 40033
$ killall sleep; echo "status $?"
sleep(40007): Operation not permitted
[1]+  Terminated                 sleep 300
status 0
$ killall -u learner sleep; echo "status $?"
sleep: no process found
status 1
```

The `sleep` that `sandbox-dockerd` runs is root's, so the first `killall` could not signal it, and said so, but it ended yours, and bash said `Terminated`, and `killall` exited with 0. **`killall` exits with 0 when it signalled at least one process for each name**, and with 1 and **`no process found`** when it signalled none.

On other UNIX systems, such as Solaris, `killall` is a different program, which ends every process it can. Type it only on Linux.

### A process group

*Jobs and sessions* shows that each job is a **process group**: the processes a command line started, under one number, the **PGID**. A negative PID names a group, so **`kill -- -PGID`** signals every process in it; the **`--`** stops `kill` from reading `-PGID` as a signal. Start a job of three processes:

```console runnable
$ bash -c 'sleep 301 & sleep 302 & wait' &
[1] 40064
$ ps -o pid,ppid,pgid,comm -p "$(pgrep -d, -g $!)"
    PID    PPID    PGID COMMAND
  40064   39316   40064 bash
  40069   40064   40064 sleep
  40070   40064   40064 sleep
$ kill -- -$!
[1]+  Terminated                 bash -c 'sleep 301 & sleep 302 & wait'
$ pgrep -c -u learner -x sleep
0
```

**`pgrep -g PGID`** finds the processes of a group, which `ps` cannot select by. The bash and its two `sleep`s share the job's group, whose number is the bash's PID. `kill -- -$!` ended all three, where `kill $!` would have ended only the bash, and left the `sleep`s to run on as orphans. `kill %1` signals the group too.

### `skill`

procps also has **`skill`** and **`snice`**, older tools that pick processes by name, user or terminal in one list, `skill -KILL -u alice`. Their own manual page calls them obsolete and unportable, and sends you to `pkill` and `killall`. *Priorities* shows `snice`'s job done properly with `renice`.

## The commands in this lesson

| Command | What it does |
|---|---|
| `kill -l` | list the signals; `kill -l 143` names one |
| `kill PID` | send `TERM` |
| `kill -s HUP PID`, `kill -HUP PID`, `kill -1 PID` | send another |
| `kill %1` | signal a job, its whole group |
| `kill -- -PGID` | signal a process group |
| `kill -0 PID` | does it exist, and may I signal it? |
| `grep Sig /proc/PID/status` | what it blocks, ignores and catches |
| `trap 'COMMANDS' SIGNAL` / `trap '' SIGNAL` | catch a signal in bash, or ignore it |
| `stty -a` | the terminal's keys, `intr`, `quit` and `susp` among them |
| `timeout [-s SIGNAL] [-k SECONDS] SECONDS COMMAND` | end a command that runs too long |
| `pkill [-SIGNAL] [-e] PATTERN` | signal the processes `pgrep` would find |
| `killall [-SIGNAL] [-v] [-u USER] [-w] NAME` | signal every process called `NAME` |

```quiz
id: sg-default
question: "You run `kill 4120` and name no signal. What does process 4120 receive?"
options:
  - text: "`TERM`, which it may catch to clean up before it ends"
    correct: true
  - "`KILL`, which ends it at once"
  - "`HUP`, which makes it read its configuration again"
explanation: "`kill` sends `TERM` by default. `KILL` is `kill -9` or `kill -KILL`, and only when you ask for it."
```

```quiz
id: sg-uncatchable
question: "Which two signals can a program neither catch nor ignore?"
options:
  - text: "`KILL` and `STOP`"
    correct: true
  - "`TERM` and `INT`"
  - "`HUP` and `QUIT`"
explanation: "The kernel always acts on `KILL` and `STOP` itself. `TERM`, `INT`, `HUP` and `QUIT` can all be caught or ignored, as `catcher.sh` ignored `INT`."
```

```quiz
id: sg-status
question: "A script runs `backup.sh` and gets the status 143. What happened?"
options:
  - text: "A `TERM` signal ended `backup.sh`: 143 is 128 + 15"
    correct: true
  - "`backup.sh` failed with its own error number 143"
  - "`backup.sh` ran for 143 seconds and timed out"
explanation: "A status over 128 is what the shell reports when a signal ended the command: 128 plus the signal's number. `kill -l 143` prints `TERM`. A program could exit with 143 by itself, but by convention none does."
```

```quiz
id: sg-kill-zero
question: "What does `kill -0 4120` do?"
options:
  - text: "Sends nothing, and exits with 0 if process 4120 exists and you may signal it"
    correct: true
  - "Sends signal 0, which ends the process quietly"
  - "Lists the signals process 4120 catches"
explanation: "Signal 0 is not delivered. `kill` only checks that the PID exists and that you have the right to signal it, which makes `kill -0` a test for a running process."
```

```quiz
id: sg-term-first
question: "Why send `TERM` and wait before you send `KILL`?"
options:
  - text: "`TERM` lets the program clean up, its lock and temporary files; `KILL` ends it where it stands"
    correct: true
  - "`KILL` only works after a `TERM` has been sent"
  - "`TERM` is faster than `KILL`"
explanation: "A program can catch `TERM` and end properly. `KILL` cannot be caught, so nothing of the program's own runs, and `tidy.sh` left its lock behind."
```

```mistakes
- **`kill -9` first.** The program gets no chance to clean up. Send `TERM`, wait, and send `KILL` only if it is still there.
- **`kill 1` for job 1.** `kill 1` signals PID 1, the machine's init. A job is `%1`.
- **`kill -PGID` without `--`.** `kill` reads `-4120` as signal 4120. Write `kill -- -4120`.
- **`killall` on another UNIX.** On Solaris it ends every process. Use `pkill` there, or check the manual first.
- **`pkill -f` from a script whose command line matches.** `pkill` never signals itself, but it signals the script that runs it. Use `-x`, or a pattern the script's own command line cannot match.
- **Signal numbers in scripts.** `kill -10` is `USR1` on x86 and ARM, and `BUS` on SPARC. Write the name.
- **A trap that waits for `sleep`.** Bash runs a trap when the command it waits for ends. Sleep with `sleep N & wait $!` when the trap must run at once.
- **A status of 130 or 143 read as the program's own error.** It is 128 plus a signal's number: `kill -l` names it.
```

```task
id: sg-reload
title: Reload a server's configuration
goal: |
  `~/lab/processes/signals/server.sh` is running. It read `server.conf`, which says `port=8080`, when it started, and it reads it again whenever it gets a `HUP` signal, writing each time to `server.log`. Change the port in `server.conf` to `9090`, and make the running server read it again, without stopping it or starting another.
setup: |
  mkdir -p /home/learner/lab/processes/signals
  cd /home/learner/lab/processes/signals
  pkill -u learner -x server.sh; rm -f server.log
  printf 'port=8080\n' > server.conf
  printf '%s\n' '#!/bin/bash' '# server.sh: reads server.conf when it starts and when it gets a HUP' 'load() { . ./server.conf; echo "loaded port $port" >> server.log; }' 'trap load HUP' 'echo "started" >> server.log' 'load' 'while :; do sleep 1 & wait $!; done' > server.sh
  chmod 755 server.sh
  setsid -f ./server.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do grep -q '^loaded' server.log 2>/dev/null && break; sleep 0.1; done
hints:
  - '`sed -i ''s/^port=.*/port=9090/'' server.conf` changes the line.'
  - '`pkill -HUP -x server.sh` sends the signal to the server by its name. `kill -HUP` with its PID does the same.'
  - 'Stopping it and starting another would read the file too, but the task wants the one that is running: `server.log` notes each start.'
checks:
  - name: server.conf says port 9090
    run: |
      cd /home/learner/lab/processes/signals
      grep -x 'port=9090' server.conf || echo "server.conf says: $(cat server.conf)"
    expect: port=9090
  - name: the server that started has read port 9090
    run: |
      cd /home/learner/lab/processes/signals
      n=$(pgrep -c -u learner -x server.sh); s=$(grep -c '^started' server.log)
      if [ "$n" != 1 ]; then echo "$n servers running"
      elif [ "$s" != 1 ]; then echo "server.log shows $s starts: it was started again"
      else tail -n 1 server.log; fi
    expect: loaded port 9090
solution: |
  cd ~/lab/processes/signals
  sed -i 's/^port=.*/port=9090/' server.conf
  pkill -HUP -x server.sh
  sleep 0.5
  cat server.log
```

```task
id: sg-graceful
title: Ask first, then insist
goal: |
  Write `~/lab/processes/signals/stop.sh`, a Bash script that ends the process whose PID it is given, as a careful administrator does: it sends `TERM`, waits up to 5 seconds for the process to end, and sends `KILL` only if it is still running then. It prints `stopped` when `TERM` was enough, and `killed` when it had to send `KILL`. Given a PID that no process has, it prints `stop.sh: no process PID` to standard error, and exits with status 1. `polite.sh` and `stubborn.sh` in the folder are two processes to try it on: one ends on `TERM`, the other ignores it.
setup: |
  mkdir -p /home/learner/lab/processes/signals
  cd /home/learner/lab/processes/signals
  pkill -u learner -x polite.sh; pkill -u learner -x stubborn.sh; rm -f stop.sh
  printf '%s\n' '#!/bin/bash' '# polite.sh: ends when it gets TERM' 'trap "exit 0" TERM' 'while :; do sleep 0.2; done' > polite.sh
  printf '%s\n' '#!/bin/bash' '# stubborn.sh: ignores TERM' 'trap "" TERM' 'while :; do sleep 0.2; done' > stubborn.sh
  chmod 755 polite.sh stubborn.sh
hints:
  - '`kill -0 "$pid" 2>/dev/null` succeeds while the process exists, and sends nothing.'
  - 'Check ten times, half a second apart, and send `kill -KILL "$pid"` if it is still there after the last.'
checks:
  - name: a process that ends on TERM is stopped, at once
    run: |
      cd /home/learner/lab/processes/signals
      setsid -f ./polite.sh < /dev/null > /dev/null 2>&1
      for i in $(seq 50); do p=$(pgrep -u learner -n -x polite.sh) && break; sleep 0.1; done
      s=$(date +%s)
      out=$(timeout 15 bash stop.sh "$p" 2>&1)
      e=$(date +%s)
      echo "$out"
      kill -0 "$p" 2>/dev/null && echo "it still runs" || echo "it has ended"
      [ $((e - s)) -le 2 ] && echo "at once" || echo "after $((e - s)) s"
    expect: |
      stopped
      it has ended
      at once
  - name: a process that ignores TERM is killed, after the wait
    run: |
      cd /home/learner/lab/processes/signals
      setsid -f ./stubborn.sh < /dev/null > /dev/null 2>&1
      for i in $(seq 50); do p=$(pgrep -u learner -n -x stubborn.sh) && break; sleep 0.1; done
      s=$(date +%s)
      out=$(timeout 15 bash stop.sh "$p" 2>&1)
      e=$(date +%s)
      echo "$out"
      sleep 0.2
      kill -0 "$p" 2>/dev/null && { echo "it still runs"; kill -KILL "$p"; } || echo "it has ended"
      [ $((e - s)) -ge 4 ] && [ $((e - s)) -le 8 ] && echo "after the wait" || echo "after $((e - s)) s"
    expect: |
      killed
      it has ended
      after the wait
  - name: a PID with no process is an error
    run: |
      cd /home/learner/lab/processes/signals
      out=$(timeout 15 bash stop.sh 999999 2>/dev/null); s=$?
      err=$(timeout 15 bash stop.sh 999999 2>&1 >/dev/null)
      echo "status $s, output '$out'"
      echo "$err"
    expect: |
      status 1, output ''
      stop.sh: no process 999999
solution: |
  cd ~/lab/processes/signals
  cat > stop.sh <<'EOF'
  #!/bin/bash
  # stop.sh PID: TERM, then KILL if it still runs 5 seconds later
  pid=$1
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "stop.sh: no process $pid" >&2
    exit 1
  fi
  kill -TERM "$pid"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.5
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "stopped"
      exit 0
    fi
  done
  kill -KILL "$pid"
  echo "killed"
  EOF
  chmod +x stop.sh
```

```task
id: sg-ended
title: How did it end?
goal: |
  Write `~/lab/processes/signals/ended.sh`, a Bash script that runs the command it is given, with its arguments, and then says how the command ended: `exit N` when it exited with status `N`, or `signal NAME` when a signal ended it, such as `signal TERM`. Take a status over 128 to mean a signal.
setup: |
  mkdir -p /home/learner/lab/processes/signals
  cd /home/learner/lab/processes/signals
  rm -f ended.sh
hints:
  - '`"$@"` runs the arguments as a command, each one kept whole, and `$?` holds its status straight after.'
  - '`kill -l 143` prints `TERM`: it takes 128 off a number over 128.'
checks:
  - name: commands that exit
    run: |
      cd /home/learner/lab/processes/signals
      bash ended.sh true 2>/dev/null
      bash ended.sh sh -c 'exit 3' 2>/dev/null
    expect: |
      exit 0
      exit 3
  - name: commands that a signal ends
    run: |
      cd /home/learner/lab/processes/signals
      bash ended.sh sh -c 'kill -TERM $$' 2>/dev/null
      bash ended.sh sh -c 'kill -KILL $$' 2>/dev/null
      bash ended.sh sh -c 'kill -USR1 $$' 2>/dev/null
    expect: |
      signal TERM
      signal KILL
      signal USR1
  - name: the arguments arrive whole
    run: |
      cd /home/learner/lab/processes/signals
      bash ended.sh sh -c 'exit $#' x 'a b' c 2>/dev/null
    expect: exit 2
solution: |
  cd ~/lab/processes/signals
  cat > ended.sh <<'EOF'
  #!/bin/bash
  # ended.sh COMMAND [ARG...]: runs the command, and says how it ended
  "$@"
  s=$?
  if [ "$s" -gt 128 ]; then
    echo "signal $(kill -l "$s")"
  else
    echo "exit $s"
  fi
  EOF
  chmod +x ended.sh
  ./ended.sh sleep 1
```
