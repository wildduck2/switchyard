# shared/asts.sh: a parser that builds the tree in an arena, with ast_eval and ast_print unwritten
L=/home/learner/lab/parsing/tree

prepare_asts() {
  [ -d "$L" ] && return 0
  mkdir -p "$L"
  cat > "$L/arena.h" <<'CY_FILE'
#ifndef ARENA_H
#define ARENA_H

#include <stddef.h>

typedef struct arena_block arena_block;

typedef struct {
    arena_block *head;        /* newest block; older ones hang off it */
    size_t       block_size;  /* default size of a new block's data */
} arena;

arena arena_new(size_t block_size);
void *arena_alloc(arena *a, size_t size, size_t align);   /* zeroed, aligned; nullptr if out of memory */
char *arena_strndup(arena *a, const char *s, size_t n);   /* copy n bytes and add a NUL */
void  arena_free(arena *a);                               /* the only call that returns memory */

#define ARENA_NEW(a, T) ((T *)arena_alloc((a), sizeof(T), alignof(T)))

#endif
CY_FILE
  cat > "$L/arena.c" <<'CY_FILE'
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "arena.h"

struct arena_block {
    arena_block   *next;
    size_t         cap;
    size_t         used;
    unsigned char  data[];
};

arena arena_new(size_t block_size) {
    return (arena){ .head = nullptr, .block_size = block_size ? block_size : 4096 };
}

static arena_block *add_block(arena *a, size_t min) {
    size_t cap = min > a->block_size ? min : a->block_size;
    arena_block *b = malloc(sizeof *b + cap);
    if (!b) return nullptr;
    b->next = a->head;
    b->cap = cap;
    b->used = 0;
    a->head = b;
    return b;
}

void *arena_alloc(arena *a, size_t size, size_t align) {
    for (int tries = 0; tries < 2; tries++) {
        arena_block *b = a->head;
        if (b) {
            uintptr_t addr = (uintptr_t)(b->data + b->used);
            size_t pad = (size_t)((align - addr % align) % align);
            if (b->used + pad + size <= b->cap) {
                void *p = b->data + b->used + pad;
                b->used += pad + size;
                return memset(p, 0, size);
            }
        }
        if (!add_block(a, size + align)) return nullptr;
    }
    return nullptr;
}

char *arena_strndup(arena *a, const char *s, size_t n) {
    char *p = arena_alloc(a, n + 1, 1);
    if (p) memcpy(p, s, n);
    return p;
}

void arena_free(arena *a) {
    for (arena_block *b = a->head, *next; b; b = next) {
        next = b->next;
        free(b);
    }
    a->head = nullptr;
}
CY_FILE
  cat > "$L/lexer.h" <<'CY_FILE'
#ifndef LEXER_H
#define LEXER_H

#include <stddef.h>

typedef enum {
    TOK_EOF, TOK_NUMBER, TOK_IDENT,
    TOK_PLUS, TOK_MINUS, TOK_STAR, TOK_SLASH, TOK_CARET,
    TOK_LPAREN, TOK_RPAREN, TOK_SEMI,
    TOK_ERROR
} tok_kind;

typedef struct {
    tok_kind    kind;
    const char *start;   /* points into the source; the text is not copied */
    size_t      len;
    int         line;    /* 1-based */
    int         col;     /* 1-based, counted in bytes */
    double      number;  /* the value, for TOK_NUMBER */
} token;

typedef struct {
    const char *cur;     /* the next byte to read */
    int         line;
    int         col;
} lexer;

void        lex_init(lexer *lx, const char *src);
token       lex_next(lexer *lx);
const char *tok_name(tok_kind k);

#endif
CY_FILE
  cat > "$L/lexer.c" <<'CY_FILE'
#include <stdlib.h>
#include <string.h>
#include "lexer.h"

void lex_init(lexer *lx, const char *src) {
    lx->cur = src;
    lx->line = 1;
    lx->col = 1;
}

const char *tok_name(tok_kind k) {
    switch (k) {
    case TOK_EOF:    return "EOF";
    case TOK_NUMBER: return "NUMBER";
    case TOK_IDENT:  return "IDENT";
    case TOK_PLUS:   return "PLUS";
    case TOK_MINUS:  return "MINUS";
    case TOK_STAR:   return "STAR";
    case TOK_SLASH:  return "SLASH";
    case TOK_CARET:  return "CARET";
    case TOK_LPAREN: return "LPAREN";
    case TOK_RPAREN: return "RPAREN";
    case TOK_SEMI:   return "SEMI";
    case TOK_ERROR:  return "ERROR";
    }
    return "?";
}

static bool is_digit(char c) { return c >= '0' && c <= '9'; }
static bool is_alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }

/* Consume one byte and keep the line and column in step. */
static char advance(lexer *lx) {
    char c = *lx->cur++;
    if (c == '\n') { lx->line++; lx->col = 1; }
    else lx->col++;
    return c;
}

static void skip_space(lexer *lx) {
    while (*lx->cur == ' ' || *lx->cur == '\t' || *lx->cur == '\n' || *lx->cur == '\r')
        advance(lx);
}

token lex_next(lexer *lx) {
    skip_space(lx);
    token t = { .kind = TOK_EOF, .start = lx->cur, .len = 0, .line = lx->line, .col = lx->col };
    char c = *lx->cur;
    if (c == '\0') return t;

    if (is_digit(c)) {
        while (is_digit(*lx->cur)) advance(lx);
        if (*lx->cur == '.' && is_digit(lx->cur[1])) {
            advance(lx);
            while (is_digit(*lx->cur)) advance(lx);
        }
        t.kind = TOK_NUMBER;
        t.len = (size_t)(lx->cur - t.start);
        char buf[64];
        if (t.len >= sizeof buf) { t.kind = TOK_ERROR; return t; }
        memcpy(buf, t.start, t.len);
        buf[t.len] = '\0';
        t.number = strtod(buf, nullptr);
        return t;
    }

    if (is_alpha(c)) {
        while (is_alpha(*lx->cur) || is_digit(*lx->cur)) advance(lx);
        t.kind = TOK_IDENT;
        t.len = (size_t)(lx->cur - t.start);
        return t;
    }

    advance(lx);
    t.len = 1;
    switch (c) {
    case '+': t.kind = TOK_PLUS;   break;
    case '-': t.kind = TOK_MINUS;  break;
    case '*': t.kind = TOK_STAR;   break;
    case '/': t.kind = TOK_SLASH;  break;
    case '^': t.kind = TOK_CARET;  break;
    case '(': t.kind = TOK_LPAREN; break;
    case ')': t.kind = TOK_RPAREN; break;
    case ';': t.kind = TOK_SEMI;   break;
    default:  t.kind = TOK_ERROR;  break;
    }
    return t;
}
CY_FILE
  cat > "$L/ast.h" <<'CY_FILE'
#ifndef AST_H
#define AST_H

#include <stdio.h>
#include "arena.h"
#include "lexer.h"

typedef enum { NODE_NUM, NODE_UNARY, NODE_BINARY } node_kind;

typedef struct node node;
struct node {
    node_kind kind;     /* the tag: says which union member is live */
    int       line;
    int       col;
    union {
        double num;                                     /* NODE_NUM */
        struct { tok_kind op; node *operand; } unary;   /* NODE_UNARY */
        struct { tok_kind op; node *lhs, *rhs; } binary; /* NODE_BINARY */
    };
};

/* Parse one expression into a tree allocated from a. nullptr on a syntax error, reason in *err. */
node  *parse(arena *a, const char *src, const char **err);

double ast_eval(const node *n);
void   ast_print(const node *n, FILE *out);   /* as an s-expression: (+ 2 (* 3 4)) */
const char *op_symbol(tok_kind k);            /* "+" for TOK_PLUS, and so on */

#endif
CY_FILE
  cat > "$L/parser.c" <<'CY_FILE'
#include "ast.h"

typedef struct {
    arena      *a;
    lexer       lx;
    token       tok;
    const char *err;
} parser;

static void next(parser *p) { p->tok = lex_next(&p->lx); }

static void fail(parser *p, const char *msg) {
    if (!p->err) p->err = msg;
}

static bool infix_bp(tok_kind k, int *lbp, int *rbp) {
    switch (k) {
    case TOK_PLUS:
    case TOK_MINUS: *lbp = 1; *rbp = 2; return true;
    case TOK_STAR:
    case TOK_SLASH: *lbp = 3; *rbp = 4; return true;
    case TOK_CARET: *lbp = 8; *rbp = 7; return true;
    default:        return false;
    }
}

#define PREFIX_BP 5

static node *new_node(parser *p, node_kind kind, const token *at) {
    node *n = ARENA_NEW(p->a, node);
    if (!n) { fail(p, "out of memory"); return nullptr; }
    n->kind = kind;
    n->line = at->line;
    n->col = at->col;
    return n;
}

static node *parse_expr(parser *p, int min_bp) {
    token t = p->tok;
    next(p);
    node *lhs;
    if (t.kind == TOK_NUMBER) {
        lhs = new_node(p, NODE_NUM, &t);
        if (lhs) lhs->num = t.number;
    } else if (t.kind == TOK_LPAREN) {
        lhs = parse_expr(p, 0);
        if (lhs && p->tok.kind != TOK_RPAREN) { fail(p, "expected ')'"); return nullptr; }
        if (lhs) next(p);
    } else if (t.kind == TOK_MINUS) {
        node *operand = parse_expr(p, PREFIX_BP);
        if (!operand) return nullptr;
        lhs = new_node(p, NODE_UNARY, &t);
        if (lhs) { lhs->unary.op = TOK_MINUS; lhs->unary.operand = operand; }
    } else {
        fail(p, "expected an expression");
        return nullptr;
    }

    while (lhs) {
        int lbp, rbp;
        if (!infix_bp(p->tok.kind, &lbp, &rbp) || lbp < min_bp) break;
        token op = p->tok;
        next(p);
        node *rhs = parse_expr(p, rbp);
        if (!rhs) return nullptr;
        node *n = new_node(p, NODE_BINARY, &op);
        if (!n) return nullptr;
        n->binary.op = op.kind;
        n->binary.lhs = lhs;
        n->binary.rhs = rhs;
        lhs = n;
    }
    return lhs;
}

node *parse(arena *a, const char *src, const char **err) {
    parser p = { .a = a, .err = nullptr };
    lex_init(&p.lx, src);
    next(&p);
    node *root = parse_expr(&p, 0);
    if (root && p.tok.kind != TOK_EOF) {
        fail(&p, "unexpected input after the expression");
        root = nullptr;
    }
    if (!root && err) *err = p.err ? p.err : "syntax error";
    return root;
}
CY_FILE
  cat > "$L/ast.c" <<'CY_FILE'
#include <math.h>
#include "ast.h"

const char *op_symbol(tok_kind k) {
    switch (k) {
    case TOK_PLUS:  return "+";
    case TOK_MINUS: return "-";
    case TOK_STAR:  return "*";
    case TOK_SLASH: return "/";
    case TOK_CARET: return "^";
    default:        return "?";
    }
}

double ast_eval(const node *n) {
    (void)n;
    return 0;
}

void ast_print(const node *n, FILE *out) {
    (void)n;
    (void)out;
}
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "ast.h"

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s EXPRESSION\n", argv[0]);
        return 2;
    }
    arena a = arena_new(4096);
    const char *err;
    node *root = parse(&a, argv[1], &err);
    if (!root) {
        printf("error: %s\n", err);
        arena_free(&a);
        return 1;
    }
    ast_print(root, stdout);
    printf(" = %g\n", ast_eval(root));
    arena_free(&a);
    return 0;
}
CY_FILE
  cat > "$L/ldflags" <<'CY_FILE'
-lm
CY_FILE
}
