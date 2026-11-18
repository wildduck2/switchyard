# shared/exam.sh: the three exam checkpoints, each a finished project with one thing wrong or missing

prepare_exam_lex() {
  L=/home/learner/lab/parsing/exam/lexer-comments
  [ -d "$L" ] && return 0
  mkdir -p "$L"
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
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "lexer.h"

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s EXPRESSION\n", argv[0]);
        return 2;
    }
    lexer lx;
    lex_init(&lx, argv[1]);
    for (;;) {
        token t = lex_next(&lx);
        printf("%d:%d %s", t.line, t.col, tok_name(t.kind));
        if (t.kind != TOK_EOF) printf(" \"%.*s\"", (int)t.len, t.start);
        printf("\n");
        if (t.kind == TOK_EOF) break;
    }
    return 0;
}
CY_FILE
}

prepare_exam_calc() {
  L=/home/learner/lab/parsing/exam/calc-table
  [ -d "$L" ] && return 0
  mkdir -p "$L"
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
  cat > "$L/parser.h" <<'CY_FILE'
#ifndef PARSER_H
#define PARSER_H

#include "lexer.h"

/* Parse and evaluate one expression. False on a syntax error, with the reason in *err. */
bool calc(const char *src, double *out, const char **err);

#endif
CY_FILE
  cat > "$L/parser.c" <<'CY_FILE'
#include <math.h>
#include "parser.h"

typedef struct {
    lexer       lx;
    token       tok;   /* the lookahead */
    const char *err;
} parser;

static void next(parser *p) { p->tok = lex_next(&p->lx); }

static void fail(parser *p, const char *msg) {
    if (!p->err) p->err = msg;
}

/* How hard each infix operator pulls on its left and right operand. A higher number binds
 * tighter; right > left makes the operator left-associative, left > right makes it right. */
static bool infix_bp(tok_kind k, int *lbp, int *rbp) {
    switch (k) {
    case TOK_PLUS:
    case TOK_MINUS: *lbp = 1; *rbp = 2; return true;
    case TOK_STAR:
    case TOK_SLASH: *lbp = 3; *rbp = 4; return true;
    case TOK_CARET: *lbp = 7; *rbp = 8; return true;
    default:        return false;
    }
}

#define PREFIX_BP 9

static double apply(tok_kind op, double l, double r) {
    switch (op) {
    case TOK_PLUS:  return l + r;
    case TOK_MINUS: return l - r;
    case TOK_STAR:  return l * r;
    case TOK_SLASH: return l / r;
    case TOK_CARET: return pow(l, r);
    default:        return 0;
    }
}

static double parse_expr(parser *p, int min_bp) {
    token t = p->tok;
    next(p);
    double lhs;
    if (t.kind == TOK_NUMBER) {
        lhs = t.number;
    } else if (t.kind == TOK_LPAREN) {
        lhs = parse_expr(p, 0);
        if (p->tok.kind != TOK_RPAREN) {
            fail(p, "expected ')'");
            return 0;
        }
        next(p);
    } else if (t.kind == TOK_MINUS) {
        lhs = -parse_expr(p, PREFIX_BP);
    } else {
        fail(p, "expected an expression");
        return 0;
    }

    for (;;) {
        int lbp, rbp;
        if (p->err || !infix_bp(p->tok.kind, &lbp, &rbp) || lbp < min_bp) break;
        tok_kind op = p->tok.kind;
        next(p);
        double rhs = parse_expr(p, rbp);
        lhs = apply(op, lhs, rhs);
    }
    return lhs;
}

bool calc(const char *src, double *out, const char **err) {
    parser p = { .err = nullptr };
    lex_init(&p.lx, src);
    next(&p);
    double v = parse_expr(&p, 0);
    if (!p.err && p.tok.kind != TOK_EOF) fail(&p, "unexpected input after the expression");
    if (p.err) {
        if (err) *err = p.err;
        return false;
    }
    *out = v;
    return true;
}
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "parser.h"

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s EXPRESSION\n", argv[0]);
        return 2;
    }
    double v;
    const char *err;
    if (!calc(argv[1], &v, &err)) {
        printf("error: %s\n", err);
        return 1;
    }
    printf("%g\n", v);
    return 0;
}
CY_FILE
  cat > "$L/ldflags" <<'CY_FILE'
-lm
CY_FILE
}

prepare_exam_json() {
  L=/home/learner/lab/parsing/exam/json-util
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
  cat > "$L/json.h" <<'CY_FILE'
#ifndef JSON_H
#define JSON_H

#include <stddef.h>
#include "arena.h"

typedef enum { JSON_NULL, JSON_BOOL, JSON_NUMBER, JSON_STRING, JSON_ARRAY, JSON_OBJECT } json_kind;

typedef struct json json;
struct json {
    json_kind   kind;      /* the tag: says which union member is live */
    json       *next;      /* next sibling, when this value sits in an array or object */
    const char *key;       /* the member name, when it sits in an object */
    size_t      key_len;
    union {
        bool   boolean;                                  /* JSON_BOOL */
        double number;                                   /* JSON_NUMBER */
        struct { const char *data; size_t len; } string; /* JSON_STRING: decoded, may hold NULs */
        json  *first;                                    /* JSON_ARRAY, JSON_OBJECT: first child */
    };
};

typedef struct {
    int         line;   /* 1-based */
    int         col;    /* 1-based, in bytes */
    const char *msg;
} json_error;

#define JSON_MAX_DEPTH 256   /* nesting limit: deeper input is an error, not a stack overflow */

/* Parse one JSON document. The tree lives in a and dies with it. nullptr on a syntax error,
 * with the position and reason in *err. */
json       *json_parse(arena *a, const char *text, size_t len, json_error *err);

const json *json_get(const json *obj, const char *key);   /* first member named key, or nullptr */
size_t      json_len(const json *v);                      /* children of an array or object */

/* The compact text of a value, in a malloc'd string the caller frees. nullptr if out of memory. */
char       *json_dump(const json *v);

/* True only when obj is an object with a member named key that is a number; stores it in *out. */
bool        json_get_number(const json *obj, const char *key, double *out);

/* Nesting depth: 0 for a scalar, 1 for an array or object holding only scalars (or nothing),
 * and one more for each level of arrays and objects inside. */
size_t      json_depth(const json *v);

#endif
CY_FILE
  cat > "$L/json_string.h" <<'CY_FILE'
#ifndef JSON_STRING_H
#define JSON_STRING_H

#include <stddef.h>
#include "arena.h"

/* Decode the string literal whose opening quote is at **pp, stopping before end.
 * On success: returns true, *out is a NUL-terminated copy in a with the escapes decoded to
 * UTF-8, *out_len is its length in bytes (it may contain NULs), and *pp is just past the
 * closing quote. On failure: returns false, *msg names the problem, and *pp points at the
 * byte to blame. */
bool json_scan_string(const char **pp, const char *end, arena *a,
                      const char **out, size_t *out_len, const char **msg);

#endif
CY_FILE
  cat > "$L/json.c" <<'CY_FILE'
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "json.h"
#include "json_string.h"

typedef struct {
    arena      *a;
    const char *p;      /* the next byte */
    const char *end;
    int         depth;
    const char *msg;    /* the first error and where it was found */
    const char *at;
} parser;

static void fail(parser *ps, const char *at, const char *msg) {
    if (ps->msg) return;
    ps->msg = msg;
    ps->at = at;
}

static char peek(const parser *ps) { return ps->p < ps->end ? *ps->p : '\0'; }

static void skip_ws(parser *ps) {
    while (ps->p < ps->end && (*ps->p == ' ' || *ps->p == '\t' || *ps->p == '\n' || *ps->p == '\r'))
        ps->p++;
}

static json *new_json(parser *ps, json_kind kind) {
    json *v = ARENA_NEW(ps->a, json);
    if (!v) fail(ps, ps->p, "out of memory");
    else v->kind = kind;
    return v;
}

static json *parse_value(parser *ps);

static bool is_digit(char c) { return c >= '0' && c <= '9'; }

/* number = [ "-" ] ( "0" | digit1-9 { digit } ) [ "." digit { digit } ] [ ("e"|"E") ["+"|"-"] digit { digit } ] */
static json *parse_number(parser *ps) {
    const char *start = ps->p;
    const char *q = start;
    if (q < ps->end && *q == '-') q++;
    if (q >= ps->end || !is_digit(*q)) { fail(ps, q, "expected a digit"); return nullptr; }
    if (*q == '0') q++;                                   /* a leading zero stands alone: no "01" */
    else while (q < ps->end && is_digit(*q)) q++;
    if (q < ps->end && *q == '.') {
        q++;
        if (q >= ps->end || !is_digit(*q)) { fail(ps, q, "expected a digit after the decimal point"); return nullptr; }
        while (q < ps->end && is_digit(*q)) q++;
    }
    if (q < ps->end && (*q == 'e' || *q == 'E')) {
        q++;
        if (q < ps->end && (*q == '+' || *q == '-')) q++;
        if (q >= ps->end || !is_digit(*q)) { fail(ps, q, "expected a digit in the exponent"); return nullptr; }
        while (q < ps->end && is_digit(*q)) q++;
    }
    char *text = arena_strndup(ps->a, start, (size_t)(q - start));   /* strtod needs a NUL */
    json *v = new_json(ps, JSON_NUMBER);
    if (!text || !v) return nullptr;
    v->number = strtod(text, nullptr);
    if (isinf(v->number)) { fail(ps, start, "number out of range"); return nullptr; }
    ps->p = q;
    return v;
}

static json *parse_string_value(parser *ps) {
    const char *at = ps->p;
    const char *data;
    size_t len;
    const char *msg;
    if (!json_scan_string(&ps->p, ps->end, ps->a, &data, &len, &msg)) {
        fail(ps, ps->p, msg);
        return nullptr;
    }
    json *v = new_json(ps, JSON_STRING);
    if (!v) { ps->p = at; return nullptr; }
    v->string.data = data;
    v->string.len = len;
    return v;
}

static json *parse_literal(parser *ps, const char *word, json_kind kind, bool b) {
    size_t n = strlen(word);
    if ((size_t)(ps->end - ps->p) < n || memcmp(ps->p, word, n) != 0) {
        fail(ps, ps->p, "invalid literal");
        return nullptr;
    }
    json *v = new_json(ps, kind);
    if (!v) return nullptr;
    v->boolean = b;
    ps->p += n;
    return v;
}

static json *parse_array(parser *ps) {
    json *arr = new_json(ps, JSON_ARRAY);
    if (!arr) return nullptr;
    ps->p++;                                  /* [ */
    skip_ws(ps);
    if (peek(ps) == ']') { ps->p++; return arr; }
    json **tail = &arr->first;
    for (;;) {
        json *item = parse_value(ps);
        if (!item) return nullptr;
        *tail = item;
        tail = &item->next;
        skip_ws(ps);
        if (peek(ps) == ',') {
            ps->p++;
            skip_ws(ps);
            if (peek(ps) == ']') { fail(ps, ps->p, "trailing comma"); return nullptr; }
        } else if (peek(ps) == ']') {
            ps->p++;
            return arr;
        } else {
            fail(ps, ps->p, ps->p < ps->end ? "expected ',' or ']'" : "unexpected end of input");
            return nullptr;
        }
    }
}

static json *parse_object(parser *ps) {
    json *obj = new_json(ps, JSON_OBJECT);
    if (!obj) return nullptr;
    ps->p++;                                  /* { */
    skip_ws(ps);
    if (peek(ps) == '}') { ps->p++; return obj; }
    json **tail = &obj->first;
    for (;;) {
        if (peek(ps) != '"') {
            fail(ps, ps->p, ps->p < ps->end ? "expected a string key" : "unexpected end of input");
            return nullptr;
        }
        json *key = parse_string_value(ps);
        if (!key) return nullptr;
        skip_ws(ps);
        if (peek(ps) != ':') {
            fail(ps, ps->p, ps->p < ps->end ? "expected ':'" : "unexpected end of input");
            return nullptr;
        }
        ps->p++;
        skip_ws(ps);
        json *val = parse_value(ps);
        if (!val) return nullptr;
        val->key = key->string.data;
        val->key_len = key->string.len;
        *tail = val;
        tail = &val->next;
        skip_ws(ps);
        if (peek(ps) == ',') {
            ps->p++;
            skip_ws(ps);
            if (peek(ps) == '}') { fail(ps, ps->p, "trailing comma"); return nullptr; }
        } else if (peek(ps) == '}') {
            ps->p++;
            return obj;
        } else {
            fail(ps, ps->p, ps->p < ps->end ? "expected ',' or '}'" : "unexpected end of input");
            return nullptr;
        }
    }
}

static json *parse_value(parser *ps) {
    skip_ws(ps);
    char c = peek(ps);
    if (ps->p >= ps->end) { fail(ps, ps->p, "unexpected end of input"); return nullptr; }
    if (c == '{' || c == '[') {
        if (ps->depth >= JSON_MAX_DEPTH) { fail(ps, ps->p, "nesting too deep"); return nullptr; }
        ps->depth++;
        json *v = c == '{' ? parse_object(ps) : parse_array(ps);
        ps->depth--;
        return v;
    }
    if (c == '"') return parse_string_value(ps);
    if (c == '-' || is_digit(c)) return parse_number(ps);
    if (c == 't') return parse_literal(ps, "true", JSON_BOOL, true);
    if (c == 'f') return parse_literal(ps, "false", JSON_BOOL, false);
    if (c == 'n') return parse_literal(ps, "null", JSON_NULL, false);
    fail(ps, ps->p, "unexpected character");
    return nullptr;
}

json *json_parse(arena *a, const char *text, size_t len, json_error *err) {
    parser ps = { .a = a, .p = text, .end = text + len };
    json *v = parse_value(&ps);
    if (v) {
        skip_ws(&ps);
        if (ps.p < ps.end) { fail(&ps, ps.p, "unexpected data after the value"); v = nullptr; }
    }
    if (!v && err) {
        err->line = 1;
        err->col = 1;
        for (const char *q = text; q < ps.at; q++) {
            if (*q == '\n') { err->line++; err->col = 1; }
            else err->col++;
        }
        err->msg = ps.msg ? ps.msg : "syntax error";
    }
    return v;
}

const json *json_get(const json *obj, const char *key) {
    if (!obj || obj->kind != JSON_OBJECT) return nullptr;
    size_t n = strlen(key);
    for (const json *m = obj->first; m; m = m->next)
        if (m->key_len == n && memcmp(m->key, key, n) == 0) return m;
    return nullptr;
}

size_t json_len(const json *v) {
    size_t n = 0;
    if (v && (v->kind == JSON_ARRAY || v->kind == JSON_OBJECT))
        for (const json *c = v->first; c; c = c->next) n++;
    return n;
}
CY_FILE
  cat > "$L/json_string.c" <<'CY_FILE'
#include "json_string.h"

/* Four hex digits at s, all inside [s, end). */
static bool hex4(const char *s, const char *end, unsigned *out) {
    if (end - s < 4) return false;
    unsigned v = 0;
    for (int i = 0; i < 4; i++) {
        char c = s[i];
        unsigned d;
        if (c >= '0' && c <= '9') d = (unsigned)(c - '0');
        else if (c >= 'a' && c <= 'f') d = (unsigned)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') d = (unsigned)(c - 'A' + 10);
        else return false;
        v = v << 4 | d;
    }
    *out = v;
    return true;
}

/* Write code point cp as UTF-8 at out; returns the byte count (1 to 4). */
static size_t put_utf8(char *out, unsigned cp) {
    if (cp < 0x80) { out[0] = (char)cp; return 1; }
    if (cp < 0x800) {
        out[0] = (char)(0xC0 | cp >> 6);
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | cp >> 12);
        out[1] = (char)(0x80 | (cp >> 6 & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | cp >> 18);
    out[1] = (char)(0x80 | (cp >> 12 & 0x3F));
    out[2] = (char)(0x80 | (cp >> 6 & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

bool json_scan_string(const char **pp, const char *end, arena *a,
                      const char **out, size_t *out_len, const char **msg) {
    const char *p = *pp + 1;                       /* past the opening quote */
    const char *q = p;
    while (q < end && *q != '"') {                 /* first pass: find the closing quote */
        if ((unsigned char)*q < 0x20) { *pp = q; *msg = "control character in string"; return false; }
        if (*q == '\\') q++;                       /* an escaped byte is never the closing quote */
        q++;
    }
    if (q >= end) { *msg = "unterminated string"; return false; }

    char *buf = arena_alloc(a, (size_t)(q - p) + 1, 1);   /* decoded text is never longer than the raw */
    if (!buf) { *msg = "out of memory"; return false; }
    size_t n = 0;
    while (p < q) {
        if (*p != '\\') { buf[n++] = *p++; continue; }
        const char *esc = p++;                     /* remember the backslash for errors */
        switch (*p++) {
        case '"':  buf[n++] = '"';  break;
        case '\\': buf[n++] = '\\'; break;
        case '/':  buf[n++] = '/';  break;
        case 'b':  buf[n++] = '\b'; break;
        case 'f':  buf[n++] = '\f'; break;
        case 'n':  buf[n++] = '\n'; break;
        case 'r':  buf[n++] = '\r'; break;
        case 't':  buf[n++] = '\t'; break;
        case 'u': {
            unsigned cp, lo;
            if (!hex4(p, q, &cp)) { *pp = esc; *msg = "bad \\u escape"; return false; }
            p += 4;
            if (cp >= 0xD800 && cp <= 0xDBFF) {    /* a high surrogate must be followed by a low one */
                if (q - p >= 6 && p[0] == '\\' && p[1] == 'u' && hex4(p + 2, q, &lo)
                    && lo >= 0xDC00 && lo <= 0xDFFF) {
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                    p += 6;
                } else {
                    *pp = esc; *msg = "unpaired surrogate"; return false;
                }
            } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
                *pp = esc; *msg = "unpaired surrogate"; return false;
            }
            n += put_utf8(buf + n, cp);
            break;
        }
        default:
            *pp = esc; *msg = "invalid escape"; return false;
        }
    }
    buf[n] = '\0';
    *out = buf;
    *out_len = n;
    *pp = q + 1;
    return true;
}
CY_FILE
  cat > "$L/json_dump.c" <<'CY_FILE'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "json.h"

typedef struct {
    char  *data;
    size_t len;
    size_t cap;
    bool   failed;   /* set once an allocation fails; later appends are ignored */
} buf;

static void put(buf *b, const char *s, size_t n) {
    if (b->failed) return;
    if (b->len + n + 1 > b->cap) {
        size_t cap = b->cap ? b->cap : 64;
        while (cap < b->len + n + 1) cap *= 2;
        char *d = realloc(b->data, cap);
        if (!d) { b->failed = true; return; }
        b->data = d;
        b->cap = cap;
    }
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void put_str(buf *b, const char *s) { put(b, s, strlen(s)); }

static void dump_string(buf *b, const char *s, size_t n) {
    put_str(b, "\"");
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        switch (c) {
        case '"':  put_str(b, "\\\""); break;
        case '\\': put_str(b, "\\\\"); break;
        case '\n': put_str(b, "\\n");  break;
        case '\r': put_str(b, "\\r");  break;
        case '\t': put_str(b, "\\t");  break;
        case '\b': put_str(b, "\\b");  break;
        case '\f': put_str(b, "\\f");  break;
        default:
            if (c < 0x20) {
                char esc[8];
                snprintf(esc, sizeof esc, "\\u%04x", c);
                put_str(b, esc);
            } else {
                put(b, (const char *)&c, 1);
            }
        }
    }
    put_str(b, "\"");
}

static void dump_number(buf *b, double d) {
    char tmp[40];
    for (int digits = 15; digits <= 17; digits++) {   /* the fewest digits that read back equal */
        snprintf(tmp, sizeof tmp, "%.*g", digits, d);
        if (strtod(tmp, nullptr) == d) break;
    }
    put_str(b, tmp);
}

static void dump_value(buf *b, const json *v) {
    switch (v->kind) {
    case JSON_NULL:   put_str(b, "null"); break;
    case JSON_BOOL:   put_str(b, v->boolean ? "true" : "false"); break;
    case JSON_NUMBER: dump_number(b, v->number); break;
    case JSON_STRING: dump_string(b, v->string.data, v->string.len); break;
    case JSON_ARRAY:
        put_str(b, "[");
        for (const json *c = v->first; c; c = c->next) {
            if (c != v->first) put_str(b, ",");
            dump_value(b, c);
        }
        put_str(b, "]");
        break;
    case JSON_OBJECT:
        put_str(b, "{");
        for (const json *c = v->first; c; c = c->next) {
            if (c != v->first) put_str(b, ",");
            dump_string(b, c->key, c->key_len);
            put_str(b, ":");
            dump_value(b, c);
        }
        put_str(b, "}");
        break;
    }
}

char *json_dump(const json *v) {
    buf b = { nullptr, 0, 0, false };
    dump_value(&b, v);
    if (b.failed) { free(b.data); return nullptr; }
    return b.data;
}
CY_FILE
  cat > "$L/json_util.c" <<'CY_FILE'
#include "json.h"

bool json_get_number(const json *obj, const char *key, double *out) {
    (void)obj; (void)key; (void)out;
    return false;   /* TODO */
}

size_t json_depth(const json *v) {
    (void)v;
    return 0;       /* TODO */
}
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include <stdlib.h>
#include "json.h"

int main(void) {
    static char text[1 << 20];
    size_t len = fread(text, 1, sizeof text, stdin);

    arena a = arena_new(1 << 16);
    json_error err;
    json *v = json_parse(&a, text, len, &err);
    if (!v) {
        printf("%d:%d: error: %s\n", err.line, err.col, err.msg);
        arena_free(&a);
        return 1;
    }
    char *out = json_dump(v);
    if (out) puts(out);
    free(out);
    arena_free(&a);
    return 0;
}
CY_FILE
  cat > "$L/ldflags" <<'CY_FILE'
-lm
CY_FILE
}
