---
id: exec
title: exec
summary: The exec family replaces a running process's program with another, so after a successful exec none of the calling program's code runs. Combined with fork, it is how one program starts another.
minutes: 16
objectives:
  - Replace a process image with execvp and pass it an argument vector
  - Explain why code after a successful exec never runs
  - Combine fork and exec to run another program and come back
sources:
  - title: "exec(3) manual page"
    url: https://man7.org/linux/man-pages/man3/exec.3.html
  - title: "execve(2) manual page"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "The GNU C Library: Executing a File"
    url: https://www.gnu.org/software/libc/manual/html_node/Executing-a-File.html
    kind: reference
    note: The six front-end names (execl, execlp, execle, execv, execvp, execvpe) and how they differ.
---

`fork` gave you a second copy of the same program. That alone is rarely what you want. You
want the child to run a different program, such as a compiler, `ls` or a worker binary. That
is *exec*. An `exec` call throws away the current program, the code, the data, the stack, all
of it, and loads a new program into the same process. The PID does not change and the open
files stay, but everything the old program was is gone. There is no "and then return". On
success, the line after `exec` is never reached, because there is no longer a program for it
to belong to.

## exec replaces the program

`exec` is a family of library functions, six of them in glibc, that all end in the one
system call `execve`, and they differ only in how you hand over the program and its
arguments. Start with `execvp`. The `v` means you pass an argument *vector*, an array of
strings, and the `p` means it searches your `PATH` for the program, the way a shell does. The
vector is the new program's `argv`. `argv[0]` is by convention the program's own name, the
rest are its arguments, and the array ends with a null pointer so that the callee knows where
it stops.

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    printf("before exec\n");
    fflush(stdout);

    char *argv[] = { "echo", "replaced", "by", "echo", nullptr };
    execvp("echo", argv);

    perror("execvp");          // only reached if exec failed
    printf("after exec\n");    // never printed on success
    return 1;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
before exec
replaced by echo
```

`before exec` is your program. `replaced by echo` is `echo` running, having taken over the
process. `after exec` never prints, and neither does `perror`, because after the successful
`execvp` there was no longer any program with an `after exec` line in it. That is the whole
mental model. A successful `exec` does not return, and the only reason to write code after it
is to handle its failure. The `fflush` matters for the same reason as in the fork lesson,
because the new program does not inherit the old one's stdio buffer, and anything left in it
is lost.

## Handling the failure

`exec` returns only when it could not run the program, and then it returns `-1` and sets
`errno`. So the lines after an `exec` are the error path, and a `perror` plus a nonzero exit
belong there every time:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    char *argv[] = { "nope", nullptr };
    execvp("no-such-program-xyz", argv);
    perror("execvp");
    return 127;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
execvp: No such file or directory
$ echo $?
127
```

`No such file or directory` is the text for `ENOENT`, meaning no program by that name was
found on the `PATH`. `$?` is the shell's record of the last exit status. The code `127` is the
shell's own convention for "command not found", worth copying so that callers of your program
can tell this failure from the program's own exit codes.

## fork, then exec, then wait

On its own `exec` is destructive, because it consumes the process that calls it. To run
another program and keep going, you `fork` first and `exec` in the child. The parent
survives, and it `wait`s for the child to finish. This fork, exec and wait pattern is how a
shell runs every external command.

```c
#include <stdio.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid == 0) {
        char *argv[] = { "uname", "-s", nullptr };
        execvp("uname", argv);
        perror("execvp");
        _exit(127);
    }
    int status;
    waitpid(pid, &status, 0);
    printf("child done, status=%d\n", WEXITSTATUS(status));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
Linux
child done, status=0
```

`Linux` is `uname -s` running in the child. Then the child is gone, `waitpid` in the parent
collects its status, and the parent prints that it exited with 0. One detail in the child's
error path is that it calls `_exit`, not `return` or `exit`. After a `fork`, the child holds a
copy of the parent's unflushed output, and the normal `exit` would flush that copy, printing
whatever the parent had pending a second time. `_exit` ends the process immediately without
touching the C library's buffers, which is what a child whose `exec` failed should do. The
next lesson covers `wait` and `waitpid` in full, and here they only finish the pattern.

The other five `exec` names are conveniences over the same system call. `execv` takes a
vector but does no `PATH` search, so you give it a path to the file. The `l` variants,
`execl`, `execlp` and `execle`, take the arguments as a list of function arguments ending in
a null pointer, handy when you know them at compile time. The `e` variants, `execle` and
glibc's own `execvpe`, let you pass a new environment, which is the lesson after next. Learn
`execvp`, and the rest read as spellings of it.

```quiz
id: after-exec
question: "A program prints `A`, calls `execvp` on a program that exists, then prints `B`. What appears?"
options:
  - text: "`A`, then whatever the exec'd program prints, and `B` never appears."
    correct: true
    why: A successful exec replaces the program, so the `printf("B")` line no longer exists to run.
  - text: "`A`, `B`, then the exec'd program's output."
    why: After a successful exec the original program is gone, so `B` is never reached.
  - text: "`A`, the exec'd output, then `B`."
    why: There is no return from a successful exec, so nothing after it runs.
  - text: "Only `B`, because exec runs in the background."
    why: Exec is not a background launch. It replaces the current program in place, and `B` is unreachable.
explain: A successful `exec` loads a new program into the process and does not return, so any code after it runs only when the exec failed.
```

```quiz
id: execvp-argv
question: What does the last element of the argument vector passed to `execvp` have to be?
options:
  - text: A null pointer, marking the end of the vector.
    correct: true
    why: The callee reads `argv` until it hits a null pointer, and without it, exec reads past the array.
  - text: The program's name again.
    why: "`argv[0]` is the name, and the terminator is a null pointer."
  - text: An empty string `\"\"`.
    why: An empty string is a real argument, so the terminator must be a null pointer.
  - text: The number of arguments as a string.
    why: exec takes no count, and the array is ended by a null pointer.
explain: "`argv` is a null-terminated array of string pointers. Omitting the terminating `nullptr` makes `exec` read past the end, which is undefined."
```

## Run a command and return its status

```task
id: run-command
title: Write run() with fork, exec and wait
goal: |
  In `~/lab/processes/runner`, implement `int run(char *const argv[])` in `run.c`, declared
  in `run.h`. It forks, and the child `execvp`s `argv[0]` with `argv` and, if exec fails,
  ends with `_exit(127)`. The parent waits for the child and returns its exit status, from
  `WEXITSTATUS`, or `-1` if the child was killed by a signal or `fork` failed. Running
  `{ "true", nullptr }` returns 0, and `{ "false", nullptr }` returns 1.
hints:
  - "In the child, write `execvp(argv[0], argv); _exit(127);` so that a failed exec never runs on."
  - "In the parent, call `waitpid(pid, &status, 0)`, then return `WIFEXITED(status) ? WEXITSTATUS(status) : -1`."
  - "Return -1 if `fork` returns a negative value."
folder: /home/learner/lab/processes/runner
setup: |
  mkdir -p /home/learner/lab/processes/runner
  cd /home/learner/lab/processes/runner
  [ -f run.h ] || cat > run.h <<'H'
  #ifndef RUN_H
  #define RUN_H
  int run(char *const argv[]);   /* fork+exec argv[0], wait, return exit status or -1 */
  #endif
  H
  [ -f run.c ] || cat > run.c <<'C'
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>
  #include "run.h"

  int run(char *const argv[]) {
      (void)argv;
      return -1;   /* TODO: fork, exec in the child, wait in the parent */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "run.h"

  int main(void) {
      char *argv[] = { "true", nullptr };
      printf("%d\n", run(argv));
      return 0;
  }
  C
checks:
  - name: run returns the child's exit status
    run: |
      cy-test /home/learner/lab/processes/runner <<'T'
      #include <cy/assert.h>
      #include "run.h"
      CY_TEST(success) {
          char *argv[] = { "true", nullptr };
          CY_ASSERT_EQ(run(argv), 0);
      }
      CY_TEST(failure) {
          char *argv[] = { "false", nullptr };
          CY_ASSERT_EQ(run(argv), 1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/processes/runner
  cat > run.c <<'C'
  #include <sys/types.h>
  #include <sys/wait.h>
  #include <unistd.h>
  #include "run.h"

  int run(char *const argv[]) {
      pid_t pid = fork();
      if (pid < 0) return -1;
      if (pid == 0) {
          execvp(argv[0], argv);
          _exit(127);
      }
      int status;
      if (waitpid(pid, &status, 0) < 0) return -1;
      return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
  }
  C
  cy-build .
```

````mistakes
A subtle `exec` mistake is reaching for `execv` when you mean `execvp`. `execv` does not search
`PATH`. It treats its first argument as a path to a file, as `execv.c` shows:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    char *argv[] = { "echo", "hello", nullptr };
    execv("echo", argv);         /* no PATH search: this looks for a file named echo here */
    perror("execv");
    return 127;
}
```

```console
$ gcc -std=c23 -Wall -Wextra execv.c -o execv
$ ./execv
execv: No such file or directory
```

`execv("echo", argv)` failed with `ENOENT` because there is no file called `echo` in the
current directory. `echo` lives at `/usr/bin/echo`, and only the `p` variants look along
`PATH` to find it. Use `execvp` when you have a command name, and `execv` only when you
already hold a full path.
````
