---
id: job-control
title: "Job control"
summary: "Run jobs in the background and foreground. Put each pipeline in its own process group, hand the terminal to the foreground group, and track background jobs so jobs, fg and bg can list and move them."
minutes: 20
objectives:
  - Put each pipeline in its own process group with setpgid in both parent and child
  - Hand the terminal to the foreground group with tcsetpgrp and take it back after
  - Track background jobs in a table and list, foreground and background them
sources:
  - title: "setpgid(2) manual page"
    url: https://man7.org/linux/man-pages/man2/setpgid.2.html
  - title: "tcsetpgrp(3) manual page"
    url: https://man7.org/linux/man-pages/man3/tcsetpgrp.3.html
resources:
  - title: "GNU libc manual: Implementing a Job Control Shell"
    url: https://www.gnu.org/software/libc/manual/html_node/Implementing-a-Shell.html
    kind: reference
    note: The canonical walkthrough of process groups, the terminal and job control.
---

Type `sleep 60 &` and the prompt comes straight back; type `sleep 60` without the `&` and it
does not, and Ctrl-C kills the sleep but not the shell. Both behaviors come from one mechanism:
**job control**, built on process groups and the one group that owns the terminal. This lesson
runs jobs in the background and the foreground, and adds the `jobs`, `fg` and `bg` builtins.
(This and the next two lessons do their work at a real terminal, so the grader drives them with
`cy-tty`, which types keys into the running shell.)

## A job is a process group

Every pipeline the shell runs becomes one **process group**: `ls | grep x | wc -l` is three
processes in a single group, so a signal can reach all of them at once. The shell puts them
there with **`setpgid`**, giving the group the id of its first process. The terminal keeps track
of exactly one **foreground process group**, the one allowed to read the keyboard and receive
Ctrl-C; the shell moves it with **`tcsetpgrp`**.

```text
   the terminal (/dev/pts/0)
     foreground group  <- gets keyboard signals, owns the terminal
     +-- the pipeline running "in front"
     background groups
     +-- jobs started with &
```

The shell sets the group in **both** the parent and the child after forking, a deliberate
double set so the group exists no matter which process is scheduled first. For a foreground job
the shell calls `tcsetpgrp` to hand the terminal to the job, waits for it, then calls `tcsetpgrp`
again to take the terminal back before it prints the next prompt.

```c
if (sh->interactive && pgid) {
    tcsetpgrp(sh->term_fd, pgid);         /* the job owns the terminal */
    /* waitpid(-pgid, ...) for the whole group */
    tcsetpgrp(sh->term_fd, sh->pgid);     /* the shell takes it back */
}
```

## Ignoring the signals the terminal sends

For this to work the shell itself must **ignore** the job-control signals, `SIGINT`, `SIGTSTP`,
`SIGTTOU` and friends, set to `SIG_IGN` at startup. Otherwise handing the terminal around would
stop the shell with `SIGTTOU`, and Ctrl-C at the prompt would kill it. Each child undoes this,
resetting the signals to their default with `jobs_reset_signals` after the fork, so programs you
run respond to Ctrl-C normally.

## Background jobs and the table

A job ended with `&` is not waited for. The shell records it in a **job table**, prints
`[1] 12345` (the job number and its group id), and returns to the prompt. `jobs` lists the
table; `fg` brings a job to the foreground and waits for it; `bg` is for the next lesson's
stopped jobs. Each prompt, the shell reaps any background job that has finished and prints
`[1]+ Done`.

## Running it

Started in the background, a job reports its number and the prompt returns; `jobs` shows it
running:

```console
$ /usr/bin/sleep 30 &
[1] 48399
$ jobs
[1]+  Running   /usr/bin/sleep 30
```

The `sleep` runs in its own group in the background, the shell kept its prompt, and `jobs` read
the table to show it. A foreground `fg 1` would hand it the terminal and wait.

```quiz
id: setpgid-both
question: "Why does the shell call `setpgid` on the new child in both the parent and the child after forking?"
options:
  - text: "So the group is set no matter which of the two runs first; whichever loses the race, the group still exists before it is needed."
    correct: true
    why: There is a race between the parent setting the child's group and the child exec'ing; setting it in both closes the race.
  - text: "Because setpgid only works when called twice."
    why: One call sets the group; the second is for the race, not a requirement of the call itself.
  - text: "Because the parent and child need different groups."
    why: They set the child into the same group; the double call is about timing, not two groups.
  - text: "To give the child two process group ids."
    why: A process has one group; the redundant call just guarantees the group is set in time.
explain: "There is a race: the parent wants the child in a group before giving that group the terminal, and the child wants it before it execs. Setting it in both means whoever runs first establishes the group."
```

```quiz
id: shell-ignores-sigttou
question: "Why must the shell set `SIGTTOU` to be ignored before it calls `tcsetpgrp`?"
options:
  - text: "Because changing the terminal's foreground group is an action that would otherwise stop the shell with SIGTTOU, as it is not the foreground group at that moment."
    correct: true
    why: tcsetpgrp counts as a background terminal operation from the shell's view; without ignoring SIGTTOU the shell would be stopped.
  - text: "Because SIGTTOU kills the shell outright."
    why: SIGTTOU stops rather than kills, and ignoring it is what lets tcsetpgrp proceed; the point stands that it must be ignored.
  - text: "Because tcsetpgrp sends SIGTTOU to the job, not the shell."
    why: The signal would hit the shell doing the terminal operation from a non-foreground group, which is why the shell ignores it.
  - text: "It does not matter; tcsetpgrp never raises a signal."
    why: tcsetpgrp from a background group does raise SIGTTOU, which is exactly why the shell ignores it first.
explain: "A process that is not in the foreground group and touches the terminal is stopped with SIGTTOU. The shell hands the terminal around constantly, so it ignores SIGTTOU to do so without stopping itself."
```

## Add job control

```task
id: write-jobs
title: Run background and foreground jobs
goal: |
  In `~/lab/project-shell/shell`, `jobs.c` has no job control: a background `&` just waits, and
  `jobs`, `fg` and `bg` do nothing. Rewrite `jobs.c` so, when interactive, `jobs_init` puts the
  shell in its own group, ignores the job-control signals, and takes the terminal;
  `jobs_foreground` hands the terminal to the job's group, waits for it, and takes it back;
  `jobs_register_background` records the job and prints `[n] pgid`; `jobs_reap` reports finished
  jobs; and `jobs_builtin` implements `jobs`, `fg` and `bg`. Stopped jobs come in the next lesson.
hints:
  - "`jobs_init` (interactive): `setpgid(0,0)`, set the job-control signals to `SIG_IGN`, then `tcsetpgrp(term_fd, pgid)`."
  - "Foreground: `tcsetpgrp` to the job, `waitpid(-pgid, ...)` until the group is done, then `tcsetpgrp` back to the shell."
  - "Keep a linked list of jobs with an id, the pgid and the command text; `jobs` walks it, `fg`/`bg` find by id."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/jobs.sh
  prepare_jobs
checks:
  - name: a background job keeps the prompt and jobs lists it running
    run: |
      cy-tty /home/learner/lab/project-shell/shell "$(printf '/usr/bin/sleep 20 &\nEnter\njobs\nEnter\nexit\nEnter\n')" | grep -qE 'Running.*/usr/bin/sleep' && echo yes || echo no
    expect: yes
  - name: the background job announces its job number
    run: |
      cy-tty /home/learner/lab/project-shell/shell "$(printf '/usr/bin/sleep 20 &\nEnter\nexit\nEnter\n')" | grep -qE '^\[1\]' && echo yes || echo no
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

  static job *add_job(shell *sh, pid_t pgid, const char *cmd) {
      job *j = calloc(1, sizeof *j);
      j->id = sh->next_job_id++;
      j->pgid = pgid;
      j->cmd = strdup(cmd);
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
      (void)cmd;
      if (!(sh->interactive && pgid)) {
          int status = 0;
          for (size_t i = 0; i < n; i++) {
              int st;
              if (waitpid(pids[i], &st, 0) >= 0 && i == n - 1) status = status_of(st);
          }
          return status;
      }
      tcsetpgrp(sh->term_fd, pgid);
      int status = 0, live = (int)n;
      while (live > 0) {
          int st;
          pid_t w = waitpid(-pgid, &st, 0);
          if (w < 0) break;
          live--;
          if (w == pids[n - 1]) status = status_of(st);
      }
      tcsetpgrp(sh->term_fd, sh->pgid);
      return status;
  }

  int jobs_register_background(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd) {
      (void)pids; (void)n;
      if (!sh->interactive) {
          int st = 0;
          for (size_t i = 0; i < n; i++) waitpid(pids[i], &st, 0);
          return 0;
      }
      job *j = add_job(sh, pgid, cmd);
      printf("[%d] %d\n", j->id, (int)pgid);
      return 0;
  }

  void jobs_reap(shell *sh) {
      job *j = sh->jobs;
      while (j) {
          job *next = j->next;
          int st; pid_t w;
          while ((w = waitpid(-j->pgid, &st, WNOHANG)) > 0) { }
          if (w < 0) { printf("[%d]+  Done      %s\n", j->id, j->cmd); remove_job(sh, j); }
          j = next;
      }
  }

  static int do_fg(shell *sh, int id) {
      job *j = find_job(sh, id);
      if (!j) { fprintf(stderr, "fg: no such job\n"); return 1; }
      printf("%s\n", j->cmd);
      pid_t pgid = j->pgid;
      tcsetpgrp(sh->term_fd, pgid);
      kill(-pgid, SIGCONT);
      int status = 0;
      for (;;) { int st; pid_t w = waitpid(-pgid, &st, 0); if (w < 0) break; status = status_of(st); }
      tcsetpgrp(sh->term_fd, sh->pgid);
      remove_job(sh, find_job(sh, id));
      return status;
  }

  static int do_bg(shell *sh, int id) {
      job *j = find_job(sh, id);
      if (!j) { fprintf(stderr, "bg: no such job\n"); return 1; }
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
The reason the shell sets the group in both processes is a race, and you can see it by setting it
in only the parent, late. Here the parent lets the child exec first, then tries to set its group,
and the kernel refuses because the child is no longer the shell's to reparent into a group:

```c
pid_t pid = fork();
if (pid == 0) { execlp("true", "true", nullptr); _exit(127); }
usleep(50000);                       /* let the child exec first */
if (setpgid(pid, pid) < 0)           /* too late */
    printf("setpgid: %s\n", strerror(errno));
```

```console
$ ./demo
setpgid: Permission denied
```

`setpgid` on a child fails once that child has called `exec` (it is `EACCES`, "Permission
denied"). The shell cannot rely on winning the race, so it sets the group in the child too,
*before* the exec, and in the parent, so the group is always established in time whichever
process the scheduler runs first.
````
