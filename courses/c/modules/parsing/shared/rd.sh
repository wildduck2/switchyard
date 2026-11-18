# shared/rd.sh: a finished lexer and a recursive-descent calculator whose term and expr rules are unwritten
L=/home/learner/lab/parsing/calc-rd

prepare_rd() {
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
#include "parser.h"

typedef struct {
    lexer       lx;
    token       tok;   /* the lookahead: the token we are looking at, not yet consumed */
    const char *err;   /* the first error, or nullptr */
} parser;

static void next(parser *p) { p->tok = lex_next(&p->lx); }

static void fail(parser *p, const char *msg) {
    if (!p->err) p->err = msg;   /* the first error is the useful one */
}

static double parse_expr(parser *p);
static double parse_term(parser *p);

/* atom = NUMBER | "(" expr ")" */
static double parse_atom(parser *p) {
    if (p->tok.kind == TOK_NUMBER) {
        double v = p->tok.number;
        next(p);
        return v;
    }
    if (p->tok.kind == TOK_LPAREN) {
        next(p);
        double v = parse_expr(p);
        if (p->tok.kind != TOK_RPAREN) {
            fail(p, "expected ')'");
            return 0;
        }
        next(p);
        return v;
    }
    fail(p, "expected a number or '('");
    return 0;
}

/* unary = "-" unary | atom */
static double parse_unary(parser *p) {
    if (p->tok.kind == TOK_MINUS) {
        next(p);
        return -parse_unary(p);
    }
    return parse_atom(p);
}

/* term = unary { ("*" | "/") unary } */
static double parse_term(parser *p) {
    return parse_unary(p);   /* TODO: loop over "*" and "/" */
}

/* expr = term { ("+" | "-") term } */
static double parse_expr(parser *p) {
    return parse_term(p);    /* TODO: loop over "+" and "-" */
}

bool calc(const char *src, double *out, const char **err) {
    parser p = { .err = nullptr };
    lex_init(&p.lx, src);
    next(&p);
    double v = parse_expr(&p);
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
}
