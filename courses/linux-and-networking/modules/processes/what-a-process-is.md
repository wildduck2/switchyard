---
id: what-a-process-is
title: What a process is
summary: "A program is a file, and a process is a program running. Read your shell's PID and the parent PIDs of what it starts, follow fork, exec and wait with strace as the shell runs a command, tell a builtin from a program, see a subshell fork without exec and the exec builtin exec without fork, draw the tree with pstree, and find what PID 1 is in the node and in the lab machine."
minutes: 40
objectives:
  - Say what a process is, and what the kernel keeps for each one
  - Read a process's PID and its parent's with `$$`, `$PPID`, `$BASHPID` and `ps -o`
  - Follow `fork`, `exec` and `wait` with `strace` as the shell runs a command, and tell a builtin from a program
  - Run a subshell, a fork without an exec, and replace a shell with a program with `exec`
  - Draw the process tree with `pstree`, and say what PID 1 is in the node and in the lab machine
sources:
  - title: "fork(2)"
    url: https://man7.org/linux/man-pages/man2/fork.2.html
  - title: "execve(2)"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "wait(2)"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
  - title: "credentials(7): process IDs, parents and groups"
    url: https://man7.org/linux/man-pages/man7/credentials.7.html
  - title: "pstree(1)"
    url: https://man7.org/linux/man-pages/man1/pstree.1.html
  - title: "bash(1): special parameters and BASHPID"
    url: https://manpages.debian.org/unstable/bash/bash.1.en.html
resources:
  - title: "The Linux Programming Interface, chapter 24: Process Creation"
    url: https://man7.org/tlpi/download/TLPI-24-Process_Creation.pdf
    kind: book
    note: "The free sample chapter of Michael Kerrisk's book: fork, exec, exit and wait, with small C programs that show each one."
---

## A program and a process

A **program** is a file: `/usr/bin/sleep` sits on the disk and does nothing. A **process** is a program running. The kernel has read the program into memory, given it a number, and runs it in turns with every other process. One program can run as many processes at once: every terminal you open runs its own `bash`.

For each process the kernel keeps a record:

- its **PID**, the process ID, a number no other running process has;
- its **PPID**, the PID of its **parent**, the process that started it;
- the user and group it runs as, which decide what it may read, write and run;
- its current folder, its open files, its memory and its environment;
- its **state**: running, sleeping, stopped, or ended.

This lesson reads that record, and watches one process start another. It works in the node. Make a folder for it:

```console runnable
$ mkdir -p ~/lab/processes/what-a-process-is; cd ~/lab/processes/what-a-process-is
```

## Your shell's number

Your shell is a process too. **`$$`** expands to its PID:

```console runnable
$ echo $$
13323
```

**`ps`** lists processes. With no options it lists the ones on your terminal, and **`-o`** picks the columns:

```console runnable
$ ps -o pid,ppid,user,tty,stat,comm
    PID    PPID USER     TT       STAT COMMAND
  13323       0 learner  pts/0    Ss   bash
  13383   13323 learner  pts/0    R+   ps
```

- **`PID`** is each process's number. `bash` is the PID `$$` printed. Your numbers will differ: the kernel hands them out as processes start.
- **`PPID`** is the parent's PID. **`ps`** has your shell's: the shell started it to answer you. `bash`'s is **`0`**, which the section on the tree explains.
- **`USER`** is whom each one runs as, and **`TT`** its terminal, **`pts/0`**.
- **`STAT`** is the state. **`S`** is sleeping: `bash` is waiting for `ps` to end. **`R`** is running: `ps` is the one at work. [[editors-and-terminals]] showed the rest: `s` marks the session leader, and `+` the job in the terminal's foreground.
- **`COMMAND`** is the program's name.

Run the same `ps` again:

```console runnable
$ ps -o pid,ppid,comm
    PID    PPID COMMAND
  13323       0 bash
  13393   13323 ps
```

The shell is the same process, with the same PID. The `ps` is a new one with a new number: the first `ps` ended when it had printed its list. Every program you run from the shell is a new process, a child of the shell.

## fork, exec and wait

A process cannot make a new process from nothing. It asks the kernel, with a system call, the kind of request [[getting-started]] named, and Linux has three for the job:

- **`fork`** makes a copy of the process that calls it: the same program, the same memory, the same open files and current folder. The copy is the **child**, with a PID of its own, and the caller is its parent.
- **`exec`**, the system call `execve`, replaces the program a process runs with another one. The PID stays, and the parent, the open files and the current folder with it; the memory is the new program's.
- **`wait`** makes the parent wait for a child to end, and hands it the child's exit status.

So to run `ls`, `bash` forks a copy of itself, the copy execs `ls`, and `bash` waits for it. **`strace`**, which [[inside-a-process]] shows in full, runs a command and records the system calls it makes. **`-f`** follows the children it forks too, **`-e trace=clone,execve,wait4`** records only those three calls, and **`-o trace.txt`** writes the record to a file, out of the command's way:

```console runnable
$ strace -f -e trace=clone,execve,wait4 -o trace.txt bash -c 'ls -d /tmp; echo done'
/tmp
done
```

The command ran as usual. The record:

```console runnable
$ cat trace.txt
13405 execve("/usr/bin/bash", ["bash", "-c", "ls -d /tmp; echo done"], 0xfffff85eb9c8 /* 20 vars */) = 0
13405 clone(child_stack=NULL, flags=CLONE_CHILD_CLEARTID|CLONE_CHILD_SETTID|SIGCHLD, child_tidptr=0xffffb7ee00f0) = 13406
13405 wait4(-1 <unfinished ...>
13406 execve("/usr/bin/ls", ["ls", "-d", "/tmp"], 0xaaaaeac9a080 /* 20 vars */) = 0
13406 +++ exited with 0 +++
13405 <... wait4 resumed>, [{WIFEXITED(s) && WEXITSTATUS(s) == 0}], 0, NULL) = 13406
13405 --- SIGCHLD {si_signo=SIGCHLD, si_code=CLD_EXITED, si_pid=13406, si_uid=1000, si_status=0, si_utime=0, si_stime=0} ---
13405 wait4(-1, 0xfffff8075cb4, WNOHANG, NULL) = -1 ECHILD (No child processes)
13405 +++ exited with 0 +++
```

Each line starts with the PID that made the call, and ends with what the kernel answered after the `=`:

1. **`13405 execve("/usr/bin/bash", …) = 0`**. `strace` forked a child for the command, and the child execed `bash`. The program's path comes first, then its arguments, starting with its own name, `bash`, then its 20 environment variables. `0` means it worked.
2. **`clone(…) = 13406`** is the fork. On Linux, the C library's `fork` makes the more general `clone` system call. The answer, **`13406`**, is the child's PID, which only the parent receives.
3. **`wait4(-1 <unfinished ...>`**: `bash` waits for any child, `-1`, and the wait does not end yet, so `strace` writes the rest of the line later.
4. **`13406 execve("/usr/bin/ls", ["ls", "-d", "/tmp"], …)`**: the child, still a copy of `bash` until now, becomes `ls`, with the same PID.
5. **`13406 +++ exited with 0 +++`**: `ls` printed `/tmp` and ended, with status 0.
6. **`<... wait4 resumed> … = 13406`**: the wait ends. It names the child that ended, and **`WEXITSTATUS(s) == 0`** is its exit status, the `$?` a shell sees.
7. **`--- SIGCHLD … ---`**: the kernel tells a parent that a child has ended with the signal `SIGCHLD`. The *Signals* lesson comes back to them.
8. **`wait4(-1, …, WNOHANG, …) = -1 ECHILD`**: `bash` asks whether any more children have ended, without waiting (`WNOHANG`). **`ECHILD`**, "No child processes": none are left.
9. **`13405 +++ exited with 0 +++`**: `bash` ends. There is no fork for `echo done`.

`echo` needed no new process, because it is a **builtin**: a command the shell runs inside itself. **`type`** says which a name is:

```console runnable
$ type cd echo sleep
cd is a shell builtin
echo is a shell builtin
sleep is /usr/bin/sleep
```

`sleep` is a program, which takes a fork and an exec. `cd` has to be a builtin. A child's current folder is its own, so a `cd` run as a child would change the child's folder, end, and leave the shell where it was.

## A fork without an exec

A command in parentheses runs in a **subshell**: `bash` forks, and the child runs the commands itself, with no exec. **`$BASHPID`** is the PID of the `bash` process that expands it:

```console runnable
$ echo "$$ $BASHPID"; ( echo "$$ $BASHPID" )
13323 13323
13323 13436
```

In the main shell the two are the same. In the subshell **`$BASHPID`** is the child's own PID, while **`$$`** still says **`13323`**: `bash` sets `$$` once, when it starts, and a fork copies it. `$$` is the shell's PID, and `$BASHPID` is the process's. Each part of a pipeline and each `$( )` is a subshell too:

```console runnable
$ echo "$(echo $BASHPID)"
13446
```

That is why `cd` in a `$( )` or a pipeline does not move your shell: the child moves, and ends.

## An exec without a fork

The builtin **`exec`** runs a program in place of the shell: an exec, with no fork first. Try it in a second shell, so that the one your terminal needs survives. **`bash`** starts it, and **`$PPID`** is the parent's PID:

```console runnable
$ bash
$ echo "$$ $PPID"
13456 13323
```

The new shell is **`13456`**, a child of your first one. Now exec `ps`:

```console runnable
$ exec ps -o pid,ppid,comm
    PID    PPID COMMAND
  13323       0 bash
  13456   13323 ps
```

`ps` has the PID **`13456`**, the second shell's: `exec` replaced `bash` with `ps` in the same process. When `ps` ended, nothing of the second shell was left to come back to, and your terminal is with the first one again:

```console runnable
$ echo $$
13323
```

Scripts use this. A script that only sets up the world for a program ends with **`exec PROGRAM "$@"`**, so that the program takes over the script's PID: whoever started the script, and every signal sent to that PID, deals with the program itself, and no `bash` waits around for it.

## The tree

Every process but the first has a parent, so the processes on a machine make a tree. **`pstree`** draws it. Start two jobs in the background with `&`, one a `sleep`, and one a `bash` that runs a `sleep` of its own:

```console runnable
$ sleep 300 &
[1] 13482
$ bash -c 'sleep 400; true' &
[2] 13492
```

Bash prints each job's number in brackets, and its PID. **`pstree -p PID`** draws the tree from that process down, with **`-p`** for the PIDs:

```console runnable
$ pstree -p $$
bash(13323)─┬─bash(13492)───sleep(13496)
            ├─pstree(13503)
            └─sleep(13482)
```

Your shell has three children: the `bash -c`, the `sleep 300`, and the `pstree` that drew this. The `bash -c` has a child of its own, its `sleep 400`. `┬` and `├` start the branches, and `└` is the last.

With no PID, `pstree` starts at process 1:

```console runnable
$ pstree -p
docker-init(1)───sandbox-dockerd(7)───sleep(13476)
```

Your shell is not in it. Its parent was **`0`** in `ps` above. A PPID of 0 means the parent is not one of these processes:

```console runnable
$ ps -o pid,ppid,comm -p 1,7,$$
    PID    PPID COMMAND
      1       0 docker-init
      7       1 sandbox-dockerd
  13323       0 bash
```

The node is a **container**: a set of processes to which the kernel shows a world of their own, with PIDs counted from 1 inside it. Docker started its process 1, and it started your terminal's shell from outside the node, so the shell's parent is a process the node cannot see. [[isolation-from-scratch]] shows how.

Now end the `bash -c` alone. **`$!`** is the PID of the last job started with `&`, as [[automation]] showed, here the `bash -c`'s, and **`kill PID`** sends that one process the signal to end:

```console runnable
$ kill $!
[2]+  Terminated                 bash -c 'sleep 400; true'
```

Bash says job 2 has ended. Its child has not:

```console runnable
$ ps -o pid,ppid,comm -C sleep
    PID    PPID COMMAND
  13482   13323 sleep
  13496       1 sleep
  13528       7 sleep
```

**`-C sleep`** lists the processes running the program `sleep`. There are three:

- **`13482`** is the `sleep 300`, still a child of your shell.
- **`13496`** is the `sleep 400`. It lost its parent, and process 1 has taken it in: its PPID is now **`1`**. A process whose parent ends is an **orphan**, and it goes on running. *Zombies and orphans* shows why it goes to process 1.
- **`13528`**, under process 7, is `sandbox-dockerd`'s, which runs a `sleep` every half second.

`kill` with a job number, **`kill %2`**, would have ended the `sleep 400` too: a job number names the whole job, every process it started, as *Jobs and sessions* shows. End yours with **`pkill`**, which *Signals* shows: **`-u learner`** for your own processes only, and **`-x`** for the exact name:

```console runnable
$ pkill -u learner -x sleep
[1]+  Terminated                 sleep 300
```

Bash reports job 1, which was its own child. Nothing reports the orphan: its parent is gone.

## PID 1

The kernel starts one program itself when the machine boots, and it becomes **PID 1**, the **init**. Every other process descends from it. On an installed Linux, PID 1 is **systemd**: it starts the services and the login prompts, starts them again when they fail, and stops them all at shutdown. It also takes in every orphan, and never ends. If PID 1 ends, the kernel stops the machine with a panic, and a container stops.

In the node:

```console runnable
$ ps -p 1 -o pid,ppid,user,comm,args
    PID    PPID USER     COMMAND         COMMAND
      1       0 root     docker-init     /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
```

**`args`** is the whole command line, where `comm` is only the name. **`docker-init`** is the small init Docker gives a container started with `--init`. It does three things: it runs the command after `--`, here the node's own supervisor `sandbox-dockerd`; it passes the signals it receives on to that command; and it takes in the orphans, and collects their exit status when they end.

The lab machine is a whole Ubuntu, booted with systemd. Start it, and look at its PID 1:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ ps -p 1 -o pid,ppid,user,comm
    PID    PPID USER     COMMAND
      1       0 root     systemd
$ ls -l /sbin/init
lrwxrwxrwx 1 root root 22 Jul 27 20:44 /sbin/init -> ../lib/systemd/systemd
```

**`/sbin/init`** is the program a kernel starts as PID 1 unless it is told another, and on Ubuntu it is a link to systemd. Every command below runs in `lab1`, until the `exit`. Your shell's parent here is process 1:

```console runnable
$ echo "$$ $PPID"
64 1
```

And the whole tree:

```console runnable
$ pstree -p 1
systemd(1)─┬─agetty(61)
           ├─bash(64)─┬─(sd-pam)(86)
           │          └─pstree(148)
           ├─dbus-daemon(51)
           ├─systemd(68)───(sd-pam)(70)
           ├─systemd-journal(22)
           ├─systemd-logind(52)
           └─systemd-network(34)
```

Every service is a child of systemd:

- **`systemd-journal`** is the journal, which collects the logs. [[logs]] reads it.
- **`systemd-network`** is `systemd-networkd`, which configures the network.
- **`dbus-daemon`** is the message bus that services talk to each other on, and **`systemd-logind`** keeps track of who is logged in.
- **`agetty`** shows the login prompt on the machine's console.
- **`bash(64)`** is you. **`(sd-pam)`** is a helper systemd left behind when `lab` logged you in, to close your login session when your shell ends.
- **`systemd(68)`** is your own systemd, `systemd --user`, which runs services for one user. [[systemd]] shows both kinds.

The whole machine is this many processes:

```console runnable
$ ps -e --no-headers | wc -l
13
```

**`-e`** lists every process, and **`--no-headers`** leaves out the header line, so that `wc -l` counts processes. A desktop or a server runs hundreds. Leave the lab machine:

```console runnable
$ exit
logout
```

## States

**`STAT`**'s first letter is the process's state. A process is in one of these:

```figure process-tree
On top, how a shell runs ls. bash, PID 10540, calls fork, and the kernel makes a child, PID 10670, a copy of bash. The child calls exec and becomes ls, with the same PID, while bash waits, asleep in state S. ls exits with status 0, and stays in the process table as a zombie, state Z, until its parent collects the status: the kernel sends bash SIGCHLD, bash's wait reads the status, and the child is gone. Below, the states a process moves between, as the first letter of STAT in ps. R is running, or ready to run and waiting for a processor. S is sleeping, waiting for a key, a timer or a child, and goes back to R when woken. D is waiting for a disk or another device, and not even KILL wakes it. T is stopped, by the STOP signal or Ctrl-Z, until CONT. Z is a zombie: it has ended, and its parent has not read its status. Arrows join R and S both ways, R and T both ways, R and D both ways, and R to Z at exit.
```

- **`R`**, running, or ready to run and waiting its turn for a processor.
- **`S`**, sleeping: waiting for something that may take any time, a key, a timer, data from the network, a child. Most processes are asleep most of the time.
- **`D`**, waiting for a disk or another device, in a sleep that nothing can interrupt, not even a signal to end. It shows when a disk or a network filesystem hangs.
- **`T`**, stopped, by Ctrl-Z or the `STOP` signal, until it is told to go on. *Signals* stops one.
- **`Z`**, a **zombie**: a process that has ended, whose parent has not yet collected its exit status with `wait`. *Zombies and orphans* makes one.

A `sleep` is asleep:

```console runnable
$ sleep 30 &
[1] 14070
$ ps -o pid,stat,comm -p $!
    PID STAT COMMAND
  14070 S    sleep
$ kill %1
[1]+  Terminated                 sleep 30
```

`ps -p $!` lists the job you just started, and it is asleep: **`S`**.

## Leave the folder

```console runnable
$ cd
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `echo $$` | the shell's PID |
| `echo $PPID` | the shell's parent's PID |
| `echo $BASHPID` | the PID of the `bash` process, a subshell's own |
| `ps -o pid,ppid,user,tty,stat,comm` | the processes on your terminal, with those columns |
| `ps -o pid,ppid,comm -p 1,$$` | the processes with those PIDs |
| `ps -o pid,ppid,comm -C NAME` | the processes running the program `NAME` |
| `ps -e` | every process |
| `strace -f -e trace=clone,execve,wait4 -o FILE COMMAND` | record `COMMAND`'s forks, execs and waits in `FILE` |
| `type NAME` | whether `NAME` is a builtin, an alias or a program |
| `( COMMANDS )` | run `COMMANDS` in a subshell, a fork of the shell |
| `exec PROGRAM` | replace the shell with `PROGRAM` |
| `pstree -p` | the tree from PID 1, with PIDs |
| `pstree -p PID` | the tree from `PID` down |

```quiz
id: wp-fork-exec
question: "How does bash run `ls`?"
options:
  - "It execs `ls`, and `ls` forks a copy of bash when it ends"
  - text: "It forks a copy of itself, the copy execs `ls`, and bash waits for it"
    correct: true
  - "It reads the `ls` program into its own memory and runs it as a builtin"
explanation: "fork makes the child, a copy of bash with a new PID. exec replaces the child's program with ls, keeping the PID. wait hands bash the child's exit status when it ends."
```

```quiz
id: wp-bashpid
question: "Your shell's PID is 4100. What does `( echo $$ )` print?"
options:
  - text: "4100"
    correct: true
  - "The subshell's own PID"
  - "0"
explanation: "bash sets $$ once, when it starts, and the fork copies it, so a subshell's $$ is still the main shell's. $BASHPID is the subshell's own PID."
```

```quiz
id: wp-cd-builtin
question: "Why is `cd` a builtin, and not a program in /usr/bin?"
options:
  - "A builtin runs faster"
  - "Only root may run programs that change folders"
  - text: "A child's current folder is its own, so a program could change only its own folder, not the shell's"
    correct: true
explanation: "The shell would fork a child to run a cd program, the child would change its own folder and end, and the shell would stay where it was."
```

```quiz
id: wp-exec
question: "In a script, `exec sleep 60` runs. What happens to the script?"
options:
  - "It goes on with the next line after 60 seconds"
  - text: "Its bash is replaced by sleep in the same process, and the lines after it never run"
    correct: true
  - "It forks, and goes on at once while sleep runs"
explanation: "exec replaces the program the process runs, keeping the PID. Nothing of the script is left to run the next line."
```

```quiz
id: wp-pid1
question: "In the node, your terminal's bash has a PPID of 0. Why?"
options:
  - text: "The node is a container, and its parent is a process outside the node that the node cannot see"
    correct: true
  - "bash is PID 1's parent"
  - "Its parent has ended, and 0 marks an orphan"
explanation: "Docker started the shell from outside the container. ps shows 0 for a parent that is not one of the container's processes. An orphan is taken in by PID 1, and shows PPID 1."
```

```mistakes
- **`$$` in a subshell taken for the subshell's PID.** It is the main shell's. Use `$BASHPID`.
- **`cd` in a pipeline or a `$( )`.** Only the child moves. Run `cd` on its own line.
- **`exec` typed in your only shell.** It replaces the shell, and when the program ends the terminal closes. Start a `bash` first to try it.
- **Killing a parent and expecting its children to go.** They are orphaned, and PID 1 takes them in. Signal them too, or the whole group, which *Jobs and sessions* shows.
- **`pstree` with no PID, to find your shell in the node.** Your shell's parent is outside the node, so it is not under process 1. Give `pstree` your PID: `pstree -p $$`.
```

## Practice

These tasks work in the node, in `~/lab/processes/what-a-process-is`.

```task
id: wp-parent
title: Say who started you
goal: |
  Write `~/lab/processes/what-a-process-is/parent.sh`, a Bash script that prints one line: its own PID, its parent's PID, and the name of its parent's program, with a space between each. Run from `dash`, it prints something like `5210 5209 dash`; run from `bash`, the name is `bash`.
setup: |
  mkdir -p /home/learner/lab/processes/what-a-process-is
  rm -f /home/learner/lab/processes/what-a-process-is/parent.sh
hints:
  - '`$$` is the script''s PID, and `$PPID` its parent''s.'
  - '`ps -o comm= -p PID` prints only the name of `PID`''s program: the `=` after a column leaves out its header.'
checks:
  - name: run from dash, it prints its PID, dash's PID, and dash
    run: |
      cd /home/learner/lab/processes/what-a-process-is
      out=$(dash -c 'echo "$$"; bash ./parent.sh; true')
      shell=$(echo "$out" | sed -n 1p)
      set -- $(echo "$out" | sed -n 2p)
      [ "$#" = 3 ] && echo "three fields" || echo "fields: $#"
      [ "$2" = "$shell" ] && echo "parent PID is dash's" || echo "parent PID $2, dash was $shell"
      [ "$1" != "$shell" ] && echo "own PID differs" || echo "own PID is the parent's"
      echo "name $3"
    expect: |
      three fields
      parent PID is dash's
      own PID differs
      name dash
  - name: run from bash, the name is bash
    run: |
      cd /home/learner/lab/processes/what-a-process-is
      bash -c 'bash ./parent.sh; true' | awk '{ print "name " $3 }'
    expect: name bash
solution: |
  cd ~/lab/processes/what-a-process-is
  cat > parent.sh <<'EOF'
  #!/bin/bash
  # parent.sh: prints this script's PID, its parent's PID, and the parent's program
  echo "$$ $PPID $(ps -o comm= -p "$PPID")"
  EOF
  chmod +x parent.sh
```

```task
id: wp-wrapper
title: A wrapper that steps aside
goal: |
  `~/lab/processes/what-a-process-is/wait.sh SECONDS` is meant to check that SECONDS is a number, and then to become `sleep SECONDS`. As it is, it leaves a `bash` waiting for the `sleep`. Change it so that the `sleep` takes the script's own PID, and no `bash` is left: started with `./wait.sh 30 &`, the PID in `$!` runs `sleep`. It still fails with status 2, and sleeps not at all, when its argument is not a number.
setup: |
  mkdir -p /home/learner/lab/processes/what-a-process-is
  cd /home/learner/lab/processes/what-a-process-is
  printf '%s\n' '#!/bin/bash' '# wait.sh SECONDS: sleeps for SECONDS, which must be a number' 'case $1 in' "  ''|*[!0-9]*) echo \"wait.sh: not a number: \$1\" >&2; exit 2 ;;" 'esac' 'sleep "$1"' > wait.sh
  chmod 755 wait.sh
hints:
  - 'The builtin `exec` runs a program in place of the shell, in the same process.'
  - 'Put `exec` before the `sleep` line, and nothing after it: nothing after it would run.'
checks:
  - name: the script's PID runs sleep, with no bash left
    run: |
      cd /home/learner/lab/processes/what-a-process-is
      ./wait.sh 30 & p=$!
      sleep 1
      echo "PID runs $(ps -o comm= -p $p)"
      echo "$(ps -o comm= --ppid $p | grep -c .) children"
      kill $p 2>/dev/null
    expect: |
      PID runs sleep
      0 children
  - name: a word is refused with status 2
    run: |
      cd /home/learner/lab/processes/what-a-process-is
      ./wait.sh soon 2>/dev/null
      echo "status $?"
    expect: status 2
solution: |
  cd ~/lab/processes/what-a-process-is
  sed -i 's/^sleep "\$1"$/exec sleep "$1"/' wait.sh
  cat wait.sh
```

```task
id: wp-count-programs
title: Count the programs a script runs
goal: |
  `~/lab/processes/what-a-process-is/report.sh` prints a short report. Find out which programs it runs, other than `bash` itself: write their names, one a line, in the order it runs them, to `~/lab/processes/what-a-process-is/programs.txt`. Builtins are not programs.
setup: |
  mkdir -p /home/learner/lab/processes/what-a-process-is
  cd /home/learner/lab/processes/what-a-process-is
  rm -f programs.txt
  printf '%s\n' '#!/bin/bash' '# report.sh: a short report on this folder' 'cd "$(dirname "$0")" || exit 1' 'echo "report for $(basename "$PWD")"' 'n=0' 'for f in *; do n=$((n + 1)); done' 'printf "%d names\n" "$n"' 'du -sh .' 'date +%Y' > report.sh
  chmod 755 report.sh
hints:
  - '`strace -f -e trace=execve -o t.txt ./report.sh` records every exec, the children''s too.'
  - 'Each `execve("PATH", …)` line is a program. The first one is the script itself, `./report.sh`, which the kernel hands to `bash`.'
checks:
  - name: programs.txt lists the four programs, in order
    run: cat /home/learner/lab/processes/what-a-process-is/programs.txt
    expect: |
      dirname
      basename
      du
      date
solution: |
  cd ~/lab/processes/what-a-process-is
  strace -f -e trace=execve -o t.txt ./report.sh
  grep -o 'execve("[^"]*"' t.txt | sed 's|.*/||; s/"$//' | tail -n +2 > programs.txt
  cat programs.txt
```
