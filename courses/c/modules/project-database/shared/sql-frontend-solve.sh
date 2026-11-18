solve_sql_frontend() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/sql.c" <<'DB_EOF'
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "sql.h"

typedef enum {
    T_EOF, T_IDENT, T_INT, T_STRING, T_STAR, T_COMMA, T_LPAREN, T_RPAREN, T_SEMI, T_MINUS,
    T_EQ, T_NE, T_LT, T_LE, T_GT, T_GE, T_BAD
} tok_kind;

/* A token is a view into the SQL text: a kind, a start and a length. Nothing is copied. */
typedef struct {
    tok_kind kind;
    const char *start;
    size_t len;
} token;

typedef struct {
    const char *cur;
    token tok; /* the token under the parser's finger */
    char *err;
    size_t errsz;
    bool failed;
} parser;

static void advance(parser *p) {
    while (isspace((unsigned char)*p->cur)) p->cur++;
    token t = {.kind = T_EOF, .start = p->cur, .len = 0};
    char c = *p->cur;
    if (c == '\0') {
        p->tok = t;
        return;
    }
    if (isalpha((unsigned char)c) || c == '_') {
        while (isalnum((unsigned char)*p->cur) || *p->cur == '_') p->cur++;
        t.kind = T_IDENT;
    } else if (isdigit((unsigned char)c)) {
        while (isdigit((unsigned char)*p->cur)) p->cur++;
        t.kind = T_INT;
    } else if (c == '\'') {
        p->cur++;
        for (;;) { /* '' inside a string is one quote */
            if (*p->cur == '\0') { t.kind = T_BAD; break; }
            if (*p->cur == '\'' && p->cur[1] == '\'') { p->cur += 2; continue; }
            if (*p->cur == '\'') { p->cur++; t.kind = T_STRING; break; }
            p->cur++;
        }
    } else {
        p->cur++;
        switch (c) {
        case '*': t.kind = T_STAR; break;
        case ',': t.kind = T_COMMA; break;
        case '(': t.kind = T_LPAREN; break;
        case ')': t.kind = T_RPAREN; break;
        case ';': t.kind = T_SEMI; break;
        case '-': t.kind = T_MINUS; break;
        case '=': t.kind = T_EQ; break;
        case '<':
            if (*p->cur == '=') { p->cur++; t.kind = T_LE; }
            else if (*p->cur == '>') { p->cur++; t.kind = T_NE; }
            else t.kind = T_LT;
            break;
        case '>':
            if (*p->cur == '=') { p->cur++; t.kind = T_GE; }
            else t.kind = T_GT;
            break;
        case '!':
            if (*p->cur == '=') { p->cur++; t.kind = T_NE; }
            else t.kind = T_BAD;
            break;
        default: t.kind = T_BAD;
        }
    }
    t.len = (size_t)(p->cur - t.start);
    p->tok = t;
}

/* Record the first error only, with the text it happened at. */
static bool fail(parser *p, const char *what) {
    if (p->failed) return false;
    p->failed = true;
    if (p->tok.kind == T_EOF) snprintf(p->err, p->errsz, "%s near the end of the statement", what);
    else snprintf(p->err, p->errsz, "%s near '%.*s'", what, (int)p->tok.len, p->tok.start);
    return false;
}

static bool is_kw(const parser *p, const char *word) {
    return p->tok.kind == T_IDENT && strlen(word) == p->tok.len &&
           strncasecmp(p->tok.start, word, p->tok.len) == 0;
}

static bool accept_kw(parser *p, const char *word) {
    if (!is_kw(p, word)) return false;
    advance(p);
    return true;
}

static bool expect_kw(parser *p, const char *word) {
    if (accept_kw(p, word)) return true;
    char what[48];
    snprintf(what, sizeof what, "expected %s", word);
    return fail(p, what);
}

static bool accept(parser *p, tok_kind k) {
    if (p->tok.kind != k) return false;
    advance(p);
    return true;
}

static bool expect(parser *p, tok_kind k, const char *what) {
    return accept(p, k) || fail(p, what);
}

/* An integer literal, with an optional minus sign. */
static bool parse_int(parser *p, int64_t *out) {
    bool neg = accept(p, T_MINUS);
    if (p->tok.kind != T_INT || p->tok.len > 10) return fail(p, "expected a number");
    *out = strtoll(p->tok.start, nullptr, 10);
    if (neg) *out = -*out;
    advance(p);
    return true;
}

/* A string literal: strip the quotes, turn '' into '. */
static bool parse_string(parser *p, char *out) {
    if (p->tok.kind != T_STRING) return fail(p, "expected a quoted string");
    size_t n = 0;
    for (size_t i = 1; i + 1 < p->tok.len; i++) {
        if (n == NAME_MAX_LEN) return fail(p, "string is longer than 31 characters");
        out[n++] = p->tok.start[i];
        if (p->tok.start[i] == '\'') i++;
    }
    out[n] = '\0';
    advance(p);
    return true;
}

static bool parse_column(parser *p, column *out) {
    static const char *names[] = {"id", "name", "age"};
    if (p->tok.kind == T_IDENT)
        for (int i = 0; i < 3; i++)
            if (is_kw(p, names[i])) {
                *out = (column)i;
                advance(p);
                return true;
            }
    return fail(p, "expected a column (id, name or age)");
}

static bool parse_table(parser *p) {
    if (!is_kw(p, "users")) return fail(p, "no such table");
    advance(p);
    return true;
}

static bool parse_insert(parser *p, sql_stmt *s) {
    int64_t id, age;
    s->kind = SQL_INSERT;
    advance(p); /* INSERT */
    if (!expect_kw(p, "into") || !parse_table(p) || !expect_kw(p, "values")) return false;
    if (!expect(p, T_LPAREN, "expected (") || !parse_int(p, &id)) return false;
    if (!expect(p, T_COMMA, "expected ,") || !parse_string(p, s->r.name)) return false;
    if (!expect(p, T_COMMA, "expected ,") || !parse_int(p, &age)) return false;
    if (!expect(p, T_RPAREN, "expected )")) return false;
    if (id < 0 || age < 0 || id > UINT32_MAX || age > UINT32_MAX)
        return fail(p, "id and age must fit in an unsigned 32-bit number") ;
    s->r.id = (uint32_t)id;
    s->r.age = (uint32_t)age;
    return true;
}

static expr *new_expr(ex_kind kind, expr *l, expr *r) {
    expr *e = calloc(1, sizeof *e);
    if (!e) return nullptr;
    e->kind = kind;
    e->l = l;
    e->r = r;
    return e;
}

static void free_expr(expr *e) {
    if (!e) return;
    free_expr(e->l);
    free_expr(e->r);
    free(e);
}

static expr *parse_or(parser *p);

/* column op literal, or a parenthesised expression */
static expr *parse_cmp(parser *p) {
    if (accept(p, T_LPAREN)) {
        expr *e = parse_or(p);
        if (e && !expect(p, T_RPAREN, "expected )")) {
            free_expr(e);
            return nullptr;
        }
        return e;
    }
    column col;
    if (!parse_column(p, &col)) return nullptr;
    static const tok_kind kinds[] = {T_EQ, T_NE, T_LT, T_LE, T_GT, T_GE};
    int op = -1;
    for (int i = 0; i < 6; i++)
        if (p->tok.kind == kinds[i]) op = i;
    if (op < 0) {
        fail(p, "expected a comparison (=, !=, <, <=, >, >=)");
        return nullptr;
    }
    advance(p);

    expr *e = new_expr(EX_CMP, nullptr, nullptr);
    if (!e) return nullptr;
    e->col = col;
    e->op = (cmp_op)op;
    bool ok;
    if (col == COL_NAME) {
        e->lit.is_text = true;
        ok = p->tok.kind == T_STRING ? parse_string(p, e->lit.text) : fail(p, "name is text: compare it with a quoted string");
    } else {
        ok = p->tok.kind == T_STRING ? fail(p, "id and age are numbers: compare them with a number") : parse_int(p, &e->lit.num);
    }
    if (!ok) {
        free(e);
        return nullptr;
    }
    return e;
}

static expr *parse_and(parser *p) {
    expr *l = parse_cmp(p);
    while (l && accept_kw(p, "and")) {
        expr *r = parse_cmp(p);
        if (!r) {
            free_expr(l);
            return nullptr;
        }
        l = new_expr(EX_AND, l, r);
    }
    return l;
}

static expr *parse_or(parser *p) {
    expr *l = parse_and(p);
    while (l && accept_kw(p, "or")) {
        expr *r = parse_and(p);
        if (!r) {
            free_expr(l);
            return nullptr;
        }
        l = new_expr(EX_OR, l, r);
    }
    return l;
}

static bool parse_select(parser *p, sql_stmt *s) {
    s->kind = SQL_SELECT;
    advance(p); /* SELECT */
    if (accept(p, T_STAR)) {
        s->ncols = 3;
        for (int i = 0; i < 3; i++) s->cols[i] = (column)i;
    } else {
        do {
            if (s->ncols == 3) return fail(p, "at most three columns");
            if (!parse_column(p, &s->cols[s->ncols++])) return false;
        } while (accept(p, T_COMMA));
    }
    if (!expect_kw(p, "from") || !parse_table(p)) return false;

    if (accept_kw(p, "where")) {
        s->where = parse_or(p);
        if (!s->where) return false;
    }
    if (accept_kw(p, "order")) {
        if (!expect_kw(p, "by") || !parse_column(p, &s->order_col)) return false;
        s->has_order = true;
        if (accept_kw(p, "desc")) s->desc = true;
        else accept_kw(p, "asc");
    }
    return true;
}

bool sql_parse(const char *sql, sql_stmt *out, char *err, size_t errsz) {
    parser p = {.cur = sql, .err = err, .errsz = errsz};
    memset(out, 0, sizeof *out);
    advance(&p);

    bool ok;
    if (is_kw(&p, "insert")) ok = parse_insert(&p, out);
    else if (is_kw(&p, "select")) ok = parse_select(&p, out);
    else ok = fail(&p, "expected INSERT or SELECT");

    if (ok) {
        accept(&p, T_SEMI);
        if (p.tok.kind != T_EOF) ok = fail(&p, "unexpected text after the statement");
    }
    if (!ok) sql_free(out);
    return ok;
}

void sql_free(sql_stmt *s) {
    free_expr(s->where);
    s->where = nullptr;
}
DB_EOF
}
