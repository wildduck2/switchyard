---
id: threads
title: "Threads"
summary: "Several lines of execution in one process: what they share and what each has of its own, how the kernel sees them as tasks, how to list them with ps and /proc and find a busy one with top, what a signal does to them, and why sharing memory needs a lock."
minutes: 35
objectives:
  - Say what threads in a process share, and what each one has of its own
  - List a process's threads with `ps -L`, `ps -T` and `/proc/PID/task`, and read `NLWP`, `LWP`, `Tgid` and `Pid`
  - Find the busy thread in a process with `top -H` and `ps -L`
  - Read each thread's stack with `gstack`, and find thread stacks in `pmap`
  - Show a lost update when threads share a counter, and fix it with a mutex
sources:
  - title: "pthreads(7)"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
  - title: "clone(2)"
    url: https://man7.org/linux/man-pages/man2/clone.2.html
  - title: "gettid(2)"
    url: https://man7.org/linux/man-pages/man2/gettid.2.html
  - title: "ps(1)"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
  - title: "proc_pid_task(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_task.5.html
resources:
  - title: "The Linux Programming Interface: threads"
    url: https://man7.org/tlpi/
    kind: book
    note: "Chapters 29 to 33 are the standard account of POSIX threads on Linux."
---

## One process, several threads

A **thread** is one line of execution. Each process starts with one. It can start more, and they all run in the same address space, at the same time if there are CPUs for them. So a thread can use another thread's data with no pipe or socket at all: it is the same memory. That is the attraction, and the risk.

This program starts three threads. Each prints its IDs and two addresses, the first of a global variable and the second of a variable of its own:

```sh runnable
mkdir -p ~/lab/inside/threads; cd ~/lab/inside/threads
cat > team.c <<'C'
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/syscall.h>
int shared = 0;
void *work(void *arg) {
  int mine = *(int *)arg;
  printf("thread %d: pid %d tid %ld, shared at %p, mine at %p\n", mine, getpid(), (long)syscall(SYS_gettid), (void *)&shared, (void *)&mine);
  fflush(stdout);
  sleep(600);
  return NULL;
}
int main(void) {
  pthread_t t[3];
  int n[3] = {1, 2, 3};
  printf("main:     pid %d tid %ld\n", getpid(), (long)syscall(SYS_gettid));
  fflush(stdout);
  for (int i = 0; i < 3; i++) pthread_create(&t[i], NULL, work, &n[i]);
  for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
  return 0;
}
C
gcc -O0 -pthread -o team team.c
setsid -f ./team > team.out 2>&1 < /dev/null
```

Read what it printed:

```console runnable
$ pid=$(pgrep -x team); cat team.out
main:     pid 12659 tid 12659
thread 1: pid 12659 tid 12660, shared at 0xaaaac8df0014, mine at 0xffffa80de8c4
thread 2: pid 12659 tid 12661, shared at 0xaaaac8df0014, mine at 0xffffa78ce8c4
thread 3: pid 12659 tid 12663, shared at 0xaaaac8df0014, mine at 0xffffa70be8c4
```

- **`pid`**: the same in all four. They are one process.
- **`tid`**: the **thread ID**, different in each. The main thread's `tid` equals the `pid`.
- **`shared`**: the same address in all, because it is the same variable.
- **`mine`**: different in each, because each thread has its own stack.

So here is what threads share, and what they do not:

| Shared by all threads | Each thread's own |
|---|---|
| the address space: code, heap, globals | its stack |
| open file descriptors | its thread ID |
| current directory, user and group IDs | its registers and the place it has reached |
| signal handlers | which signals it blocks |
| the process's PID | `errno` and its scheduling state |

## How ps shows them

Ordinary `ps` shows one line per process. **`NLWP`**, the number of **light-weight processes**, is the kernel's old name for threads, and it says how many there are. **`-L`** gives one line per thread:

```console runnable
$ ps -o pid,nlwp,comm -p $pid
    PID NLWP COMMAND
  12659    4 team

$ ps -L -o pid,lwp,nlwp,stat,comm -p $pid
    PID     LWP NLWP STAT COMMAND
  12659   12659    4 Ssl  team
  12659   12660    4 Ssl  team
  12659   12661    4 Ssl  team
  12659   12663    4 Ssl  team

$ ps -T -p $pid
    PID    SPID TTY          TIME CMD
  12659   12659 ?        00:00:00 team
  12659   12660 ?        00:00:00 team
  12659   12661 ?        00:00:00 team
  12659   12663 ?        00:00:00 team
```

- **`LWP`** and **`SPID`** are the same thing, and it is what the program called `tid`.
- **`l`** in `STAT` says the process has several threads. The `S` is sleeping, and the lowercase `s` is a session leader.

## How the kernel sees them

To the scheduler, there is no real difference between a process and a thread. Each is a **task**, and threads are tasks that share an address space. `clone`, the system call you saw in the `strace` lesson, takes flags saying what to share, and `pthread_create` asks for almost everything. **`/proc/PID/task`** has a folder per thread:

```console runnable
$ ls /proc/$pid/task
12659  12660  12661  12663

$ grep -E "^(Tgid|Pid|Threads)" /proc/$pid/status
Tgid:	12659
Pid:	12659
Threads:	4

$ tid=$(ls /proc/$pid/task | sed -n 2p); grep -E "^(Tgid|Pid)" /proc/$pid/task/$tid/status
Tgid:	12659
Pid:	12660
```

The names here mislead, because they are the kernel's. Its **`Pid`** is what you would call a thread ID, and its **`Tgid`**, the **thread group ID**, is what you would call the PID. `getpid` returns the `Tgid`, which is how a thread with its own kernel ID still appears to be in one process.

The threads see the same files, since a descriptor table is shared. Both of these read the same descriptor:

```console runnable
$ readlink /proc/$pid/fd/1 /proc/$pid/task/$tid/fd/1
/home/learner/lab/inside/threads/team.out
/home/learner/lab/inside/threads/team.out
```

```quiz
id: th-tgid
question: "In `/proc/8164/task/8164/status`, you read `Tgid: 8162` and `Pid: 8164`. What is 8162?"
options:
  - text: "The process's PID, which `ps` shows and `getpid` returns; 8164 is one thread in it"
    correct: true
  - "The parent process of 8164"
  - "An older thread that 8164 replaced"
explain: "The kernel's `Pid` is a thread's own ID, and its `Tgid` is the group the thread belongs to, which is the process. The parent is `PPid`, on another line."
```

## Finding the busy thread

A process using 100% of a CPU may be one busy thread out of many, and **`top -H`** shows threads as separate lines. (`-b -n 1` runs it once and prints, which is good for a script.) Each line carries a thread's own `%CPU`:

```console runnable
$ top -H -b -n 1 -p $pid | tail -n 6 | cut -c1-80

    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
  12659 learner   20   0   27672   1372   1260 S   0.0   0.1   0:00.00 team
  12660 learner   20   0   27672   1372   1260 S   0.0   0.1   0:00.00 team
  12661 learner   20   0   27672   1372   1260 S   0.0   0.1   0:00.00 team
  12663 learner   20   0   27672   1372   1260 S   0.0   0.1   0:00.00 team
```

The `PID` column here holds the thread IDs, despite its heading. `VIRT` and `RES` are the same in every line, since they share one address space. The usual next step is to take the busy thread's ID to `gstack`, below, to see what it is doing.

## Stacks

Each thread needs a stack, and they show up in the memory map. **`pmap`** shows three of 8 MiB, each with a 64 KiB guard below it that has no permissions, so that overrunning a stack crashes instead of writing over the next one:

```console runnable
$ pmap $pid | grep -E "anon|stack" | head -n 7
0000aaaae8f50000    704K rw---   [ anon ]
0000ffffa68b0000     64K -----   [ anon ]
0000ffffa68c0000   8192K rw---   [ anon ]
0000ffffa70c0000     64K -----   [ anon ]
0000ffffa70d0000   8192K rw---   [ anon ]
0000ffffa78d0000     64K -----   [ anon ]
0000ffffa78e0000   8192K rw---   [ anon ]
```

8192 is what `ulimit -s` says. Like all address space, it costs little until it is touched, which is why `VIRT` can be large on a process with many threads. That is the same `VSZ` against `RSS` difference as in *The memory of a process*.

**`gstack`** prints every thread's stack, by attaching for a moment with `gdb`. It answers "what is this process doing?", and you read each stack from the bottom up. Frame 5, `work`, called `sleep`, and it is in there now:

```console runnable
$ gstack $pid 2>/dev/null | head -n 9 | cut -c1-90
Thread 4 (Thread 0xffffa80df1a0 (LWP 12660) "team"):
#0  0x0000ffffa8175ae8 in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#1  0x0000ffffa8168440 in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#2  0x0000ffffa81a56fc [PAC] in clock_nanosleep () from /usr/lib/aarch64-linux-gnu/libc.so
#3  0x0000ffffa81b0480 [PAC] in nanosleep () from /usr/lib/aarch64-linux-gnu/libc.so.6
#4  0x0000ffffa81c0c90 [PAC] in sleep () from /usr/lib/aarch64-linux-gnu/libc.so.6
#5  0x0000aaaac8dd0af4 [PAC] in work ()
#6  0x0000ffffa816c248 in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
#7  0x0000ffffa81d6b9c [PAC] in ?? () from /usr/lib/aarch64-linux-gnu/libc.so.6
```

The `LWP` is the same number as in `ps -L`. `[PAC]` is an ARM processor's check on a return address, and has nothing to do with this.

## A signal and a process

A signal is sent to a process, and any one thread that does not block it takes it. And the fatal ones end all of them, so even sending one to one thread's ID does not spare the others:

```console runnable
$ kill -TERM $tid; sleep 0.2; pgrep -x team | wc -l
0
```

Every thread has gone. This is why a thread cannot be killed from outside. A crash is the same: a segmentation fault in one thread ends the whole process. That is the main trade against separate processes, where one failing leaves the others running.

## The cost of sharing

Sharing memory has a catch, and this program shows it. Four threads each add 1 to a counter a million times, so the answer should be 4000000. With any argument, it locks a **mutex** around each addition:

```sh runnable
cd ~/lab/inside/threads
cat > race.c <<'C'
#include <pthread.h>
#include <stdio.h>
long total = 0;
pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
int locking;
void *add(void *a) {
  for (int i = 0; i < 1000000; i++) {
    if (locking) pthread_mutex_lock(&lock);
    total++;
    if (locking) pthread_mutex_unlock(&lock);
  }
  return NULL;
}
int main(int argc, char **argv) {
  pthread_t t[4];
  locking = argc > 1;
  for (int i = 0; i < 4; i++) pthread_create(&t[i], NULL, add, NULL);
  for (int i = 0; i < 4; i++) pthread_join(t[i], NULL);
  printf("total %ld, expected 4000000\n", total);
  return 0;
}
C
gcc -O0 -pthread -o race race.c
```

```console runnable
$ ./race; ./race; ./race lock
total 1520548, expected 4000000
total 1681943, expected 4000000
total 4000000, expected 4000000
```

Without the lock it loses more than half, and differently each run. `total++` is three steps: read the value, add one, write it back. Two threads can read the same value, add one, and write the same answer, so one addition vanishes. This is a **data race**, and it is the classic thread bug: wrong sometimes, by a varying amount, and it may hide on a machine with one CPU.

With a mutex only one thread at a time can be between `lock` and `unlock`, and the answer is right. It costs time, and if two threads each hold a lock the other wants, both wait forever, which is a **deadlock**. `gstack` finds that one easily, since it shows both threads stuck in a lock call.

Threads are implemented here by **NPTL**, the C library's threads, and `nproc` says how many CPUs they can use at once:

```console runnable
$ getconf GNU_LIBPTHREAD_VERSION; nproc
NPTL 2.43
4
```

```quiz
id: th-race
question: "Four threads each run `total++` a million times with no lock, and the total is below 4000000. Why?"
options:
  - text: "The add is a read, an add and a write, and two threads can overwrite each other's result"
    correct: true
  - "The kernel limits how often a thread can write to memory"
  - "Each thread has its own copy of `total`"
explain: "They share one `total`, which is the point of threads. Between one thread's read and write, another can write, and that update is lost. A mutex makes the three steps happen one thread at a time."
```

```quiz
id: th-crash
question: "A thread in a server of 200 threads dereferences a bad pointer. What ends?"
options:
  - text: "The whole process, with all 200 threads"
    correct: true
  - "Only that thread, and the others carry on"
  - "Only that thread and the one that started it"
explain: "A segmentation fault's default action is to end the process, not the thread. That is the risk that comes with sharing an address space, and a reason some servers run several processes instead."
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `ps -o nlwp -p PID` | how many threads a process has |
| `ps -L -p PID`, `ps -T -p PID` | one line per thread |
| `ls /proc/PID/task` | a folder per thread |
| `grep Threads /proc/PID/status` | the thread count |
| `top -H -b -n 1 -p PID` | each thread's CPU |
| `pmap PID` | the thread stacks and their guards |
| `gstack PID` | each thread's stack |
| `getconf GNU_LIBPTHREAD_VERSION` | the thread library |

```mistakes
- **Reading `ps`'s `%CPU` for one busy thread.** A 400% process could be four busy threads or something odd; `top -H` shows which. One thread at 100% on a four CPU machine is a bottleneck that the machine's total hides.
- **Killing a thread by its ID.** A signal to any thread ID goes to the process, and a fatal one ends all of it.
- **Reading `VIRT` on a threaded program as memory use.** Each thread adds 8 MiB of address space and almost no real memory.
- **"It passes on my machine."** A data race depends on timing and CPU count. Running it once proves nothing.
- **Reading the kernel's `Pid` as a process ID.** In `/proc/PID/task`, it is the thread's. The process's is `Tgid`.
- **Setting a huge stack limit before starting many threads.** Each thread takes that much address space, and a 32-bit or tightly limited program can run out.
```

## Practice

```task
id: th-count
title: How many threads?
goal: |
  A program called `pool` is running. Write the number of threads it has to `~/lab/inside/threads/count.txt`, as a bare number.
setup: |
  mkdir -p /home/learner/lab/inside/threads
  cd /home/learner/lab/inside/threads
  rm -f count.txt
  pkill -u learner -x pool
  printf '%s\n' '#include <pthread.h>' '#include <unistd.h>' 'void *w(void *a) { pause(); return a; }' 'int main(void) { pthread_t t; for (int i = 1; i < 7; i++) pthread_create(&t, NULL, w, NULL); pause(); return 0; }' > pool.c
  gcc -pthread -o pool pool.c
  setsid -f ./pool < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ "$(ps -o nlwp= -C pool 2>/dev/null | tr -d ' ')" = "7" ] && break; sleep 0.1; done
hints:
  - '`ps -o nlwp= -C pool` prints the number and no heading.'
  - '`/proc/PID/status` has a `Threads:` line, too.'
checks:
  - name: count.txt holds the thread count
    run: |
      tr -d ' ' < /home/learner/lab/inside/threads/count.txt 2>&1
    expect: "7"
solution: |
  cd ~/lab/inside/threads
  ps -L -C pool
  ps -o nlwp= -C pool | tr -d ' ' > count.txt
  cat count.txt
```

```task
id: th-busy
title: Which thread is busy?
goal: |
  A program called `spinner` has six threads, and one of them is using a whole CPU. Write that thread's ID to `~/lab/inside/threads/busy.txt`, as a bare number.
setup: |
  mkdir -p /home/learner/lab/inside/threads
  cd /home/learner/lab/inside/threads
  rm -f busy.txt
  pkill -u learner -x spinner
  printf '%s\n' '#include <pthread.h>' '#include <unistd.h>' 'void *idle(void *a) { pause(); return a; }' 'void *busy(void *a) { for (;;) ; return a; }' 'int main(void) { pthread_t t; alarm(1800); for (int i = 0; i < 3; i++) pthread_create(&t, NULL, idle, NULL); pthread_create(&t, NULL, busy, NULL); pthread_create(&t, NULL, idle, NULL); pause(); return 0; }' > spinner.c
  gcc -O0 -pthread -o spinner spinner.c
  setsid -f ./spinner < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ "$(ps -o nlwp= -C spinner 2>/dev/null | tr -d ' ')" = "6" ] && break; sleep 0.1; done
hints:
  - '`top -H -b -n 1 -p PID` lists the threads, with the busy one first. `top` is sorted by CPU.'
  - '`ps -L -o lwp,pcpu -C spinner` gives the same numbers in columns.'
checks:
  - name: busy.txt names the thread using the CPU
    run: |
      g=$(tr -d ' \n' < /home/learner/lab/inside/threads/busy.txt 2>/dev/null)
      w=$(ps -L -o lwp=,pcpu= -C spinner | sort -k2 -n | tail -n 1 | awk '{ print $1 }')
      if [ -n "$w" ] && [ "$g" = "$w" ]; then echo right; else echo "busy.txt says ${g:-nothing}"; fi
    expect: right
solution: |
  cd ~/lab/inside/threads
  ps -L -o lwp,pcpu -C spinner
  ps -L -o lwp=,pcpu= -C spinner | sort -k2 -n | tail -n 1 | awk '{ print $1 }' > busy.txt
  cat busy.txt
```
