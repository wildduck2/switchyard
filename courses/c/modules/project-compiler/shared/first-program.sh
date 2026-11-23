# shared/first-program.sh: the compiler as lesson 1 starts. Every function writes its files from scratch,
# so a setup is also a reset; only the file this lesson asks for is kept if it already exists.
prepare_first_program() {
  PC=/home/learner/lab/project-compiler/cc
  mkdir -p $PC/tests/align
  rm -f $PC/tests/* $PC/tests/align/*
  rm -f $PC/binop.c $PC/call.c $PC/cpp.c $PC/expr.c $PC/flow.c $PC/layout.c $PC/load.c $PC/logic.c $PC/ptr.c $PC/types.c $PC/vars.c $PC/run-tests.sh $PC/selfhost.sh
cat > $PC/cc.h <<'PC_EOF'
#ifndef CC_H
#define CC_H

/* gcc reads the first branch; the #else branch is for when this compiler compiles itself. */
#ifndef MYCC
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#else
#define NULL 0
int printf(char *fmt, ...);
int dprintf(int fd, char *fmt, ...);
int snprintf(char *buf, long n, char *fmt, ...);
void *malloc(long n);
void *calloc(long n, long size);
int strcmp(char *a, char *b);
int strncmp(char *a, char *b, long n);
long strlen(char *s);
void *memcpy(void *dst, void *src, long n);
void exit(int code);
int open(char *path, int flags, ...);
long read(int fd, void *buf, long n);
#endif

#define TK_EOF 0
#define TK_NUM 1
#define TK_IDENT 2
#define TK_PUNCT 3
#define TK_KW 4

struct Token {
    int kind;
    struct Token *next;
    long val;
    char *str;
    int line;
};

#define ND_NUM 1
#define ND_RETURN 13
#define ND_BLOCK 14

struct Node {
    int kind;
    struct Node *next;
    struct Node *lhs;
    struct Node *rhs;
    long val;
    struct Node *body;
};

struct Function {
    struct Function *next;
    char *name;
    struct Node *body;
};

struct Program {
    struct Function *funcs;
};

void error(char *msg);
void error_tok(struct Token *tok, char *msg);
void error_name(struct Token *tok, char *msg);
void error_expected(struct Token *tok, char *what);
void error_wanted(struct Token *tok, char *what);
char *read_file(char *path);

struct Token *tokenize(char *src);

struct Program *parse(struct Token *tok);
int consume(char *op);
struct Node *unary(void);
struct Node *new_node(int kind);

void gen_program(struct Program *prog);
void gen_expr(struct Node *n);
void gen_stmt(struct Node *n);

#endif
PC_EOF
cat > $PC/lex.c <<'PC_EOF'
#include "cc.h"

struct Token *new_token(int kind, struct Token *cur, char *str, int line) {
    struct Token *t = calloc(1, sizeof(struct Token));
    t->kind = kind;
    t->str = str;
    t->line = line;
    cur->next = t;
    return t;
}

char *copy_str(char *p, int n) {
    char *s = calloc(1, n + 1);
    memcpy(s, p, n);
    return s;
}

int is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

int is_digit(char c) {
    return c >= '0' && c <= '9';
}

int starts_with(char *p, char *q) {
    return strncmp(p, q, strlen(q)) == 0;
}

int is_keyword(char *s) {
    if (strcmp(s, "return") == 0)
        return 1;
    if (strcmp(s, "int") == 0)
        return 1;
    return 0;
}

int is_punct1(char c) {
    char *q = "+-*/%()<>=;{},[]&.!";
    while (*q) {
        if (*q == c)
            return 1;
        q = q + 1;
    }
    return 0;
}

struct Token *tokenize(char *p) {
    struct Token head;
    head.next = NULL;
    struct Token *cur = &head;
    int line = 1;
    while (*p) {
        if (*p == '\n') {
            line = line + 1;
            p = p + 1;
        } else if (*p == ' ' || *p == '\t' || *p == '\r') {
            p = p + 1;
        } else if (starts_with(p, "//")) {
            while (*p && *p != '\n')
                p = p + 1;
        } else if (starts_with(p, "/*")) {
            p = p + 2;
            while (*p && !starts_with(p, "*/")) {
                if (*p == '\n')
                    line = line + 1;
                p = p + 1;
            }
            if (*p)
                p = p + 2;
        } else if (is_digit(*p)) {
            char *start = p;
            long v = 0;
            while (is_digit(*p)) {
                v = v * 10 + (*p - '0');
                p = p + 1;
            }
            cur = new_token(TK_NUM, cur, copy_str(start, p - start), line);
            cur->val = v;
        } else if (is_alpha(*p)) {
            char *start = p;
            while (is_alpha(*p) || is_digit(*p))
                p = p + 1;
            char *s = copy_str(start, p - start);
            if (is_keyword(s))
                cur = new_token(TK_KW, cur, s, line);
            else
                cur = new_token(TK_IDENT, cur, s, line);
        } else if (starts_with(p, "...")) {
            cur = new_token(TK_PUNCT, cur, copy_str(p, 3), line);
            p = p + 3;
        } else if (starts_with(p, "==") || starts_with(p, "!=") || starts_with(p, "<=") || starts_with(p, ">=") || starts_with(p, "&&") || starts_with(p, "||") || starts_with(p, "->")) {
            cur = new_token(TK_PUNCT, cur, copy_str(p, 2), line);
            p = p + 2;
        } else if (is_punct1(*p)) {
            cur = new_token(TK_PUNCT, cur, copy_str(p, 1), line);
            p = p + 1;
        } else {
            error("unexpected character in the source");
        }
    }
    cur = new_token(TK_EOF, cur, "", line);
    return head.next;
}
PC_EOF
cat > $PC/main.c <<'PC_EOF'
#include "cc.h"

void error(char *msg) {
    dprintf(2, "cc: %s\n", msg);
    exit(1);
}

void error_tok(struct Token *tok, char *msg) {
    dprintf(2, "cc: line %d: %s\n", tok->line, msg);
    exit(1);
}

void error_name(struct Token *tok, char *msg) {
    dprintf(2, "cc: line %d: %s '%s'\n", tok->line, msg, tok->str);
    exit(1);
}

void error_expected(struct Token *tok, char *what) {
    if (tok->kind == TK_EOF)
        dprintf(2, "cc: line %d: expected '%s' but found the end of the file\n", tok->line, what);
    else
        dprintf(2, "cc: line %d: expected '%s' but found '%s'\n", tok->line, what, tok->str);
    exit(1);
}

void error_wanted(struct Token *tok, char *what) {
    if (tok->kind == TK_EOF)
        dprintf(2, "cc: line %d: expected %s but found the end of the file\n", tok->line, what);
    else
        dprintf(2, "cc: line %d: expected %s but found '%s'\n", tok->line, what, tok->str);
    exit(1);
}

char *read_file(char *path) {
    int fd = open(path, 0);
    if (fd < 0)
        error("cannot open the input file");
    long cap = 1048576;
    char *buf = calloc(1, cap);
    long n = 0;
    long r = 1;
    while (r > 0) {
        r = read(fd, buf + n, cap - n - 1);
        if (r > 0)
            n = n + r;
    }
    return buf;
}

int main(int argc, char **argv) {
    if (argc != 2)
        error("usage: prog file.c");
    char *src = read_file(argv[1]);
    struct Token *tok = tokenize(src);
    struct Program *prog = parse(tok);
    gen_program(prog);
    return 0;
}
PC_EOF
cat > $PC/parse.c <<'PC_EOF'
#include "cc.h"

struct Token *tok;
struct Function *funcs;

struct Node *expr(void);
struct Node *stmt(void);
struct Node *compound_stmt(void);

int equal(char *op) {
    return (tok->kind == TK_PUNCT || tok->kind == TK_KW) && strcmp(tok->str, op) == 0;
}

int consume(char *op) {
    if (equal(op)) {
        tok = tok->next;
        return 1;
    }
    return 0;
}

void skip(char *op) {
    if (!consume(op))
        error_expected(tok, op);
}

int align_to(int n, int align) {
    return (n + align - 1) / align * align;
}

struct Node *new_node(int kind) {
    struct Node *n = calloc(1, sizeof(struct Node));
    n->kind = kind;
    return n;
}

struct Node *new_num(long val) {
    struct Node *n = new_node(ND_NUM);
    n->val = val;
    return n;
}

struct Node *new_binary(int kind, struct Node *lhs, struct Node *rhs) {
    struct Node *n = new_node(kind);
    n->lhs = lhs;
    n->rhs = rhs;
    return n;
}

struct Node *primary(void) {
    if (consume("(")) {
        struct Node *n = expr();
        skip(")");
        return n;
    }
    if (tok->kind == TK_NUM) {
        struct Node *n = new_num(tok->val);
        tok = tok->next;
        return n;
    }
    error_wanted(tok, "an expression");
    return NULL;
}

struct Node *unary(void) {
    return primary();
}

struct Node *expr(void) {
    return unary();
}

struct Node *stmt(void) {
    if (consume("return")) {
        struct Node *n = new_node(ND_RETURN);
        if (!equal(";"))
            n->lhs = expr();
        skip(";");
        return n;
    }
    error_expected(tok, "return");
    return NULL;
}

struct Node *compound_stmt(void) {
    skip("{");
    struct Node head;
    head.next = NULL;
    struct Node *cur = &head;
    while (!equal("}")) {
        if (tok->kind == TK_EOF)
            error_expected(tok, "}");
        cur->next = stmt();
        cur = cur->next;
    }
    skip("}");
    struct Node *n = new_node(ND_BLOCK);
    n->body = head.next;
    return n;
}

void function(char *name) {
    struct Function *fn = calloc(1, sizeof(struct Function));
    fn->name = name;
    skip("(");
    skip(")");
    fn->next = funcs;
    funcs = fn;
    fn->body = compound_stmt();
}

void toplevel(void) {
    skip("int");
    if (tok->kind != TK_IDENT)
        error_wanted(tok, "a function name");
    char *name = tok->str;
    tok = tok->next;
    function(name);
}

struct Program *parse(struct Token *t) {
    tok = t;
    struct Program *prog = calloc(1, sizeof(struct Program));
    while (tok->kind != TK_EOF)
        toplevel();
    prog->funcs = funcs;
    return prog;
}
PC_EOF
[ -f $PC/gen.c ] || cat > $PC/gen.c <<'PC_EOF'
#include "cc.h"

/* TODO: write the tree out as assembly on standard output. */

void gen_expr(struct Node *n) {
    /* TODO: leave the value of n in %rax */
    (void)n;
}

void gen_stmt(struct Node *n) {
    /* TODO: a block runs its statements in order; a return puts its value in %rax and returns */
    (void)n;
}

void gen_program(struct Program *prog) {
    /* TODO: for each function that has a body, emit .globl, the label, then its statements */
    (void)prog;
}
PC_EOF
cat > $PC/cc-run.sh <<'PC_EOF'
#!/bin/sh
# cc-run.sh file.c: compile with ./prog, assemble and link the x86-64 output, run it under cy-x86, print the exit status
f=${1%.c}
./prog "$1" > "$f.s" || { echo "compile failed"; exit 1; }
x86_64-linux-gnu-gcc "$f.s" -o "$f" || { echo "assemble failed"; exit 1; }
cy-x86 "./$f"
echo "exit=$?"
PC_EOF
cat > $PC/tests/s1-ret0.c <<'PC_EOF'
// exit: 0
int main() { return 0; }
PC_EOF
cat > $PC/tests/s1-ret255.c <<'PC_EOF'
// exit: 255
int main() {
    return 255;
}
PC_EOF
cat > $PC/tests/s1-ret42.c <<'PC_EOF'
// exit: 42
int main() { return 42; }
PC_EOF
}
