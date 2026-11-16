---
id: variables-and-globs
title: "Variables and globbing"
summary: "Expand a command's words before running it: substitute $variables and $?, then expand * and ? wildcard patterns into matching filenames, honoring the quotes that suppress each."
minutes: 18
objectives:
  - Substitute $NAME, ${NAME} and $? in a word, skipping single-quoted words
  - Expand wildcard patterns to matching filenames with glob, leaving an unmatched pattern literal
  - Turn one word into zero, one or many arguments, and free the result cleanly
sources:
  - title: "glob(3) manual page"
    url: https://man7.org/linux/man-pages/man3/glob.3.html
  - title: "getenv(3) manual page"
    url: https://man7.org/linux/man-pages/man3/getenv.3.html
resources:
  - title: "Shell Command Language: word expansions (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html
    kind: reference
    note: The order and rules of parameter expansion and pathname expansion.
---

`echo $HOME/*.txt` is not what the program receives. By the time `echo` runs, `$HOME` has become
`/home/learner` and `*.txt` has become every matching filename, so `echo` sees a list of real
paths. That rewriting between parsing and running is **expansion**, and it is why the lexer kept
the quote flags: `'$HOME'` must stay literal while `"$HOME"` expands. This lesson expands each
command's words just before the fork.

## Two expansions, in order

For each word the shell does two things, in this order:

1. **Variable expansion.** Replace `$NAME` and `${NAME}` with the value from the environment,
   and `$?` with the last command's exit status. A single-quoted word is skipped entirely, so
   `'$HOME'` stays `$HOME`.
2. **Globbing** (pathname expansion). If the word holds a wildcard (`*`, `?`, `[`), match it
   against the filesystem and replace it with the sorted list of matching paths. A word that was
   quoted does not glob, and a pattern that matches nothing stays literal.

```c
char *word = expand_vars(&c->words[i], sh);         /* $HOME -> /home/learner */
int globbable = !c->words[i].had_squote && !c->words[i].had_dquote &&
                strpbrk(word, "*?[") != nullptr;
if (globbable) {
    glob_t g;
    if (glob(word, 0, nullptr, &g) == 0 && g.gl_pathc > 0) {
        for (size_t m = 0; m < g.gl_pathc; m++)
            push_arg(&argv, &n, &cap, strdup(g.gl_pathv[m]));   /* one arg per match */
        globfree(&g);
    }
}
```

This is why expansion builds an `argv` rather than returning one string per word: one word can
become **many** arguments (a glob matching ten files) or **zero** (a variable that is unset and
empty). The `argv` grows as words expand.

## glob, and freeing it

**`glob`** does the filesystem matching for you: give it a pattern and it fills a `glob_t` with
the matching paths in `gl_pathv`. When you are done you must call **`globfree`** to release the
list it allocated. Forget it and every wildcard command leaks a little memory; across a long
shell session that adds up, and the leak checker in the grader catches it at once. The code above
calls `globfree` on both paths, match or no match.

An unmatched pattern is left as the literal text (the shell's default: `ls *.xyz` with no `.xyz`
files runs `ls` with the literal argument `*.xyz`), because `glob` returned no matches and the
word is pushed unchanged.

## Running it

A variable expands, `$?` reports the last status, and a glob becomes real filenames:

```console
$ printf 'export NAME=world\necho hello $NAME\nfalse\necho status $?\n' | cy-run ~/lab/project-shell/shell
hello world
status 1
$ mkdir -p /tmp/g && : > /tmp/g/a.txt && : > /tmp/g/b.txt
$ printf 'echo /tmp/g/*.txt\n' | cy-run ~/lab/project-shell/shell
/tmp/g/a.txt /tmp/g/b.txt
```

`$NAME` became `world`; `$?` became `1` because `false` failed; and `/tmp/g/*.txt` expanded to
the two files that matched, sorted, as two separate arguments to `echo`.

```quiz
id: single-quote-no-expand
question: "The command is `echo '$HOME' \"$HOME\"` (first single-quoted, then double-quoted). What does `echo` print?"
options:
  - text: "`$HOME` then the expanded value, e.g. `$HOME /home/learner`."
    correct: true
    why: Single quotes block expansion so the first stays literal; double quotes allow variable expansion so the second expands.
  - text: "The expanded value twice."
    why: The single-quoted word is left literal; only the double-quoted one expands.
  - text: "`$HOME` twice, both literal."
    why: Double quotes do not block variable expansion, so the second `$HOME` expands.
  - text: "An error, because `$` needs escaping."
    why: Both are valid; the quoting only decides whether expansion happens.
explain: "Single quotes suppress expansion, so `'$HOME'` stays literal. Double quotes still expand variables, so `\"$HOME\"` becomes the value. The quote flags the lexer kept are what make this work."
```

```quiz
id: one-word-many-args
question: "Why does expansion return an `argv` array rather than rewriting each word in place to a single string?"
options:
  - text: "Because one word can expand to many arguments (a glob matching several files) or to none (an empty unset variable)."
    correct: true
    why: Expansion changes the number of arguments, so it must build a fresh list, not a one-to-one replacement.
  - text: "Because argv must always have exactly as many entries as there were words."
    why: "The count changes: a glob adds entries and an empty expansion removes one, so it cannot be one-to-one."
  - text: "Because strings cannot be modified in C."
    why: Strings can be built and replaced; the reason is that the argument count changes during expansion.
  - text: "Because execvp requires the words unmodified."
    why: execvp needs the expanded argv; the point is that expansion changes how many arguments there are.
explain: "A glob can turn one word into many paths, and an unset variable can turn one word into nothing. Expansion therefore builds a new argument list whose length differs from the word count."
```

## Write expansion

```task
id: write-expand
title: Expand variables and globs
goal: |
  In `~/lab/project-shell/shell`, `expand.c` copies each word to an argument unchanged. Rewrite
  it so `expand_words` expands each word before building the `argv`: substitute `$NAME`,
  `${NAME}` and `$?` (skipping single-quoted words), then, for an unquoted word holding `*`, `?`
  or `[`, run `glob` and push one argument per match (and `globfree` the result). An unmatched
  pattern stays literal. Keep `free_argv` freeing the array and its strings.
hints:
  - "Expand variables into a growable buffer; `$?` is `sh->last_status`, `$NAME` is `getenv(name)` or empty."
  - "Only glob a word with no single or double quote that contains one of `*?[`; use `strpbrk(word, \"*?[\")` to check."
  - "`glob` fills `g.gl_pathv` with `g.gl_pathc` matches; push each with `strdup`, then always call `globfree`."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/expand.sh
  prepare_expand
checks:
  - name: variables and the exit status expand
    run: |
      printf 'export NAME=world\nfalse\necho hello $NAME status $?\n' | cy-run /home/learner/lab/project-shell/shell
    expect: hello world status 1
  - name: single quotes block expansion
    run: |
      printf "export NAME=world\necho '\$NAME' \"\$NAME\"\n" | cy-run /home/learner/lab/project-shell/shell
    expect: $NAME world
  - name: a glob expands to matching files
    run: |
      mkdir -p /tmp/shell_glob && rm -f /tmp/shell_glob/* && : > /tmp/shell_glob/a.txt && : > /tmp/shell_glob/b.txt
      printf 'echo /tmp/shell_glob/*.txt\n' | cy-run /home/learner/lab/project-shell/shell
    expect: /tmp/shell_glob/a.txt /tmp/shell_glob/b.txt
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > expand.c <<'C'
  #define _GNU_SOURCE
  #include <stdlib.h>
  #include <string.h>
  #include <stdio.h>
  #include <glob.h>
  #include "shell.h"

  typedef struct { char *p; size_t len, cap; } buf;

  static void buf_puts(buf *b, const char *s) {
      size_t n = strlen(s);
      if (b->len + n + 1 > b->cap) {
          size_t cap = b->cap ? b->cap : 16;
          while (b->len + n + 1 > cap) cap *= 2;
          b->p = realloc(b->p, cap);
          b->cap = cap;
      }
      memcpy(b->p + b->len, s, n);
      b->len += n;
      b->p[b->len] = '\0';
  }

  static void buf_putc(buf *b, char c) { char s[2] = { c, 0 }; buf_puts(b, s); }

  static char *expand_vars(const token *w, const shell *sh) {
      if (w->had_squote) return strdup(w->text);
      buf out = { 0 };
      const char *s = w->text;
      while (*s) {
          if (*s != '$') { buf_putc(&out, *s++); continue; }
          s++;
          if (*s == '?') {
              char num[16];
              snprintf(num, sizeof num, "%d", sh->last_status);
              buf_puts(&out, num);
              s++;
          } else if (*s == '{') {
              s++;
              char name[128]; size_t n = 0;
              while (*s && *s != '}' && n < sizeof name - 1) name[n++] = *s++;
              name[n] = '\0';
              if (*s == '}') s++;
              const char *v = getenv(name);
              buf_puts(&out, v ? v : "");
          } else if ((*s >= 'A' && *s <= 'Z') || (*s >= 'a' && *s <= 'z') || *s == '_') {
              char name[128]; size_t n = 0;
              while (((*s >= 'A' && *s <= 'Z') || (*s >= 'a' && *s <= 'z') ||
                      (*s >= '0' && *s <= '9') || *s == '_') && n < sizeof name - 1)
                  name[n++] = *s++;
              name[n] = '\0';
              const char *v = getenv(name);
              buf_puts(&out, v ? v : "");
          } else {
              buf_putc(&out, '$');
          }
      }
      return out.p ? out.p : strdup("");
  }

  static void push_arg(char ***argv, size_t *n, size_t *cap, char *s) {
      if (*n == *cap) { *cap = *cap ? *cap * 2 : 8; *argv = realloc(*argv, *cap * sizeof **argv); }
      (*argv)[(*n)++] = s;
  }

  char **expand_words(const command *c, const shell *sh, size_t *out_n) {
      char **argv = nullptr;
      size_t n = 0, cap = 0;
      for (size_t i = 0; i < c->nword; i++) {
          char *word = expand_vars(&c->words[i], sh);
          int globbable = !c->words[i].had_squote && !c->words[i].had_dquote &&
                          strpbrk(word, "*?[") != nullptr;
          if (globbable) {
              glob_t g;
              if (glob(word, 0, nullptr, &g) == 0 && g.gl_pathc > 0) {
                  for (size_t m = 0; m < g.gl_pathc; m++) push_arg(&argv, &n, &cap, strdup(g.gl_pathv[m]));
                  globfree(&g);
                  free(word);
                  continue;
              }
              globfree(&g);
          }
          push_arg(&argv, &n, &cap, word);
      }
      push_arg(&argv, &n, &cap, nullptr);
      *out_n = n - 1;
      return argv;
  }

  void free_argv(char **argv) {
      if (!argv) return;
      for (size_t i = 0; argv[i]; i++) free(argv[i]);
      free(argv);
  }
  C
  cy-build .
```

````mistakes
`glob` allocates the match list, and `globfree` is the only thing that releases it. Forget the
`globfree` and every wildcard leaks:

```c
glob_t g;
glob("/etc/*.conf", 0, nullptr, &g);
printf("%zu matches\n", g.gl_pathc);
/* forgot globfree(&g): the match list is leaked */
```

```console
$ valgrind --leak-check=full ./demo
==55563==     in use at exit: 466 bytes in 19 blocks
==55563== 466 (152 direct, 314 indirect) bytes in 1 blocks are definitely lost in loss record 2 of 2
```

"Definitely lost" is valgrind's strongest category: memory with no pointer left to free it. The
fix is to call `globfree(&g)` on every path out of the match, which the solution does whether or
not the pattern matched. The grader runs the pure expansion under AddressSanitizer with leak
detection on, so a missing `globfree` is a failed test.
````
