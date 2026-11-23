---
id: pipelines
title: "Running pipelines"
summary: "Run a whole pipeline: fork one child per command, wire each one's output to the next one's input with a pipe and dup2, and evaluate the && and || lists between pipelines."
minutes: 20
objectives:
  - Create a pipe and redirect a child's stdout or stdin onto it with dup2
  - Fork one child per stage and close every pipe end the stage does not use
  - Evaluate && and || lists by the exit status of the pipeline before them
sources:
  - title: "pipe(2) manual page"
    url: https://man7.org/linux/man-pages/man2/pipe.2.html
  - title: "dup2: dup(2) manual page"
    url: https://man7.org/linux/man-pages/man2/dup.2.html
resources:
  - title: "The Linux Programming Interface: pipes and FIFOs"
    url: https://man7.org/tlpi/
    kind: book
    note: The reference treatment of pipes, the pipe buffer, and why ends must be closed.
---

The single command from lesson one is the base case. A shell earns its name with the pipe.
`ls | grep .c | wc -l` runs three programs at once, each one's output feeding the next one's
input, and the shell is what wires them together. This lesson runs a whole *pipeline*, and while
it is in there, evaluates the `&&` and `||` lists the parser built.

## A pipe is a pair of file descriptors

A *pipe* is a one-way channel in the kernel with two ends, returned by `pipe()` as two file
descriptors, `fd[0]` to read from and `fd[1]` to write to. Anything written to `fd[1]` can be
read from `fd[0]`. To connect two programs, the shell makes a pipe, then arranges for the first
program's standard output to be `fd[1]` and the second program's standard input to be `fd[0]`.
That rewiring is `dup2`. `dup2(fd[1], 1)` makes file descriptor `1`, standard output, refer to the
same thing as `fd[1]`.

```text
   echo hi                       tr a-z A-Z
   +---------+    pipe fd         +-----------+
   | stdout 1|---> [1] write  ... [0] read --->| stdin 0 |
   +---------+                                 +-----------+
         dup2(fd[1], 1)                   dup2(fd[0], 0)
```

Each stage is a forked child. In the child, the shell `dup2`s the right pipe ends onto `0` and
`1`, closes the pipe's original descriptors, and execs the program. The program has no idea a
pipe is involved. It reads standard input and writes standard output as always.

## Close every end you do not use

The rule that trips everyone is that every process must close every pipe end it is not using.
A pipe's reader sees end-of-input only when all write ends are closed. If the shell forks the
reader but keeps the write end open itself, the reader waits forever for an EOF that cannot come,
and the pipeline hangs. So the loop closes the write end in the parent right after forking the
stage that uses it, and each child closes the ends it duplicated before exec. In the finished
`exec.c` the loop reads:

```c
for (size_t i = 0; i < n; i++) {
    int pipefd[2] = { -1, -1 };
    if (i + 1 < n) pipe(pipefd);          /* a pipe to the next stage */
    pid_t pid = fork();
    if (pid == 0) {                       /* the child */
        if (prev_read != -1) { dup2(prev_read, 0); close(prev_read); }
        if (pipefd[1] != -1) { dup2(pipefd[1], 1); close(pipefd[1]); }
        if (pipefd[0] != -1) close(pipefd[0]);
        /* expand and execvp argv[0] */
    }
    if (prev_read != -1) close(prev_read);   /* the parent drops the ends it is done with */
    if (pipefd[1] != -1) close(pipefd[1]);
    prev_read = pipefd[0];                    /* the next stage reads from here */
}
```

## && and ||, decided by exit status

With a whole line parsed into a tree, running a job means walking its pipelines and deciding,
between each pair, whether to run the next. `a && b` runs `b` only if `a` succeeded, with exit
status 0, and `a || b` runs `b` only if `a` failed. The executor keeps the running status and
consults the operator the parser recorded:

```c
int status = run_pipeline(&j->pipes[0], sh, background);
for (size_t i = 1; i < j->npipe; i++) {
    op_kind op = j->ops[i - 1];
    if ((op == OP_AND && status == 0) || (op == OP_OR && status != 0))
        status = run_pipeline(&j->pipes[i], sh, 0);
}
```

## Running it

With the task below finished, the pipeline carries data from stage to stage, and the lists
short-circuit:

```console
$ printf 'echo hi | tr a-z A-Z\n' | cy-run ~/lab/project-shell/shell
HI
$ printf 'true && echo ran\nfalse && echo skipped\nfalse || echo recovered\n' | cy-run ~/lab/project-shell/shell
ran
recovered
```

`echo hi`'s output flowed through the pipe into `tr`, which upper-cased it. `true && echo ran`
ran the echo, `false && echo skipped` did not, and `false || echo recovered` did.

```quiz
id: pipe-ends
question: "A shell forks the reader end of a pipe but never closes the write end in the parent. What happens?"
options:
  - text: "The reader never sees end-of-input and the pipeline hangs, because a read end gets EOF only once every write end is closed."
    correct: true
    why: The parent still holds a write end open, so the kernel never signals EOF to the reader, which waits forever.
  - text: "The reader gets an error immediately."
    why: There is no error. The reader blocks waiting for data or EOF that never comes.
  - text: "The data is duplicated to both the parent and the reader."
    why: The parent is not reading, and holding the write end open only prevents the reader's EOF.
  - text: "Nothing, because unused ends are closed automatically."
    why: Descriptors are not closed automatically here. The shell must close them, which is the discipline pipes demand.
explain: "A read end reports EOF only when all write ends are closed. An unclosed write end in the parent keeps the reader blocked forever, so the shell closes every end it does not use."
```

```quiz
id: short-circuit
question: "The line is `make && ./run || echo failed`. `make` fails and exits non-zero. What runs?"
options:
  - text: "`echo failed` runs, and `./run` does not."
    correct: true
    why: make failed, so && skips ./run, and the left side as a whole failed, so || runs echo failed.
  - text: "`./run` runs because the line continues left to right."
    why: "`&&` runs its right side only when the left succeeded, and make failed, so ./run is skipped."
  - text: "Nothing runs after make."
    why: "`||` runs its right side when the left failed, and make's failure makes the left side fail, so echo failed runs."
  - text: "Both `./run` and `echo failed` run."
    why: "`./run` is skipped by the failed `&&`, so only echo failed runs."
explain: "`&&` skips `./run` because `make` failed. The left side of `||` has therefore failed, so `||` runs `echo failed`."
```

## Run the pipeline

```task
id: run-pipelines
title: Wire commands together with pipes
goal: |
  In `~/lab/project-shell/shell`, `exec.c` still runs only the first command of a line. Rewrite
  it to run whole pipelines and lists. Fork one child per command in a pipeline, connect each
  stage's output to the next stage's input with `pipe` and `dup2`, close every unused end, and
  wait for the pipeline. Then evaluate `&&` and `||` between pipelines by the previous
  pipeline's exit status. Redirections are still in the tree but not applied yet, and the next
  lesson adds them.
hints:
  - "Keep the read end of the previous stage's pipe in a variable, and the next child `dup2`s it onto fd 0."
  - "In the parent, close the write end right after forking the stage that uses it, and close the previous read end."
  - "Walk the pipelines with the `ops` array, running the next one only on `OP_AND` with status 0 or `OP_OR` with status non-zero."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/pipelines.sh
  prepare_pipelines
checks:
  - name: a pipeline carries data from stage to stage
    run: |
      printf 'echo hello | tr a-z A-Z | tr -d L\n' | cy-run /home/learner/lab/project-shell/shell
    expect: HEO
  - name: a three-stage pipeline counts correctly
    run: |
      printf 'printf "a\\nb\\nc\\n" | grep -v b | wc -l\n' | cy-run /home/learner/lab/project-shell/shell
    expect: "2"
  - name: the and-or lists short-circuit on exit status
    run: |
      printf 'true && echo ran\nfalse || echo recovered\nfalse && echo skipped\n' | cy-run /home/learner/lab/project-shell/shell
    expect: |-
      ran
      recovered
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > exec.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include <sys/wait.h>
  #include "shell.h"

  static char *pipeline_text(const pipeline *pl) {
      size_t cap = 64, len = 0;
      char *s = malloc(cap);
      s[0] = '\0';
      for (size_t i = 0; i < pl->ncmd; i++) {
          for (size_t w = 0; w < pl->cmds[i].nword; w++) {
              const char *word = pl->cmds[i].words[w].text;
              size_t need = len + strlen(word) + 4;
              if (need > cap) { cap = need * 2; s = realloc(s, cap); }
              if (len) s[len++] = ' ';
              len += (size_t)sprintf(s + len, "%s", word);
          }
          if (i + 1 < pl->ncmd) { if (len + 3 > cap) { cap += 8; s = realloc(s, cap); } s[len++] = ' '; s[len++] = '|'; s[len] = '\0'; }
      }
      return s;
  }

  static int run_pipeline(pipeline *pl, shell *sh, int background) {
      size_t n = pl->ncmd;

      if (n == 1 && !background) {
          size_t argc;
          char **argv = expand_words(&pl->cmds[0], sh, &argc);
          if (argc > 0 && is_builtin(argv[0])) {
              int st = run_builtin(argv, argc, sh);
              free_argv(argv);
              sh->last_status = st;
              return st;
          }
          free_argv(argv);
      }

      pid_t *pids = calloc(n, sizeof *pids);
      pid_t pgid = 0;
      int prev_read = -1;
      fflush(stdout);
      for (size_t i = 0; i < n; i++) {
          int pipefd[2] = { -1, -1 };
          if (i + 1 < n && pipe(pipefd) < 0) { perror("pipe"); break; }
          pid_t pid = fork();
          if (pid == 0) {
              if (sh->interactive) { setpgid(0, pgid); jobs_reset_signals(); }
              if (prev_read != -1) { dup2(prev_read, 0); close(prev_read); }
              if (pipefd[1] != -1) { dup2(pipefd[1], 1); close(pipefd[1]); }
              if (pipefd[0] != -1) close(pipefd[0]);
              size_t argc;
              char **argv = expand_words(&pl->cmds[i], sh, &argc);
              if (argc == 0) _exit(0);
              if (is_builtin(argv[0])) _exit(run_builtin(argv, argc, sh));
              execvp(argv[0], argv);
              fprintf(stderr, "%s: command not found\n", argv[0]);
              _exit(127);
          }
          pids[i] = pid;
          if (sh->interactive) { if (pgid == 0) pgid = pid; setpgid(pid, pgid); }
          if (prev_read != -1) close(prev_read);
          if (pipefd[1] != -1) close(pipefd[1]);
          prev_read = pipefd[0];
      }
      if (prev_read != -1) close(prev_read);

      char *text = pipeline_text(pl);
      int status = background ? jobs_register_background(sh, pids, n, pgid, text)
                              : jobs_foreground(sh, pids, n, pgid, text);
      free(text);
      free(pids);
      sh->last_status = status;
      return status;
  }

  static void run_job(job_spec *j, shell *sh) {
      int single_bg = j->background && j->npipe == 1;
      int status = run_pipeline(&j->pipes[0], sh, single_bg);
      for (size_t i = 1; i < j->npipe; i++) {
          op_kind op = j->ops[i - 1];
          if ((op == OP_AND && status == 0) || (op == OP_OR && status != 0))
              status = run_pipeline(&j->pipes[i], sh, 0);
      }
  }

  int run_program(program *p, shell *sh) {
      if (!p->ok) { fprintf(stderr, "shell: %s\n", p->error); sh->last_status = 2; return 2; }
      for (size_t i = 0; i < p->njob && !sh->should_exit; i++)
          run_job(&p->jobs[i], sh);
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
Leave a pipe end open and the pipeline hangs with no error at all. In `pipehang.c` the parent
forks `wc -l` to read a pipe, writes two lines into it, but forgets to close its own copy of the
write end, so `wc` never sees EOF:

```c
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int fd[2];
    pipe(fd);
    pid_t pid = fork();
    if (pid == 0) {                       /* the child becomes wc, reading the pipe */
        dup2(fd[0], 0);
        close(fd[0]);
        close(fd[1]);
        execlp("wc", "wc", "-l", nullptr);
        _exit(127);
    }
    write(fd[1], "one\ntwo\n", 8);
    close(fd[0]);
    /* forgot close(fd[1]); the parent still holds the write end open */
    waitpid(pid, nullptr, 0);
    printf("done\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra pipehang.c -o pipehang
$ timeout 3 ./pipehang; echo "exit: $?"
exit: 124
```

No count, no "done", and `timeout` had to kill it after three seconds, with exit 124 being
`timeout` reporting the kill. `wc` is blocked forever on a read end whose EOF can never arrive,
and the parent is blocked in `waitpid` for `wc`. Replace the comment line with `close(fd[1]);`
and the same program prints `2`, then `done`, and exits 0. The fix is the discipline in the loop
above. The instant a descriptor is no longer needed in a process, close it.
````
