---
id: the-process-model
title: The process model
summary: A running program is a process with its own address space and a place in a tree, and the kernel hands you both through system calls and the /proc filesystem.
minutes: 14
objectives:
  - Describe a process as a program plus its private address space
  - Read a process's own ids with getpid and getppid
  - Read a process's details from /proc/self
sources:
  - title: "proc(5) manual page"
    url: https://man7.org/linux/man-pages/man5/proc.5.html
  - title: "getpid(2) manual page"
    url: https://man7.org/linux/man-pages/man2/getpid.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "proc_pid_status(5): the fields of /proc/[pid]/status"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
    kind: reference
    note: The full list of the lines this lesson reads out of /proc/self/status.
---

Every lesson so far has run inside one program and never looked past its own edges. This
module steps outside. When you run `./prog`, the kernel wraps your executable in a
*process*, a running instance of the program with its own memory, its own open files and an
identity the kernel tracks. The same executable run twice is two processes that share
nothing. This first systems module is about creating, running and waiting on processes, and
it opens with the thing itself. It is also the first module where you may call the *POSIX*
system interface, functions like `getpid` from `<unistd.h>` that the operating system
provides, outside the C standard library.

## A process is a program plus an address space

The program on disk is inert bytes. The process is that program loaded and running, and the
part of it you most need a model of is its *address space*, the private range of memory
addresses the process can use. You met its regions in the memory module, such as the stack
and the heap. What is new here is that the whole thing belongs to one process and no other.
Two processes can both use the address `0x1000`, and those are two different bytes in two
different physical places, because the kernel keeps them apart. That isolation is why one
program crashing does not take down the others, and why the next lesson's `fork` has to give
the child a copy of the address space instead of sharing it.

```text
   process A                        process B  (same program, separate run)
  +-------------------+            +-------------------+
  |  stack            |            |  stack            |
  |  heap             |            |  heap             |
  |  static data      |            |  static data      |
  |  program code     |            |  program code     |
  +-------------------+            +-------------------+
   address 0x1000 here  --/ /--     address 0x1000 here
   are different bytes; the kernel keeps the two spaces apart
```

## Who am I: getpid and getppid

The kernel gives every process a number, its *PID* or process ID, and records which process
started it, its *PPID* or parent process ID. Processes form a tree. Your shell started `prog`,
so the shell is `prog`'s parent. You read these two numbers with `getpid` and `getppid`,
declared in `<unistd.h>`. They return a `pid_t`, the integer type the POSIX headers use for a
process ID. This `main.c` prints both, and the run below starts it twice from one shell, whose
own PID is 43533:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    printf("pid=%d ppid=%d\n", getpid(), getppid());
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
pid=43540 ppid=43533
$ ./prog
pid=43541 ppid=43533
```

Your numbers will differ. A PID is assigned when the process starts, and the kernel hands
out the next free number, wrapping around only after a long time, so two runs almost never
print the same one. That is the first rule of this whole module. A PID is not a value you can
predict or check against. The parent ID, `43533`, is the shell that ran `prog`, and the PID
changed between the two runs while the PPID stayed the shell's, because the same shell
started each one.

## The process, seen from /proc

Linux exposes every process as a directory of files under `/proc`. Reading those files is how
tools like `ps` and `top` work, and you can do the same. The special name `/proc/self` always
refers to the process doing the reading, so a program can inspect itself without knowing its
own PID. The file `/proc/self/status` is plain text, one `field:\tvalue` per line, and this
`main.c` prints four of its lines:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    FILE *f = fopen("/proc/self/status", "r");
    if (!f) { perror("open"); return 1; }
    char line[256];
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "Name:", 5) ||
            !strncmp(line, "Pid:", 4)  ||
            !strncmp(line, "PPid:", 5) ||
            !strncmp(line, "VmRSS:", 6))
            fputs(line, stdout);
    }
    fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
Name:	prog
Pid:	43548
PPid:	43533
VmRSS:	    1024 kB
```

`Name` is the executable's name, `prog`, because that is what you compiled to. `Pid` and
`PPid` are the same two numbers `getpid` and `getppid` return, read a different way. `VmRSS`
is the *resident set size*, the physical memory the process is using right now, which varies
from machine to machine. Nothing here was given to your program as an argument. It is the
kernel's own record, published as a file you can `fopen` like any other.

```quiz
id: pid-unpredictable
question: Why must a test never check a process for a specific PID like 43548?
options:
  - text: A PID is assigned at start time and differs every run, so no fixed value is correct.
    correct: true
    why: PIDs are handed out by the kernel as processes start, so the same program prints a different one each run.
  - text: PIDs are always even, so odd values are invalid.
    why: PIDs have no parity rule. They are unpredictable.
  - text: getpid can fail and return a random number.
    why: "`getpid` always succeeds. The value is real, but not predictable."
  - text: The PID is secret and cannot be read from C.
    why: It is readable with getpid and from /proc. The point is that its value is not fixed.
explain: PIDs are assigned at start and not reused soon, so they vary between runs. Tests check what must hold, never a particular PID.
```

```quiz
id: proc-self
question: A program reads `/proc/self/status`. Whose status does it get?
options:
  - text: Its own, because /proc/self always names the process doing the reading.
    correct: true
    why: "`/proc/self` is a per-process view that resolves to the reader's own PID directory."
  - text: The init process (PID 1), the root of the tree.
    why: That would be `/proc/1`, and `self` is the caller.
  - text: Its parent's, the process that started it.
    why: The parent is a different PID, and `self` is the reader itself.
  - text: A random process chosen by the kernel.
    why: "`self` is always the caller, never random."
explain: "`/proc/self` resolves to the reading process's own `/proc/[pid]` directory, so a program can inspect itself without knowing its PID."
```

## Read your own name from /proc

```task
id: read-comm
title: Print your process name from /proc
goal: |
  In `~/lab/processes/comm`, write `main.c` that opens `/proc/self/comm` and prints
  its contents. That file holds the process's name followed by a newline. Since the
  grader builds your program as `prog`, the output is exactly:

  ```
  prog
  ```
hints:
  - "`fopen(\"/proc/self/comm\", \"r\")`, then read a line with `fgets`."
  - "Print the line as it is with `fputs`, because the file already ends it with a newline."
folder: /home/learner/lab/processes/comm
setup: |
  mkdir -p /home/learner/lab/processes/comm
  cd /home/learner/lab/processes/comm
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: open /proc/self/comm and print its contents */
      return 0;
  }
  C
checks:
  - name: it prints the process name
    run: cy-run /home/learner/lab/processes/comm
    expect: prog
solution: |
  cd /home/learner/lab/processes/comm
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      FILE *f = fopen("/proc/self/comm", "r");
      if (!f) { perror("open"); return 1; }
      char name[64];
      if (fgets(name, sizeof name, f)) fputs(name, stdout);
      fclose(f);
      return 0;
  }
  C
  cy-build .
```

````mistakes
`/proc` entries look like files, but a few do not behave like ordinary ones. A process that
has exited but not yet been collected by its parent still has a `/proc/[pid]` directory, and
its `status` reports a telling state. `zombie.c` starts a child with `fork`, which the next
lesson covers, lets it exit, and never collects it:

```c
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid == 0) _exit(0);               /* the child ends at once */
    sleep(1);                             /* give it time to exit, but never wait for it */
    char path[64], line[256];
    snprintf(path, sizeof path, "/proc/%d/status", (int)pid);
    FILE *f = fopen(path, "r");
    if (!f) { perror("open"); return 1; }
    while (fgets(line, sizeof line, f))
        if (!strncmp(line, "State:", 6))
            printf("child %d is in state %c\n", (int)pid, line[7]);
    fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra zombie.c -o zombie
$ ./zombie
child 43624 is in state Z
```

The `State:` line reads `Z (zombie)`, and the program prints its first letter. A *zombie* is a
process that finished but whose exit status no one has read yet. The lesson on `wait`, later
in this module, is where you learn to collect that status so that the entry disappears. For
now, know that a `/proc/[pid]` directory existing does not mean a live process is behind
it.
````
