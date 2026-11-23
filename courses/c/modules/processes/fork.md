---
id: fork
title: fork
summary: fork creates a child process by copying the caller, returns twice, and leaves you with two processes that share open files but have independent memory.
minutes: 16
objectives:
  - Create a child process with fork and tell parent from child by its return value
  - Explain what the two processes share and what each one copies
  - Flush buffered output before fork so it is not duplicated
sources:
  - title: "fork(2) manual page"
    url: https://man7.org/linux/man-pages/man2/fork.2.html
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "The GNU C Library: Creating a Process"
    url: https://www.gnu.org/software/libc/manual/html_node/Creating-a-Process.html
    kind: reference
    note: The library view of fork, what the child inherits, and what it shares with its parent.
---

The classic way to make a new process on Unix is strange the first time. `fork` does not
take a program to run. It makes a copy of the process that calls it. After `fork` returns you
have two nearly identical processes, the *parent*, which is the original, and the *child*,
which is the copy, both sitting at the same line of code and both about to run the rest of
`main`. What makes them useful is the one way they differ. `fork` returns a different value
in each, and that is how each process learns which one it is. Linux has other ways, and the
last lesson of this module covers `posix_spawn`, but they all build on this model.

## fork returns twice

`fork` is declared in `<unistd.h>` and returns a `pid_t`. Call it once, and it returns in two
processes. In the parent it returns the child's PID, a positive number. In the child it
returns `0`. If it fails, for example because the user has reached their process limit, it
returns `-1` in the one process there still is and sets `errno`. The `pid_t` type comes from
`<sys/types.h>`, which you include alongside `<unistd.h>`, because under `-std=c23` glibc's
`<unistd.h>` declares the POSIX functions but not that type.

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    printf("before fork: pid=%d\n", getpid());
    fflush(stdout);                 // empty the buffer so fork cannot copy it

    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }

    if (pid == 0) {
        printf("child:  pid=%d parent=%d\n", getpid(), getppid());
        return 0;
    }
    wait(nullptr);                  // parent blocks until the child is done
    printf("parent: pid=%d child=%d\n", getpid(), pid);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
before fork: pid=21895
child:  pid=21896 parent=21895
parent: pid=21895 child=21896
```

One source file, three lines of output, two processes. The parent's `pid` 21895 is the
child's `parent` 21895, so you can see the tree, a new process whose parent is the one that
forked. The `if (pid == 0)` block is the child's code, and everything after it is the
parent's. The child `return`s at the end of its block, so it never reaches the parent's
lines. The parent calls `wait(nullptr)` first, which blocks until the child has finished and
*reaps* it, collecting its exit status so that it does not linger as the zombie you saw in the
last lesson. The next lesson is entirely about `wait`, and here it is the one line of hygiene
that keeps this program clean.

The order of the lines is not guaranteed in general. Here the parent waits for the child, so
the child's line always comes first. Take the `wait` out, and the kernel might run either
process first, and a correct program never depends on which.

## What is copied, what is shared

The child is a copy, so each process has its own address space. A variable in one is not the
variable in the other, and writing it in the child does not change the parent's. Watch a
single `counter`:

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int counter = 100;
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        counter += 1;
        printf("child  sees counter=%d\n", counter);
        return 0;
    }
    wait(nullptr);
    counter += 1000;
    printf("parent sees counter=%d\n", counter);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
child  sees counter=101
parent sees counter=1100
```

Both started from `counter = 100`. The child added 1 and saw 101, and the parent added 1000
and saw 1100. Neither saw the other's change, because after `fork` the two `counter`s are
different memory in different address spaces. The kernel does this cheaply with
*copy-on-write*. The pages start shared and read-only, and only the first write makes a
private copy. You never see that mechanism. What you see is that the memory behaves as if it
were copied at the `fork`.

What the child does share with the parent is the open files. The file descriptors are
duplicated, but they point at the same open file in the kernel, including its read and write
position. That matters for the next module, on descriptors. For now the rule to carry is the
split, memory is copied and open files are shared.

## The buffer trap

`fork` copies memory, and the C library's output buffer is memory. If text is sitting
unflushed in `stdout`'s buffer when you fork, both processes inherit a copy of it and both
flush it, so it prints twice. This `main.c` never flushes:

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    printf("line before fork\n");   // no flush
    fork();
    wait(nullptr);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
line before fork
$ ./prog | cat
line before fork
line before fork
```

You met the reason in the I/O module. To a pipe, here `| cat`, `stdout` is fully buffered, so
`"line before fork\n"` stays in the buffer past the `fork`, gets copied into the child, and
each process flushes its copy at exit. To a terminal it is line-buffered, and the newline
flushes it before the `fork`, which hides the bug until the moment output is redirected. That
is worse than failing every time. The fix is the `fflush(stdout)` in the first program. Flush
before you fork, and nothing buffered is left to copy.

```quiz
id: fork-returns
question: "After `pid_t pid = fork();` succeeds, what is `pid` in each process?"
options:
  - text: The child's PID in the parent, and 0 in the child.
    correct: true
    why: "`fork` returns the new child's PID to the parent and 0 to the child, which is how each tells itself apart."
  - text: 0 in the parent, and the parent's PID in the child.
    why: Reversed. The parent gets the child's PID, and the child gets 0.
  - text: The same child PID in both processes.
    why: Then neither could tell which it is. The child gets 0.
  - text: 1 in the parent for success, 0 in the child.
    why: The parent gets the actual child PID.
explain: "`fork` returns twice, the child's PID to the parent and 0 to the child, or -1 on failure. The `if (pid == 0)` branch is the child's."
```

```quiz
id: fork-counter-trace
question: "A program sets `int n = 5;`, calls `fork()`, and then the child does `n = 9;` and prints `n` while the parent prints `n` unchanged. What does the parent print?"
options:
  - text: "5, because the child's assignment happened in the child's own copy of the memory."
    correct: true
    why: After fork each process has its own address space, so the child writing `n` cannot touch the parent's `n`.
  - text: "9, because both processes share the variable."
    why: They do not share memory, and the child's write stays in the child.
  - text: The value is indeterminate.
    why: The parent's `n` keeps its value 5. Only open files are shared, not memory.
  - text: "Either 5 or 9, depending on timing."
    why: There is no race on memory, because the two copies are independent, so the parent always sees 5.
explain: "`fork` copies the address space. The child's `n = 9` writes the child's copy, so the parent still sees 5. Memory is copied, and only open files are shared."
```

## Fork and report

```task
id: fork-counter
title: Fork, let the child change its copy, then report both
goal: |
  In `~/lab/processes/forky`, write `main.c` that sets `int counter = 100;`, calls
  `fork`, and then, in the child, adds 1 and prints `child=101`, and in the parent, waits for
  the child, adds 1000 and prints `parent=1100`. Because the parent waits before printing,
  the output is exactly, in this order:

  ```
  child=101
  parent=1100
  ```

  Reap the child with `wait` so no zombie is left behind.
hints:
  - "The child branch is `if (pid == 0) { ... return 0; }`, and the parent's code follows it."
  - "Call `wait(nullptr);` in the parent before its `printf` so that the child prints first."
  - "Each process has its own `counter`, so the two additions do not affect each other."
folder: /home/learner/lab/processes/forky
setup: |
  mkdir -p /home/learner/lab/processes/forky
  cd /home/learner/lab/processes/forky
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      int counter = 100;
      /* TODO: fork; child prints child=101, parent waits then prints parent=1100 */
      (void)counter;
      return 0;
  }
  C
checks:
  - name: child prints first, then the parent
    run: cy-run /home/learner/lab/processes/forky
    match: 'child=101\nparent=1100'
solution: |
  cd /home/learner/lab/processes/forky
  cat > main.c <<'C'
  #include <stdio.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      int counter = 100;
      pid_t pid = fork();
      if (pid < 0) { perror("fork"); return 1; }
      if (pid == 0) {
          counter += 1;
          printf("child=%d\n", counter);
          return 0;
      }
      wait(nullptr);
      counter += 1000;
      printf("parent=%d\n", counter);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The dangerous shape is a `fork` whose child forgets to exit and falls through into code only
the parent should run. In `forks.c`, every child goes back round the loop and forks again:

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    for (int i = 0; i < 3; i++) {
        fork();                 // no branch, no exit
    }
    printf("process %d\n", getpid());
    while (wait(nullptr) > 0)   // reap whatever children this process made
        ;
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra forks.c -o forks
$ ./forks | wc -l
8
```

Each `fork` doubles the number of processes, so three of them make eight, not four, and
`wc -l` counts one line from each. Most of those processes are running code you never meant
them to. The `wait` loop reaps each process's own children, so none is left a zombie. Give
the child a clear end, either an `if (pid == 0) { ...; return 0; }` that returns or an `exec`
that replaces it, which is the next lesson. A child that reaches code written for the parent
is the classic fork bug.
````
