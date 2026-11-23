---
id: scripts
title: "Running scripts"
summary: "Run a file of commands and a here-document, completing the shell. Read commands from a file named on the command line, and collect a here-document's body from the input before the command runs."
minutes: 16
objectives:
  - Run a script by reading commands from a file given as an argument
  - Collect a here-document's body up to its delimiter and feed it as the command's input
  - See the whole shell work end to end, script and interactive
sources:
  - title: "Shell Command Language: here-documents (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html
  - title: "fopen(3) manual page"
    url: https://man7.org/linux/man-pages/man3/fopen.3.html
resources:
  - title: "Shell Scripting Tutorial"
    url: https://www.shellscript.sh/
    kind: guide
    note: What shell scripts look like once the shell can run them from a file.
---

The same shell that runs commands you type should run a file of them, and that is nearly free,
because the read-eval loop does not care whether its lines come from a terminal or a file. This
last lesson makes the shell a *script runner*. It reads commands from a file named on the command
line, and it handles *here-documents*, the `<<` form that feeds a block of inline text to a
command as its input. With these, the shell is complete.

## A script is just a different line source

The loop reads a line, runs it, and repeats. Interactively the lines come from the terminal
through the line editor, and for a script they come from a file opened with `fopen`, read with
`getline`. One `main` serves both. If there is a filename argument, open it and read from it,
non-interactively, and otherwise read from the terminal or a pipe. In the finished `main.c`:

```c
FILE *f = stdin;
if (argc > 1) {
    f = fopen(argv[1], "r");
    if (!f) { perror(argv[1]); return 1; }
    sh.interactive = 0;
}
```

Because the exit status `$?` already works and the executor already runs lists and pipelines, a
script of commands runs with everything the earlier lessons built. Reading from a file is the
only new wiring.

## Here-documents

A *here-document*, `command <<WORD`, feeds the lines that follow, up to a line that is exactly
`WORD`, to the command as its standard input. The parser already turned `<<WORD` into a
redirection whose target is the delimiter, and what is left is to collect the body. After a line
is parsed, the shell reads the following lines from the same input until it meets the delimiter,
and stores them as the here-document's text. The executor then writes that text into an
in-memory file made with `memfd_create` and `dup2`s it onto the command's standard input. The
collecting loop reads:

```c
for (;;) {
    char *l = next_line(in, "> ");
    if (!l || strcmp(l, rd->target) == 0) { free(l); break; }   /* the delimiter ends it */
    /* append l and a newline to the body */
}
```

## Running it

With the task below finished, a file of commands runs top to bottom, and a here-document feeds
its lines to `cat`:

```console
$ printf 'echo from-file\necho second\n' > /tmp/script
$ cy-run ~/lab/project-shell/shell /tmp/script
from-file
second
$ printf 'cat <<END\nalpha\nbeta\nEND\nfalse\necho status=$?\n' | cy-run ~/lab/project-shell/shell
alpha
beta
status=1
```

The file ran as a script, the here-document fed `alpha` and `beta` to `cat`, and `$?` reported
that `false` had failed. That is the whole shell, a lexer, a parser, expansion, pipelines,
redirections, builtins, job control, a line editor, and now scripts, all behind one header.

```quiz
id: script-line-source
question: "Why does running a script need almost no new code in the read-eval loop?"
options:
  - text: "The loop already reads a line and runs it, and a script only changes where the lines come from, a file instead of the terminal."
    correct: true
    why: The read-run-repeat structure is identical and only the line source differs, so one loop serves both.
  - text: "Because scripts are compiled to a different format first."
    why: Scripts are plain text run line by line, with no compilation step.
  - text: "Because the shell runs a script in a separate process."
    why: The same process reads the file, and no new process is involved in reading lines.
  - text: "Because a file cannot contain pipelines or redirections."
    why: A script can contain anything a typed line can, and the executor handles them the same way.
explain: "The loop reads one line and runs it, over and over. A script only changes the source of those lines to a file, so almost all the machinery is already there."
```

```quiz
id: heredoc-delimiter
question: "A here-document is `cat <<END`, and the following lines are `hello`, then `EOF`, then `echo done`, then end of input. What does `cat` receive?"
options:
  - text: "`hello`, `EOF` and `echo done`, every line up to end of input, because the delimiter `END` never appears."
    correct: true
    why: The body runs until a line equal to the delimiter, and the delimiter is END, which never comes, so it swallows everything to the end of input.
  - text: "Only `hello`, because `EOF` ends the here-document."
    why: The delimiter is END, not EOF, so EOF is one more body line here.
  - text: "Nothing, because the delimiter was misspelled."
    why: A missing delimiter does not empty the body. It extends it to end of input.
  - text: "`hello` and `EOF`, with `echo done` run as a command."
    why: Without the END delimiter, collection does not stop, so `echo done` is swallowed into the body too.
explain: "A here-document collects lines until one exactly equals the delimiter. If the delimiter never appears, collection runs to end of input and swallows everything, including what you meant to run as a command."
```

## Finish the shell

```task
id: write-scripts
title: Run a script file and a here-document
goal: |
  In `~/lab/project-shell/shell`, `main.c` reads only from standard input and ignores a
  here-document's body. Rewrite `main.c` so it runs a script file named as `argv[1]`, opening it
  with `fopen` and reading lines from it non-interactively, and so that after parsing a line it
  collects each here-document's body from the input up to the delimiter and stores it on the
  redirection, before running the line. Keep reading from the terminal or a pipe when there is
  no file argument.
hints:
  - "If `argc > 1`, `fopen(argv[1], \"r\")`, set `sh.interactive = 0`, and read lines from that file instead of stdin."
  - "Walk the parsed tree for `R_HEREDOC` redirections with no body yet, and read lines until one equals the delimiter target."
  - "Append each body line and a newline to a growable buffer, and store it on the redirection's `heredoc` field."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/scripts.sh
  prepare_scripts
checks:
  - name: a script file runs top to bottom
    run: |
      printf 'echo from-file\necho second\n' > /tmp/shell_s11
      cy-run /home/learner/lab/project-shell/shell /tmp/shell_s11 </dev/null
    expect: |-
      from-file
      second
  - name: a here-document feeds its lines to the command, and the exit status is set
    run: |
      printf 'cat <<END\nalpha\nbeta\nEND\nfalse\necho status=$?\n' | cy-run /home/learner/lab/project-shell/shell
    expect: |-
      alpha
      beta
      status=1
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include "shell.h"

  typedef struct { FILE *f; shell *sh; } input;

  static char *next_line(input *in, const char *prompt) {
      if (in->sh->interactive) return read_line(in->sh, prompt);
      char *line = nullptr;
      size_t cap = 0;
      ssize_t r = getline(&line, &cap, in->f);
      if (r < 0) { free(line); return nullptr; }
      if (r > 0 && line[r - 1] == '\n') line[r - 1] = '\0';
      return line;
  }

  static void collect_heredocs(program *p, input *in) {
      for (size_t a = 0; a < p->njob; a++)
          for (size_t b = 0; b < p->jobs[a].npipe; b++)
              for (size_t c = 0; c < p->jobs[a].pipes[b].ncmd; c++) {
                  command *cmd = &p->jobs[a].pipes[b].cmds[c];
                  for (size_t r = 0; r < cmd->nredir; r++) {
                      redir *rd = &cmd->redirs[r];
                      if (rd->kind != R_HEREDOC || rd->heredoc) continue;
                      char *body = calloc(1, 1);
                      size_t blen = 0;
                      for (;;) {
                          char *l = next_line(in, "> ");
                          if (!l || strcmp(l, rd->target) == 0) { free(l); break; }
                          size_t ll = strlen(l);
                          body = realloc(body, blen + ll + 2);
                          memcpy(body + blen, l, ll);
                          blen += ll;
                          body[blen++] = '\n';
                          body[blen] = '\0';
                          free(l);
                      }
                      rd->heredoc = body;
                  }
              }
  }

  int main(int argc, char **argv) {
      shell sh = { 0 };
      sh.interactive = isatty(STDIN_FILENO);
      FILE *f = stdin;
      if (argc > 1) {
          f = fopen(argv[1], "r");
          if (!f) { perror(argv[1]); return 1; }
          sh.interactive = 0;
      }
      jobs_init(&sh);
      input in = { .f = f, .sh = &sh };

      while (!sh.should_exit) {
          if (sh.interactive) jobs_reap(&sh);
          char *line = next_line(&in, "sh$ ");
          if (!line) break;
          if (*line) {
              tok_list t = lex(line);
              program *p = parse(&t);
              collect_heredocs(p, &in);
              run_program(p, &sh);
              prog_free(p);
              tok_free(&t);
          }
          free(line);
      }
      if (f != stdin) fclose(f);
      return sh.exit_code;
  }
  C
  cy-build .
```

````mistakes
A here-document that never meets its delimiter does not fail. It eats the rest of the input.
Here the body is closed with `EOF` but the shell was told to look for `END`:

```console
$ printf 'cat <<END\nhello\nEOF\necho after\n' | cy-run ~/lab/project-shell/shell
hello
EOF
echo after
```

Every line after `cat <<END`, the `EOF` and the `echo after` included, was collected as the
body, because none of them equalled `END`, and `cat` printed them all. The command you meant to
run next was swallowed. The delimiter is matched by an exact string compare, so a trailing space
or the wrong word means the here-document runs to end of input. When a script seems to stop
running partway through, a here-document with a mismatched delimiter is the first thing to check.
````
