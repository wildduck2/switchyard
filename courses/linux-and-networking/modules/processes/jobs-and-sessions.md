---
id: jobs-and-sessions
title: Jobs and sessions
summary: "Run several things from one terminal. Start jobs with &, list and name them, stop one with Ctrl-Z and move it with fg and bg, see why a background job stops when it reads the terminal, read process groups, sessions and the foreground group in ps, and keep a command running through the hang-up with nohup, disown and setsid."
minutes: 45
objectives:
  - Start jobs with `&`, list them with `jobs`, and name them with job specs such as `%1`, `%+`, `%-`, a prefix or a substring
  - Stop the foreground job with Ctrl-Z, and move jobs between the foreground and the background with `fg` and `bg`
  - Say why a background job stops when it reads the terminal, or writes to it under `stty tostop`
  - Read process groups, sessions and the terminal's foreground group in `ps`, and say what a hang-up reaches
  - Keep a command running after the terminal goes with `nohup`, `disown` and `setsid`, and say what each one changes
sources:
  - title: "bash(1): JOB CONTROL, disown and huponexit"
    url: https://man7.org/linux/man-pages/man1/bash.1.html
  - title: "nohup(1)"
    url: https://man7.org/linux/man-pages/man1/nohup.1.html
  - title: "setsid(1)"
    url: https://man7.org/linux/man-pages/man1/setsid.1.html
  - title: "setsid(2)"
    url: https://man7.org/linux/man-pages/man2/setsid.2.html
  - title: "credentials(7): process group ID and session ID"
    url: https://man7.org/linux/man-pages/man7/credentials.7.html
  - title: "exit(3)"
    url: https://man7.org/linux/man-pages/man3/exit.3.html
  - title: "ps(1)"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
resources:
  - title: "Bash Reference Manual: Job Control Basics"
    url: https://www.gnu.org/software/bash/manual/html_node/Job-Control-Basics.html
    kind: docs
    note: "Jobs, job specs, the current and previous job, and what bash does when you exit with jobs stopped."
  - title: "Bash Reference Manual: Job Control Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Job-Control-Builtins.html
    kind: reference
    note: "Every option of `bg`, `fg`, `jobs`, `kill`, `wait`, `disown` and `suspend`."
---

## Something to run

This lesson runs jobs in the node, from a folder of its own:

```console runnable
$ mkdir -p ~/lab/processes/jobs-and-sessions; cd ~/lab/processes/jobs-and-sessions
```

## Jobs

[[automation]] ran commands in the background from a script, with `&`, and waited for them. An interactive shell does more with them. Bash keeps a **job table**: each pipeline you start is a **job**, with a number, and you can stop it, move it between the foreground and the background, and end it, by its number. Start two:

```console runnable
$ sleep 300 &
[1] 70013
$ sleep 301 | cat &
[2] 70025
```

`[1]` is the job's number, and the number after it is a PID: the PID of the **last** process in the pipeline. For job 2 that is `cat`, not `sleep`. **`jobs`** lists the table:

```console runnable
$ jobs
[1]-  Running                    sleep 300 &
[2]+  Running                    sleep 301 | cat &
$ jobs -l
[1]- 70013 Running                    sleep 300 &
[2]+ 70024 Running                    sleep 301
     70025                          | cat &
$ jobs -p
70013
70024
```

- **`+`** marks the **current job**, the one that `fg`, `bg` and `kill %` act on when you name no job. It is the job you started, stopped or moved last. **`-`** marks the **previous** job, which becomes the current one when the current job ends.
- **`Running`** is the job's state, as bash knows it. `Stopped`, `Done` and `Terminated` come below. The `&` at the end says it runs in the background.
- **`-l`** adds the PIDs, one line for each process in the pipeline: job 2 is two processes.
- **`-p`** prints one PID for each job, its first process's, the **process group leader** that a section below explains. **`-r`** lists only the running jobs, and **`-s`** only the stopped ones.

## Naming a job

A **job spec** names a job anywhere bash takes one: `kill`, `fg`, `bg`, `wait`, `jobs` and `disown` all do. It starts with `%`:

| Job spec | Names |
|---|---|
| `%1` | job number 1 |
| `%sleep` | the job whose command starts with `sleep` |
| `%?301` | the job whose command line contains `301` |
| `%%`, `%+` or `%` | the current job |
| `%-` | the previous job |

A spec that fits two jobs is an error:

```console runnable
$ kill %sleep
bash: kill: sleep: ambiguous job spec
$ kill %?301
[2]+  Terminated                 sleep 301 | cat
$ jobs
[1]+  Running                    sleep 300 &
```

Both commands start with `sleep`, so `%sleep` named neither, and `kill` sent nothing. `%?301` named job 2, and `kill` sent `TERM` to every process in it, `sleep` and `cat` together. Bash reported that it ended, and job 1 is the current job now, the only one left.

Without the `%`, `kill 1` is not job 1: it is PID 1, the machine's init, which *Signals* tried, and which is not yours to signal.

## Ctrl-Z, `fg` and `bg`

Run a command in the foreground, and press **Ctrl-Z** while it runs:

```console runnable
$ sleep 100
^Z
[2]+  Stopped                    sleep 100
$ jobs
[1]-  Running                    sleep 300 &
[2]+  Stopped                    sleep 100
```

Ctrl-Z made the terminal send the foreground job **`TSTP`**, the terminal's stop signal. Its default action stops the process, as `STOP` does, but a program can catch it, and some do: Vim and `less` catch it to put the terminal back as they found it before they stop. The shell got its prompt back, and the stopped job is the current one. A stopped job keeps its memory and its open files, and uses no processor time, until it is let go on:

- **`bg`** lets it carry on in the **background**, as if it had been started with `&`;
- **`fg`** brings it to the **foreground**, and the shell waits for it again, as if you had never stopped it.

```console runnable
$ bg
[2]+ sleep 100 &
$ jobs
[1]-  Running                    sleep 300 &
[2]+  Running                    sleep 100 &
$ fg %1
sleep 300
^C
$ echo $?
130
```

`bg`, with no job spec, took the current job, 2, and printed its command line with the `&` it has now. `fg %1` brought job 1 to the foreground and printed its command, and the terminal was its: Ctrl-C reached it, and it ended with 130, 128 and `INT`'s 2. `bg` takes several job specs at once, `bg %1 %3`.

A job spec on its own is `fg`, and a job spec with `&` is `bg`. End job 2, start three more, and move the middle one:

```console runnable
$ kill %2
[2]+  Terminated                 sleep 100
$ sleep 130 & sleep 131 & sleep 132 &
[1] 70169
[2] 70170
[3] 70171
$ jobs %%; jobs %-
[3]+  Running                    sleep 132 &
[2]-  Running                    sleep 131 &
$ %2
sleep 131
^Z
[2]+  Stopped                    sleep 131
$ %2 &
[2]+ sleep 131 &
$ jobs
[1]   Running                    sleep 130 &
[2]-  Running                    sleep 131 &
[3]+  Running                    sleep 132 &
$ kill %1 %2 %3
[1]   Terminated                 sleep 130
[2]-  Terminated                 sleep 131
[3]+  Terminated                 sleep 132
```

The table was empty after `kill %2`, so the numbers started at 1 again. `%%` is the job started last, 3, and `%-` the one before it. `%2` brought job 2 to the foreground, Ctrl-Z stopped it and made it the current job, and `%2 &` let it go on in the background.

A pipeline stops and goes on as one job, every process in it together:

```console runnable
$ sleep 110 | sleep 111
^Z
[1]+  Stopped                    sleep 110 | sleep 111
$ kill $(jobs -p %+); sleep 0.2; jobs
[1]+  Stopped                    sleep 110 | sleep 111
$ kill %1

[1]+  Stopped                    sleep 110 | sleep 111
[1]   Terminated                 sleep 110 | sleep 111
```

The first `kill` sent `TERM` to one PID, the first `sleep`'s, and nothing ended: a stopped process does not act on a signal until it runs again, so the `TERM` waits, **pending**. `kill %1`, to the job, sent `TERM` to both processes, and, since the job was stopped, bash's `kill` sent it `CONT` after it, so that it could act on it. Bash reported the job twice, stopped as the signal went and ended once it ran.

## The terminal belongs to the foreground job

Only the foreground job may read from the terminal. Run `cat`, which reads, in the background:

```console runnable
$ cat &
[1] 70267

[1]+  Stopped                    cat
$ jobs -l
[1]+ 70267 Stopped (tty input)        cat
$ kill %1

[1]+  Stopped                    cat
[1]+  Terminated                 cat
```

`cat` tried to read the terminal, and the kernel sent its job **`TTIN`**, whose default action stops it. Bash said `Stopped`, and `jobs -l` says why: **tty input**. It waits there, doing no harm, until `fg` gives it the terminal. A background job that seems to hang is often this one.

Writing to the terminal is allowed, and a background job's output lands among yours. The terminal setting **`tostop`** stops that too: with `stty tostop`, a background job that writes gets **`TTOU`**, and stops:

```console runnable
$ stty tostop
$ date &
[1] 70306

[1]+  Stopped                    date
$ jobs -l
[1]+ 70306 Stopped (tty output)       date
$ fg
date
Thu Oct 29 02:11:14 UTC 2026
$ stty -tostop
```

`fg` gave it the terminal, and its line came out. `stty -tostop` puts the setting back as it was, off.

## Process groups and sessions

Bash does not track a job's processes one by one: the kernel groups them. Each job is a **process group**, and every process group is in a **session**. Run a pipeline in the background, and look at the IDs:

```console runnable
$ sleep 400 | cat &
[1] 70345
$ ps -o pid,ppid,pgid,sid,tpgid,tty,stat,comm
    PID    PPID    PGID     SID   TPGID TT       STAT COMMAND
  69963       0   69963   69963   70355 pts/2    Ss   bash
  70344   69963   70344   69963   70355 pts/2    S    sleep
  70345   69963   70344   69963   70355 pts/2    S    cat
  70355   69963   70355   69963   70355 pts/2    R+   ps
```

- **`PGID`** is the process group's ID. Bash put the job's two processes in a group of their own, whose ID is the PID of its first process, `sleep`, the group's **leader**: the PID that `jobs -p` prints. `ps` is in a group of its own as well: every job gets one, the one in the foreground too, and so does the shell.
- **`SID`** is the session's ID. All four are in one session, the one the shell started when it began: its ID is the shell's PID, and the shell is the **session leader**, which the `s` in its `STAT` marks. A child inherits its parent's session and group, and keeps them through `exec`.
- **`TT`** is the session's **controlling terminal**: one session has at most one, and a terminal belongs to at most one session.
- **`TPGID`** is the terminal's **foreground process group**. The keys that send signals, Ctrl-C, Ctrl-Z and Ctrl-\\, send them to that group, and only that group may read the terminal. While `ps` ran it was `ps`'s own group, and the **`+`** in a `STAT` marks the processes in it.

So a session holds groups, and a group holds processes, and every member of a group is in the group's session. `fg` is bash telling the terminal that a job's group is the foreground one now, and sending it `CONT` if it was stopped. When the job ends or stops, bash takes the terminal back for its own group. The other groups are the background: your keys do not reach them, and that is why Ctrl-C ends only the job you are waiting for.

**`ps -j`** prints the IDs in a short form:

```console runnable
$ ps -j
    PID    PGID     SID TTY          TIME CMD
  69963   69963   69963 pts/2    00:00:00 bash
  70344   70344   69963 pts/2    00:00:00 sleep
  70345   70344   69963 pts/2    00:00:00 cat
  70366   70366   69963 pts/2    00:00:00 ps
$ kill %1
[1]+  Terminated                 sleep 400 | cat
```

`ps j`, the BSD spelling, adds `PPID`, `TPGID`, `STAT` and `UID`, for every process of yours that has a terminal.

## The hang-up

When a terminal goes away, a window closed or the network under an `ssh` session lost, the kernel **hangs up** the terminal, and sends **`HUP`**, the hang-up signal, to the session's leader: your shell. Bash's manual says what it does then: before it exits, it sends `HUP` on to every job in its table, running or stopped, with `CONT` to the stopped ones so that they get it. `HUP`'s default action ends a process, so everything you started in the terminal ends with it. A build that ran for an hour with `&` is gone when the ssh connection drops.

Typing `exit` is different. Bash sends its jobs no `HUP` when it ends on its own, unless the shell option **`huponexit`** is on, and then only from a login shell:

```console runnable
$ shopt huponexit checkjobs
huponexit           	off
checkjobs           	off
```

A background job that is running when you type `exit` goes on running. Stopped jobs do not: bash warns you once, and if you type `exit` again at once, it ends them. A tmux terminal, from [[editors-and-terminals]], shows it, without closing yours:

```console runnable
$ tmux new -d -s out bash
$ tmux send-keys -t out 'sleep 801 & sleep 802 & sleep 0.5; kill -STOP %2' Enter
$ sleep 1; tmux send-keys -t out exit Enter; sleep 0.5; tmux capture-pane -p -t out | grep -E '^(\[|exit|There)'
[1] 70415
[2] 70416
[2]+  Stopped                    sleep 802
exit
There are stopped jobs.
$ tmux send-keys -t out exit Enter; sleep 0.5; ps -o pid,ppid,sid,tty,stat,args -p "$(pgrep -d, -f '^sleep 80')"
    PID    PPID     SID TT       STAT COMMAND
  70415       1   70397 ?        S    sleep 801
$ pkill -u learner -x sleep
```

`tmux new -d` starts a tmux session with a terminal and a bash of its own, **detached**: nothing of it shows on yours. `send-keys` types into it, and `capture-pane -p` prints its screen, of which `grep` keeps bash's lines about jobs and `exit`. The first `exit` printed **`There are stopped jobs.`**, and bash stayed. The second ended bash, and bash ended the stopped job, `sleep 802`: it sent it `TERM`, and `CONT` so that it could act on it. `sleep 801`, which was running, is still there. Its parent is PID 1 now, which adopts every process whose parent ends, as *Zombies and orphans* shows, and its terminal is `?`: the terminal went with the session's leader. With **`checkjobs`** on, `shopt -s checkjobs`, bash warns about running jobs too, and lists them.

There are three ways to keep one command alive through a hang-up: `nohup`, `disown` and `setsid`.

## `nohup`: ignore the hang-up

**`nohup`** runs a command with `HUP` ignored. An ignored signal stays ignored across `exec`, as *Signals* showed, so the command starts with it ignored, and the hang-up does nothing to it:

```console runnable
$ nohup sleep 1
nohup: ignoring input and appending output to 'nohup.out'
$ ls; cat nohup.out
nohup.out
```

It also moved the command's input and output away from the terminal, which may not be there later, and said so:

- standard input was the terminal, so the command gets an unreadable file instead: a read fails at once, where it would stop the job;
- standard output was the terminal, so `nohup` appends it to **`nohup.out`**, in the current folder, or in your home folder when it cannot write here. `sleep` printed nothing, and `nohup.out` is empty;
- standard error was the terminal, so it goes where standard output goes.

In the background, its message comes after bash's `[1]` line:

```console runnable
$ nohup sleep 700 & sleep 0.3
[1] 70492
nohup: ignoring input and appending output to 'nohup.out'
$ grep SigIgn /proc/$!/status
SigIgn:	0000000000000001
$ kill %1
[1]+  Terminated                 nohup sleep 700
```

`SigIgn` is 1: bit 1, `HUP`, and nothing else is ignored. `nohup` runs the command in its own process, with `exec`, so `$!` is now `sleep`'s PID, and the `status` is `sleep`'s. It ignores only `HUP`: `TERM` ended it as usual. The `sleep 0.3` holds the prompt back until the message is out. Without it, the message lands after the prompt.

`nohup` keeps one command from the hang-up. For several, give it a shell to run them:

```console runnable
$ nohup sh -c 'echo one; sleep 1; echo two' & sleep 0.3
[1] 70524
nohup: ignoring input and appending output to 'nohup.out'
$ sleep 1.5; cat nohup.out
[1]+  Done                       nohup sh -c 'echo one; sleep 1; echo two'
one
two
```

`nohup a && b` would keep `a` from the hang-up and not `b`. Bash reported the job `Done` before `cat` ran: it reports a job's end after a foreground command of a list, here `sleep 1.5`, and before the next.

Send the output where you want it yourself, and `nohup` only says what it still does:

```console runnable
$ nohup sleep 1 > out.txt; echo $?
nohup: ignoring input and redirecting stderr to stdout
0
$ nohup sleep 1 > out.txt 2> err.txt < /dev/null; echo $?
0
```

With nothing left on the terminal, it says nothing. Its exit status is the command's, or its own when it cannot run the command:

```console runnable
$ nohup sh -c 'exit 3'; echo $?
nohup: ignoring input and appending output to 'nohup.out'
3
$ nohup nosuchcommand; echo $?
nohup: ignoring input and appending output to 'nohup.out'
nohup: failed to run command 'nosuchcommand': No such file or directory
127
$ rm nohup.out out.txt err.txt
```

127 is for a command that is not there, 126 for one that is there and cannot be run, and 125 for `nohup` itself failing. What `nohup` does not change: the command is still in your session, still one of bash's jobs, which `jobs` lists and `wait` waits for, and a program may set a handler for `HUP` after it starts, and undo it.

## `disown`: out of the job table

**`disown`** is a bash builtin. It changes nothing in the process. It changes bash's job table, which is where bash looks when it passes the hang-up on:

```console runnable
$ sleep 140 & sleep 141 & sleep 142 &
[1] 70606
[2] 70607
[3] 70608
$ disown %1
$ jobs
[2]-  Running                    sleep 141 &
[3]+  Running                    sleep 142 &
$ disown -h %2
$ jobs
[2]-  Running                    sleep 141 &
[3]+  Running                    sleep 142 &
$ ps -o pid,stat,args -p "$(pgrep -d, -u learner -x sleep)"
    PID STAT COMMAND
  70606 S    sleep 140
  70607 S    sleep 141
  70608 S    sleep 142
$ pkill -u learner -x sleep
[2]-  Terminated                 sleep 141
[3]+  Terminated                 sleep 142
```

- **`disown %1`** took job 1 out of the table. `jobs` no longer lists it, bash will not send it `HUP`, and bash no longer tells you when it ends: `pkill` ended all three, and bash said nothing about `sleep 140`.
- **`disown -h %2`** kept job 2 in the table and marked it: bash still lists it and reports its end, but will not send it `HUP`.
- **`ps`** shows all three as they were. Nothing about the processes changed.

`disown` with no job spec takes the current job, **`-a`** takes every job, and **`-r`** the running ones. The usual way is right after the `&`, `long-job & disown`, and it also rescues a job you started without thinking: Ctrl-Z, `bg`, `disown`. A disowned job still has the terminal as its output, though. Once the terminal is gone, its writes fail, so start it with its output in a file.

## `setsid`: a session of its own

**`setsid`**, from util-linux, runs a command in a **new session**. The command leads the new session, and a new process group in it, and the session has no terminal. With no terminal, there is nothing to hang up:

```console runnable
$ setsid sleep 900 & sleep 0.2
[1] 70676
[1]+  Done                       setsid sleep 900
$ echo $!
70676
$ ps -o pid,ppid,pgid,sid,tty,comm -p "$(pgrep -d, -u learner -x sleep)"
    PID    PPID    PGID     SID TT       COMMAND
  70678       1   70678   70678 ?        sleep
```

The job was `Done` at once, yet `sleep` runs, and its PID is not `$!`. The kernel's `setsid` call refuses a process that leads a process group, and bash makes the first process of each job its group's leader. So `setsid` **forked**, as its manual says it does then: the child made the new session, its PGID and SID are its own PID, and its terminal is `?`, and then it ran `sleep`. The parent, the job, ended at once, and `$!` is its PID, which is gone. `sleep`'s parent is PID 1, which adopted it. Two options change the fork:

- **`-f`** always forks, wherever it is run;
- **`-w`** waits for the command, and returns its exit status as its own:

```console runnable
$ pkill -u learner -x sleep
$ setsid -w sh -c 'exit 4'; echo $?
4
```

A script is different: bash turns job control on only in an interactive shell. A script's background jobs stay in the script's own process group, `fg` and `bg` do not work, and a job's process does not lead a group, so `setsid` runs the command in it, with no fork:

```console runnable
$ bash -c 'true & bg'
bash: line 1: bg: no job control
$ bash -c 'setsid sleep 901 & echo "\$! is $!"; sleep 0.2; ps -o pid,ppid,pgid,sid,tty,comm -p "$(pgrep -d, -u learner -x sleep)"'
$! is 70743
    PID    PPID    PGID     SID TT       COMMAND
  70743   70742   70743   70743 ?        sleep
$ pkill -u learner -x sleep
```

There, `$!` is `sleep`'s PID, its parent is the script's bash, and it leads a session of its own all the same. `set -m` turns job control on in a script, when one needs `fg` and `bg`. A command with no terminal still has the file descriptors it inherited, so give it files: `setsid -f long-job >> job.log 2>&1 < /dev/null`. A script already does part of this for you. When job control is off, bash gives a `&` command `/dev/null` as its default standard input (bash(1), COMMAND EXECUTION ENVIRONMENT). It does not touch standard output or standard error, so the command still writes to whatever the script had. Writing `< /dev/null` anyway costs nothing, and the line then does the same thing at a prompt, where job control is on and the command would get the terminal.

## All of them against a hang-up

Start five `sleep`s in a tmux terminal, one in each way, and close the terminal under them:

```console runnable
$ tmux new -d -s hup bash
$ tmux send-keys -t hup 'sleep 701 & nohup sleep 702 > /dev/null 2>&1 & sleep 703 & disown; sleep 704 & disown -h; setsid -f sleep 705' Enter
$ sleep 1; ps -o pid,ppid,pgid,sid,tty,stat,args -p "$(pgrep -d, -f '^sleep 70')"
    PID    PPID    PGID     SID TT       STAT COMMAND
  70786   70769   70786   70769 pts/3    S    sleep 701
  70787   70769   70787   70769 pts/3    S    sleep 702
  70788   70769   70788   70769 pts/3    S    sleep 703
  70791   70769   70791   70769 pts/3    S    sleep 704
  70795       1   70795   70795 ?        Ss   sleep 705
$ tmux kill-session -t hup
$ sleep 0.5; ps -o pid,ppid,sid,tty,stat,args -p "$(pgrep -d, -f '^sleep 70')"
    PID    PPID     SID TT       STAT COMMAND
  70787       1   70769 ?        S    sleep 702
  70788       1   70769 ?        S    sleep 703
  70791       1   70769 ?        S    sleep 704
  70795       1   70795 ?        Ss   sleep 705
$ pkill -u learner -x sleep
```

Before, four of them were jobs of the tmux bash: its children, in its session, on its terminal, each in a group of its own. `sleep 705` was in a session of its own, with no terminal. `tmux kill-session` ended the tmux session and closed its terminal, which hangs it up, as closing a window does. The kernel sent the bash `HUP`, and the bash sent it on:

- **`sleep 701`**, started with a plain `&`, got it, and ended;
- **`sleep 702`**, under `nohup`, got it, and ignored it;
- **`sleep 703`**, disowned, was not in the table, and got nothing;
- **`sleep 704`**, under `disown -h`, was in the table, marked, and got nothing;
- **`sleep 705`**, under `setsid`, was in another session, which no hang-up of this terminal reaches.

The four that were the bash's are PID 1's now, in a session whose leader is gone, with no terminal.

| Way | What it changes | What it leaves |
|---|---|---|
| `nohup CMD &` | `HUP` ignored in the command, and its output in `nohup.out` unless you redirect it | the session, the terminal, the job table |
| `CMD & disown` | bash's job table: bash sends it no `HUP` | the process, its output on the terminal |
| `setsid -f CMD` | a new session and process group, with no terminal | the file descriptors it inherited |

All three outlive the terminal, not the machine: for a program that starts at boot and comes back when it fails, [[systemd]] runs it as a service. To come back later to a program's screen, a terminal multiplexer keeps the terminal itself alive, as [[editors-and-terminals]] showed.

## The commands in this lesson

| Command | What it does |
|---|---|
| `CMD &` | run `CMD` as a background job |
| `jobs`, `jobs -l`, `jobs -p` | list the jobs; with every PID; the PIDs of their group leaders |
| Ctrl-Z | stop the foreground job, with `TSTP` |
| `fg %N`, `%N` | bring a job to the foreground, and wait for it |
| `bg %N`, `%N &` | let a stopped job carry on in the background |
| `kill %N` | signal every process of a job, and `CONT` a stopped one after `TERM` |
| `stty tostop`, `stty -tostop` | stop background jobs that write to the terminal; let them write |
| `ps -o pid,pgid,sid,tpgid,tty,stat,comm`, `ps -j` | the process group, the session, and the terminal's foreground group |
| `shopt huponexit checkjobs` | whether bash sends `HUP` to its jobs when a login shell exits; whether it warns of running jobs |
| `nohup CMD` | run `CMD` with `HUP` ignored, its output in `nohup.out` |
| `disown %N`, `disown -h %N` | take a job out of the table; keep it there, without the hang-up |
| `setsid CMD`, `setsid -f`, `setsid -w` | run `CMD` in a new session; always fork; wait, and return its status |

```quiz
id: js-current
question: "`jobs` prints `[1]-  Running  sleep 300 &` and `[2]+  Stopped  vim notes.txt`. What does `fg`, with no job spec, do?"
options:
  - text: "It brings job 2, Vim, back to the foreground: `+` marks the current job, which `fg` and `bg` take when no job is named"
    correct: true
  - "It brings job 1 back, the lowest number"
  - "Nothing: it needs a job spec"
  - "It brings both back, one after the other"
explanation: "The current job, marked `+`, is the one started, stopped or moved last, and `fg`, `bg` and `kill %` take it when you name none. `fg %1` would bring `sleep` back."
```

```quiz
id: js-ttin
question: "You run `cat &`, and bash says `[1]+  Stopped  cat` at once. Why?"
options:
  - text: "`cat` tried to read the terminal from the background, and the kernel stopped it with `TTIN`"
    correct: true
  - "Bash stops every background job until you run `bg`"
  - "`cat` had no file to read and crashed"
  - "The terminal sent `TSTP` because Ctrl-Z was pressed"
explanation: "Only the foreground job may read the terminal. `jobs -l` says `Stopped (tty input)`, and `fg` gives it the terminal to read."
```

```quiz
id: js-pgid
question: "`ps -o pid,pgid,sid,comm` shows `4120 4120 3900 sleep` and `4121 4120 3900 wc`. What do you know?"
options:
  - text: "They are one job, most likely the pipeline `sleep … | wc`, led by `sleep`, in the session that 3900 leads"
    correct: true
  - "`wc` is `sleep`'s child"
  - "They are two jobs that share a terminal"
  - "4120 is the session's leader"
explanation: "The same PGID is the same process group, which is what a job is, and its ID is its leader's PID. The SID, 3900, is the session's, usually the shell's PID. PGID says nothing about who is whose parent."
```

```quiz
id: js-hangup
question: "Which of these is still running after your ssh connection drops?"
options:
  - text: "`nohup make > build.log 2>&1 &`"
    correct: true
  - "`make &`"
  - "`make > build.log 2>&1 &`"
  - "`make`, stopped with Ctrl-Z"
explanation: "When the connection drops, the terminal hangs up and the shell sends `HUP` to every job, running or stopped. Only the one under `nohup` ignores it. A redirection moves the output, not the signal."
```

```quiz
id: js-exit
question: "A job runs in the background, and you type `exit`. Bash exits. What happens to the job?"
options:
  - text: "It carries on, adopted by PID 1: bash sends its jobs `HUP` on exit only with `huponexit` on, from a login shell"
    correct: true
  - "Bash sends it `HUP`, and it ends"
  - "It stops, and waits for a terminal"
  - "Bash refuses to exit while it runs"
explanation: "`exit` is not a hang-up. Bash ends stopped jobs when you exit twice, but leaves running ones alone, unless `huponexit` is on. A closed window or a dropped connection is a hang-up, and ends them."
```

```mistakes
- **A long job started with `&` over ssh.** It ends when the connection drops. Start it with `nohup` or `setsid`, or in tmux.
- **`nohup a && b`.** Only `a` ignores the hang-up. Give `nohup` a shell: `nohup sh -c 'a && b'`.
- **`nohup` with no redirection.** The output piles up in `nohup.out`, or in `~/nohup.out` when the folder is not writable. Redirect it to a file you choose.
- **`$!` after `setsid CMD &` at the prompt.** It is the PID of `setsid`, which forked and ended. Find the command with `pgrep`, or start it from a script, where `setsid` does not fork.
- **A background job that seems to hang.** It may be stopped, waiting for the terminal: `jobs -l` says `Stopped (tty input)`. Bring it back with `fg`, or give it its input from a file.
- **`exit` twice with jobs stopped.** The second ends them. Look at `jobs` first, and `fg` what you still want.
- **`fg` with no job spec.** It takes the current job, `+`, which may not be the one you mean. Name it: `fg %2`.
- **`disown`, with the output still on the terminal.** Once the terminal is gone, every write fails. Redirect the output when you start the job.
- **`bg` in a script.** Scripts have no job control, and bash says `no job control`. Send `CONT` with `kill`, or turn job control on with `set -m`.
```

```task
id: js-nohup
title: Keep it running after you go
goal: |
  `~/lab/processes/jobs-and-sessions/collect.sh` prints a reading every second, for an hour. Start it in the background with `nohup`, so that the hang-up of your terminal cannot end it, with its output and its errors appended to `collect.log` in the same folder, and leave it running. `collect.log` already has a line from an earlier run: keep it.
setup: |
  mkdir -p /home/learner/lab/processes/jobs-and-sessions
  cd /home/learner/lab/processes/jobs-and-sessions
  pkill -u learner -x collect.sh; rm -f nohup.out
  printf 'readings from an earlier run\n' > collect.log
  printf '%s\n' '#!/bin/bash' '# collect.sh: a reading every second, for an hour' 'for n in $(seq 3600); do echo "reading $n"; sleep 1; done' > collect.sh
  chmod 755 collect.sh
hints:
  - '`nohup ./collect.sh &` would append the readings to `nohup.out`. Redirect the output yourself, and `nohup` leaves it where you put it.'
  - '`>>` appends, where `>` empties the file first, and `2>&1` sends the errors after the output.'
checks:
  - name: one collect.sh is running, with HUP ignored
    run: |
      p=$(pgrep -u learner -x collect.sh)
      [ "$(echo "$p" | grep -c .)" = 1 ] || { echo "collect.sh running: $(echo $p)"; exit; }
      m=$(awk '$1 == "SigIgn:" { print $2 }' /proc/"$p"/status)
      [ $((0x$m & 1)) = 1 ] && echo "collect.sh ignores HUP" || echo "SigIgn is $m: HUP is not ignored"
    expect: collect.sh ignores HUP
  - name: its readings are appended to collect.log
    run: |
      cd /home/learner/lab/processes/jobs-and-sessions
      a=$(grep -c '^reading' collect.log); sleep 2; b=$(grep -c '^reading' collect.log)
      head -n 1 collect.log
      [ "$b" -gt "$a" ] && echo "collect.log grows" || echo "collect.log has $a readings, and $b two seconds later"
    expect: |
      readings from an earlier run
      collect.log grows
solution: |
  cd ~/lab/processes/jobs-and-sessions
  nohup ./collect.sh >> collect.log 2>&1 &
  sleep 1.5; cat collect.log
```

```task
id: js-runlater
title: A command in a session of its own
goal: |
  Write `~/lab/processes/jobs-and-sessions/runlater.sh`, a Bash script that starts the command it is given, with its arguments as they were given, in a new session of its own, so that no terminal's hang-up can reach it, and returns at once without waiting for it. The command's output and errors are appended to `runlater.log` in `~/lab/processes/jobs-and-sessions`, wherever `runlater.sh` is run from, and its standard input is `/dev/null`. `runlater.sh` prints the command's PID, and nothing else.
setup: |
  mkdir -p /home/learner/lab/processes/jobs-and-sessions
  cd /home/learner/lab/processes/jobs-and-sessions
  rm -f runlater.sh
  printf 'an earlier line\n' > runlater.log
hints:
  - 'In a script, job control is off: a job started with `&` does not lead a process group, so `setsid` runs the command in that same process, and `$!` is the command''s PID.'
  - '`setsid "$@" >> "$log" 2>&1 < /dev/null &`, then `echo "$!"`. `"$@"` passes every argument as it was.'
  - 'The script may be run from any folder: give the log its full path.'
checks:
  - name: it prints the PID of the command, which leads a session of its own
    run: |
      cd /home/learner
      o=$(mktemp)
      : | timeout 5 lab/processes/jobs-and-sessions/runlater.sh sleep 41 > "$o" 2>&1; s=$?
      p=$(cat "$o"); rm -f "$o"
      case $p in ''|*[!0-9]*) echo "it printed '$p', status $s"; exit ;; esac
      for i in $(seq 30); do [ "$(ps -o comm= -p "$p")" = sleep ] && break; sleep 0.1; done
      c=$(ps -o comm= -p "$p"); [ "$c" = sleep ] || { echo "PID $p is ${c:-no process}"; exit; }
      set -- $(ps -o sid=,tty= -p "$p"); i=$(readlink /proc/"$p"/fd/0)
      kill "$p"
      if [ "$1" != "$p" ] || [ "$2" != "?" ]; then echo "sleep $p is in session $1, on terminal $2"
      elif [ "$i" != /dev/null ]; then echo "its standard input is $i"
      else echo "sleep $p leads a session of its own"; fi
    match: 'sleep [0-9]+ leads a session of its own'
  - name: it keeps the arguments, and appends to runlater.log
    run: |
      L=/home/learner/lab/processes/jobs-and-sessions/runlater.log
      n=$(cat "$L" 2>/dev/null | wc -l)
      cd /tmp && timeout 5 /home/learner/lab/processes/jobs-and-sessions/runlater.sh printf '[%s]\n' 'two words' '*' > /dev/null 2>&1
      for i in $(seq 30); do [ "$(cat "$L" 2>/dev/null | wc -l)" -ge $((n + 2)) ] && break; sleep 0.1; done
      head -n 1 "$L"; tail -n +$((n + 1)) "$L" | head -n 4
    expect: |
      an earlier line
      [two words]
      [*]
solution: |
  cat > ~/lab/processes/jobs-and-sessions/runlater.sh <<'EOF'
  #!/bin/bash
  # runlater.sh COMMAND [ARG]...: runs COMMAND in a session of its own, and prints its PID
  log=/home/learner/lab/processes/jobs-and-sessions/runlater.log
  setsid "$@" >> "$log" 2>&1 < /dev/null &
  echo "$!"
  EOF
  chmod +x ~/lab/processes/jobs-and-sessions/runlater.sh
  ~/lab/processes/jobs-and-sessions/runlater.sh sleep 5
```

```task
id: js-resume
title: A job left stopped
goal: |
  `~/lab/processes/jobs-and-sessions/job.sh` runs the pipeline `./count.sh | ./save.sh`, which keeps a running count in `count.txt`. It was started in a session of its own, and someone stopped the whole job, as Ctrl-Z would: every process of it is in state `T`, and `count.txt` says 0 and does not move. It is not one of your shell's jobs, so `fg` and `bg` cannot reach it. Make every process of the job carry on, without starting it again.
setup: |
  mkdir -p /home/learner/lab/processes/jobs-and-sessions
  cd /home/learner/lab/processes/jobs-and-sessions
  for g in $(pgrep -u learner -x job.sh); do pkill -KILL -g "$g"; done
  pkill -KILL -u learner -x count.sh; pkill -KILL -u learner -x save.sh
  rm -f count.txt started.log
  printf '%s\n' '#!/bin/bash' '# job.sh: a pipeline that counts into count.txt' 'echo started >> started.log' './count.sh | ./save.sh' > job.sh
  printf '%s\n' '#!/bin/bash' '# count.sh: counts, five a second' 'n=0' 'while :; do n=$((n + 1)); echo "$n"; sleep 0.2; done' > count.sh
  printf '%s\n' '#!/bin/bash' '# save.sh: keeps the last number it reads in count.txt' 'while read -r n; do echo "$n" > count.txt; done' > save.sh
  chmod 755 job.sh count.sh save.sh
  setsid -f ./job.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ -s count.txt ] && break; sleep 0.1; done
  g=$(pgrep -u learner -x job.sh)
  pkill -STOP -g "$g"
  for i in $(seq 50); do [ -z "$(ps -o stat= -p "$(pgrep -d, -g "$g")" | grep -v '^T')" ] && break; sleep 0.1; done
  echo 0 > count.txt
hints:
  - '`ps -o pid,pgid,sid,stat,comm -s "$(pgrep -x job.sh)"` lists the job. `job.sh` was started with `setsid`, so it leads a session and a process group of its own, and its PID is the ID of both.'
  - '`bg` would send `CONT` to the job''s whole process group. `kill -CONT -- -PGID` does the same for any group, and so does `pkill -CONT -g PGID`.'
  - 'One process left stopped holds up the others: `count.sh` waits for its `sleep`, and `save.sh` reads what `count.sh` writes.'
checks:
  - name: no process of the job is stopped
    run: |
      cd /home/learner/lab/processes/jobs-and-sessions
      j=$(pgrep -u learner -x job.sh)
      [ "$(echo "$j" | grep -c .)" = 1 ] || { echo "job.sh running: $(echo $j)"; exit; }
      n=$(grep -c '^started' started.log)
      [ "$n" = 1 ] || { echo "started.log shows $n starts: the job was started again"; exit; }
      s=$(ps -o stat=,comm= -p "$(pgrep -d, -g "$j")" | awk '$1 ~ /^T/ { print $2 }' | sort -u | paste -sd' ')
      [ -z "$s" ] && echo "no process of the job is stopped" || echo "still stopped: $s"
    expect: no process of the job is stopped
  - name: the count is moving
    run: |
      cd /home/learner/lab/processes/jobs-and-sessions
      r() { for i in 1 2 3 4 5; do v=$(cat count.txt 2>/dev/null); [ -n "$v" ] && break; sleep 0.05; done; echo "$v"; }
      a=$(r); sleep 1; b=$(r)
      [ "$b" -gt "$a" ] 2>/dev/null && echo "the count is moving" || echo "count.txt says $a, and $b a second later"
    expect: the count is moving
solution: |
  cd ~/lab/processes/jobs-and-sessions
  ps -o pid,pgid,sid,stat,comm -s "$(pgrep -x job.sh)"
  kill -CONT -- -"$(pgrep -x job.sh)"
  sleep 1; cat count.txt
```
