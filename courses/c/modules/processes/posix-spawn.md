---
id: posix-spawn
title: posix_spawn
summary: posix_spawn launches a new program in one call, folding fork and exec together, and reports failure through its return value, not errno. File actions let you set up the child's files before it runs.
minutes: 15
objectives:
  - Launch a program with posix_spawnp and wait for it
  - Read posix_spawn's errno-valued return rather than checking errno
  - Set up a child's output with a file action, and know when to prefer spawn over fork plus exec
sources:
  - title: "posix_spawn(3) manual page"
    url: https://man7.org/linux/man-pages/man3/posix_spawn.3.html
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "posix_spawn_file_actions_addopen(3) manual page"
    url: https://man7.org/linux/man-pages/man3/posix_spawn_file_actions_addopen.3.html
    kind: reference
    note: The file action used here to send the child's output to a file.
---

The fork-then-exec pattern is flexible but fiddly, with two calls, a branch, a failure path
in the child, and the buffer hazards of running code between the fork and the exec.
Sometimes all you want is "run this program with these arguments", and for that there is
`posix_spawn`, one call that creates a child and loads a program into it, with no code of
yours running in between to get wrong. It is the right tool when you do not need to do
anything in the child except launch the new program, and it is easier to get correct.

## One call to launch

`posix_spawnp`, where the `p` again means it searches `PATH`, takes six arguments in order, a
`pid_t` to fill with the child's PID, the program name, a file-actions object or null, a
spawn-attributes object or null, the argument vector, and the environment. It is declared in
`<spawn.h>`. The habit that catches people is where the error goes. `posix_spawn` returns 0
on success and the error number itself on failure, and POSIX promises nothing about `errno`.
`main.c` runs `uname -s` this way:

```c
#include <stdio.h>
#include <string.h>
#include <spawn.h>
#include <sys/types.h>
#include <sys/wait.h>

extern char **environ;

int main(void) {
    char *argv[] = { "uname", "-s", nullptr };
    pid_t pid;
    int rc = posix_spawnp(&pid, "uname", nullptr, nullptr, argv, environ);
    if (rc != 0) {
        fprintf(stderr, "posix_spawnp: %s\n", strerror(rc));
        return 1;
    }
    int status;
    waitpid(pid, &status, 0);
    printf("child exited with %d\n", WEXITSTATUS(status));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
Linux
child exited with 0
```

`uname -s` ran as the child and printed `Linux`, and `waitpid` collected its status the same
way it does for a fork-exec child. A spawned process is an ordinary child, so you reap it with
the same `wait` you already know. The arguments are the familiar null-terminated vector, and
`environ` passes the current environment straight through, so the inheritance from the last
lesson still holds. What is gone is the `fork`, the `if (pid == 0)` and the `_exit(127)`
error path inside the child.

## Failure arrives in the return value

Because `posix_spawn` reports through its return, the error handling looks different from
`exec`. There is no `-1` and then a look at `errno`. The number you want is the return value,
and you turn it into a message with `strerror`:

```c
#include <stdio.h>
#include <string.h>
#include <spawn.h>
#include <sys/types.h>

extern char **environ;

int main(void) {
    char *argv[] = { "nope", nullptr };
    pid_t pid;
    int rc = posix_spawnp(&pid, "no-such-program-xyz", nullptr, nullptr, argv, environ);
    printf("rc=%d (%s)\n", rc, strerror(rc));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
rc=2 (No such file or directory)
```

`rc` is 2, which is `ENOENT`, and `strerror(2)` turns it into text. glibc reports "program not
found" right away in the return value, because it runs the child with `CLONE_VFORK` and waits
until the exec has either worked or failed. Some older implementations only noticed in the
child and reported it as an exit status of 127, so robust code checks the child's status too.
The rule to carry is that with `posix_spawn`, the return value is the error.

## File actions: set up the child's files

The third argument, the one passed as null above, is a *file-actions* object, a recipe the
child applies to its own files before the new program starts. You build it with
`posix_spawn_file_actions_init`, add steps, pass it in, and destroy it after. One step,
`addopen`, opens a file onto one of the child's descriptors, and using descriptor `1` sends
the child's standard output to that file:

```c
#include <stdio.h>
#include <string.h>
#include <spawn.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/wait.h>

extern char **environ;

int main(void) {
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(
        &fa, 1, "out.txt", O_WRONLY | O_CREAT | O_TRUNC, 0644);

    char *argv[] = { "echo", "written", "by", "the", "child", nullptr };
    pid_t pid;
    int rc = posix_spawnp(&pid, "echo", &fa, nullptr, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    if (rc != 0) { fprintf(stderr, "spawn: %s\n", strerror(rc)); return 1; }

    waitpid(pid, nullptr, 0);
    printf("child's stdout went to out.txt:\n");
    fflush(stdout);
    char *show[] = { "cat", "out.txt", nullptr };
    posix_spawnp(&pid, "cat", nullptr, nullptr, show, environ);
    waitpid(pid, nullptr, 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
child's stdout went to out.txt:
written by the child
```

The file action told the child to point descriptor 1 at `out.txt` before running `echo`, so
`echo`'s output landed in the file instead of the terminal, and the second spawn, of
`cat out.txt`, read it back to show it. Descriptor 1 is standard output. The full descriptor
table, and redirecting one descriptor onto another, are the next module's subject. Here the
file action is the clean, fork-free way to say "run this program with its output going
there".

## Spawn or fork-exec?

Reach for `posix_spawn` when the child only has to launch another program, perhaps with a
file redirected. It is one call, it runs none of your code between fork and exec, and its
single error path is easy to get right. Reach for `fork` plus `exec` when the child must do
real work of its own before exec, or instead of it, such as computing, closing specific
resources, or anything `posix_spawn`'s fixed menu of file actions and attributes cannot
express. Both make the same kind of child, and `posix_spawn` trades flexibility for a call you
are less likely to write wrong.

```quiz
id: spawn-error
question: "`posix_spawnp` fails. Where is the error code?"
options:
  - text: In its return value, which is the error number itself.
    correct: true
    why: posix_spawn returns 0 on success and an error number otherwise, and that return is the only report POSIX defines.
  - text: In `errno`, as with most system calls.
    why: POSIX defines no errno result for posix_spawn. glibc happens to write errno too, but even a successful call changes it.
  - text: In the child's exit status, always.
    why: Some older implementations reported a failed exec that way, but the call itself returns the error number.
  - text: It calls `abort` on failure, so there is no code to read.
    why: It returns an error number for you to handle and does not abort.
explain: "`posix_spawn` and `posix_spawnp` return 0 on success or an error number on failure, and POSIX promises nothing about `errno`. Pass the return value to `strerror`."
```

```quiz
id: spawn-vs-fork
question: When is `fork` plus `exec` the better choice over `posix_spawn`?
options:
  - text: When the child must run its own code before exec, beyond what file actions and attributes express.
    correct: true
    why: posix_spawn offers a fixed menu of setup, and arbitrary work in the child between fork and exec needs the explicit pair.
  - text: When you want the child to inherit the environment.
    why: Both inherit the environment, so that is not a reason to prefer either.
  - text: When you need to wait for the child.
    why: You reap both the same way with waitpid, so waiting does not decide between them.
  - text: Never, because posix_spawn can do everything fork and exec can.
    why: posix_spawn covers common cases but not arbitrary work in the child, which is exactly when the explicit pair wins.
explain: "`posix_spawn` handles launch-and-maybe-redirect in one safe call. When the child needs arbitrary setup of its own, `fork` plus `exec` gives you the space to do it."
```

## Launch and report the status

```task
id: spawn-status
title: Write spawn_status with posix_spawnp
goal: |
  In `~/lab/processes/launcher`, implement `int spawn_status(char *const argv[])` in
  `launch.c`, declared in `launch.h`. It launches `argv[0]` with `posix_spawnp`, passing
  `environ`, waits for the child, and returns its exit status, from `WEXITSTATUS`. Return
  `-1` if the spawn fails or the child is killed by a signal. `{ "true", nullptr }` returns
  0, and `{ "false", nullptr }` returns 1.
hints:
  - "Declare `extern char **environ;` at file scope, and pass it as the last argument."
  - "`posix_spawnp` returns 0 on success, so return -1 when it returns anything else."
  - "After `waitpid`, return `WIFEXITED(status) ? WEXITSTATUS(status) : -1`."
folder: /home/learner/lab/processes/launcher
setup: |
  mkdir -p /home/learner/lab/processes/launcher
  cd /home/learner/lab/processes/launcher
  [ -f launch.h ] || cat > launch.h <<'H'
  #ifndef LAUNCH_H
  #define LAUNCH_H
  int spawn_status(char *const argv[]);   /* posix_spawnp argv[0], wait, return status or -1 */
  #endif
  H
  [ -f launch.c ] || cat > launch.c <<'C'
  #include <spawn.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include "launch.h"

  extern char **environ;

  int spawn_status(char *const argv[]) {
      (void)argv;
      return -1;   /* TODO: posix_spawnp, wait, return the exit status */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "launch.h"

  int main(void) {
      char *argv[] = { "true", nullptr };
      printf("%d\n", spawn_status(argv));
      return 0;
  }
  C
checks:
  - name: spawn_status returns the child's exit status
    run: |
      cy-test /home/learner/lab/processes/launcher <<'T'
      #include <cy/assert.h>
      #include "launch.h"
      CY_TEST(success) {
          char *argv[] = { "true", nullptr };
          CY_ASSERT_EQ(spawn_status(argv), 0);
      }
      CY_TEST(failure) {
          char *argv[] = { "false", nullptr };
          CY_ASSERT_EQ(spawn_status(argv), 1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/processes/launcher
  cat > launch.c <<'C'
  #include <spawn.h>
  #include <sys/types.h>
  #include <sys/wait.h>
  #include "launch.h"

  extern char **environ;

  int spawn_status(char *const argv[]) {
      pid_t pid;
      if (posix_spawnp(&pid, argv[0], nullptr, nullptr, argv, environ) != 0)
          return -1;
      int status;
      if (waitpid(pid, &status, 0) < 0) return -1;
      return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
  }
  C
  cy-build .
```

````mistakes
The reflex from every other system call, check `errno`, is the wrong one here:

```c
if (posix_spawnp(&pid, cmd, nullptr, nullptr, argv, environ) != 0) {
    perror("posix_spawnp");          // wrong: POSIX does not promise errno here
}
```

On glibc this happens to print the right text after a failure, because glibc also leaves the
error number in `errno`. That is a detail of one C library, not part of the interface, and
`errno` after `posix_spawnp` is not to be trusted at all. `okspawn.c` shows why, by reading it
straight after a call that worked:

```c
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>

extern char **environ;

int main(void) {
    char *argv[] = { "true", nullptr };
    pid_t pid;
    errno = 0;
    int rc = posix_spawnp(&pid, "true", nullptr, nullptr, argv, environ);
    int e = errno;                       /* errno straight after a successful call */
    waitpid(pid, nullptr, 0);
    printf("rc=%d errno=%d (%s)\n", rc, e, strerror(e));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra okspawn.c -o okspawn
$ ./okspawn
rc=0 errno=2 (No such file or directory)
```

The call succeeded, yet `errno` changed from 0 to `ENOENT`. glibc's search tried `true` in the
`PATH` directories before `/usr/bin`, such as `/usr/local/sbin`, and each miss set `errno` on
the way. Code that tested `errno` would report a failure that never happened. Capture the
return value and pass it to `strerror` instead:

```c
int rc = posix_spawnp(&pid, cmd, nullptr, nullptr, argv, environ);
if (rc != 0) fprintf(stderr, "posix_spawnp: %s\n", strerror(rc));
```
````
