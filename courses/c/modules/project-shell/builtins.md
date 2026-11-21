---
id: builtins
title: "Builtins"
summary: "Some commands must run in the shell itself, not a child: cd changes the shell's own directory, exit ends it, export sets a variable children inherit. Dispatch them before the fork."
minutes: 16
objectives:
  - Explain why cd, exit, export and pwd cannot work as forked child processes
  - Implement the builtins so they change the shell's own state
  - Dispatch a single foreground builtin in the shell process, before forking
sources:
  - title: "chdir(2) manual page"
    url: https://man7.org/linux/man-pages/man2/chdir.2.html
  - title: "setenv: setenv(3) manual page"
    url: https://man7.org/linux/man-pages/man3/setenv.3.html
resources:
  - title: "Shell Command Language: special built-in utilities (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html
    kind: reference
    note: Which utilities a shell must run in its own environment and why.
---

Try to make `cd` an ordinary program and it cannot work. A program runs in a child process. It
can change its own directory, but it exits a moment later and the shell, its parent, is still
wherever it was. The same is true of `exit`, `export`, and a handful of others. They change the
shell's own state, so they have to run in the shell, not in a forked child. These are the
*builtins*, and this lesson writes the core four, `cd`, `exit`, `export` and `pwd`.

## Why a child cannot do it

A process's current directory and its environment variables are its own. `fork` gives the child
a copy, and nothing the child changes reaches back to the parent. So if `cd` were a program, it
would `chdir` in the child, the child would exit, and the parent shell's directory would be
untouched. The shell must call `chdir` itself.

```text
   cd as a child (broken)            cd as a builtin (works)
   shell  --fork-->  child           shell
     |                 |               |
     |                chdir("/tmp")    chdir("/tmp")   <-- the shell's own directory changes
     |                 exit            |
   still in /home                    now in /tmp
```

The executor already leaves a hook for this. Before forking, if a pipeline is a single command
whose name is a builtin, it runs the builtin in the shell process and never forks at all. Your
job is to fill in `is_builtin` and the builtins themselves.

## The four builtins

Each builtin changes one piece of shell state with one library call:

- `cd [dir]` calls `chdir`, defaulting to `$HOME` with no argument. A failed `chdir` prints an
  error and returns status 1.
- `pwd` prints the current directory from `getcwd`.
- `export NAME=VALUE` calls `setenv`, so the variable is in the environment every future child
  inherits. `export NAME` with no `=` marks an existing name for export.
- `exit [n]` sets a flag the loop checks, with the exit status `n` or the last command's status.

In the finished `builtins.c`, `cd` reads:

```c
static int builtin_cd(char **argv, size_t argc) {
    const char *dir = argc > 1 ? argv[1] : getenv("HOME");
    if (!dir) dir = "/";
    if (chdir(dir) != 0) { fprintf(stderr, "cd: %s: no such directory\n", dir); return 1; }
    return 0;
}
```

`exit` does not call the C library's `exit()`. It sets `sh->should_exit`, so the read-eval loop
finishes the current line and returns cleanly, freeing what it allocated, instead of tearing the
process down mid-line.

## Running it

With the task below finished, `cd` moves the shell, `pwd` confirms it, and `export` puts a
variable where a child `env` can see it:

```console
$ printf 'cd /tmp\npwd\nexport GREETING=hello\nenv | grep GREETING\n' | cy-run ~/lab/project-shell/shell
/tmp
GREETING=hello
```

`cd /tmp` changed the shell's own directory, so the builtin `pwd` printed `/tmp`. `export`
placed `GREETING` in the environment, and the forked `env` inherited it, which is why `export`
runs in the shell and not in a child.

```quiz
id: why-cd-builtin
question: "Why must `cd` be a builtin rather than an external program?"
options:
  - text: "A child process can only change its own directory, and it exits immediately, so the shell's directory would never change."
    correct: true
    why: The working directory is per-process, so a forked child's chdir does not affect the parent shell.
  - text: "Because there is no `chdir` system call to change directories."
    why: "`chdir` exists, and the issue is which process calls it. The shell must call it itself."
  - text: "Because `cd` runs faster without a fork."
    why: Speed is not the reason. A child cannot change the parent's directory at all.
  - text: "Because `cd` takes no arguments and programs need arguments."
    why: "`cd` takes an optional directory, and the reason it is a builtin is the per-process directory, not arguments."
explain: "The current directory belongs to each process. A child's `chdir` changes the child and the child then exits, so `cd` must run in the shell itself to move the shell."
```

```quiz
id: export-inheritance
question: "After `export PORT=8080`, a program you run sees `PORT` in its environment. Why?"
options:
  - text: "`export` called `setenv` in the shell, and a forked child inherits a copy of the shell's environment."
    correct: true
    why: setenv puts the variable in the shell's environment, and fork gives each child a copy of it.
  - text: "`export` writes the variable to a file every program reads."
    why: There is no shared file. The variable lives in the shell's environment and is inherited across fork.
  - text: "The program asks the shell for the variable over a pipe."
    why: There is no such request, because the environment is copied into the child at fork time.
  - text: "`export` sets a global variable in the program's address space directly."
    why: The shell cannot write into another program's memory. It sets its own environment, which children inherit.
explain: "`export` runs `setenv` in the shell, so the variable is part of the shell's environment. Every child forked afterwards gets a copy of that environment, so it sees `PORT`."
```

## Write the builtins

```task
id: write-builtins
title: Make cd, exit, export and pwd run in the shell
goal: |
  In `~/lab/project-shell/shell`, `builtins.c` is a stub. `is_builtin` always returns false, so
  `cd` and friends are run as external programs and fail. Rewrite `builtins.c` so `is_builtin`
  recognizes `cd`, `exit`, `export` and `pwd`, plus the `jobs`, `fg` and `bg` names a later lesson
  fills in, and `run_builtin` implements them, `cd` with `chdir`, `pwd` with `getcwd`, `export`
  with `setenv`, and `exit` by setting `sh->should_exit` and `sh->exit_code`.
hints:
  - "`is_builtin` is a chain of `strcmp`s returning true for the builtin names."
  - "`cd` defaults to `getenv(\"HOME\")`, and `export NAME=VALUE` splits on the `=` and calls `setenv`."
  - "`exit` sets `sh->should_exit = 1` and `sh->exit_code`, and it must not call the C library `exit()`."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/builtins.sh
  prepare_builtins
checks:
  - name: cd changes the shell's directory and pwd reports it
    run: |
      printf 'cd /tmp\npwd\n' | cy-run /home/learner/lab/project-shell/shell
    expect: /tmp
  - name: export puts a variable in the environment children inherit
    run: |
      printf 'export GREETING=hello\nenv | grep GREETING\n' | cy-run /home/learner/lab/project-shell/shell
    expect: GREETING=hello
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > builtins.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include "shell.h"

  int is_builtin(const char *name) {
      return strcmp(name, "cd") == 0 || strcmp(name, "exit") == 0 ||
             strcmp(name, "export") == 0 || strcmp(name, "pwd") == 0 ||
             strcmp(name, "jobs") == 0 || strcmp(name, "fg") == 0 || strcmp(name, "bg") == 0;
  }

  static int builtin_cd(char **argv, size_t argc) {
      const char *dir = argc > 1 ? argv[1] : getenv("HOME");
      if (!dir) dir = "/";
      if (chdir(dir) != 0) {
          fprintf(stderr, "cd: %s: no such directory\n", dir);
          return 1;
      }
      return 0;
  }

  static int builtin_export(char **argv, size_t argc) {
      for (size_t i = 1; i < argc; i++) {
          char *eq = strchr(argv[i], '=');
          if (eq) {
              *eq = '\0';
              setenv(argv[i], eq + 1, 1);
              *eq = '=';
          } else if (!getenv(argv[i])) {
              setenv(argv[i], "", 1);
          }
      }
      return 0;
  }

  static int builtin_pwd(void) {
      char cwd[4096];
      if (getcwd(cwd, sizeof cwd)) { printf("%s\n", cwd); return 0; }
      perror("pwd");
      return 1;
  }

  int run_builtin(char **argv, size_t argc, shell *sh) {
      const char *name = argv[0];
      if (strcmp(name, "cd") == 0) return builtin_cd(argv, argc);
      if (strcmp(name, "pwd") == 0) return builtin_pwd();
      if (strcmp(name, "export") == 0) return builtin_export(argv, argc);
      if (strcmp(name, "exit") == 0) {
          sh->should_exit = 1;
          sh->exit_code = argc > 1 ? atoi(argv[1]) : sh->last_status;
          return sh->exit_code;
      }
      int r = jobs_builtin(argv, argc, sh);
      return r < 0 ? 0 : r;
  }
  C
  cy-build .
```

````mistakes
The mistake this lesson exists to prevent is making `cd` a child. `cdchild.c` forks, the child
changes directory, and the parent asks where it is afterwards. The buffers are a fixed 4096
bytes, because `PATH_MAX` is one of the POSIX names a strict C23 build hides:

```c
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    char before[4096], after[4096];
    getcwd(before, sizeof before);
    pid_t pid = fork();
    if (pid == 0) { chdir("/tmp"); _exit(0); }   /* cd runs in the child */
    waitpid(pid, nullptr, 0);
    getcwd(after, sizeof after);
    printf("before: %s\nafter:  %s\n", before, after);
    return 0;
}
```

Run from your home directory:

```console
$ gcc -std=c23 -Wall -Wextra cdchild.c -o cdchild
$ ./cdchild
before: /home/learner
after:  /home/learner
```

The child did `chdir("/tmp")` and then vanished, and the parent never moved. That is exactly what
would happen if `cd` were an external command, and exactly why it is a builtin that calls `chdir`
in the shell process itself.
````
