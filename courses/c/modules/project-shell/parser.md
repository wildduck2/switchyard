---
id: parser
title: "Parsing pipelines and lists"
summary: "Turn the token stream into a tree: commands joined into pipelines, pipelines joined by && and ||, with their redirections attached. Recursive descent, one function per grammar rule."
minutes: 20
objectives:
  - Write a recursive-descent parser with one function per grammar rule
  - Build a tree of jobs, pipelines, commands and redirections from the tokens
  - Deep-copy the words into the tree so it owns its data independently of the token list
sources:
  - title: "Shell Command Language: grammar (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html
  - title: "cppreference: struct and union members"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: article
    note: Recursive descent explained rule by rule, the same shape this parser uses.
---

The lexer gives you a flat list of tokens, and running them needs structure. In
`cat < in | sort | uniq > out && echo done` the tokens are not equals. The `|` tokens bind
tightest, grouping commands into one *pipeline*, the `&&` joins two pipelines into a list, and
the `<` and `>` attach to the commands they sit next to. This lesson writes the *parser*, the
stage that reads the tokens and builds the tree the executor will walk.

## A grammar, and a function for each rule

The shell's structure is a small grammar, read from loosest to tightest. Each line names a
rule, `*` means "any number of times", `+` means "at least once", and `|` inside quotes is the
pipe token itself:

```text
program   ->  job ( (';' | '&') job )*
job       ->  pipeline ( ('&&' | '||') pipeline )*
pipeline  ->  command ( '|' command )*
command   ->  ( WORD | redirection )+
redirection -> ('<' | '>' | '>>' | '<<') WORD
```

This is a *recursive-descent* parser, one function per rule, each calling the functions for the
rules below it. `parse_pipeline` calls `parse_command` in a loop while it keeps seeing `|`,
`parse_job` calls `parse_pipeline` while it sees `&&` or `||`, and the top level calls
`parse_job` while there are tokens left. The result is a tree whose shape mirrors the grammar. A
`program` holds `job_spec`s, each holds `pipeline`s and the operators between them, each
pipeline holds `command`s, and each command holds its words and its redirections. In the
finished `parser.c`, `parse_pipeline` reads:

```c
/* pipeline: command ( | command )* */
static int parse_pipeline(parser *p, pipeline *pl) {
    *pl = (pipeline){ 0 };
    for (;;) {
        /* grow pl->cmds, then parse one command into it */
        if (!parse_command(p, &pl->cmds[pl->ncmd])) { pl->ncmd++; return 0; }
        pl->ncmd++;
        if (peek(p)->kind == T_PIPE) { advance(p); continue; }
        return 1;
    }
}
```

A command reads words and redirections until it hits an operator. A redirection token, `<`,
`>`, `>>` or `<<`, is followed by its target word, which the parser pulls off and attaches to
the command instead of treating it as an argument.

## The tree owns its words

The tokens belong to the lexer's `tok_list`, which will be freed when the line is done, and the
tree must not point into memory that someone else frees. So the parser *deep-copies* each word's
text into the command it builds:

```c
c->words[c->nword].text = dupstr(k->text);   /* a copy the tree owns */
c->words[c->nword].had_squote = k->had_squote;
```

Now `prog_free` can walk the tree and free every word, and `tok_free` can free the tokens, and
neither frees memory the other still points at. Getting ownership clear here is what keeps the
whole shell clean under the leak checker.

## Running it

A test parses a line and reads the tree. With the task below finished, a three-stage pipeline
with a redirection and an `&&` list comes back with exactly the structure the grammar predicts,
and `cy-test` prints `ok`:

```console
$ cy-test ~/lab/project-shell/shell <<'T'
#include <cy/assert.h>
#include "shell.h"
CY_TEST(tree) {
    tok_list t = lex("sort < in | uniq | wc -l && echo done");
    program *p = parse(&t);
    CY_ASSERT(p->ok);
    CY_ASSERT_EQ(p->jobs[0].npipe, 2);              /* ... && ... : two pipelines */
    CY_ASSERT_EQ(p->jobs[0].ops[0], OP_AND);
    CY_ASSERT_EQ(p->jobs[0].pipes[0].ncmd, 3);      /* sort | uniq | wc */
    CY_ASSERT_EQ(p->jobs[0].pipes[0].cmds[0].nredir, 1);
    CY_ASSERT_EQ(p->jobs[0].pipes[0].cmds[0].redirs[0].kind, R_IN);
    prog_free(p);
    tok_free(&t);
}
T
ok
```

The first pipeline holds three commands, the first of which carries a `<` redirection, the
second pipeline is `echo done`, and the two are joined by `OP_AND`. The executor in the next
lessons walks this tree and nothing else.

```quiz
id: why-recursive-descent
question: "In this parser, which function does `parse_job` call in its loop, and why?"
options:
  - text: "`parse_pipeline`, because a job is pipelines joined by && and ||, so each operand of the list is one pipeline."
    correct: true
    why: The grammar nests pipeline inside job, so parse_job parses a pipeline, and while it sees && or || it parses another.
  - text: "`parse_command`, because a job is a list of commands."
    why: A job is a list of pipelines, and commands are one level deeper, inside a pipeline.
  - text: "`parse_job`, recursively on itself for each operator."
    why: The && and || loop is iterative over pipelines, and it does not recurse into parse_job.
  - text: "`lex`, to get more tokens as it goes."
    why: The tokens are all produced up front, and the parser only reads from the existing list.
explain: "Recursive descent mirrors the grammar. A job is pipelines joined by `&&` or `||`, so `parse_job` calls `parse_pipeline` and loops while it sees one of those operators."
```

```quiz
id: deep-copy-words
question: "Why does the parser copy each word's text into the command instead of pointing at the token's string?"
options:
  - text: "So the tree owns its data, and the token list can be freed independently without leaving the tree pointing at freed memory."
    correct: true
    why: With separate ownership, tok_free and prog_free each free their own allocations without a double free or a dangling pointer.
  - text: "Because tokens are read-only and cannot be pointed at."
    why: They can be pointed at. The reason to copy is lifetime, so the tree does not depend on the token list's.
  - text: "To make the words uppercase for matching."
    why: The copy changes nothing about the text. It is about ownership and lifetime.
  - text: "Because pointers into another array are undefined behavior in C."
    why: Pointing into another array is fine, and the issue is that the other array gets freed first.
explain: "The token list is freed when the line is done. Copying the words gives the tree its own, independently freed data, so `prog_free` and `tok_free` never trip over each other."
```

## Write the parser

```task
id: write-parser
title: Build the pipeline and list tree
goal: |
  In `~/lab/project-shell/shell`, `parser.c` holds the first parser. It gathers the words into
  one single command and stops at the first operator, so pipelines, `&&` and `||` lists and
  redirections are all lost.

  Rewrite `parser.c` as a recursive-descent parser that builds the full tree, a `program` of
  `job_spec`s separated by `;` or `&`, the `&` setting `background`, each a list of
  `pipeline`s joined by `OP_AND` or `OP_OR`, each pipeline a list of `command`s split on `|`, each
  command its words and its redirections. Deep-copy each word's text. Set `prog->ok` to 0 with a
  message in `prog->error` on a syntax error.
hints:
  - "Write one function per rule, parse_command, parse_pipeline, parse_job, and parse at the top, each calling the level below it."
  - "A redirection token is followed by its target word, so pull the word off and attach a `redir` to the command."
  - "Copy word text with a small dupstr helper so the tree owns it, and keep the matching frees in prog_free."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/parser.sh
  prepare_parser
checks:
  - name: the tree has the right shape for a pipeline, a list and a redirection
    run: |
      cy-test /home/learner/lab/project-shell/shell <<'T'
      #include <cy/assert.h>
      #include "shell.h"
      CY_TEST(pipeline_shape) {
          tok_list t = lex("a | b | c");
          program *p = parse(&t);
          CY_ASSERT_EQ(p->njob, 1);
          CY_ASSERT_EQ(p->jobs[0].npipe, 1);
          CY_ASSERT_EQ(p->jobs[0].pipes[0].ncmd, 3);
          prog_free(p); tok_free(&t);
      }
      CY_TEST(list_and_redir) {
          tok_list t = lex("cat < in && echo ok");
          program *p = parse(&t);
          CY_ASSERT_EQ(p->jobs[0].npipe, 2);
          CY_ASSERT_EQ(p->jobs[0].ops[0], OP_AND);
          CY_ASSERT_EQ(p->jobs[0].pipes[0].cmds[0].nredir, 1);
          CY_ASSERT_EQ(p->jobs[0].pipes[0].cmds[0].redirs[0].kind, R_IN);
          CY_ASSERT_STR(p->jobs[0].pipes[0].cmds[0].redirs[0].target, "in");
          prog_free(p); tok_free(&t);
      }
      CY_TEST(background) {
          tok_list t = lex("sleep 1 &");
          program *p = parse(&t);
          CY_ASSERT_EQ(p->jobs[0].background, 1);
          prog_free(p); tok_free(&t);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > parser.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include "shell.h"

  typedef struct {
      const token *t;
      size_t       n;
      size_t       i;
      program     *prog;
  } parser;

  static const token *peek(parser *p) { return &p->t[p->i]; }
  static const token *advance(parser *p) { return &p->t[p->i++]; }

  static void fail(parser *p, const char *msg) {
      if (p->prog->ok) {
          p->prog->ok = 0;
          snprintf(p->prog->error, sizeof p->prog->error, "syntax error %s", msg);
      }
  }

  static char *dupstr(const char *s) {
      size_t n = strlen(s) + 1;
      char *d = malloc(n);
      memcpy(d, s, n);
      return d;
  }

  static int parse_command(parser *p, command *c) {
      *c = (command){ 0 };
      size_t wcap = 0, rcap = 0;
      for (;;) {
          const token *k = peek(p);
          if (k->kind == T_WORD) {
              if (c->nword == wcap) { wcap = wcap ? wcap * 2 : 4; c->words = realloc(c->words, wcap * sizeof *c->words); }
              c->words[c->nword].kind = T_WORD;
              c->words[c->nword].text = dupstr(k->text);
              c->words[c->nword].had_squote = k->had_squote;
              c->words[c->nword].had_dquote = k->had_dquote;
              c->nword++;
              advance(p);
          } else if (k->kind == T_LESS || k->kind == T_GREAT || k->kind == T_DGREAT || k->kind == T_DLESS) {
              advance(p);
              const token *tgt = peek(p);
              if (tgt->kind != T_WORD) { fail(p, "near a redirection"); return 0; }
              advance(p);
              if (c->nredir == rcap) { rcap = rcap ? rcap * 2 : 2; c->redirs = realloc(c->redirs, rcap * sizeof *c->redirs); }
              redir *r = &c->redirs[c->nredir++];
              r->kind = k->kind == T_LESS ? R_IN : k->kind == T_GREAT ? R_OUT
                      : k->kind == T_DGREAT ? R_APPEND : R_HEREDOC;
              r->target = dupstr(tgt->text);
              r->heredoc = nullptr;
          } else {
              break;
          }
      }
      if (c->nword == 0 && c->nredir == 0) { fail(p, "near an empty command"); return 0; }
      return 1;
  }

  static int parse_pipeline(parser *p, pipeline *pl) {
      *pl = (pipeline){ 0 };
      size_t cap = 0;
      for (;;) {
          if (pl->ncmd == cap) { cap = cap ? cap * 2 : 2; pl->cmds = realloc(pl->cmds, cap * sizeof *pl->cmds); }
          if (!parse_command(p, &pl->cmds[pl->ncmd])) { pl->ncmd++; return 0; }
          pl->ncmd++;
          if (peek(p)->kind == T_PIPE) { advance(p); continue; }
          return 1;
      }
  }

  static int parse_job(parser *p, job_spec *j) {
      *j = (job_spec){ 0 };
      size_t pcap = 0, ocap = 0;
      for (;;) {
          if (j->npipe == pcap) { pcap = pcap ? pcap * 2 : 2; j->pipes = realloc(j->pipes, pcap * sizeof *j->pipes); }
          if (!parse_pipeline(p, &j->pipes[j->npipe])) { j->npipe++; return 0; }
          j->npipe++;
          tok_kind k = peek(p)->kind;
          if (k == T_AND || k == T_OR) {
              if (j->npipe - 1 == ocap) { ocap = ocap ? ocap * 2 : 2; j->ops = realloc(j->ops, ocap * sizeof *j->ops); }
              j->ops[j->npipe - 1] = k == T_AND ? OP_AND : OP_OR;
              advance(p);
              continue;
          }
          return 1;
      }
  }

  program *parse(const tok_list *t) {
      program *prog = calloc(1, sizeof *prog);
      prog->ok = 1;
      parser p = { .t = t->items, .n = t->len, .i = 0, .prog = prog };
      size_t cap = 0;
      while (peek(&p)->kind != T_EOF && prog->ok) {
          if (prog->njob == cap) { cap = cap ? cap * 2 : 4; prog->jobs = realloc(prog->jobs, cap * sizeof *prog->jobs); }
          if (!parse_job(&p, &prog->jobs[prog->njob])) { prog->njob++; break; }
          prog->njob++;
          tok_kind k = peek(&p)->kind;
          if (k == T_AMP) { prog->jobs[prog->njob - 1].background = 1; advance(&p); }
          else if (k == T_SEMI) { advance(&p); }
          else if (k == T_EOF) { break; }
          else { fail(&p, "near an operator"); break; }
      }
      return prog;
  }

  static void command_free(command *c) {
      for (size_t i = 0; i < c->nword; i++) free(c->words[i].text);
      free(c->words);
      for (size_t i = 0; i < c->nredir; i++) { free(c->redirs[i].target); free(c->redirs[i].heredoc); }
      free(c->redirs);
  }

  void prog_free(program *p) {
      if (!p) return;
      for (size_t i = 0; i < p->njob; i++) {
          job_spec *j = &p->jobs[i];
          for (size_t k = 0; k < j->npipe; k++) {
              for (size_t m = 0; m < j->pipes[k].ncmd; m++) command_free(&j->pipes[k].cmds[m]);
              free(j->pipes[k].cmds);
          }
          free(j->pipes);
          free(j->ops);
      }
      free(p->jobs);
      free(p);
  }
  C
  cy-build .
```

````mistakes
A recursive-descent loop has one rule it must never break. Every path through it consumes a
token, or it spins forever. The sibling bug is reading past the end. A loop over the tokens that
forgets `T_EOF` is the sentinel walks straight off the end of the array. `walk.c` counts the
words before a pipe in a line that has no pipe:

```c
#include <stdio.h>
#include <stdlib.h>

enum kind { T_WORD, T_PIPE, T_EOF };
struct tok { enum kind kind; const char *text; };

int main(void) {
    struct tok *t = malloc(3 * sizeof *t);      /* "ls", "-l", then the sentinel */
    t[0] = (struct tok){ T_WORD, "ls" };
    t[1] = (struct tok){ T_WORD, "-l" };
    t[2] = (struct tok){ T_EOF, "" };

    int words = 0;
    for (int i = 0; t[i].kind != T_PIPE; i++)   /* wrong: never stops at T_EOF */
        words++;
    printf("%d words before the pipe\n", words);
    free(t);
    return 0;
}
```

The sanitizer stops it on the first read past the allocation:

```console
$ gcc -std=c23 -g -fsanitize=address walk.c -o walk && ./walk
=================================================================
==69515==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc3f8d5e0040 at pc 0xaaaabe200f3c bp 0xffffe7f7b540 sp 0xffffe7f7b530
READ of size 4 at 0xfc3f8d5e0040 thread T0
    #0 0xaaaabe200f38 in main /home/learner/wk/walk.c:14
…
0xfc3f8d5e0040 is located 0 bytes after 48-byte region [0xfc3f8d5e0010,0xfc3f8d5e0040)
allocated by thread T0 here:
    #0 0xffff8e617354 in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
    #1 0xaaaabe200d34 in main /home/learner/wk/walk.c:8
…
SUMMARY: AddressSanitizer: heap-buffer-overflow /home/learner/wk/walk.c:14 in main
…
```

The cut lines are the startup frames and the shadow-memory map. The array is three 16-byte
tokens, 48 bytes, and line 14 read the 4-byte `kind` of a fourth token that does not exist. The
shell's lexer always appends a `T_EOF`, and every loop in the parser stops on it. `peek` returns
it, the `while (peek(&p)->kind != T_EOF)` sees it, and the per-rule loops end at any token that
is not a word or the operator they want. The sentinel is the contract between the lexer and the
parser, and honoring it is what keeps the parser inside its array.
````
