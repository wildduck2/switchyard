---
id: sql-frontend
title: "The SQL frontend"
summary: "Lex and parse a small subset of SQL into a statement tree: INSERT, and SELECT with WHERE and ORDER BY, with errors that say where they happened."
minutes: 35
objectives:
  - "Write the grammar of a SQL subset and turn each rule into one recursive-descent function"
  - "Represent a statement as a tagged tree with a WHERE expression, and free it exactly once"
  - "Report the first syntax error with the text it happened at, without leaking the partial tree"
sources:
  - title: "SQLite: SQL as understood by SQLite"
    url: https://www.sqlite.org/lang.html
  - title: "SQLite: the SELECT statement and its syntax diagram"
    url: https://www.sqlite.org/lang_select.html
  - title: "Let's Build a Simple Database: Part 2, World's Simplest SQL Compiler and Virtual Machine"
    url: https://cstack.github.io/db_tutorial/parts/part2.html
  - title: "strncasecmp(3)"
    url: https://man7.org/linux/man-pages/man3/strncasecmp.3.html
resources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: book
    note: "Recursive descent and precedence by grammar layering, the technique this parser uses."
---

The REPL so far speaks a made-up dialect, `insert 1 ada 36`. This lesson teaches it SQL. A *SQL frontend* takes the text of a statement and produces a data structure that says what it means; it does not run anything. Running is lesson 7. Keeping the two apart is the same discipline as lexer and parser in the parsing module, and the same techniques apply here: tokens as views into the source text, one function per grammar rule, precedence by the order of the functions.

## The subset

A real SQL parser is thousands of lines. This one understands exactly this, which is enough to build everything else in the project:

```text
statement := ( insert | select ) [ ";" ]
insert    := INSERT INTO users VALUES "(" int "," string "," int ")"
select    := SELECT ( "*" | column { "," column } ) FROM users
             [ WHERE or ] [ ORDER BY column [ ASC | DESC ] ]
or        := and { OR and }
and       := cmp { AND cmp }
cmp       := column op literal | "(" or ")"
column    := id | name | age
op        := "=" | "!=" | "<>" | "<" | "<=" | ">" | ">="
```

Keywords are case-insensitive. A string is in single quotes, with `''` for a quote inside it. A number may carry a minus sign. There is one table, `users`, so the table name is only checked, and `*` means `id, name, age`.

The rules for `or`, `and` and `cmp` are where precedence lives, and it is not written down anywhere else. Because an `or` is made of `and`s, which are made of comparisons, `a OR b AND c` has to be read as `a OR (b AND c)`: the `and` rule consumes `b AND c` before the `or` rule gets a chance to look for the next `OR`. A function that calls a tighter-binding function for each of its operands gets the precedence for free.

## The statement tree

The result of a parse is one struct. A statement is an INSERT (a `row`) or a SELECT (a column list, an optional WHERE tree, an optional ORDER BY):

```c
#ifndef SQL_H
#define SQL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include "row.h"

typedef enum { COL_ID, COL_NAME, COL_AGE } column;
typedef enum { CMP_EQ, CMP_NE, CMP_LT, CMP_LE, CMP_GT, CMP_GE } cmp_op;

/* A literal or a column's value: a number or a short string. */
typedef struct {
    bool is_text;
    int64_t num;
    char text[NAME_MAX_LEN + 1];
} value;

/* WHERE is a tree: AND and OR nodes over comparisons of a column with a literal. */
typedef enum { EX_CMP, EX_AND, EX_OR } ex_kind;

typedef struct expr {
    ex_kind kind;
    column col; /* EX_CMP */
    cmp_op op;
    value lit;
    struct expr *l, *r; /* EX_AND, EX_OR */
} expr;

typedef enum { SQL_INSERT, SQL_SELECT } sql_kind;

typedef struct {
    sql_kind kind;
    row r;              /* INSERT: the row to add */
    int ncols;          /* SELECT: the columns to show, in order ("*" is all three) */
    column cols[3];
    expr *where;        /* nullptr when there is no WHERE */
    bool has_order;
    column order_col;
    bool desc;
} sql_stmt;

/* Parse one statement. On failure returns false and writes a message into err. */
bool sql_parse(const char *sql, sql_stmt *out, char *err, size_t errsz);
void sql_free(sql_stmt *s);

/* ast.c */
const char *column_name(column c);
void sql_print(const sql_stmt *s, FILE *out);

#endif
```

The WHERE clause is a tree of `expr` nodes: `EX_AND` and `EX_OR` have two children, and `EX_CMP` is a leaf, a column, an operator and a literal. `a OR b AND c` is the tree `OR(a, AND(b, c))`:

```text
WHERE age > 30 AND name != 'bo' OR id <= 2

   or
   |-- and
   |   |-- age > 30
   |   `-- name != 'bo'
   `-- id <= 2
```

This is a plain struct whose fields are used by kind, not a tagged `union`. An `EX_AND` node simply ignores `col`, `op` and `lit`. A union would save 40 bytes per node and cost a rule that is easy to break (read the wrong member and get garbage), and a WHERE clause has a handful of nodes. The only heap allocation in a statement is the WHERE tree, so `sql_free` is one call, and everything else lives inside the `sql_stmt` itself.

## Reading tokens

A token is a kind and a view into the SQL text, not a copy: a pointer to where it starts and a length. `advance` reads the next one into `p->tok`, a cursor with one token of lookahead:

```c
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
```

It is the lexer from the parsing module, trimmed to this grammar. The cases are the ones that need a decision: an identifier is letters, digits and underscores; a string runs to the next single quote that is not doubled; `<` and `>` and `!` look one byte further for `=` (or `>` after `<`). A character it does not know becomes `T_BAD`, a token the parser will refuse, instead of ending the lexer: the error is reported by the one place that knows what was expected.

Because tokens are views, comparing a keyword is `strncasecmp` on the view's bytes with the length checked first. Nothing is copied, and nothing needs freeing:

```c
static bool is_kw(const parser *p, const char *word) {
    return p->tok.kind == T_IDENT && strlen(word) == p->tok.len &&
           strncasecmp(p->tok.start, word, p->tok.len) == 0;
}
```

## One function per rule

Each grammar rule becomes a function that either consumes its tokens and returns success, or reports an error and returns failure. `fail` records only the first error, adds the text it happened at, and always returns `false`, so a rule can write `return fail(p, "expected ,")`:

```c
static bool fail(parser *p, const char *what) {
    if (p->failed) return false;
    p->failed = true;
    if (p->tok.kind == T_EOF) snprintf(p->err, p->errsz, "%s near the end of the statement", what);
    else snprintf(p->err, p->errsz, "%s near '%.*s'", what, (int)p->tok.len, p->tok.start);
    return false;
}
```

The expression rules return a pointer instead, `nullptr` meaning failure. `parse_cmp` is a leaf, and it does the one piece of type checking the language has: `name` is text, `id` and `age` are numbers, and comparing across the divide is an error at parse time, not a surprise at run time:

```c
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
```

`parse_and` and `parse_or` are the same loop over the next rule down, which is how precedence is encoded. Each builds a left-leaning tree: `a AND b AND c` is `AND(AND(a, b), c)`. The detail that makes parsers in C leak is the early return. When the right operand fails, the left tree is already built and owned, so it is freed before returning `nullptr`:

```c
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
```

```c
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
```

The entry point clears the statement, reads the first token, picks a statement by its first keyword, and insists that nothing follows it but an optional semicolon. On any failure it frees what was built, so the caller never has to:

```c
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
```

The rest of the file is the small helpers the functions above use: `accept` and `expect` for punctuation, `accept_kw` and `expect_kw` for keywords, `parse_int`, `parse_string` and `parse_column` for the leaves, `new_expr` and `free_expr` for the tree. This is the whole of `sql.c`:

```c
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
```

## Showing the tree

`.parse` prints what a statement parsed to, with `sql_print` from the given `ast.c`. It is the frontend's debugging window, as `.btree` is the tree's:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf ".parse insert into users values (1, 'O''Hara', 36);\n.parse SELECT name, age FROM users WHERE age > 30 AND name != 'bo' OR id <= 2 ORDER BY name DESC\n.exit\n" | ./prog tiny.db
insert users (1, 'O'Hara', 36)
select name, age
  where
    or
      and
        age > 30
        name != 'bo'
      id <= 2
  order by name desc
```

The `''` in the string became a single quote, the keywords matched in any case, and the tree has the shape the grammar promises: an `or` over an `and` and a comparison. Mistakes name the token they stopped at:

```console
$ printf ".parse select from users\n.parse select nme from users\n.parse insert into users values (1, 'x')\n.parse select * from users where name = 5\n.parse select * from orders\n.exit\n" | ./prog tiny.db
error: expected a column (id, name or age) near 'from'
error: expected a column (id, name or age) near 'nme'
error: expected , near ')'
error: name is text: compare it with a quoted string near '5'
error: no such table near 'orders'
```

Without a WHERE or ORDER BY, a parsed statement can already run. This lesson's `db.c` walks the table directly, and next lesson's replaces that with a compiler and a VM:

```console
$ printf "insert into users values (2, 'bo', 20);\ninsert into users values (1, 'ada', 36)\nselect name, age from users\nselect * from users where id = 1\n.exit\n" | ./prog tiny.db
ok
ok
(ada, 36)
(bo, 20)
error: WHERE and ORDER BY are parsed but not run yet
```

The last statement is parsed, and refused politely; WHERE is executed in lesson 8.

```quiz
id: sql-precedence
question: "How does the parser read `WHERE id = 1 OR id = 2 AND age = 3`, and why?"
options:
  - text: "As OR(id = 1, AND(id = 2, age = 3)): parse_or calls parse_and for each operand, so the AND is consumed first"
    correct: true
    why: "Each rule calls the next-tighter rule for its operands. parse_or asks parse_and for `id = 1`, sees OR, then asks parse_and again, which consumes `id = 2 AND age = 3` whole."
  - text: "As AND(OR(id = 1, id = 2), age = 3), left to right"
    why: "Left-to-right grouping would need a single rule for both operators. This grammar has two, with AND below OR, so AND binds tighter."
  - text: "As a syntax error, because OR and AND cannot be mixed without parentheses"
    why: "SQL defines the precedence, and the grammar encodes it. Parentheses are only needed to override it."
  - text: "As OR(id = 1, id = 2) AND age = 3, because the keywords are matched in the order written"
    why: "The order of the keywords in the text does not decide the grouping. The order of the grammar rules does."
explain: "Precedence is the nesting of the grammar rules: the rule for the looser operator calls the rule for the tighter one for each operand."
```

```quiz
id: sql-string-trace
question: "The statement ends with `... VALUES (4, 'O''Hara', 41)`. After `parse_string`, what does `s->r.name` hold, and how many bytes did the token's view span?"
options:
  - text: "O'Hara (6 characters), from a token 9 bytes long including both quotes"
    correct: true
    why: "The token is 'O''Hara', 9 bytes: two quotes, O, two quotes in a row, Hara. The doubled quote collapses to one, giving 6 characters."
  - text: "O''Hara (7 characters), from a token 9 bytes long"
    why: "The loop skips the second quote of a doubled pair, so only one is copied. The stored name has a single apostrophe."
  - text: "O (1 character), because the second quote ends the string"
    why: "A quote followed by another quote is an escaped quote, not the end. The lexer looks one byte ahead to tell them apart."
  - text: "'O''Hara' (9 characters), copied as written"
    why: "parse_string strips the outer quotes and un-doubles the inner one. The stored value is the text, not the SQL spelling of it."
explain: "In SQL a doubled single quote inside a string means one quote. The lexer includes it in the token, and `parse_string` collapses it while copying."
```

```quiz
id: sql-early-return
question: "In `parse_and`, the right operand fails to parse. Why does the function call `free_expr(l)` before returning `nullptr`?"
options:
  - text: "The left operand was already allocated and nobody else owns it, so returning without freeing would leak it"
    correct: true
    why: "parse_cmp returned a heap node to this function. On the error path the only owner is this stack frame, so it must release it."
  - text: "free_expr(l) resets the lexer to the start of the statement"
    why: "free_expr releases memory. The lexer position is untouched, and the error has already been recorded."
  - text: "The caller cannot tell a failed parse from a succeeded one unless the left tree is gone"
    why: "The caller tests the returned pointer for nullptr. The free is about memory, not the signal."
  - text: "Because the left operand was allocated with the stack's alloca"
    why: "Nodes come from calloc. That is exactly why they must be freed."
explain: "Ownership in C is a rule you keep by hand: whoever holds the pointer when an error path leaves must free it, or it leaks."
```

```task
id: write-parser
title: Write the SQL parser
goal: |
  In `~/lab/project-database/db`, `sql.c` is a stub: nothing parses. Write `sql_parse` and
  `sql_free` for the grammar in this lesson. Lex with a one-token lookahead over views into the
  text. INSERT fills `s->r`; SELECT fills `ncols` and `cols` (`*` is id, name, age), an optional
  `where` tree (AND binds tighter than OR, and parentheses group), and an optional ORDER BY with
  ASC or DESC. Keywords are case-insensitive; a string has `''` for a quote and at most 31
  characters; `name` compares with a string and `id` and `age` with a number. The first error
  writes a message ending with the text it stopped at. A failed parse frees what it built, and
  `sql_free` frees the WHERE tree.
hints:
  - "Write the token function first and test it with `.parse`: an identifier is `isalpha` or `_` followed by `isalnum` or `_`, and a string ends at a quote that is not followed by another quote."
  - "`parse_or` calls `parse_and` for each operand, and `parse_and` calls `parse_cmp`, and a parenthesised expression is a `parse_cmp` that calls `parse_or` again."
  - "Every early return after an operand was built must `free_expr` that operand, or LeakSanitizer reports it."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/sql-frontend.sh
  prepare_sql_frontend
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: statements parse to the expected trees
    run: |
      printf ".parse insert into users values (1, 'O''Hara', 36);\n.parse SELECT name, age FROM users WHERE age > 30 AND name != 'bo' OR id <= 2 ORDER BY name DESC\n.parse select * from users\n.exit\n" | cy-run /home/learner/lab/project-database/db /tmp/pd-sql.db
    expect: |
      insert users (1, 'O'Hara', 36)
      select name, age
        where
          or
            and
              age > 30
              name != 'bo'
            id <= 2
        order by name desc
      select id, name, age
  - name: bad statements are refused with a message
    run: |
      printf ".parse select from users\n.parse select nme from users\n.parse insert into users values (1, 'x')\n.parse select * from users where name = 5\n.parse select * from orders\n.parse select * from users where (id = 1\n.exit\n" | cy-run /home/learner/lab/project-database/db /tmp/pd-sql.db | grep -c '^error: .'
    expect: "6"
  - name: parsed statements run against the table
    run: |
      rm -f /tmp/pd-sql2.db
      printf "insert into users values (2, 'bo', 20);\ninsert into users values (1, 'ada', 36)\nselect name, age from users\nselect * from users where id = 1\n.exit\n" | cy-run /home/learner/lab/project-database/db /tmp/pd-sql2.db
    expect: |
      ok
      ok
      (ada, 36)
      (bo, 20)
      error: WHERE and ORDER BY are parsed but not run yet
  - name: the parser fills the structure and frees what it built
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include "sql.h"
      CY_TEST(insert_statement) {
          sql_stmt s;
          char err[128];
          CY_ASSERT(sql_parse("INSERT INTO users VALUES (7, 'O''Hara', 41);", &s, err, sizeof err));
          CY_ASSERT_EQ(s.kind, SQL_INSERT);
          CY_ASSERT_EQ(s.r.id, 7);
          CY_ASSERT_EQ(s.r.age, 41);
          CY_ASSERT_STR(s.r.name, "O'Hara");
          sql_free(&s);
      }
      CY_TEST(select_with_where_and_order) {
          sql_stmt s;
          char err[128];
          CY_ASSERT(sql_parse("select name from users where age >= 18 and id < 100 order by age desc", &s, err, sizeof err));
          CY_ASSERT_EQ(s.kind, SQL_SELECT);
          CY_ASSERT_EQ(s.ncols, 1);
          CY_ASSERT_EQ(s.cols[0], COL_NAME);
          CY_ASSERT(s.where != nullptr);
          CY_ASSERT_EQ(s.where->kind, EX_AND);
          CY_ASSERT_EQ(s.where->l->col, COL_AGE);
          CY_ASSERT_EQ(s.where->l->op, CMP_GE);
          CY_ASSERT_EQ(s.where->l->lit.num, 18);
          CY_ASSERT_EQ(s.where->r->col, COL_ID);
          CY_ASSERT_EQ(s.where->r->op, CMP_LT);
          CY_ASSERT(s.has_order);
          CY_ASSERT_EQ(s.order_col, COL_AGE);
          CY_ASSERT(s.desc);
          sql_free(&s);
      }
      CY_TEST(and_binds_tighter_than_or) {
          sql_stmt s;
          char err[128];
          CY_ASSERT(sql_parse("select * from users where id = 1 or id = 2 and age = 3", &s, err, sizeof err));
          CY_ASSERT_EQ(s.ncols, 3);
          CY_ASSERT_EQ(s.where->kind, EX_OR);
          CY_ASSERT_EQ(s.where->r->kind, EX_AND);
          sql_free(&s);
          CY_ASSERT(sql_parse("select * from users where (id = 1 or id = 2) and age = 3", &s, err, sizeof err));
          CY_ASSERT_EQ(s.where->kind, EX_AND);
          CY_ASSERT_EQ(s.where->l->kind, EX_OR);
          sql_free(&s);
      }
      CY_TEST(errors_leave_nothing_behind) {
          const char *bad[] = {"", "selec * from users", "select * from users where", "select * from users where id = 1 and",
              "insert into users values (1, 'a', )", "select * from users order name",
              "insert into users values (1, 'abcdefghijklmnopqrstuvwxyzabcdefg', 3)", "select * from users where name = 5 or (id = 1"};
          for (int i = 0; i < 8; i++) {
              sql_stmt s;
              char err[128] = "";
              CY_ASSERT(!sql_parse(bad[i], &s, err, sizeof err));
              CY_ASSERT(err[0] != '\0');
          }
      }
      C
    expect: ok
solution: |
  @include shared/sql-frontend-solve.sh
  solve_sql_frontend
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
A parse tree is the first structure in this project that owns many small heap blocks, and the
`sql_free` that releases it is the easiest line to forget or to get half right. Make `sql_free` a
no-op (here by deleting its `free_expr` call) and the program works, prints the right tree, and
exits with every WHERE node still allocated. LeakSanitizer reports it when the process ends:

```console
$ sed -i '/free_expr(s->where);/d' sql.c
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf '.parse select * from users where id = 1\n.exit\n' | ./prog leak.db 2>&1 | grep -E 'ERROR|Direct leak|#[12] |SUMMARY'
==96273==ERROR: LeakSanitizer: detected memory leaks
Direct leak of 80 byte(s) in 1 object(s) allocated from:
    #1 0x56383f4183ad in new_expr /home/learner/lab/project-database/db/sql.c:175
    #2 0x56383f418a09 in parse_cmp /home/learner/lab/project-database/db/sql.c:214
SUMMARY: AddressSanitizer: 80 byte(s) leaked in 1 allocation(s).
```

The report walks the allocation back to `parse_cmp`, the function that made the node. One leak per
statement is invisible in a test and fatal in a server that parses a million statements, which is
why this project's checks run under the sanitizers: every statement in a long-lived process has to
leave its memory behind exactly as it found it.
````
