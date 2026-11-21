---
id: signals-and-stops
title: "Signals and stops"
summary: "Handle Ctrl-C and Ctrl-Z. Wait for a foreground job with WUNTRACED so a stop is noticed, record stopped jobs, and let bg and fg resume them with SIGCONT."
minutes: 18
objectives:
  - Catch a stopped foreground job by waiting with WUNTRACED
  - Record a stopped job and report it, distinct from a running one
  - Resume a stopped job in the background or foreground with SIGCONT
sources:
  - title: "waitpid and WUNTRACED: wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
  - title: "SIGTSTP and SIGCONT: signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
resources:
  - title: "The Linux Programming Interface: job control and stop signals"
    url: https://man7.org/tlpi/
    kind: book
    note: How WUNTRACED, stopped states and SIGCONT fit together in a shell.
---

Press Ctrl-Z while a program runs and it freezes, the prompt returns, and `fg` thaws it. The job
is not dead. It is *stopped*, paused by `SIGTSTP`, and it can be resumed exactly where it left
off. The last lesson's shell could not see a stop at all, because its wait did not ask to be told
about one. This lesson adds stopped jobs, noticing them, listing them, and resuming them with
`fg` and `bg`.

## WUNTRACED: ask wait about stops

When the foreground job is stopped by Ctrl-Z, the shell is sitting in `waitpid`. By default
`waitpid` returns only when a child exits, so a stop goes unnoticed and the shell hangs waiting
for an exit that will not come until the job is resumed. The fix is one flag, `WUNTRACED`, which
tells `waitpid` to return for a child that has stopped as well as one that has exited. In the
finished `jobs.c` the foreground wait reads:

```c
pid_t w = waitpid(-pgid, &st, WUNTRACED);
if (WIFSTOPPED(st)) {                 /* the job was stopped, not finished */
    job *j = add_job(sh, pgid, cmd, 1);
    printf("\n[%d]+  Stopped   %s\n", j->id, cmd);
    return 148;                       /* 128 + SIGTSTP */
}
```

`WIFSTOPPED(status)` is how you tell a stop from an exit after `waitpid` returns. On a stop the
shell takes the terminal back, records the job as stopped in the table, prints `[1]+ Stopped`,
and returns to the prompt, leaving the job paused in the background.

## Resuming: SIGCONT, fg and bg

A stopped job is resumed by sending it `SIGCONT`. The two builtins differ only in what they do
around that:

- `bg` sends `SIGCONT` to the job's group and leaves it in the background. It keeps running, the
  shell keeps the terminal, and the prompt stays.
- `fg` hands the terminal back to the job with `tcsetpgrp`, sends `SIGCONT`, and waits for it
  again, with `WUNTRACED`, so it can be stopped a second time.

```text
   running --Ctrl-Z (SIGTSTP)--> stopped --bg (SIGCONT)--> running in background
                                     |
                                     +----fg (SIGCONT + terminal + wait)--> running in foreground
```

The `jobs` listing now shows each job as `Running` or `Stopped`, read straight from the flag the
wait set.

## Running it

With the task below finished, Ctrl-Z stops the foreground sleep, `jobs` shows it stopped, and
`bg` resumes it, after which `jobs` shows it running again. `cy-tty` sends exactly those keys.
`C-z` is its name for Ctrl-Z, and `sleep 0.6` lines give the screen time to settle first:

```console
$ cy-tty ~/lab/project-shell/shell "$(printf '/usr/bin/sleep 30\nEnter\nsleep 0.6\nC-z\nsleep 0.6\njobs\nEnter\nbg\nEnter\njobs\nEnter\nexit\nEnter\n')"
sh$ /usr/bin/sleep 30
^Z
[1]+  Stopped   /usr/bin/sleep 30
sh$ jobs
[1]+  Stopped   /usr/bin/sleep 30
sh$ bg
[1]+  /usr/bin/sleep 30 &
sh$ jobs
[1]+  Running   /usr/bin/sleep 30
sh$ exit
```

The `^Z` is the terminal echoing the key. The Ctrl-Z stopped the job, and the shell caught it
because it waited with `WUNTRACED`. `bg` sent `SIGCONT`, and the job ran on in the background.

```quiz
id: why-wuntraced
question: "Without `WUNTRACED`, what happens when the foreground job is stopped with Ctrl-Z?"
options:
  - text: "`waitpid` does not return for the stop, so the shell stays blocked in the wait and the prompt never comes back."
    correct: true
    why: By default waitpid returns only on exit, so a stopped child leaves it blocked and the shell hangs until the job is resumed and exits.
  - text: "`waitpid` returns an error immediately."
    why: It does not fail. It does not return for a stop, so the shell keeps waiting.
  - text: "The job is killed instead of stopped."
    why: Ctrl-Z stops the job, and the missing flag only changes whether the shell is told about it.
  - text: "The shell is stopped too."
    why: The shell ignores SIGTSTP, and it stays blocked in waitpid because it was not told about the stop.
explain: "`waitpid` reports a stopped child only when asked with `WUNTRACED`. Without it, the shell waits for an exit that will not come while the job is merely paused, so it hangs."
```

```quiz
id: fg-vs-bg
question: "A job is stopped. What is the difference between `bg` and `fg` resuming it?"
options:
  - text: "Both send SIGCONT, but `bg` leaves it in the background while `fg` also hands it the terminal and waits for it."
    correct: true
    why: SIGCONT resumes the process either way, and fg also gives it the terminal and blocks the shell on it.
  - text: "`bg` restarts the job from the beginning, `fg` continues it."
    why: Neither restarts the job, and SIGCONT continues it from where it stopped in both cases.
  - text: "`fg` sends SIGCONT and `bg` sends SIGINT."
    why: Both send SIGCONT to resume, and bg does not interrupt the job.
  - text: "`bg` kills the job and `fg` keeps it."
    why: bg resumes the job in the background without killing it.
explain: "Resuming is `SIGCONT` in both cases. `fg` also gives the job the terminal with `tcsetpgrp` and waits for it, while `bg` leaves it running in the background."
```

## Add stop handling

```task
id: write-stops
title: Catch and resume stopped jobs
goal: |
  In `~/lab/project-shell/shell`, `jobs.c` has job control but no stop handling. A Ctrl-Z
  freezes the foreground job and the shell hangs in `waitpid`. Rewrite `jobs.c` so the
  foreground wait uses `WUNTRACED` and, on `WIFSTOPPED`, records the job as stopped, prints
  `[n]+ Stopped`, and returns to the prompt. Make `jobs` show `Stopped` vs `Running`, `bg` send
  `SIGCONT` and leave the job in the background, and `fg` resume with the terminal and wait again.
hints:
  - "In the foreground loop, `waitpid(-pgid, &st, WUNTRACED)` and break out on `WIFSTOPPED(st)`, adding the job with its stopped flag set."
  - "`bg` does `kill(-pgid, SIGCONT)` and clears the stopped flag, and the job stays in the table and runs in the background."
  - "`fg` does `tcsetpgrp` to the job, `SIGCONT`, then `waitpid(-pgid, &st, WUNTRACED)` so it can stop again."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/signals.sh
  prepare_signals
checks:
  - name: Ctrl-Z stops the foreground job and the shell catches it
    run: |
      cy-tty /home/learner/lab/project-shell/shell "$(printf '/usr/bin/sleep 30\nEnter\nsleep 0.6\nC-z\njobs\nEnter\nexit\nEnter\n')" | grep -qE 'Stopped.*/usr/bin/sleep' && echo yes || echo no
    expect: yes
  - name: bg resumes a stopped job in the background
    run: |
      cy-tty /home/learner/lab/project-shell/shell "$(printf '/usr/bin/sleep 30\nEnter\nsleep 0.6\nC-z\nbg\nEnter\njobs\nEnter\nexit\nEnter\n')" | grep -qE 'Running.*/usr/bin/sleep' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > jobs.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <signal.h>
  #include <unistd.h>
  #include <termios.h>
  #include <sys/wait.h>
  #include "shell.h"

  struct job {
      int    id;
      pid_t  pgid;
      char  *cmd;
      int    stopped;
      struct job *next;
  };

  static int status_of(int st) {
      if (WIFEXITED(st)) return WEXITSTATUS(st);
      if (WIFSIGNALED(st)) return 128 + WTERMSIG(st);
      return 0;
  }

  static job *add_job(shell *sh, pid_t pgid, const char *cmd, int stopped) {
      job *j = calloc(1, sizeof *j);
      j->id = sh->next_job_id++;
      j->pgid = pgid;
      j->cmd = strdup(cmd);
      j->stopped = stopped;
      j->next = sh->jobs;
      sh->jobs = j;
      return j;
  }

  static job *find_job(shell *sh, int id) {
      for (job *j = sh->jobs; j; j = j->next)
          if (id == 0 || j->id == id) return j;
      return nullptr;
  }

  static void remove_job(shell *sh, job *target) {
      job **pp = &sh->jobs;
      while (*pp) {
          if (*pp == target) { *pp = target->next; free(target->cmd); free(target); return; }
          pp = &(*pp)->next;
      }
  }

  void jobs_reset_signals(void) {
      signal(SIGINT, SIG_DFL); signal(SIGQUIT, SIG_DFL); signal(SIGTSTP, SIG_DFL);
      signal(SIGTTIN, SIG_DFL); signal(SIGTTOU, SIG_DFL);
  }

  void jobs_init(shell *sh) {
      sh->term_fd = STDIN_FILENO;
      sh->next_job_id = 1;
      if (!sh->interactive) { sh->pgid = getpgrp(); return; }
      sh->pgid = getpid();
      setpgid(sh->pgid, sh->pgid);
      signal(SIGINT, SIG_IGN); signal(SIGQUIT, SIG_IGN); signal(SIGTSTP, SIG_IGN);
      signal(SIGTTIN, SIG_IGN); signal(SIGTTOU, SIG_IGN);
      tcsetpgrp(sh->term_fd, sh->pgid);
  }

  int jobs_foreground(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd) {
      if (!(sh->interactive && pgid)) {
          int status = 0;
          for (size_t i = 0; i < n; i++) {
              int st;
              if (waitpid(pids[i], &st, 0) >= 0 && i == n - 1) status = status_of(st);
          }
          return status;
      }
      tcsetpgrp(sh->term_fd, pgid);
      int status = 0, live = (int)n, stopped = 0;
      while (live > 0) {
          int st;
          pid_t w = waitpid(-pgid, &st, WUNTRACED);
          if (w < 0) break;
          if (WIFSTOPPED(st)) { stopped = 1; break; }
          live--;
          if (w == pids[n - 1]) status = status_of(st);
      }
      tcsetpgrp(sh->term_fd, sh->pgid);
      if (stopped) {
          job *j = add_job(sh, pgid, cmd, 1);
          printf("\n[%d]+  Stopped   %s\n", j->id, cmd);
          return 148;
      }
      return status;
  }

  int jobs_register_background(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd) {
      (void)pids; (void)n;
      if (!sh->interactive) {
          int st = 0;
          for (size_t i = 0; i < n; i++) waitpid(pids[i], &st, 0);
          return 0;
      }
      job *j = add_job(sh, pgid, cmd, 0);
      printf("[%d] %d\n", j->id, (int)pgid);
      return 0;
  }

  void jobs_reap(shell *sh) {
      job *j = sh->jobs;
      while (j) {
          job *next = j->next;
          int st; pid_t w; int done = 0;
          while ((w = waitpid(-j->pgid, &st, WNOHANG | WUNTRACED)) > 0) {
              if (WIFSTOPPED(st)) j->stopped = 1;
          }
          if (w < 0) done = 1;
          if (done) { printf("[%d]+  Done      %s\n", j->id, j->cmd); remove_job(sh, j); }
          j = next;
      }
  }

  static int do_fg(shell *sh, int id) {
      job *j = find_job(sh, id);
      if (!j) { fprintf(stderr, "fg: no such job\n"); return 1; }
      printf("%s\n", j->cmd);
      tcsetpgrp(sh->term_fd, j->pgid);
      if (j->stopped) { kill(-j->pgid, SIGCONT); j->stopped = 0; }
      pid_t pgid = j->pgid;
      int status = 0, stopped = 0;
      for (;;) {
          int st;
          pid_t w = waitpid(-pgid, &st, WUNTRACED);
          if (w < 0) break;
          if (WIFSTOPPED(st)) { stopped = 1; break; }
          status = status_of(st);
      }
      tcsetpgrp(sh->term_fd, sh->pgid);
      if (stopped) {
          job *s = find_job(sh, id);
          if (s) { s->stopped = 1; printf("\n[%d]+  Stopped   %s\n", s->id, s->cmd); }
          return 148;
      }
      remove_job(sh, find_job(sh, id));
      return status;
  }

  static int do_bg(shell *sh, int id) {
      job *j = find_job(sh, id);
      if (!j) { fprintf(stderr, "bg: no such job\n"); return 1; }
      j->stopped = 0;
      kill(-j->pgid, SIGCONT);
      printf("[%d]+  %s &\n", j->id, j->cmd);
      return 0;
  }

  int jobs_builtin(char **argv, size_t argc, shell *sh) {
      if (strcmp(argv[0], "jobs") == 0) {
          for (job *j = sh->jobs; j; j = j->next)
              printf("[%d]+  %-8s  %s\n", j->id, j->stopped ? "Stopped" : "Running", j->cmd);
          return 0;
      }
      if (strcmp(argv[0], "fg") == 0) return do_fg(sh, argc > 1 ? atoi(argv[1]) : 0);
      if (strcmp(argv[0], "bg") == 0) return do_bg(sh, argc > 1 ? atoi(argv[1]) : 0);
      return -1;
  }
  C
  cy-build .
```

````mistakes
Leave `WUNTRACED` off the wait and a stop is invisible. The child stops, but `waitpid` keeps
waiting for an exit, so the whole shell freezes. In `nostop.c` a child stops itself and the
parent waits without the flag:

```c
#include <signal.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid == 0) { raise(SIGSTOP); _exit(0); }   /* the child stops itself */
    int st;
    waitpid(pid, &st, 0);                          /* no WUNTRACED: never returns for the stop */
    printf("done\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra nostop.c -o nostop
$ timeout 3 ./nostop; echo "exit: $?"
exit: 124
```

No "done", and `timeout` killed it after three seconds. The parent was blocked in `waitpid`,
because the child stopped instead of exiting and the wait was never told to report a stop. The
child does not linger either. With its parent gone, it is a stopped process in an orphaned
process group, so the kernel sends it `SIGHUP` and `SIGCONT`, and it ends. Adding `WUNTRACED` is
what makes the shell notice Ctrl-Z and return to its prompt instead of hanging behind a frozen
job.
````
