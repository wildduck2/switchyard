---
id: zombies-and-orphans
title: Zombies and orphans
summary: "Follow a process past its end. Make a zombie, see what is left of it and why no signal removes it, clear it through its parent, make an orphan and watch PID 1 adopt it, and see why a container's first process has to reap and handle signals, and what tini does about it."
minutes: 45
objectives:
  - Say what a zombie is, what the kernel keeps of it and why, and find zombies with `ps`, their `Z` state and `<defunct>`, and with `top`
  - Clear a zombie through its parent, by making the parent wait or by ending it, and say why `kill -KILL` on the zombie does nothing
  - Make an orphan, and say who adopts it, PID 1 or the nearest subreaper, and that the new parent reaps it
  - Run a command as PID 1 of a new PID namespace with `unshare`, and show that a PID 1 which never waits collects zombies and ignores signals it has no handler for
  - Say what an init such as tini, `docker run --init`, does for a container, and write a small one
sources:
  - title: "wait(2): NOTES"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
  - title: "_exit(2)"
    url: https://man7.org/linux/man-pages/man2/_exit.2.html
  - title: "PR_SET_CHILD_SUBREAPER(2const)"
    url: https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html
  - title: "sigaction(2): SA_NOCLDWAIT and SIGCHLD"
    url: https://man7.org/linux/man-pages/man2/sigaction.2.html
  - title: "ps(1): PROCESS STATE CODES"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
  - title: "proc_pid_status(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
  - title: "pid_namespaces(7): The namespace init process"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
  - title: "unshare(1)"
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: "Linux kernel: Control Group v2, PID"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
  - title: "tini"
    url: https://github.com/krallin/tini
resources:
  - title: "Docker: docker container run, --init"
    url: https://docs.docker.com/reference/cli/docker/container/run/
    kind: docs
    note: "`--init` starts tini as the container's PID 1, in front of the image's command, so that orphans are reaped and `docker stop`'s TERM reaches the program."
---

## A process that has ended

*What a process is* followed `fork` and `exec`. The end of a process has two steps of its own. The process exits: `_exit(2)` closes its files and frees its memory, and the kernel sends its parent **`SIGCHLD`**. Then the parent **waits**, `wait(2)`, and reads the exit status. Between the two, the process is a **zombie**: it has ended, but its PID and its status are kept for the parent to read. Make one, in a folder for this lesson:

```console runnable
$ mkdir -p ~/lab/processes/zombies-and-orphans; cd ~/lab/processes/zombies-and-orphans
$ python3 -c 'import os, time; p = os.fork(); p or os._exit(7); time.sleep(3); print("reaped", p, "status", os.waitstatus_to_exitcode(os.waitpid(p, 0)[1]))' &
[1] 63340
$ sleep 1; ps -o pid,ppid,stat,comm --ppid $!
    PID    PPID STAT COMMAND
  63345   63340 Z    python3
$ wait
reaped 63345 status 7
[1]+  Done                       python3 -c 'import os, time; p = os.fork(); p or os._exit(7); time.sleep(3); print("reaped", p, "status", os.waitstatus_to_exitcode(os.waitpid(p, 0)[1]))'
```

- **`os.fork()`** returns 0 in the child and the child's PID in the parent. `p or os._exit(7)` runs `_exit(7)` only where `p` is 0, so the child ends at once with status 7.
- The parent sleeps 3 seconds first. For those seconds, **`ps --ppid PID`**, the children of `PID`, shows the child in state **`Z`**, a zombie.
- Then **`os.waitpid(p, 0)`** waits for it and gets its status, 7, and the zombie is gone: it has been **reaped**. `wait`, the builtin, is this shell waiting for its own job, Python.

A zombie is not a fault. Every process is one for a moment, until its parent waits. It is a fault when the parent never waits.

## A parent that never waits

`sh -c 'sleep 1 & exec sleep 30'` makes that parent: `sh` starts `sleep 1` in the background, then becomes `sleep 30` with `exec`, and `sleep` never waits for anything.

```console runnable
$ sh -c 'sleep 1 & exec sleep 30' &
[1] 63377
$ sleep 2; ps -o pid,ppid,stat,args --ppid $!; ps -o pid,ppid,stat,comm -p $!
    PID    PPID STAT COMMAND
  63379   63377 Z    [sleep] <defunct>
    PID    PPID STAT COMMAND
  63377   63290 S    sleep
```

`sleep 1` ended a second ago, and is a zombie of `sleep 30`, PID 63377, which keeps the PID `sh` had. **`args`** shows a zombie as **`[sleep] <defunct>`**, its name in brackets: it has no command line left. ps(1) calls `Z` "defunct ("zombie") process, terminated but not reaped by its parent". Look at what is left of it:

```console runnable
$ z=$(pgrep -P $! -x sleep); grep -E '^(State|PPid|Threads|Vm)' /proc/$z/status
State:	Z (zombie)
PPid:	63377
Threads:	1
$ ls -l /proc/$z/exe; ls /proc/$z/fd; wc -c < /proc/$z/cmdline
ls: cannot read symbolic link '/proc/63379/exe': No such file or directory
lrwxrwxrwx 1 root root 0 Oct 29 11:02 /proc/63379/exe
ls: cannot open directory '/proc/63379/fd': Permission denied
0
```

**`pgrep -P PID`** matches the children of `PID`. `status` has no `Vm` line at all: no memory is left. `exe` points nowhere, the command line is 0 bytes, and with no memory left the kernel shows the folder as root's, so `fd` cannot be read even by its owner. wait(2) says what is kept: the PID, the exit status and the resource usage, the processor time a parent's `wait` may ask about. A zombie costs almost nothing, except its PID.

No signal removes it, since there is no process left to receive one:

```console runnable
$ kill -KILL $z; ps -o pid,stat,comm -p $z
    PID STAT COMMAND
  63379 Z    sleep
$ ps -eo stat,pid,ppid,comm | awk '$1 ~ /^Z/'
Z      63379   63377 sleep
$ top -b -n 1 | head -n 2
top - 11:02:17 up  1:21,  0 users,  load average: 0.33, 0.35, 0.31
Tasks:   9 total,   1 running,   7 sleeping,   0 stopped,   1 zombie
```

`kill -KILL` returned without an error and changed nothing. **`ps -eo stat,…`** with **`awk '$1 ~ /^Z/'`** lists every zombie on the machine: the state is the first column, and a `Z` there is a zombie. **`top`**'s second line counts them, `1 zombie`. Only the parent can reap it, so the cure is the parent: make it wait, if it has a way to be asked, or end it. End this one:

```console runnable
$ kill $!; sleep 0.5; ps -o pid,stat,comm -p $z; echo "status $?"
[1]+  Terminated                 sh -c 'sleep 1 & exec sleep 30'
    PID STAT COMMAND
status 1
```

The zombie went with its parent. *Orphans*, below, shows who reaped it.

A shell does not leave zombies of its jobs. Bash reaps each one when it gets `SIGCHLD`, and keeps the status for `wait`:

```console runnable
$ sh -c 'exit 3' & p=$!; sleep 1; ps -o pid -p $p; wait $p; echo "status $?"
[1] 63474
[1]+  Exit 3                     sh -c 'exit 3'
    PID
status 3
```

The job was gone a second later, before `wait` asked, and **`wait PID`** still returned its status, 3. A parent that does not want its children's statuses can say so: sigaction(2) says children of a process that ignores `SIGCHLD` never become zombies at all.

```console runnable
$ python3 -c 'import os, signal, time; signal.signal(signal.SIGCHLD, signal.SIG_IGN); [os.fork() or os._exit(0) for i in range(5)]; time.sleep(30)' &
[1] 63488
$ sleep 1; ps -o stat= --ppid $! | grep -c Z; kill $!
0
[1]+  Terminated                 python3 -c 'import os, signal, time; signal.signal(signal.SIGCHLD, signal.SIG_IGN); [os.fork() or os._exit(0) for i in range(5)]; time.sleep(30)'
```

Five children ended, and none is a zombie: the kernel reaped them, since nobody would. `grep -c Z` counts lines with a `Z`.

## Many zombies

One zombie is harmless. A server that forks a child per request and never waits makes one per request:

```console runnable
$ cat /sys/fs/cgroup/pids.max /sys/fs/cgroup/pids.current
4096
6
$ python3 -c 'import os, time; [os.fork() or os._exit(0) for i in range(20)]; time.sleep(30)' &
[1] 63528
$ sleep 1; ps -o stat= --ppid $! | sort | uniq -c; cat /sys/fs/cgroup/pids.current
     20 Z
27
$ ps -o pid,ppid,stat,args --ppid $! | head -n 3
    PID    PPID STAT COMMAND
  63533   63528 Z    [python3] <defunct>
  63534   63528 Z    [python3] <defunct>
$ pgrep -c -x python3; pgrep -o -x python3
21
63528
$ kill $!; sleep 0.5; cat /sys/fs/cgroup/pids.current
[1]+  Terminated                 python3 -c 'import os, time; [os.fork() or os._exit(0) for i in range(20)]; time.sleep(30)'
6
```

- **`/sys/fs/cgroup/pids.max`** is how many processes the node may have at once, 4096, and **`pids.current`** how many it has. The node is a container, and its cgroup, which [[isolation-from-scratch]] builds, caps its processes.
- Twenty forks made twenty zombies, and `pids.current` went from 6 to 27, up by the twenty and their Python parent. Each count includes the `cat` that read it. Every zombie counts as a process.
- The zombies are called `python3`, their parent's name: a child made by `fork` alone keeps it, and only `exec` changes it. So **`pgrep -x python3`** finds 21 processes, the parent and its zombies, and **`-c`** counts them. **`pgrep -o`**, the oldest, picks the parent, which started before its children.
- Killing the parent took the count back to 6.

At 4096 the next `fork` fails, and nothing in the node can start a process, a shell's next command included. The whole machine has a ceiling too, `/proc/sys/kernel/pid_max`, from *The /proc filesystem*. wait(2) says it plainly: a zombie that is never reaped "will consume a slot in the kernel process table", and "if this table fills, it will not be possible to create further processes".

## Orphans

An **orphan** is the other way round: a process whose parent ended first. `sh` starts a sleep and exits:

```console runnable
$ sh -c 'sleep 301 & echo "child $!, parent $$"'
child 63610, parent 63609
$ ps -o pid,ppid,stat,comm -p $(pgrep -x -f 'sleep 301')
    PID    PPID STAT COMMAND
  63610       1 S    sleep
```

The sleep runs on, and its parent is not 63609 any more, which has gone: it is **1**. The kernel gives every orphan a new parent, which wait(2) names: PID 1, or the nearest **subreaper**, an ancestor that asked to adopt its descendants' orphans with `PR_SET_CHILD_SUBREAPER`. `systemd --user`, a user's own service manager, is one. Here it is PID 1:

```console runnable
$ ps -o pid,ppid,user,args -p 1
    PID    PPID USER     COMMAND
      1       0 root     /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
$ docker-init --version
tini version 0.19.0 - git.de40ad0
```

The node's PID 1 is **`docker-init`**, which is **tini**, a small init that Docker puts at PID 1 when a container is started with `--init`, as the node was. It started one command, `sandbox-dockerd supervise`, which sets the node up and keeps its services running, and otherwise it adopts orphans and reaps them, as wait(2) says init does: it "automatically performs a wait to remove the zombies". That is who reaped the zombie above: when `sleep 30` was killed, its zombie child became an orphan, tini adopted it, and tini waited. End the orphan now:

```console runnable
$ pkill -x -f 'sleep 301'; sleep 0.5; ps -eo stat | grep -c '^Z'
0
```

No zombie is left: tini reaped it as it ended. An orphan is no fault either. A daemon is one on purpose, and *Jobs and sessions* made them with `setsid`. On a whole machine, PID 1 is systemd, which reaps the same way:

```console runnable
$ lab run 'ps -o pid,ppid,comm -p 1'
    PID    PPID COMMAND
      1       0 systemd
$ lab stop
```

## PID 1 in a container

A container's first process is PID 1 of its own **PID namespace**, a numbering of processes of its own, which [[isolation-from-scratch]] builds. **`unshare`**, from util-linux, makes one, as root:

```console runnable
$ sudo unshare --pid --fork --mount-proc sh -c 'echo "I am $$"; ps -o pid,ppid,comm'
I am 1
    PID    PPID COMMAND
      1       0 sh
      2       1 ps
```

- **`--pid`** makes a new PID namespace, and **`--fork`** starts the command as a child of `unshare`, so that it is the first process in it, PID 1.
- **`--mount-proc`** mounts a `/proc` of the new namespace, so that `ps` sees its processes and no others.

`sh` is PID 1, and `ps` is 2. Whatever runs there as PID 1 adopts every orphan in the namespace, and it is usually not an init: it is the image's program, a server, a script, a `sleep`. Run one that never waits, and leave an orphan behind:

```console runnable
$ sudo unshare --pid --fork --mount-proc sh -c '(sleep 1 &); exec sleep 30' &
[1] 64123
$ sleep 2; i=$(pgrep -x -f 'sleep 30'); echo "init $i"; ps -o pid,ppid,stat,comm --ppid $i
init 64131
    PID    PPID STAT COMMAND
  64133   64131 Z    sleep
$ sudo grep NSpid /proc/$i/status /proc/$(pgrep -P $i)/status
/proc/64131/status:NSpid:	64131	1
/proc/64133/status:NSpid:	64133	3
```

- **`( sleep 1 & )`** starts the sleep from a subshell that exits at once, so the sleep is an orphan from the start, and the namespace's PID 1 adopts it. PID 1 is `sh`, which then becomes `sleep 30` with `exec`.
- A second later the sleep ended, and its new parent, `sleep 30`, never waits: a zombie.
- **`NSpid`** in `status` gives a process's PID in each namespace it is in, outermost first. PID 1 in the namespace is 64131 in the node, and the zombie is 3 there and 64133 here: the same processes, numbered twice.

In a container that runs for months, a program like this collects a zombie for every orphan, until `fork` fails. The second trouble is signals. PID 1 is special there too:

```console runnable
$ sudo kill -TERM $i; sleep 1; ps -o pid,stat,comm -p $i
    PID STAT COMMAND
  64131 S    sleep
$ sudo kill -INT $i; sleep 1; ps -o pid,stat,comm -p $i
    PID STAT COMMAND
  64131 S    sleep
$ sudo kill -KILL $i; sleep 1; ps -o pid,stat,comm -p $i; echo "status $?"
[1]+  Killed                     sudo unshare --pid --fork --mount-proc sh -c '(sleep 1 &); exec sleep 30'
    PID STAT COMMAND
status 1
```

`TERM` and `INT` did nothing, from root. pid_namespaces(7) says a namespace's init receives only the signals it has a handler for: a signal whose default action would end it is dropped. `sleep` has no handlers, so it ignored both. `KILL` and `STOP` are the exception, forced on it from an ancestor namespace, and `KILL` ended it. The namespace went with it: when PID 1 ends, the kernel kills every process in its namespace, and the zombie went too.

That is `docker stop`: it sends `TERM` to the container's PID 1, waits 10 seconds, and sends `KILL`. A program that never set a `TERM` handler, since outside a container it never needed one, takes the 10 seconds and is killed.

## An init

An init has two jobs at PID 1: wait for every child that ends, and handle the signals it should pass on. A shell does the first on its own. Bash reaps every child, its own and adopted ones:

```console runnable
$ sudo unshare --pid --fork --mount-proc bash -c '(sleep 1 &); sleep 3; ps -o pid,ppid,stat,comm; true'
    PID    PPID STAT COMMAND
      1       0 S+   bash
      5       1 R+   ps
```

The orphaned sleep ended while `bash` waited for its own `sleep 3`, and `bash` reaped it with the rest: no zombie. The `true` at the end keeps `bash` itself running to the end, since Bash would `exec` a last simple command in its place. A handler makes the second job work:

```console runnable
$ sudo unshare --pid --fork --mount-proc sh -c 'trap "echo got TERM; exit" TERM; while :; do sleep 1; done' &
[1] 64246
$ sleep 1; i=$(pgrep -x -f 'sh -c trap.*'); sudo kill -TERM $i; sleep 2; jobs
got TERM
[1]+  Done                       sudo unshare --pid --fork --mount-proc sh -c 'trap "echo got TERM; exit" TERM; while :; do sleep 1; done'
```

With a `trap` for `TERM`, PID 1 got the signal, ran the handler and exited, and the job was `Done`. tini does both for any program: it starts the command as its only child, passes on the signals it gets, reaps every zombie, and exits with the command's status. `docker run --init IMAGE` puts it in front of the image's command, and the third task here writes a small one in Bash.

## The commands in this lesson

| Command | What it does |
|---|---|
| `ps -o pid,ppid,stat,args --ppid PID` | the children of `PID`; a zombie is `Z`, `[name] <defunct>` |
| `ps -eo stat,pid,ppid,comm \| awk '$1 ~ /^Z/'` | every zombie on the machine, and its parent |
| `top -b -n 1 \| head -n 2` | the task counts, zombies among them |
| `pgrep -P PID` | the PIDs of `PID`'s children |
| `wait`, `wait PID` | wait for this shell's jobs; for one, and return its status |
| `grep State /proc/PID/status` | `Z (zombie)` for a zombie |
| `cat /sys/fs/cgroup/pids.max /sys/fs/cgroup/pids.current` | how many processes the cgroup may have, and has |
| `ps -o pid,ppid,args -p 1`, `docker-init --version` | the node's PID 1, and its version of tini |
| `lab run 'ps -o pid,ppid,comm -p 1'` | the lab machine's PID 1, systemd |
| `sudo unshare --pid --fork --mount-proc CMD` | run `CMD` as PID 1 of a new PID namespace |
| `grep NSpid /proc/PID/status` | a process's PID in each of its namespaces |

```quiz
id: zo-kill
question: "`ps` shows `Z    [worker] <defunct>` for PID 5120, whose parent is 5100. `kill -KILL 5120` changes nothing. What clears it?"
options:
  - text: "Its parent: making 5100 wait for it, if 5100 has a way to be asked, or ending 5100, so that PID 1 adopts the zombie and reaps it"
    correct: true
  - "`kill -KILL 5120` again, as root"
  - "`kill -CHLD 5120`"
  - "Nothing until the machine restarts"
explanation: "A zombie has ended already; only its PID and status are left, for the parent's `wait`. Signals go to processes, and there is none to receive them."
```

```quiz
id: zo-adopt
question: "A shell script starts `backup.sh &` and exits. What happens to `backup.sh`?"
options:
  - text: "It runs on as an orphan, its parent becomes PID 1 or the nearest subreaper, and that process reaps it when it ends"
    correct: true
  - "It is killed with its parent"
  - "It becomes a zombie at once"
  - "It keeps the dead script's PID as its parent"
explanation: "An orphan is not a fault: the kernel gives it a new parent. A `SIGHUP` from the terminal is a separate question, which *Jobs and sessions* answered with `nohup` and `setsid`."
```

```quiz
id: zo-cost
question: "A zombie has no memory, no open files and no processor time. What does a server that leaves one per request use up?"
options:
  - text: "PIDs: each zombie is a process until it is reaped, so the cgroup's `pids.max` or the machine's `pid_max` is reached, and `fork` fails"
    correct: true
  - "Memory, slowly"
  - "Open files"
  - "Nothing at all"
explanation: "Twenty zombies took `pids.current` from 6 to 27. The node may have 4096."
```

```quiz
id: zo-stop
question: "A container runs `python3 app.py` as its command, and `docker stop` takes 10 seconds every time. Why?"
options:
  - text: "The app is PID 1 of the container's namespace, which receives only the signals it has a handler for, so `TERM` is dropped, and Docker sends `KILL` after 10 seconds"
    correct: true
  - "Docker always waits 10 seconds"
  - "Python ignores `TERM` everywhere"
  - "The container has too many zombies"
explanation: "Outside a container, `TERM`'s default action ends the app. At PID 1 there is no default action. A `TERM` handler in the app, or `docker run --init`, makes it stop at once."
```

```quiz
id: zo-ns
question: "`unshare --pid --fork --mount-proc CMD` starts `CMD`. What do `--fork` and `--mount-proc` do?"
options:
  - text: "`--fork` makes `CMD` a child of `unshare`, so it is PID 1 of the new namespace; `--mount-proc` mounts that namespace's `/proc`, so `ps` shows its processes"
    correct: true
  - "`--fork` runs `CMD` in the background; `--mount-proc` hides the node's files"
  - "`--fork` copies the node's processes in; `--mount-proc` makes `/proc` read-only"
  - "Both are needed for root to run it"
explanation: "Without `--fork`, `unshare` itself stays in the old namespace and only its next child is PID 1. Without `--mount-proc`, `ps` reads the old `/proc` and shows the node's processes."
```

```mistakes
- **`kill -9` on a zombie.** It has ended; the signal has nobody to reach. Look at its parent, `ps -o ppid= -p PID`.
- **`kill -USR1 "$(pgrep -x NAME)"` with zombies about.** A parent's zombies that never ran `exec` have its name, so `pgrep` lists them too, and `kill` gets several PIDs in one word. `pgrep -o -x NAME` picks the oldest, the parent.
- **Killing PID 1 to clear zombies.** In a container that ends the container; on a machine, nothing may signal it that way. Find the parent that does not wait.
- **Calling every `Z` a leak.** A zombie for a moment is how every process ends. Watch whether the count grows.
- **`ps aux | grep defunct`.** It lists the `grep` too, whose command line has the word. Match the state column: `ps -eo stat,pid | awk '$1 ~ /^Z/'`.
- **`grep Z` on whole lines of `ps`.** A command named with a capital Z matches. Match the state field alone.
- **Expecting an orphan to die with its parent.** It runs on under PID 1. Kill its process group, or start it so that you can find it, as *Jobs and sessions* did.
- **A program as a container's PID 1 without a `TERM` handler.** `docker stop` waits 10 seconds and kills it. Add a handler, or `--init`.
- **A PID 1 that only `exec`s.** `exec CMD` at the end of an entrypoint makes `CMD` PID 1, with both jobs. That is right only if `CMD` reaps and handles signals.
- **`unshare --pid CMD` without `--fork`.** `CMD` is not PID 1, and `unshare` itself is not in the new namespace. Add `--fork`, and `--mount-proc` for `ps`.
```

## Practice

These tasks work in the node, in `~/lab/processes/zombies-and-orphans`.

```task
id: zo-collect
title: Clear three zombies
goal: |
  `collector.py` runs in `~/lab/processes/zombies-and-orphans`, and has left three zombies, the workers it started. Clear them without stopping `collector.py` or starting it again. Its source says how it can be asked.
setup: |
  mkdir -p /home/learner/lab/processes/zombies-and-orphans
  cd /home/learner/lab/processes/zombies-and-orphans
  for c in $(pgrep -u learner -x collector.py); do kill -KILL "$c"; done
  rm -f collector.log
  cat > collector.py <<'EOF'
  #!/usr/bin/python3
  # collector.py: starts three workers, and reaps the ones that have finished when it gets SIGUSR1
  import os, signal, time


  def collect(signum, frame):
      while True:
          try:
              pid, status = os.waitpid(-1, os.WNOHANG)
          except ChildProcessError:
              return
          if pid == 0:
              return


  signal.signal(signal.SIGUSR1, collect)
  with open("collector.log", "a") as log:
      log.write("started\n")
  for n in range(3):
      if os.fork() == 0:
          os._exit(0)
  while True:
      time.sleep(3600)
  EOF
  chmod 755 collector.py
  setsid -f ./collector.py < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do c=$(pgrep -o -u learner -x collector.py); [ -n "$c" ] && [ "$(ps -o stat= --ppid "$c" | grep -c '^Z')" = 3 ] && break; sleep 0.1; done
hints:
  - '`pgrep -l collector.py` lists four processes: the zombies have their parent''s name. `pgrep -o -x collector.py` is the oldest, the parent, and `ps -o pid,stat,args --ppid PID` shows its zombies. A signal to them changes nothing: only their parent can reap them.'
  - '`head -n 2 collector.py` says what makes it reap.'
  - '`kill -USR1 PID` sends `SIGUSR1`.'
checks:
  - name: collector.py is still the one that started
    run: |
      cd /home/learner/lab/processes/zombies-and-orphans
      c=$(ps -u learner -o pid=,stat=,comm= | awk '$3 == "collector.py" && $2 !~ /^Z/ { print $1 }')
      [ "$(echo "$c" | grep -c .)" = 1 ] || { echo "collector.py running: $(echo $c)"; exit; }
      n=$(grep -c '^started' collector.log)
      [ "$n" = 1 ] && echo "collector.py is still the one that started" || echo "collector.log shows $n starts: collector.py was started again"
    expect: collector.py is still the one that started
  - name: its zombies are gone
    run: |
      c=$(ps -u learner -o pid=,stat=,comm= | awk '$3 == "collector.py" && $2 !~ /^Z/ { print $1 }')
      [ "$(echo "$c" | grep -c .)" = 1 ] || { echo "collector.py running: $(echo $c)"; exit; }
      for i in $(seq 20); do [ "$(ps -o stat= --ppid "$c" | grep -c '^Z')" = 0 ] && break; sleep 0.1; done
      echo "$(ps -o stat= --ppid "$c" | grep -c '^Z') zombies left"
    expect: 0 zombies left
solution: |
  cd ~/lab/processes/zombies-and-orphans
  pgrep -l collector.py
  ps -o pid,stat,args --ppid "$(pgrep -o -x collector.py)"
  head -n 2 collector.py
  kill -USR1 "$(pgrep -o -x collector.py)"
  ps -o pid,stat,args --ppid "$(pgrep -o -x collector.py)"
```

```task
id: zo-report
title: Every zombie and its parent
goal: |
  Write `~/lab/processes/zombies-and-orphans/zombies.sh`, which prints one line for each zombie on the machine: its PID, its parent's PID and its parent's command name, as `ps -o comm` gives it, separated by single spaces, in order of the zombie's PID. With no zombies, it prints nothing: the second check runs it with `sudo unshare --pid --fork --mount-proc`, where it sees no zombies.
setup: |
  mkdir -p /home/learner/lab/processes/zombies-and-orphans
  cd /home/learner/lab/processes/zombies-and-orphans
  rm -f zombies.sh
hints:
  - '`ps -eo pid=,ppid=,stat=` prints three columns with no header, and `awk ''$3 ~ /^Z/''` keeps the zombies.'
  - '`ps -o comm= -p PPID` is the parent''s name. A `while read -r z p` loop takes each line apart.'
  - '`sort -n` sorts by the first number. Leave the padding `ps` puts in front of numbers out: `awk ''{ print $1, $2 }''` prints the fields with one space.'
checks:
  - name: it lists every zombie and its parent
    run: |
      cd /tmp
      cp /bin/sleep /tmp/Zzz
      sh -c 'true & exec sleep 30' > /dev/null 2>&1 &
      a=$!
      python3 -c 'import os, time; [os.fork() or os.execvp("true", ["true"]) for i in range(2)]; time.sleep(30)' > /dev/null 2>&1 &
      b=$!
      /tmp/Zzz 30 &
      c=$!
      for i in $(seq 50); do [ "$(ps -o stat= --ppid "$a,$b" | grep -c '^Z')" = 3 ] && break; sleep 0.1; done
      want=$(ps -eo pid=,ppid=,stat= | awk '$3 ~ /^Z/ { print $1, $2 }' | sort -n | while read -r z p; do echo "$z $p $(ps -o comm= -p "$p")"; done)
      got=$(timeout 5 /home/learner/lab/processes/zombies-and-orphans/zombies.sh 2>&1)
      if [ "$got" = "$want" ]; then echo "zombies.sh lists every zombie and its parent"; else echo "zombies.sh printed:"; echo "$got"; echo "and the zombies are:"; echo "$want"; fi
      kill "$a" "$b" "$c" 2> /dev/null; rm -f /tmp/Zzz
    expect: zombies.sh lists every zombie and its parent
  - name: in a PID namespace of its own, with no zombies, it prints nothing
    run: |
      cd /tmp
      got=$(timeout 5 sudo -n unshare --pid --fork --mount-proc /home/learner/lab/processes/zombies-and-orphans/zombies.sh 2>&1)
      [ -z "$got" ] && echo "with no zombies, zombies.sh prints nothing" || echo "with no zombies, zombies.sh printed: $got"
    expect: with no zombies, zombies.sh prints nothing
solution: |
  cat > ~/lab/processes/zombies-and-orphans/zombies.sh <<'EOF'
  #!/bin/bash
  # zombies.sh: one line for each zombie: its PID, its parent's PID and its parent's name
  ps -eo pid=,ppid=,stat= | awk '$3 ~ /^Z/ { print $1, $2 }' | sort -n | while read -r z p; do
    echo "$z $p $(ps -o comm= -p "$p")"
  done
  EOF
  chmod +x ~/lab/processes/zombies-and-orphans/zombies.sh
  ~/lab/processes/zombies-and-orphans/zombies.sh
```

```task
id: zo-init
title: An init in Bash
goal: |
  Write `~/lab/processes/zombies-and-orphans/init.sh`, a Bash script that can run as PID 1 of a container. It starts the command it is given, with its arguments as they were given, as its child; it reaps every child that ends, its own and adopted ones; it passes `TERM`, which `docker stop` sends, on to the command; and when the command ends, it exits with the command's exit status, even when the command takes a while to end after `TERM`. Try it with `sudo unshare --pid --fork --mount-proc ./init.sh COMMAND`.
setup: |
  mkdir -p /home/learner/lab/processes/zombies-and-orphans
  cd /home/learner/lab/processes/zombies-and-orphans
  rm -f init.sh
hints:
  - '`"$@" &` starts the command as a child, and `child=$!` keeps its PID. Bash reaps adopted orphans whenever it waits, so `wait` does the reaping.'
  - '`trap ''kill -TERM "$child"'' TERM INT` passes the signals on. A trap makes `wait` return early, with 128 plus the signal''s number, so wait again while the command still runs: `kill -0 "$child"` is true while it does.'
  - '`exit "$status"`, with the status of the last `wait`, ends the script with the command''s status.'
checks:
  - name: it runs the command with its arguments, and exits with its status
    run: |
      cd /tmp
      timeout 10 sudo -n unshare --pid --fork --mount-proc /home/learner/lab/processes/zombies-and-orphans/init.sh sh -c 'printf "[%s]\n" "$@"; exit 5' x 'two words' '*' 2>&1
      echo "status $?"
    expect: |
      [two words]
      [*]
      status 5
  - name: it reaps orphans
    run: |
      cd /tmp
      sudo -n unshare --pid --fork --mount-proc /home/learner/lab/processes/zombies-and-orphans/init.sh sh -c '(sleep 0.5 &); (sleep 0.5 &); exec sleep 5' > /dev/null 2>&1 &
      u=$!
      for i in $(seq 30); do [ -n "$(pgrep -f '^sleep 5$')" ] && break; sleep 0.1; done
      for i in $(seq 40); do [ -z "$(pgrep -f '^sleep 0.5$')" ] && break; sleep 0.1; done
      for i in $(seq 15); do z=$(ps -eo stat=,comm= | awk '$1 ~ /^Z/ && $2 == "sleep"' | wc -l); [ "$z" = 0 ] && break; sleep 0.1; done
      wait "$u"
      echo "zombies after the orphans ended: $z"
    expect: "zombies after the orphans ended: 0"
  - name: it passes TERM on, and exits with the command's status
    run: |
      cd /tmp
      sudo -n unshare --pid --fork --mount-proc /home/learner/lab/processes/zombies-and-orphans/init.sh sh -c 'trap "sleep 0.5; exit 7" TERM; while :; do sleep 0.1; done' > /dev/null 2>&1 &
      u=$!
      p=
      for i in $(seq 50); do p=$(pgrep -f '^sh -c trap'); [ -n "$p" ] && break; sleep 0.1; done
      [ -n "$p" ] || { echo "the command never started"; sudo -n kill -KILL "$u"; exit; }
      q=$(ps -o ppid= -p "$p" | tr -d ' ')
      n=$(ps -o comm= -p "$q")
      [ "$n" = init.sh ] || { echo "the command's parent is $n, not init.sh"; sudo -n kill -KILL "$p" "$q"; wait "$u"; exit; }
      sudo -n kill -TERM "$q"
      for i in $(seq 50); do ps -p "$q" > /dev/null || break; sleep 0.1; done
      if ps -p "$q" > /dev/null; then
        echo "still running 5 s after TERM"
        sudo -n kill -KILL "$p" "$q" 2> /dev/null; wait "$u"
      else
        wait "$u"; echo "status $? after TERM"
      fi
    expect: status 7 after TERM
solution: |
  cat > ~/lab/processes/zombies-and-orphans/init.sh <<'EOF'
  #!/bin/bash
  # init.sh COMMAND [ARG]...: runs COMMAND as its child, reaps every child, passes TERM and INT on,
  # and exits with COMMAND's status
  "$@" &
  child=$!
  trap 'kill -TERM "$child" 2> /dev/null' TERM INT
  while kill -0 "$child" 2> /dev/null; do
    wait "$child"
    status=$?
  done
  exit "$status"
  EOF
  chmod +x ~/lab/processes/zombies-and-orphans/init.sh
  cd ~/lab/processes/zombies-and-orphans
  sudo unshare --pid --fork --mount-proc ./init.sh sh -c '(sleep 1 &); sleep 2; ps -o pid,ppid,stat,comm'
```
