---
id: wait
title: wait and exit status
summary: waitpid blocks until a child finishes and hands back a packed status word, which the W macros decode into a normal exit code or the signal that killed the child.
minutes: 17
objectives:
  - Reap a child with waitpid and know why unreaped children become zombies
  - Decode the status word with WIFEXITED, WEXITSTATUS, WIFSIGNALED and WTERMSIG
  - Wait for several children in a loop and act on each one's result
sources:
  - title: "wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "The GNU C Library: Process Completion Status"
    url: https://www.gnu.org/software/libc/manual/html_node/Process-Completion-Status.html
    kind: reference
    note: The full set of WIF.../W... macros and the conditions each one tests.
---

A child that finishes does not vanish. The kernel keeps a scrap of it, the exit status, until
the parent asks for it. That asking is *wait*, and it does two jobs at once. It blocks the
parent until a child is done, and it collects the child's result so that the kernel can free
the last of it. Skip it, and the finished child stays on as a *zombie*, a `/proc/[pid]` entry
in state `Z` holding a status no one read. This lesson is how to collect that status and how
to read it, because the number `wait` hands back is not the exit code directly. It is packed,
and you unpack it with a set of macros.

## waitpid and the status word

`waitpid` is the one to learn, and `wait(&status)` is the same as `waitpid(-1, &status, 0)`.
It takes a PID to wait for, where `-1` means any child, a pointer to an `int` it fills with
the status, and flags, `0` for the ordinary blocking wait. It is declared in `<sys/wait.h>`.
The `int` it fills is a *status word*, a packed value that encodes how the child ended, not
just a plain exit code. You never read it with a bare `==`. You ask it questions with
macros:

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        return 7;                 // child's exit status
    }
    int status;
    waitpid(pid, &status, 0);
    if (WIFEXITED(status))
        printf("exited normally, status=%d\n", WEXITSTATUS(status));
    else if (WIFSIGNALED(status))
        printf("killed by signal %d\n", WTERMSIG(status));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
exited normally, status=7
```

The child does `return 7` from `main`, which is an exit with status 7. In the parent,
`WIFEXITED(status)` asks whether it exited normally, as opposed to being killed, and when
that is true `WEXITSTATUS(status)` pulls out the code, 7. These are the two you reach for
most. Note the order the program guarantees. The parent's `printf` runs after `waitpid`
returns, and `waitpid` returns only once the child has ended. So whatever the child did is
finished, and its status known, by the time the parent acts on it. That ordering, not any
timing, is what you build on.

## When a signal ends the child

A child does not always exit on its own. It can be killed by a *signal*, such as the kernel
ending it for a segmentation fault or another process asking it to terminate. The status word
records that case differently, and a second pair of macros reads it. Here the child kills
itself with `SIGKILL`, so the outcome is certain:

```c
#include <stdio.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        raise(SIGKILL);           // the child kills itself
        return 0;                 // never reached
    }
    int status;
    waitpid(pid, &status, 0);
    if (WIFEXITED(status))
        printf("exited normally, status=%d\n", WEXITSTATUS(status));
    else if (WIFSIGNALED(status))
        printf("killed by signal %d\n", WTERMSIG(status));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
killed by signal 9
```

This time `WIFEXITED` is false and `WIFSIGNALED(status)` is true, so the program reads
`WTERMSIG(status)`, signal 9, which is `SIGKILL`. The distinction matters because a child
killed by a signal has no exit code at all, and asking `WEXITSTATUS` about it is meaningless.
Always check `WIFEXITED` before trusting `WEXITSTATUS`. Signals themselves are a later module,
and here you only need to tell the two endings apart.

## Waiting for many children

Fork several children, and you must reap all of them. The idiom is `waitpid(-1, ...)` in a
loop. `-1` waits for any child, and the loop ends when `waitpid` returns a value that is not
positive, which happens once there are no children left, when it returns `-1` with `errno`
set to `ECHILD`. Each turn gives you one child's status to inspect:

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int n = 5;
    for (int i = 0; i < n; i++) {
        pid_t pid = fork();
        if (pid < 0) { perror("fork"); return 1; }
        if (pid == 0)
            return i % 2;         // even i exits 0, odd i exits 1
    }
    int zeros = 0, status;
    while (waitpid(-1, &status, 0) > 0)
        if (WIFEXITED(status) && WEXITSTATUS(status) == 0)
            zeros++;
    printf("%d of %d children exited 0\n", zeros, n);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
3 of 5 children exited 0
```

Five children exit with `i % 2`. Children 0, 2 and 4 exit 0, and 1 and 3 exit 1, so three
exited 0, and the count is deterministic even though the children run in no fixed order. The
result does not depend on which child finishes first, only on each contributing its own
status exactly once. Note that the child `return`s inside the loop, so a child never forks
grandchildren. Only the parent, which always sees `pid > 0`, keeps looping.

```quiz
id: raw-status
question: "A child exits with status 7. The parent reads the raw `status` word with `printf(\"%d\", status)` and sees 1792, not 7. Why?"
options:
  - text: The status word packs the exit code into its upper bits, and WEXITSTATUS shifts it back out.
    correct: true
    why: "The exit code 7 sits in the second byte, and 7 << 8 is 1792. The macro extracts it, so read the word only through the macros."
  - text: The child exited with 1792, and the 7 was lost.
    why: The child exited 7, and 1792 is the packed encoding of 7, which WEXITSTATUS decodes back to 7.
  - text: "`waitpid` corrupted the value."
    why: The value is correct and intended. It is a packed word.
  - text: The status is indeterminate, which is undefined behaviour.
    why: The word is well defined, and you decode it with the W macros instead of reading it raw.
explain: The status is a packed word, not the exit code. `WEXITSTATUS` extracts the code, 7, from its bits, and reading the raw int gives the encoded form, 1792.
```

```quiz
id: wifexited-first
question: Why check `WIFEXITED(status)` before calling `WEXITSTATUS(status)`?
options:
  - text: WEXITSTATUS is only meaningful when the child exited normally, and a child killed by a signal has no exit code.
    correct: true
    why: If the child was killed by a signal, WIFEXITED is false and WEXITSTATUS returns a meaningless value.
  - text: WEXITSTATUS crashes the program if called first.
    why: It does not crash. It returns a meaningless value when the child did not exit normally.
  - text: The order is a style preference with no effect.
    why: It is about correctness, because the exit code exists only when WIFEXITED is true.
  - text: WIFEXITED resets the status word for WEXITSTATUS to read.
    why: WIFEXITED only tests the word and changes nothing. The exit code is valid only when it is true.
explain: A child either exits, which WIFEXITED tests, or is killed by a signal, which WIFSIGNALED tests. WEXITSTATUS is valid only in the first case, so test WIFEXITED first.
```

## Count the clean exits

```task
id: count-zeros
title: Fork N children and count how many exited 0
goal: |
  In `~/lab/processes/census`, write `main.c` that forks 6 children. Child number `i`, from 0
  to 5, exits with status `i % 3`, which gives 0, 1, 2, 0, 1, 2. The parent waits for every
  child, counts how many exited with status 0, and prints exactly:

  ```
  2 of 6 exited 0
  ```

  Reap every child, so the loop ends when `waitpid(-1, ...)` stops returning a positive PID.
  Leave no zombie and no running process behind.
hints:
  - "The child does `return i % 3;` inside the fork loop, so it never forks again."
  - "Reap with `while (waitpid(-1, &status, 0) > 0) { ... }`."
  - "Count only when `WIFEXITED(status) && WEXITSTATUS(status) == 0`."
folder: /home/learner/lab/processes/census
setup: |
  mkdir -p /home/learner/lab/processes/census
  cd /home/learner/lab/processes/census
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      /* TODO: fork 6 children (child i exits i % 3), reap all, count the 0s */
      return 0;
  }
  C
checks:
  - name: it counts the clean exits
    run: cy-run /home/learner/lab/processes/census
    expect: "2 of 6 exited 0"
solution: |
  cd /home/learner/lab/processes/census
  cat > main.c <<'C'
  #include <stdio.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      int n = 6;
      for (int i = 0; i < n; i++) {
          pid_t pid = fork();
          if (pid < 0) { perror("fork"); return 1; }
          if (pid == 0)
              return i % 3;
      }
      int zeros = 0, status;
      while (waitpid(-1, &status, 0) > 0)
          if (WIFEXITED(status) && WEXITSTATUS(status) == 0)
              zeros++;
      printf("%d of %d exited 0\n", zeros, n);
      return 0;
  }
  C
  cy-build .
```

````mistakes
Forgetting to `wait` does not crash anything, which is what makes it insidious. The children
pile up as zombies, each still holding a slot in the process table. `zombies.c` forks three
children that exit at once, never waits, and asks `ps` for its own children:

```c
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <unistd.h>

int main(void) {
    for (int i = 0; i < 3; i++)
        if (fork() == 0) _exit(0);        /* each child ends at once */
    sleep(1);                             /* the children are done, and nobody waits */
    char cmd[64];
    snprintf(cmd, sizeof cmd, "ps -o pid,stat,cmd --ppid %d", (int)getpid());
    fflush(stdout);
    return system(cmd) == 0 ? 0 : 1;
}
```

```console
$ gcc -std=c23 -Wall -Wextra zombies.c -o zombies
$ ./zombies
    PID STAT CMD
  44290 Z    [zombies] <defunct>
  44291 Z    [zombies] <defunct>
  44292 Z    [zombies] <defunct>
  44295 S    sh -c -- ps -o pid,stat,cmd --ppid 44284
```

The three `Z` lines are the finished children no one reaped, which `ps` marks `<defunct>`. The
last line is the shell that `system` started to run `ps`, still sleeping, `S`, until `ps`
finishes. When the parent exits, its zombies pass to `init`, which reaps them, but a
long-running program that forks in a loop and never waits will eventually fill its process
limit and be unable to fork at all. Every child you create gets exactly one `wait`, the same
discipline as every `malloc` getting one `free`.
````
