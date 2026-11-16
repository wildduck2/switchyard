# shared/exam.sh: the finished shell in the exam folder, for the practical tasks to add a feature to.
# Writes the whole shell from scratch every time (no guard), so each task starts from the same shell.
L=/home/learner/lab/project-shell/exam/shell

prepare_exam() {
  mkdir -p "$L"
  cat > "$L/shell.h" <<'CY_FILE'
#ifndef SHELL_H
#define SHELL_H

#include <stddef.h>
#include <sys/types.h>

/* shell: a small job-control shell, built across this project. The library is lexer.c,
 * parser.c, expand.c, exec.c, jobs.c, builtins.c and line.c behind this one header; main.c
 * is the thin REPL that is not part of the library. The grader links every .c but main.c,
 * so a test sees exactly this header and the compiled library behind it. */

/* ---- tokens (lexer) ---- */
typedef enum {
    T_WORD,     /* a word, with quotes already removed */
    T_PIPE,     /* |  */
    T_AND,      /* && */
    T_OR,       /* || */
    T_SEMI,     /* ;  */
    T_AMP,      /* &  */
    T_LESS,     /* <  */
    T_GREAT,    /* >  */
    T_DGREAT,   /* >> */
    T_DLESS,    /* << */
    T_EOF
} tok_kind;

typedef struct {
    tok_kind kind;
    char    *text;        /* T_WORD: the unquoted word; other kinds: nullptr */
    int      had_squote;  /* the word held a single-quoted part: blocks $ and glob */
    int      had_dquote;  /* the word held a double-quoted part: blocks glob */
} token;

typedef struct {
    token *items;
    size_t len;
    size_t cap;
} tok_list;

tok_list lex(const char *line);   /* tokenize one line; words are already unquoted */
void     tok_free(tok_list *t);

/* ---- parse tree ---- */
typedef enum { R_IN, R_OUT, R_APPEND, R_HEREDOC } redir_kind;

typedef struct {
    redir_kind kind;
    char      *target;    /* a filename, or a here-document delimiter */
    char      *heredoc;   /* R_HEREDOC: the collected body, filled by the reader; else nullptr */
} redir;

typedef struct {
    token  *words;        /* the command's words, with their quote flags kept for expansion */
    size_t  nword;
    redir  *redirs;
    size_t  nredir;
} command;

typedef struct {
    command *cmds;        /* commands joined by | */
    size_t   ncmd;
} pipeline;

typedef enum { OP_SEMI, OP_AND, OP_OR } op_kind;

typedef struct {
    pipeline *pipes;      /* npipe pipelines ... */
    op_kind  *ops;        /* ... joined by ops[i] between pipes[i] and pipes[i+1] */
    size_t    npipe;
    int       background; /* the job ended with & */
} job_spec;

typedef struct {
    job_spec *jobs;       /* jobs separated by ; or & */
    size_t    njob;
    int       ok;         /* 0 if the line had a syntax error */
    char      error[64];  /* the message when ok is 0 */
} program;

program *parse(const tok_list *t);
void     prog_free(program *p);

/* ---- the shell's running state ---- */
typedef struct job job;   /* a background or stopped job, defined in jobs.c */

typedef struct {
    int   last_status;    /* $? of the last command */
    int   interactive;    /* stdin is a terminal: do job control and line editing */
    pid_t pgid;           /* the shell's own process group */
    int   term_fd;        /* the controlling terminal */
    int   should_exit;    /* the exit builtin was run */
    int   exit_code;
    job  *jobs;           /* the job list, managed by jobs.c */
    int   next_job_id;
} shell;

/* ---- expansion ---- */
/* Expand one command's words into an argv: $VAR and $? first, then globbing, honoring the
 * quote flags. Returns a newly allocated nullptr-terminated array of owned strings; the
 * count goes in *out_n. Free it with free_argv. */
char **expand_words(const command *c, const shell *sh, size_t *out_n);
void   free_argv(char **argv);

/* ---- builtins ---- */
int  is_builtin(const char *name);
/* Run a builtin in the shell process. Returns its exit status; sets sh->should_exit for exit. */
int  run_builtin(char **argv, size_t argc, shell *sh);

/* ---- execution ---- */
int  run_program(program *p, shell *sh);              /* run a parsed line */
int  run_line(const char *line, shell *sh);           /* lex, parse, run one line */

/* ---- jobs (job control) ---- */
void jobs_init(shell *sh);        /* take the shell's group and terminal, set signal handling */
void jobs_reap(shell *sh);        /* report and clear finished background jobs */
int  jobs_builtin(char **argv, size_t argc, shell *sh);  /* jobs, fg, bg; -1 if not one of them */

/* Between exec.c and jobs.c: wait for a foreground pipeline (returning its status, or noting a
 * stop), or register a background one. cmd is the pipeline's text, for the job listing. */
int  jobs_foreground(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd);
int  jobs_register_background(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd);
void jobs_reset_signals(void);    /* a child restores the default signal handling before exec */

/* ---- line editing ---- */
/* Read one line. In interactive mode this is the raw-mode editor with history; otherwise it
 * reads a plain line. Returns an owned string without the newline, or nullptr at end of input. */
char *read_line(shell *sh, const char *prompt);

#endif
CY_FILE
  cat > "$L/lexer.c" <<'CY_FILE'
#include <stdlib.h>
#include <string.h>
#include "shell.h"

/* A small growable byte buffer, so a word is built one character at a time. */
typedef struct { char *p; size_t len, cap; } buf;

static void buf_putc(buf *b, char c) {
    if (b->len + 1 >= b->cap) {
        size_t cap = b->cap ? b->cap * 2 : 16;
        b->p = realloc(b->p, cap);
        b->cap = cap;
    }
    b->p[b->len++] = c;
}

static void push(tok_list *t, token tok) {
    if (t->len == t->cap) {
        size_t cap = t->cap ? t->cap * 2 : 8;
        t->items = realloc(t->items, cap * sizeof *t->items);
        t->cap = cap;
    }
    t->items[t->len++] = tok;
}

static void push_op(tok_list *t, tok_kind k) {
    push(t, (token){ .kind = k, .text = nullptr, .had_squote = 0, .had_dquote = 0 });
}

tok_list lex(const char *line) {
    tok_list t = { 0 };
    const char *s = line;
    while (*s) {
        if (*s == ' ' || *s == '\t') { s++; continue; }
        /* operators */
        if (*s == '|') { if (s[1] == '|') { push_op(&t, T_OR); s += 2; } else { push_op(&t, T_PIPE); s++; } continue; }
        if (*s == '&') { if (s[1] == '&') { push_op(&t, T_AND); s += 2; } else { push_op(&t, T_AMP); s++; } continue; }
        if (*s == ';') { push_op(&t, T_SEMI); s++; continue; }
        if (*s == '<') { if (s[1] == '<') { push_op(&t, T_DLESS); s += 2; } else { push_op(&t, T_LESS); s++; } continue; }
        if (*s == '>') { if (s[1] == '>') { push_op(&t, T_DGREAT); s += 2; } else { push_op(&t, T_GREAT); s++; } continue; }
        /* a word, built up with its quotes removed */
        buf w = { 0 };
        int had_s = 0, had_d = 0;
        while (*s && *s != ' ' && *s != '\t' && *s != '|' && *s != '&' &&
               *s != ';' && *s != '<' && *s != '>') {
            if (*s == '\'') {            /* single quotes: everything literal */
                had_s = 1; s++;
                while (*s && *s != '\'') buf_putc(&w, *s++);
                if (*s == '\'') s++;
            } else if (*s == '"') {      /* double quotes: backslash still escapes " \ $ ` */
                had_d = 1; s++;
                while (*s && *s != '"') {
                    if (*s == '\\' && (s[1] == '"' || s[1] == '\\' || s[1] == '$' || s[1] == '`')) {
                        s++; buf_putc(&w, *s++);
                    } else {
                        buf_putc(&w, *s++);
                    }
                }
                if (*s == '"') s++;
            } else if (*s == '\\') {     /* a backslash escapes the next character */
                s++;
                if (*s) buf_putc(&w, *s++);
            } else {
                buf_putc(&w, *s++);
            }
        }
        buf_putc(&w, '\0');
        push(&t, (token){ .kind = T_WORD, .text = w.p, .had_squote = had_s, .had_dquote = had_d });
    }
    push_op(&t, T_EOF);
    return t;
}

void tok_free(tok_list *t) {
    for (size_t i = 0; i < t->len; i++) free(t->items[i].text);
    free(t->items);
    t->items = nullptr;
    t->len = t->cap = 0;
}
CY_FILE
  cat > "$L/parser.c" <<'CY_FILE'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "shell.h"

/* A recursive-descent parser. One function per rule: a program is a list of jobs separated by
 * ; or &; a job is pipelines joined by && and ||; a pipeline is commands joined by |; a command
 * is words and redirections. The cursor walks the token list the lexer produced. */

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

/* command: one or more words and redirections, until an operator or a redirection target ends it */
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

/* pipeline: command ( | command )* */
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

/* job: pipeline ( (&& | ||) pipeline )*, optionally ending with & */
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
CY_FILE
  cat > "$L/expand.c" <<'CY_FILE'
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

/* Expand $NAME, ${NAME} and $? in one word's text. Single-quoted words are left untouched. */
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
    push_arg(&argv, &n, &cap, nullptr);   /* nullptr terminator, not counted */
    *out_n = n - 1;
    return argv;
}

void free_argv(char **argv) {
    if (!argv) return;
    for (size_t i = 0; argv[i]; i++) free(argv[i]);
    free(argv);
}
CY_FILE
  cat > "$L/exec.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/wait.h>
#include <sys/mman.h>
#include "shell.h"

/* Running a parsed line. A pipeline's commands are forked with their standard streams wired by
 * pipes and by any redirections; a lone foreground builtin runs in the shell itself so cd and
 * exit can change it. Job control (process groups, the terminal, stops) lives in jobs.c. */

/* Open the files a command redirects and point the standard streams at them. Runs in the child,
 * so a failure ends the child. */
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

/* A single foreground builtin may still redirect: save the streams, point them, restore after. */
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

/* The pipeline's text, for the job listing: the first command's words joined by spaces. */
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
    fflush(stdout);   /* a child writes the fd directly, so flush our buffer first */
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
    if (!p->ok) {
        fprintf(stderr, "shell: %s\n", p->error);
        sh->last_status = 2;
        return 2;
    }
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
CY_FILE
  cat > "$L/builtins.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "shell.h"

/* The builtins that must run in the shell process itself: cd changes the shell's own working
 * directory, exit ends the shell, export sets a variable children inherit, pwd prints the
 * directory. Running any of these in a forked child would change only the child and vanish. */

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
CY_FILE
  cat > "$L/jobs.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <termios.h>
#include <sys/wait.h>
#include "shell.h"

/* Job control. A pipeline runs in its own process group; the foreground group owns the terminal
 * and receives Ctrl-C and Ctrl-Z, so the shell hands the terminal over with tcsetpgrp before it
 * waits and takes it back after. A stopped or backgrounded group becomes a job in the table, and
 * jobs, fg and bg list, resume and move them. */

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
        if (id == 0 || j->id == id) return j;   /* id 0: the most recent */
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
    signal(SIGINT, SIG_DFL);
    signal(SIGQUIT, SIG_DFL);
    signal(SIGTSTP, SIG_DFL);
    signal(SIGTTIN, SIG_DFL);
    signal(SIGTTOU, SIG_DFL);
}

void jobs_init(shell *sh) {
    sh->term_fd = STDIN_FILENO;
    sh->next_job_id = 1;
    if (!sh->interactive) { sh->pgid = getpgrp(); return; }
    sh->pgid = getpid();
    setpgid(sh->pgid, sh->pgid);
    signal(SIGINT, SIG_IGN);
    signal(SIGQUIT, SIG_IGN);
    signal(SIGTSTP, SIG_IGN);
    signal(SIGTTIN, SIG_IGN);
    signal(SIGTTOU, SIG_IGN);
    tcsetpgrp(sh->term_fd, sh->pgid);
}

/* Wait for one foreground group, catching a stop. Returns the last command's exit status, or
 * marks the group stopped and adds it to the table. */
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
        return 148;   /* 128 + SIGTSTP */
    }
    return status;
}

int jobs_register_background(shell *sh, pid_t *pids, size_t n, pid_t pgid, const char *cmd) {
    (void)pids; (void)n;
    if (!sh->interactive) {   /* no job control: just wait, as a plain shell would */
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
        int st;
        pid_t w;
        int done = 0;
        while ((w = waitpid(-j->pgid, &st, WNOHANG | WUNTRACED)) > 0) {
            if (WIFSTOPPED(st)) j->stopped = 1;
        }
        if (w < 0) done = 1;   /* ECHILD: nothing left in the group */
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
CY_FILE
  cat > "$L/line.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <termios.h>
#include "shell.h"

/* The interactive line editor. In script mode a line is just getline; at a real terminal the
 * shell reads one key at a time in raw mode, so it can move a cursor, erase a character and walk
 * back through history, then hands a finished line to the parser. Raw mode is entered only while
 * a line is being typed and left before a command runs, so the child sees a normal terminal. */

static char *history[256];
static int   hist_len = 0;

static void history_add(const char *line) {
    if (!*line) return;
    if (hist_len > 0 && strcmp(history[hist_len - 1], line) == 0) return;
    if (hist_len < 256) history[hist_len++] = strdup(line);
}

static void out(const char *s) { (void)!write(STDOUT_FILENO, s, strlen(s)); }

/* Repaint the line: carriage return, prompt, buffer, clear to end, then put the cursor back. */
static void redraw(const char *prompt, const char *buf, size_t len, size_t cur) {
    char seq[32];
    out("\r");
    out(prompt);
    (void)!write(STDOUT_FILENO, buf, len);
    out("\x1b[K");
    out("\r");
    size_t col = strlen(prompt) + cur;
    snprintf(seq, sizeof seq, "\x1b[%zuC", col);
    if (col) out(seq);
}

static char *read_cooked(void) {
    char *line = nullptr;
    size_t cap = 0;
    ssize_t r = getline(&line, &cap, stdin);
    if (r < 0) { free(line); return nullptr; }
    if (r > 0 && line[r - 1] == '\n') line[r - 1] = '\0';
    return line;
}

char *read_line(shell *sh, const char *prompt) {
    if (!sh->interactive) return read_cooked();

    struct termios orig, raw;
    tcgetattr(STDIN_FILENO, &orig);
    raw = orig;
    raw.c_lflag &= (unsigned)~(ICANON | ECHO | ISIG);
    raw.c_iflag &= (unsigned)~(IXON | ICRNL);
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

    char buf[4096];
    size_t len = 0, cur = 0;
    int hpos = hist_len;   /* one past the newest entry */
    buf[0] = '\0';
    out(prompt);

    for (;;) {
        char c;
        if (read(STDIN_FILENO, &c, 1) <= 0) {        /* end of input */
            if (len == 0) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); out("\r\n"); return nullptr; }
            break;
        }
        if (c == '\r' || c == '\n') { out("\r\n"); break; }
        if (c == 4) {                                 /* Ctrl-D */
            if (len == 0) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); out("\r\n"); return nullptr; }
            continue;
        }
        if (c == 3) {                                 /* Ctrl-C: throw the line away */
            out("^C\r\n");
            len = cur = 0; buf[0] = '\0';
            out(prompt);
            continue;
        }
        if (c == 127 || c == 8) {                     /* backspace */
            if (cur > 0) {
                memmove(buf + cur - 1, buf + cur, len - cur);
                cur--; len--; buf[len] = '\0';
                redraw(prompt, buf, len, cur);
            }
            continue;
        }
        if (c == 27) {                                /* an escape sequence: an arrow key */
            char seq[2];
            if (read(STDIN_FILENO, &seq[0], 1) <= 0) continue;
            if (read(STDIN_FILENO, &seq[1], 1) <= 0) continue;
            if (seq[0] != '[') continue;
            if (seq[1] == 'C') { if (cur < len) cur++; }           /* right */
            else if (seq[1] == 'D') { if (cur > 0) cur--; }        /* left */
            else if (seq[1] == 'A' || seq[1] == 'B') {             /* up / down: history */
                if (seq[1] == 'A' && hpos > 0) hpos--;
                else if (seq[1] == 'B' && hpos < hist_len) hpos++;
                else continue;
                if (hpos == hist_len) { len = cur = 0; buf[0] = '\0'; }
                else { strcpy(buf, history[hpos]); len = cur = strlen(buf); }
            }
            redraw(prompt, buf, len, cur);
            continue;
        }
        if ((unsigned char)c >= 32 && len + 1 < sizeof buf) {   /* a printable character */
            memmove(buf + cur + 1, buf + cur, len - cur);
            buf[cur++] = c; len++; buf[len] = '\0';
            redraw(prompt, buf, len, cur);
        }
    }

    tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig);
    buf[len] = '\0';
    history_add(buf);
    return strdup(buf);
}
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "shell.h"

/* The REPL: read a line, run it, repeat. This is the one file that is not part of the library;
 * the grader links everything else and supplies its own main for the tests. The shell reads from
 * a terminal (interactive, with line editing and job control), from a file named on the command
 * line, or from a pipe, and the same read-run loop serves all three. */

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

/* A here-document's body is the lines after the command, up to the delimiter word. Collect it
 * from the same input the command came from, before the command runs. */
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
CY_FILE
}
