---
id: redirections
title: "Redirections"
summary: "Send a command's input and output to files. Open the file, and in the child point standard input or output at it with dup2 before the exec, so the program reads or writes the file without knowing."
minutes: 16
objectives:
  - Apply input, output and append redirections by opening a file and dup2-ing it onto fd 0 or 1
  - Choose the right open flags for truncating, appending and reading
  - Apply redirections in the child, after the pipe wiring and before the exec
sources:
  - title: "open(2) manual page"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "dup2: dup(2) manual page"
    url: https://man7.org/linux/man-pages/man2/dup.2.html
resources:
  - title: "The Linux Programming Interface: file I/O and redirection"
    url: https://man7.org/tlpi/
    kind: book
    note: The reference on open flags, file descriptors and duplicating them.
---

`sort < data > sorted` runs `sort` with its input coming from `data` and its output going to
`sorted`, and `sort` itself does nothing special. It reads standard input and writes standard
output, exactly as always. The shell is what connects those streams to files. The parser already
put the `<` and `>` into the tree as redirections, and this lesson applies them, with the same
`dup2` trick the pipeline used, pointed at files instead of pipes.

## Open the file, then dup2 it onto the stream

A redirection is two steps. First `open` the file, which returns a new file descriptor. Then
`dup2` that descriptor onto `0`, standard input, or `1`, standard output, so the program's stream
now refers to the file. The flags passed to `open` are what make the three redirections
different:

```text
   <  file     open(file, O_RDONLY)                        read from it, must exist
   >  file     open(file, O_WRONLY | O_CREAT | O_TRUNC)    create or empty it, write
   >> file     open(file, O_WRONLY | O_CREAT | O_APPEND)   create or keep it, write at the end
```

`O_CREAT` makes the file if it is not there, with the mode `0644`, the usual rw-r--r--, which
the process's umask can only take bits away from. `O_TRUNC` empties an existing file so `>`
overwrites, and `O_APPEND` keeps the contents and writes after them so `>>` adds. Input
redirection opens read-only and does not create, so `< missing` is an error, because there is
nothing to read. The output case in the finished `exec.c` reads:

```c
if (r->kind == R_OUT) {
    fd = open(r->target, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { fprintf(stderr, "%s: cannot open\n", r->target); _exit(1); }
    dup2(fd, 1);            /* standard output now refers to the file */
    close(fd);             /* the extra descriptor is no longer needed */
}
```

## Where it happens: the child, after the pipes

Redirections are applied in the child, after the pipe wiring and just before the exec. The
order matters. A pipeline stage first `dup2`s its pipe ends onto `0` and `1`, then applies
redirections, so an explicit `> file` on a stage wins over the pipe. Because this runs in the
forked child, a failed `open` ends only that child with `_exit`, and the shell itself is
untouched. The program the child execs inherits descriptors `0` and `1` already pointing at the
files, and never knows a redirection happened.

## Running it

With the task below finished, output goes to the file instead of the screen, append adds to it,
and input comes from the file:

```console
$ printf 'echo one > /tmp/r\necho two >> /tmp/r\necho loud\ncat /tmp/r\n' | cy-run ~/lab/project-shell/shell
loud
one
two
$ printf 'apple\nbanana\ncherry\n' > /tmp/in
$ printf 'wc -l < /tmp/in\n' | cy-run ~/lab/project-shell/shell
3
```

`echo one > /tmp/r` wrote nothing to the screen, because its output went to the file, so only
`loud` printed, and `cat` then showed the file holding both `one` and the appended `two`.
`wc -l < /tmp/in` counted the three lines of the file it was given as input.

```quiz
id: which-flags
question: "Which `open` flags does `>>` use, and why those?"
options:
  - text: "`O_WRONLY | O_CREAT | O_APPEND`, to write, create the file if absent, and add to the end instead of truncating."
    correct: true
    why: Append writes at the end and keeps existing contents, creating the file only if it does not yet exist.
  - text: "`O_WRONLY | O_CREAT | O_TRUNC`, the same as `>`."
    why: That truncates the file, which is `>`. Append must keep the contents, so it uses O_APPEND, not O_TRUNC.
  - text: "`O_RDONLY`, because redirection is about reading the file."
    why: "`>>` writes to the file, and O_RDONLY is for input redirection `<`."
  - text: "`O_WRONLY` alone, with no O_CREAT."
    why: Without O_CREAT, `>> newfile` would fail when the file does not exist, and append creates it if needed.
explain: "`>>` appends, with `O_WRONLY` to write, `O_CREAT` to make the file if it is not there, and `O_APPEND` so each write goes to the end instead of overwriting."
```

```quiz
id: redir-in-child
question: "Why are redirections applied in the forked child rather than in the shell before forking?"
options:
  - text: "So the dup2 affects only the command's descriptors, while the shell's own stdin and stdout stay as they are for the next command."
    correct: true
    why: The child is a separate process, so redirecting its 0 and 1 leaves the parent shell's streams untouched.
  - text: "Because dup2 cannot be called before fork."
    why: dup2 can be called anywhere. The reason is to confine the change to the child so the shell is not redirected too.
  - text: "Because open must run in a child process."
    why: open works in any process, and the placement is about which process's descriptors get changed.
  - text: "To make the redirection faster."
    why: It is not about speed. It is about not clobbering the shell's own standard streams.
explain: "Redirecting in the child changes only that command's descriptors. If the shell called dup2 onto its own fd 1 before forking, every later command's output would go to the file too."
```

## Apply the redirections

```task
id: apply-redirections
title: Send input and output to files
goal: |
  In `~/lab/project-shell/shell`, the pipeline runs but the redirections in the tree are
  ignored, so `echo hi > file` prints to the screen. Rewrite `exec.c` so the child applies each
  command's redirections after wiring the pipes and before the exec. Open the file with the
  right flags, `<` read-only, `>` create and truncate, `>>` create and append, and `dup2` it onto
  fd 0 for input or fd 1 for output. A failed open ends the child with a message. A single
  foreground builtin that redirects should save and restore its streams, and the starter shows how.
hints:
  - "`>` is `O_WRONLY | O_CREAT | O_TRUNC`, `>>` swaps `O_TRUNC` for `O_APPEND`, `<` is `O_RDONLY` with no create."
  - "After opening, `dup2(fd, 0)` for input or `dup2(fd, 1)` for output, then close the extra descriptor."
  - "Do it in the child, after the pipe dup2s, so an explicit redirection overrides the pipe."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/redir.sh
  prepare_redir
checks:
  - name: output and append go to the file, not the screen
    run: |
      rm -f /tmp/shell_r5
      printf 'echo one > /tmp/shell_r5\necho two >> /tmp/shell_r5\necho loud\ncat /tmp/shell_r5\n' | cy-run /home/learner/lab/project-shell/shell
    expect: |-
      loud
      one
      two
  - name: input comes from the file
    run: |
      printf 'apple\nbanana\ncherry\n' > /tmp/shell_in5
      printf 'wc -l < /tmp/shell_in5\n' | cy-run /home/learner/lab/project-shell/shell
    expect: "3"
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > exec.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <sys/wait.h>
  #include <sys/mman.h>
  #include "shell.h"

  static void apply_child_redirs(const command *c) {
      for (size_t i = 0; i < c->nredir; i++) {
          const redir *r = &c->redirs[i];
          int fd = -1;
          if (r->kind == R_IN) {
              fd = open(r->target, O_RDONLY);
              if (fd < 0) { fprintf(stderr, "%s: cannot open\n", r->target); _exit(1); }
              dup2(fd, 0);
          } else if (r->kind == R_OUT) {
              fd = open(r->target, O_WRONLY | O_CREAT | O_TRUNC, 0644);
              if (fd < 0) { fprintf(stderr, "%s: cannot open\n", r->target); _exit(1); }
              dup2(fd, 1);
          } else if (r->kind == R_APPEND) {
              fd = open(r->target, O_WRONLY | O_CREAT | O_APPEND, 0644);
              if (fd < 0) { fprintf(stderr, "%s: cannot open\n", r->target); _exit(1); }
              dup2(fd, 1);
          } else if (r->kind == R_HEREDOC) {
              fd = memfd_create("heredoc", 0);
              const char *body = r->heredoc ? r->heredoc : "";
              if (fd >= 0) {
                  if (write(fd, body, strlen(body)) < 0) _exit(1);
                  lseek(fd, 0, SEEK_SET);
                  dup2(fd, 0);
              }
          }
          if (fd >= 0) close(fd);
      }
  }

  static int run_builtin_redirected(const command *c, char **argv, size_t argc, shell *sh) {
      int saved_in = dup(0), saved_out = dup(1);
      for (size_t i = 0; i < c->nredir; i++) {
          const redir *r = &c->redirs[i];
          int fd = -1;
          if (r->kind == R_IN) fd = open(r->target, O_RDONLY);
          else if (r->kind == R_OUT) fd = open(r->target, O_WRONLY | O_CREAT | O_TRUNC, 0644);
          else if (r->kind == R_APPEND) fd = open(r->target, O_WRONLY | O_CREAT | O_APPEND, 0644);
          if (fd < 0) { fprintf(stderr, "%s: cannot open\n", r->target); dup2(saved_in, 0); dup2(saved_out, 1); close(saved_in); close(saved_out); return 1; }
          dup2(fd, r->kind == R_IN ? 0 : 1);
          close(fd);
      }
      int st = run_builtin(argv, argc, sh);
      dup2(saved_in, 0); dup2(saved_out, 1);
      close(saved_in); close(saved_out);
      return st;
  }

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
              int st = pl->cmds[0].nredir ? run_builtin_redirected(&pl->cmds[0], argv, argc, sh)
                                          : run_builtin(argv, argc, sh);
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
              apply_child_redirs(&pl->cmds[i]);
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
Open the output file without `O_CREAT` and `> newfile` fails, because there is nothing to open.
`nocreat.c` tries it:

```c
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    int fd = open("/tmp/does-not-exist", O_WRONLY);   /* no O_CREAT */
    if (fd < 0) printf("open: %s\n", strerror(errno));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra nocreat.c -o nocreat
$ ./nocreat
open: No such file or directory
```

Output redirection has to create the file, so `>` and `>>` both pass `O_CREAT`. Input
redirection is the opposite. `<` opens `O_RDONLY` with no `O_CREAT`, because reading from a file
that does not exist is a real error you want reported, and silently creating an empty file
would hide it. The flag set is not boilerplate, and each flag is a decision about what the
redirection means.
````
