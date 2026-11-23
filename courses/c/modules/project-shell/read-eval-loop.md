---
id: read-eval-loop
title: "The read-eval loop"
summary: "Start the shell project: read a line, split it into a command, and run that command by forking a child, exec'ing the program, and waiting for it. Set up the library-plus-main structure the next ten lessons fill in."
minutes: 18
objectives:
  - Lay out the shell as a library behind one header plus a thin main that runs the loop
  - Run one external command with fork, execvp and waitpid
  - Explain why exec replaces the child and why the child must _exit if exec fails
sources:
  - title: "fork(2) manual page"
    url: https://man7.org/linux/man-pages/man2/fork.2.html
  - title: "execvp: exec(3) manual page"
    url: https://man7.org/linux/man-pages/man3/exec.3.html
  - title: "wait, waitpid: wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
resources:
  - title: "Write a Shell in C (Stephen Brennan)"
    url: https://brennan.io/2015/01/16/write-a-shell-in-c/
    kind: article
    note: A short walkthrough of the same fork-exec-wait core this project starts from.
  - title: "The Linux Programming Interface: process creation"
    url: https://man7.org/tlpi/
    kind: book
    note: The reference chapters on fork, exec and wait that the whole project leans on.
---

Every command you have ever typed at a prompt was run by a loop like the one this lesson
starts. The shell reads a line, works out what command it names, and runs it, then does it
again. Over this lesson and the ten after it you will build a real *shell*, a program that runs
other programs, with pipelines, redirections, variables, globbing, and job control. This first
lesson builds its core, the *read-eval loop*. Read a line, run one command, wait for it to
finish, repeat. Everything else hangs off this.

## One shell, a library and a thin main

The shell is not one big `main`. It is a *library*, several `.c` files behind a single header
`shell.h`, plus a thin `main.c` that is not part of the library and only runs the loop. That
split is what makes the shell gradable. The course's test tool, `cy-test`, links every `.c` file
except `main.c` together with a hidden test, so a test can call the lexer or the parser
directly, exactly as a caller would, without the REPL getting in the way. `cy-run` builds the
whole thing, `main.c` included, and runs it with whatever you pipe into its standard input.

```text
shell.h     the one public header: tokens, the parse tree, the shell's functions
  |
  +-- lexer.c     split a line into words and operators
  +-- parser.c    build a tree of pipelines, lists and redirections
  +-- expand.c    expand $variables and * globs
  +-- exec.c      run it: fork, exec, pipes, redirections   <-- this lesson
  +-- jobs.c      process groups and job control
  +-- builtins.c  cd, exit, export, pwd
  +-- line.c      read a line (raw mode later)

main.c      the loop: read a line, run it, repeat; not part of the library
```

This lesson writes the smallest end-to-end slice through that structure. The skeleton is
already there with every piece stubbed. The lexer splits on spaces, the parser gathers the words
into one command, and your job is the part in `exec.c` that runs it.

## fork, exec, wait: the three system calls

In most languages "run a program" is one library call. On Linux it is three *system calls*,
requests to the kernel, and a shell has to use all three by hand because it needs to control
what happens between them.

- `fork` makes a copy of the calling process. One call returns twice. In the *parent* it
  returns the child's process ID, and in the brand-new *child* it returns `0`. Now there are two
  near-identical processes running the same code.
- `execvp` replaces the current process's program with a new one, found on `PATH`. It does not
  return on success, because the code that called it is gone, overwritten by the new program.
  It returns only if it failed, for example because the program was not found.
- `waitpid` blocks the parent until a particular child finishes, and hands back that child's
  exit status.

The shape every shell uses is to `fork`, `execvp` the command in the child, and `waitpid` for
the child in the parent. This is the core of the finished `exec.c`:

```c
pid_t pid = fork();
if (pid == 0) {                 /* the child */
    execvp(argv[0], argv);      /* becomes the program; returns only on failure */
    fprintf(stderr, "%s: command not found\n", argv[0]);
    _exit(127);                 /* so a failed exec never falls back into the loop */
}
/* the parent */
int status;
waitpid(pid, &status, 0);
```

The `argv` is a `nullptr`-terminated array of strings, the program name first, exactly what the
program will see as its own `argv`. That array is what the lexer and parser hand you, and this
lesson's expansion step copies the words across unchanged.

## Running it

With the loop wired up, the shell reads commands from standard input and runs each one. Once
the task below is done, feed it two commands and it runs both in order:

```console
$ printf 'echo hello world\n/bin/echo via-path\n' | cy-run ~/lab/project-shell/shell
hello world
via-path
```

Each line became an `argv`, each `argv` was forked and exec'd, and `waitpid` made the shell
wait for one command to finish before reading the next. `echo` found on `PATH` and `/bin/echo`
by full path both work, because `execvp` does the `PATH` search for you.

## Why the child must `_exit`

The single most important line in that child branch is `_exit(127)` after `execvp`. `execvp`
returns only when it fails. If you leave that line out, the child of a failed exec falls straight
through and keeps running the parent's code, so now two processes are running the read-eval
loop. Every later command runs twice, output doubles, and the shell slowly multiplies. The
`_exit` is what guarantees the child either becomes the new program or dies trying. 127 is the
status shells use for "command not found".

```quiz
id: fork-returns-twice
question: After `pid = fork()` succeeds, what is `pid` in each of the two processes?
options:
  - text: "0 in the child, and the child's process id in the parent."
    correct: true
    why: fork returns once in each process, so the child gets 0 and the parent gets the child's pid.
  - text: "The child's pid in both processes."
    why: Only the parent receives the child's pid, and the child receives 0, which is how it knows it is the child.
  - text: "0 in both processes."
    why: The parent needs the child's pid to wait for it, so it receives that, not 0.
  - text: "-1 in the child until it calls exec."
    why: -1 is fork's error return in the parent, and a successful fork gives 0 in the child right away.
explain: "`fork` returns twice, `0` in the child and the child's pid in the parent. That one difference is how the same code takes two different branches."
```

```quiz
id: execvp-returns
question: "The child runs `execvp(argv[0], argv)` and the next line is reached and runs. What does that tell you?"
options:
  - text: "The exec failed, because on success execvp does not return, the program having been replaced."
    correct: true
    why: A successful exec overwrites the process image, so there is no code to return to, and reaching the next line means it failed.
  - text: "The command finished running and control came back."
    why: exec does not run the command and come back. It becomes the command, and finishing is what waitpid in the parent observes.
  - text: "The command was started in the background."
    why: exec never returns on success regardless of foreground or background, so reaching the next line means it failed to start at all.
  - text: "execvp always returns, and you check its value for success."
    why: execvp returns only on failure, and on success there is nothing to return to.
explain: "`execvp` replaces the process with the new program, so on success there is no caller left to return to. Reaching the line after it means the exec failed, which is why that line reports the error and exits."
```

## Build the loop

```task
id: run-one-command
title: Make the shell run a command
goal: |
  The shell skeleton is in `~/lab/project-shell/shell`, with the full `shell.h`, a thin `main.c`
  that reads lines and calls `run_program`, a whitespace lexer, a single-command parser, and
  stubs for everything else. One stub is `run_program` in `exec.c`, which throws the parsed
  line away without running it.

  Rewrite `exec.c` so `run_program` runs each command: expand its words into an `argv`, `fork`,
  `execvp` in the child, `_exit` if that fails, and `waitpid` in the parent, recording the
  status in `sh->last_status`. The provided `run_line` and the `jobs_foreground` stub are there
  to help, and a single command with no pipe, redirection or `&` is all you need to handle.
hints:
  - "In the child, call `execvp(argv[0], argv)`, then print an error and `_exit(127)`, because exec returns only on failure."
  - "`expand_words(c, sh, &argc)` gives you the `nullptr`-terminated `argv`, and you free it with `free_argv` after the command runs."
  - "Let the `jobs_foreground` stub do the waiting. It calls `waitpid` and returns the exit status."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/repl.sh
  prepare_repl
checks:
  - name: it runs a command and waits for the next
    run: |
      printf 'echo hello world\n/bin/echo via-path\n' | cy-run /home/learner/lab/project-shell/shell
    expect: |-
      hello world
      via-path
  - name: a command that is not found is reported, and the shell carries on
    run: |
      printf 'nosuchprog\necho still-here\n' | cy-run /home/learner/lab/project-shell/shell
    expect: still-here
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > exec.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <unistd.h>
  #include <sys/wait.h>
  #include "shell.h"

  static int run_single(command *c, shell *sh, int background) {
      size_t argc;
      char **argv = expand_words(c, sh, &argc);
      if (argc == 0) { free_argv(argv); return 0; }

      fflush(stdout);
      pid_t pid = fork();
      if (pid == 0) {
          if (sh->interactive) { setpgid(0, 0); jobs_reset_signals(); }
          execvp(argv[0], argv);
          fprintf(stderr, "%s: command not found\n", argv[0]);
          _exit(127);
      }
      pid_t pgid = pid;
      if (sh->interactive) setpgid(pid, pgid);
      pid_t pids[1] = { pid };
      int status = background ? jobs_register_background(sh, pids, 1, pgid, argv[0])
                              : jobs_foreground(sh, pids, 1, pgid, argv[0]);
      free_argv(argv);
      sh->last_status = status;
      return status;
  }

  int run_program(program *p, shell *sh) {
      if (!p->ok) { fprintf(stderr, "shell: %s\n", p->error); sh->last_status = 2; return 2; }
      for (size_t i = 0; i < p->njob && !sh->should_exit; i++) {
          job_spec *j = &p->jobs[i];
          if (j->npipe > 0 && j->pipes[0].ncmd > 0)
              run_single(&j->pipes[0].cmds[0], sh, j->background && j->npipe == 1);
      }
      return sh->last_status;
  }

  int run_line(const char *line, shell *sh) {
      tok_list t = lex(line);
      program *p = parse(&t);
      int r = run_program(p, sh);
      prog_free(p);
      tok_free(&t);
      return r;
  }
  C
  cy-build .
```

````mistakes
The bug that defines this lesson is leaving out the `_exit` after a failed `execvp`. In `demo.c`
a child tries to exec a command that does not exist and then falls through into the parent's
code, so the "prompt" message prints twice, once from the parent and once from the child that
should have died:

```c
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid == 0) {
        char *argv[] = { "nosuchcmd", nullptr };
        execvp(argv[0], argv);
        /* forgot _exit: the child keeps running main's code */
    }
    waitpid(pid, nullptr, 0);
    printf("shell: back at the prompt\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra demo.c -o demo
$ ./demo
shell: back at the prompt
shell: back at the prompt
```

The child reached `waitpid` too. In the child `pid` is 0, and `waitpid(0, ...)` waits for any
child in the caller's process group, of which this child has none, so it returns at once and the
child prints the line first. The parent prints it after its child exits.

In a shell, two processes now run the loop, and every future command runs in both. A failed exec
must end the child, and it must end with `_exit`, not `return` or `exit`. The child has a copy of
the parent's unflushed stdio buffers and its `atexit` handlers, and `_exit` ends it without
flushing those buffers a second time or running handlers the parent will also run.
````
