# shared/final.sh: the finished compiler, for the exam. pc_final DIR writes it into DIR.

pc_final() {
  PC=$1
  mkdir -p $PC/tests
cat > $PC/binop.c <<'PC_EOF'
#include "cc.h"

void gen_binop(struct Node *n) {
    if (n->kind == ND_ADD) {
        printf("  add %%rdi, %%rax\n");
    } else if (n->kind == ND_SUB) {
        printf("  sub %%rdi, %%rax\n");
    } else if (n->kind == ND_MUL) {
        printf("  imul %%rdi, %%rax\n");
    } else if (n->kind == ND_DIV) {
        printf("  cqo\n");
        printf("  idiv %%rdi\n");
    } else if (n->kind == ND_EQ || n->kind == ND_NE || n->kind == ND_LT || n->kind == ND_LE) {
        printf("  cmp %%rdi, %%rax\n");
        if (n->kind == ND_EQ)
            printf("  sete %%al\n");
        else if (n->kind == ND_NE)
            printf("  setne %%al\n");
        else if (n->kind == ND_LT)
            printf("  setl %%al\n");
        else
            printf("  setle %%al\n");
        printf("  movzbl %%al, %%eax\n");
    } else {
        error("unknown binary operator");
    }
}
PC_EOF
cat > $PC/call.c <<'PC_EOF'
#include "cc.h"

char *argreg(int i) {
    if (i == 0)
        return "%rdi";
    if (i == 1)
        return "%rsi";
    if (i == 2)
        return "%rdx";
    if (i == 3)
        return "%rcx";
    if (i == 4)
        return "%r8";
    return "%r9";
}

void gen_params(struct Function *fn) {
    int i = 0;
    while (i < fn->nparams) {
        printf("  mov %s, %d(%%rbp)\n", argreg(i), fn->params[i]->offset);
        i = i + 1;
    }
}

void gen_call(struct Node *n) {
    int nargs = 0;
    struct Node *a = n->args;
    while (a) {
        gen_expr(a);
        push();
        nargs = nargs + 1;
        a = a->next;
    }
    if (nargs > 6)
        error("calls with more than 6 arguments are not supported");
    int i = nargs - 1;
    while (i >= 0) {
        pop(argreg(i));
        i = i - 1;
    }
    int pad = depth_is_odd();
    if (pad)
        printf("  sub $8, %%rsp\n");
    printf("  mov $0, %%rax\n");
    printf("  call %s\n", n->name);
    if (pad)
        printf("  add $8, %%rsp\n");
    if (n->ty->kind == TY_CHAR)
        printf("  movsbq %%al, %%rax\n");
    else if (n->ty->kind == TY_INT)
        printf("  movslq %%eax, %%rax\n");
}
PC_EOF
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
void *popen(char *cmd, char *mode);
int pclose(void *fp);
long fread(void *buf, long size, long n, void *fp);
#endif

#define TK_EOF 0
#define TK_NUM 1
#define TK_IDENT 2
#define TK_PUNCT 3
#define TK_KW 4
#define TK_STR 5

struct Token {
    int kind;
    struct Token *next;
    long val;
    char *str;
    int line;
};

#define TY_INT 1
#define TY_PTR 2
#define TY_ARRAY 3
#define TY_VOID 4
#define TY_CHAR 5
#define TY_LONG 6
#define TY_STRUCT 7

struct Type {
    int kind;
    int size;
    int align;
    struct Type *base;
    int len;
    struct Member *members;
};

struct Member {
    struct Member *next;
    char *name;
    struct Type *ty;
    int offset;
};

struct Var {
    struct Var *next;
    struct Var *all;
    char *name;
    struct Type *ty;
    int offset;
    int is_param;
    int is_global;
    char *str;
};

#define ND_NUM 1
#define ND_RETURN 13
#define ND_BLOCK 14
#define ND_ADD 2
#define ND_SUB 3
#define ND_MUL 4
#define ND_DIV 5
#define ND_EQ 6
#define ND_NE 7
#define ND_LT 8
#define ND_LE 9
#define ND_NEG 10
#define ND_VAR 11
#define ND_ASSIGN 12
#define ND_EXPR_STMT 15
#define ND_IF 16
#define ND_FOR 17
#define ND_CALL 18
#define ND_ADDR 19
#define ND_DEREF 20
#define ND_MEMBER 21
#define ND_LOGAND 22
#define ND_LOGOR 23
#define ND_NOT 24

struct Node {
    int kind;
    struct Node *next;
    struct Type *ty;
    struct Node *lhs;
    struct Node *rhs;
    long val;
    struct Node *body;
    struct Var *var;
    struct Node *cond;
    struct Node *then;
    struct Node *els;
    struct Node *init;
    struct Node *inc;
    char *name;
    struct Node *args;
    struct Member *member;
};

struct Function {
    struct Function *next;
    char *name;
    struct Node *body;
    int stack_size;
    struct Var *params[6];
    int nparams;
    struct Type *ret;
};

struct Program {
    struct Function *funcs;
    struct Var *globals;
};

void error(char *msg);
void error_tok(struct Token *tok, char *msg);
void error_name(struct Token *tok, char *msg);
void error_expected(struct Token *tok, char *what);
void error_wanted(struct Token *tok, char *what);
char *read_file(char *path);
char *preprocess(char *path);

struct Token *tokenize(char *src);

struct Program *parse(struct Token *tok);
int consume(char *op);
struct Node *unary(void);
struct Node *new_node(int kind);
struct Node *new_binary(int kind, struct Node *lhs, struct Node *rhs);

struct Node *equality(void);
void gen_binop(struct Node *n);

struct Type *new_type(int kind, int size, int align);
struct Type *type_int(void);
struct Node *new_add(struct Node *lhs, struct Node *rhs);
struct Node *new_sub(struct Node *lhs, struct Node *rhs);
struct Node *new_num(long val);
struct Type *pointer_to(struct Type *base);
struct Type *array_of(struct Type *base, int len);
int is_integer(struct Type *ty);
int has_base(struct Type *ty);
struct Type *type_char(void);
struct Type *type_long(void);
struct Type *arith_type(struct Type *a, struct Type *b);
struct Type *type_void(void);
int align_to(int n, int align);
void struct_layout(struct Type *ty);
void load(struct Type *ty);
void store(struct Type *ty);

void gen_program(struct Program *prog);
void gen_expr(struct Node *n);
void gen_stmt(struct Node *n);
void push(void);
void pop(char *reg);
void gen_addr(struct Node *n);
void gen_prologue(int size);
void gen_epilogue(void);
void gen_var_addr(struct Var *v);
int new_label(void);
void gen_if(struct Node *n);
void gen_for(struct Node *n);
int depth_is_odd(void);
void gen_call(struct Node *n);
void gen_params(struct Function *fn);
void gen_logand(struct Node *n);
void gen_logor(struct Node *n);

#endif
PC_EOF
cat > $PC/cpp.c <<'PC_EOF'
#include "cc.h"

char *preprocess(char *path) {
    char cmd[1024];
    snprintf(cmd, 1024, "cpp -P -DMYCC '%s'", path);
    void *fp = popen(cmd, "r");
    if (!fp)
        error("cannot run the system preprocessor");
    long cap = 1048576;
    char *buf = calloc(1, cap);
    long n = 0;
    long r = 1;
    while (r > 0) {
        r = fread(buf + n, 1, cap - n - 1, fp);
        n = n + r;
    }
    if (pclose(fp) != 0)
        error("the preprocessor failed");
    return buf;
}
PC_EOF
cat > $PC/expr.c <<'PC_EOF'
#include "cc.h"

struct Node *mul(void) {
    struct Node *n = unary();
    int more = 1;
    while (more) {
        if (consume("*"))
            n = new_binary(ND_MUL, n, unary());
        else if (consume("/"))
            n = new_binary(ND_DIV, n, unary());
        else
            more = 0;
    }
    return n;
}

struct Node *add(void) {
    struct Node *n = mul();
    int more = 1;
    while (more) {
        if (consume("+"))
            n = new_add(n, mul());
        else if (consume("-"))
            n = new_sub(n, mul());
        else
            more = 0;
    }
    return n;
}

struct Node *relational(void) {
    struct Node *n = add();
    int more = 1;
    while (more) {
        if (consume("<"))
            n = new_binary(ND_LT, n, add());
        else if (consume("<="))
            n = new_binary(ND_LE, n, add());
        else if (consume(">"))
            n = new_binary(ND_LT, add(), n);
        else if (consume(">="))
            n = new_binary(ND_LE, add(), n);
        else
            more = 0;
    }
    return n;
}

struct Node *equality(void) {
    struct Node *n = relational();
    int more = 1;
    while (more) {
        if (consume("=="))
            n = new_binary(ND_EQ, n, relational());
        else if (consume("!="))
            n = new_binary(ND_NE, n, relational());
        else
            more = 0;
    }
    return n;
}
PC_EOF
cat > $PC/flow.c <<'PC_EOF'
#include "cc.h"

void gen_if(struct Node *n) {
    int c = new_label();
    gen_expr(n->cond);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.else.%d\n", c);
    gen_stmt(n->then);
    printf("  jmp .L.end.%d\n", c);
    printf(".L.else.%d:\n", c);
    if (n->els)
        gen_stmt(n->els);
    printf(".L.end.%d:\n", c);
}

void gen_for(struct Node *n) {
    int c = new_label();
    if (n->init)
        gen_stmt(n->init);
    printf(".L.begin.%d:\n", c);
    if (n->cond) {
        gen_expr(n->cond);
        printf("  cmp $0, %%rax\n");
        printf("  je .L.end.%d\n", c);
    }
    gen_stmt(n->then);
    if (n->inc)
        gen_expr(n->inc);
    printf("  jmp .L.begin.%d\n", c);
    printf(".L.end.%d:\n", c);
}
PC_EOF
cat > $PC/gen.c <<'PC_EOF'
#include "cc.h"

int depth;
int label_count;
struct Function *cur_fn;

void push(void) {
    printf("  push %%rax\n");
    depth = depth + 1;
}

void pop(char *reg) {
    printf("  pop %s\n", reg);
    depth = depth - 1;
}

int new_label(void) {
    label_count = label_count + 1;
    return label_count;
}

int depth_is_odd(void) {
    return depth - depth / 2 * 2;
}

void gen_addr(struct Node *n) {
    if (n->kind == ND_VAR) {
        gen_var_addr(n->var);
        return;
    }
    if (n->kind == ND_DEREF) {
        gen_expr(n->lhs);
        return;
    }
    if (n->kind == ND_MEMBER) {
        gen_addr(n->lhs);
        printf("  add $%d, %%rax\n", n->member->offset);
        return;
    }
    error("this expression has no address");
}

void gen_assign(struct Node *n) {
    gen_addr(n->lhs);
    push();
    gen_expr(n->rhs);
    store(n->ty);
}

void gen_expr(struct Node *n) {
    if (n->kind == ND_NUM) {
        printf("  mov $%ld, %%rax\n", n->val);
        return;
    }
    if (n->kind == ND_NEG) {
        gen_expr(n->lhs);
        printf("  neg %%rax\n");
        return;
    }
    if (n->kind == ND_VAR) {
        gen_addr(n);
        load(n->ty);
        return;
    }
    if (n->kind == ND_ASSIGN) {
        gen_assign(n);
        return;
    }
    if (n->kind == ND_CALL) {
        gen_call(n);
        return;
    }
    if (n->kind == ND_ADDR) {
        gen_addr(n->lhs);
        return;
    }
    if (n->kind == ND_DEREF) {
        gen_expr(n->lhs);
        load(n->ty);
        return;
    }
    if (n->kind == ND_MEMBER) {
        gen_addr(n);
        load(n->ty);
        return;
    }
    if (n->kind == ND_NOT) {
        gen_expr(n->lhs);
        printf("  cmp $0, %%rax\n");
        printf("  sete %%al\n");
        printf("  movzbl %%al, %%eax\n");
        return;
    }
    if (n->kind == ND_LOGAND) {
        gen_logand(n);
        return;
    }
    if (n->kind == ND_LOGOR) {
        gen_logor(n);
        return;
    }
    gen_expr(n->rhs);
    push();
    gen_expr(n->lhs);
    pop("%rdi");
    gen_binop(n);
}

void gen_stmt(struct Node *n) {
    if (n->kind == ND_RETURN) {
        if (n->lhs)
            gen_expr(n->lhs);
        printf("  jmp .L.return.%s\n", cur_fn->name);
        return;
    }
    if (n->kind == ND_BLOCK) {
        struct Node *s = n->body;
        while (s) {
            gen_stmt(s);
            s = s->next;
        }
        return;
    }
    if (n->kind == ND_EXPR_STMT) {
        gen_expr(n->lhs);
        return;
    }
    if (n->kind == ND_IF) {
        gen_if(n);
        return;
    }
    if (n->kind == ND_FOR) {
        gen_for(n);
        return;
    }
    error("this statement is not supported yet");
}

void gen_data(struct Program *prog) {
    struct Var *v = prog->globals;
    while (v) {
        printf("  .data\n");
        printf("%s:\n", v->name);
        if (v->str) {
            int i = 0;
            while (i <= v->ty->size - 1) {
                printf("  .byte %d\n", v->str[i]);
                i = i + 1;
            }
        } else {
            printf("  .zero %d\n", v->ty->size);
        }
        v = v->next;
    }
}

void gen_function(struct Function *fn) {
    cur_fn = fn;
    printf("  .globl %s\n", fn->name);
    printf("  .text\n");
    printf("%s:\n", fn->name);
    gen_prologue(fn->stack_size);
    gen_params(fn);
    gen_stmt(fn->body);
    if (strcmp(fn->name, "main") == 0)
        printf("  mov $0, %%rax\n");
    printf(".L.return.%s:\n", fn->name);
    gen_epilogue();
}

void gen_program(struct Program *prog) {
    gen_data(prog);
    struct Function *fn = prog->funcs;
    while (fn) {
        if (fn->body)
            gen_function(fn);
        fn = fn->next;
    }
    printf("  .section .note.GNU-stack,\"\",@progbits\n");
}
PC_EOF
cat > $PC/layout.c <<'PC_EOF'
#include "cc.h"

int align_to(int n, int align) {
    return (n + align - 1) / align * align;
}

void struct_layout(struct Type *ty) {
    int offset = 0;
    int max_align = 1;
    struct Member *m = ty->members;
    while (m) {
        offset = align_to(offset, m->ty->align);
        m->offset = offset;
        offset = offset + m->ty->size;
        if (m->ty->align > max_align)
            max_align = m->ty->align;
        m = m->next;
    }
    ty->align = max_align;
    ty->size = align_to(offset, max_align);
}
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
    if (strcmp(s, "if") == 0 || strcmp(s, "else") == 0)
        return 1;
    if (strcmp(s, "while") == 0 || strcmp(s, "for") == 0)
        return 1;
    if (strcmp(s, "sizeof") == 0)
        return 1;
    if (strcmp(s, "char") == 0 || strcmp(s, "long") == 0)
        return 1;
    if (strcmp(s, "void") == 0 || strcmp(s, "struct") == 0)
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

int read_escape(char c) {
    if (c == 'n')
        return 10;
    if (c == 't')
        return 9;
    if (c == 'r')
        return 13;
    if (c == '0')
        return 0;
    return c;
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
        } else if (*p == '\'') {
            long v = p[1];
            int n = 3;
            if (p[1] == '\\') {
                v = read_escape(p[2]);
                n = 4;
            }
            if (p[n - 1] != '\'')
                error("unterminated character literal");
            cur = new_token(TK_NUM, cur, copy_str(p, n), line);
            cur->val = v;
            p = p + n;
        } else if (*p == '"') {
            char *buf = calloc(1, 4096);
            int n = 0;
            p = p + 1;
            while (*p && *p != '"') {
                if (*p == '\\') {
                    p = p + 1;
                    buf[n] = read_escape(*p);
                } else {
                    buf[n] = *p;
                }
                n = n + 1;
                p = p + 1;
            }
            if (*p != '"')
                error("unterminated string literal");
            p = p + 1;
            cur = new_token(TK_STR, cur, buf, line);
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
cat > $PC/load.c <<'PC_EOF'
#include "cc.h"

void load(struct Type *ty) {
    if (ty->kind == TY_ARRAY || ty->kind == TY_STRUCT)
        return;
    if (ty->size == 1)
        printf("  movsbq (%%rax), %%rax\n");
    else if (ty->size == 4)
        printf("  movslq (%%rax), %%rax\n");
    else
        printf("  mov (%%rax), %%rax\n");
}

void store(struct Type *ty) {
    pop("%rdi");
    if (ty->kind == TY_STRUCT)
        error("assigning a whole struct is not supported");
    if (ty->size == 1)
        printf("  mov %%al, (%%rdi)\n");
    else if (ty->size == 4)
        printf("  mov %%eax, (%%rdi)\n");
    else
        printf("  mov %%rax, (%%rdi)\n");
}
PC_EOF
cat > $PC/logic.c <<'PC_EOF'
#include "cc.h"

void gen_logand(struct Node *n) {
    int c = new_label();
    gen_expr(n->lhs);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.false.%d\n", c);
    gen_expr(n->rhs);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.false.%d\n", c);
    printf("  mov $1, %%rax\n");
    printf("  jmp .L.end.%d\n", c);
    printf(".L.false.%d:\n", c);
    printf("  mov $0, %%rax\n");
    printf(".L.end.%d:\n", c);
}

void gen_logor(struct Node *n) {
    int c = new_label();
    gen_expr(n->lhs);
    printf("  cmp $0, %%rax\n");
    printf("  jne .L.true.%d\n", c);
    gen_expr(n->rhs);
    printf("  cmp $0, %%rax\n");
    printf("  jne .L.true.%d\n", c);
    printf("  mov $0, %%rax\n");
    printf("  jmp .L.end.%d\n", c);
    printf(".L.true.%d:\n", c);
    printf("  mov $1, %%rax\n");
    printf(".L.end.%d:\n", c);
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
    char *src = preprocess(argv[1]);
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
struct Var *locals;
struct Var *scope;
struct Var *globals;
int str_count;

struct Tag {
    struct Tag *next;
    char *name;
    struct Type *ty;
};

struct Tag *tags;

struct Node *expr(void);
struct Node *stmt(void);
struct Node *compound_stmt(void);
struct Node *assign(void);
struct Node *declaration(void);
struct Type *declspec(void);
struct Type *struct_decl(void);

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

struct Node *new_node(int kind) {
    struct Node *n = calloc(1, sizeof(struct Node));
    n->kind = kind;
    return n;
}

struct Node *new_num(long val) {
    struct Node *n = new_node(ND_NUM);
    n->val = val;
    n->ty = type_int();
    return n;
}

struct Node *new_binary(int kind, struct Node *lhs, struct Node *rhs) {
    struct Node *n = new_node(kind);
    n->lhs = lhs;
    n->rhs = rhs;
    if (kind == ND_ADD || kind == ND_SUB || kind == ND_MUL || kind == ND_DIV)
        n->ty = arith_type(lhs->ty, rhs->ty);
    else
        n->ty = type_int();
    return n;
}

struct Node *new_unary(int kind, struct Node *lhs) {
    struct Node *n = new_node(kind);
    n->lhs = lhs;
    n->ty = type_int();
    if (kind == ND_NEG)
        n->ty = lhs->ty;
    if (kind == ND_ADDR) {
        if (lhs->ty->kind == TY_ARRAY)
            n->ty = pointer_to(lhs->ty->base);
        else
            n->ty = pointer_to(lhs->ty);
    }
    if (kind == ND_DEREF) {
        if (!has_base(lhs->ty))
            error("cannot dereference a value that is not a pointer");
        if (lhs->ty->base->kind == TY_VOID)
            error("cannot dereference a void pointer");
        n->ty = lhs->ty->base;
    }
    return n;
}

struct Node *new_var_node(struct Var *v) {
    struct Node *n = new_node(ND_VAR);
    n->var = v;
    n->ty = v->ty;
    return n;
}

struct Node *new_assign(struct Node *lhs, struct Node *rhs) {
    struct Node *n = new_node(ND_ASSIGN);
    n->lhs = lhs;
    n->rhs = rhs;
    n->ty = lhs->ty;
    return n;
}

struct Var *find_var(char *name) {
    struct Var *v = scope;
    while (v) {
        if (strcmp(v->name, name) == 0)
            return v;
        v = v->next;
    }
    v = globals;
    while (v) {
        if (strcmp(v->name, name) == 0)
            return v;
        v = v->next;
    }
    return NULL;
}

struct Var *new_lvar(char *name, struct Type *ty) {
    struct Var *v = calloc(1, sizeof(struct Var));
    v->name = name;
    v->ty = ty;
    v->next = scope;
    scope = v;
    v->all = locals;
    locals = v;
    return v;
}

struct Var *new_gvar(char *name, struct Type *ty) {
    struct Var *v = calloc(1, sizeof(struct Var));
    v->name = name;
    v->ty = ty;
    v->is_global = 1;
    v->next = globals;
    globals = v;
    return v;
}

struct Node *new_string(char *str) {
    char *name = calloc(1, 32);
    snprintf(name, 32, ".L.str.%d", str_count);
    str_count = str_count + 1;
    struct Var *v = new_gvar(name, array_of(type_char(), strlen(str) + 1));
    v->str = str;
    return new_var_node(v);
}

struct Function *find_func(char *name) {
    struct Function *f = funcs;
    while (f) {
        if (strcmp(f->name, name) == 0)
            return f;
        f = f->next;
    }
    return NULL;
}

int is_typename_tok(struct Token *t) {
    if (t->kind != TK_KW)
        return 0;
    if (strcmp(t->str, "int") == 0)
        return 1;
    if (strcmp(t->str, "char") == 0 || strcmp(t->str, "long") == 0)
        return 1;
    if (strcmp(t->str, "void") == 0 || strcmp(t->str, "struct") == 0)
        return 1;
    return 0;
}

struct Type *array_suffix(struct Type *ty) {
    if (consume("[")) {
        if (tok->kind != TK_NUM)
            error_wanted(tok, "an array length");
        long len = tok->val;
        tok = tok->next;
        skip("]");
        ty = array_suffix(ty);
        return array_of(ty, len);
    }
    return ty;
}

struct Type *declarator(struct Type *ty, char **name) {
    while (consume("*"))
        ty = pointer_to(ty);
    if (tok->kind == TK_IDENT) {
        *name = tok->str;
        tok = tok->next;
    }
    ty = array_suffix(ty);
    return ty;
}

struct Type *declspec(void) {
    if (consume("int"))
        return type_int();
    if (consume("char"))
        return type_char();
    if (consume("long"))
        return type_long();
    if (consume("void"))
        return type_void();
    if (equal("struct"))
        return struct_decl();
    error_wanted(tok, "a type");
    return NULL;
}

struct Type *find_tag(char *name) {
    struct Tag *t = tags;
    while (t) {
        if (strcmp(t->name, name) == 0)
            return t->ty;
        t = t->next;
    }
    return NULL;
}

struct Type *struct_decl(void) {
    skip("struct");
    char *tag = NULL;
    if (tok->kind == TK_IDENT) {
        tag = tok->str;
        tok = tok->next;
    }
    struct Type *ty = NULL;
    if (tag)
        ty = find_tag(tag);
    if (!ty) {
        ty = new_type(TY_STRUCT, 0, 1);
        if (tag) {
            struct Tag *t = calloc(1, sizeof(struct Tag));
            t->name = tag;
            t->ty = ty;
            t->next = tags;
            tags = t;
        }
    }
    if (!equal("{"))
        return ty;
    skip("{");
    struct Member head;
    head.next = NULL;
    struct Member *cur = &head;
    while (!consume("}")) {
        struct Type *base = declspec();
        int first = 1;
        while (!consume(";")) {
            if (!first)
                skip(",");
            first = 0;
            char *name = NULL;
            struct Type *mty = declarator(base, &name);
            struct Member *m = calloc(1, sizeof(struct Member));
            m->name = name;
            m->ty = mty;
            cur->next = m;
            cur = m;
        }
    }
    ty->members = head.next;
    struct_layout(ty);
    return ty;
}

struct Node *struct_ref(struct Node *lhs) {
    if (lhs->ty->kind != TY_STRUCT)
        error_tok(tok, "the left side of . or -> is not a struct");
    struct Member *m = lhs->ty->members;
    while (m) {
        if (strcmp(m->name, tok->str) == 0) {
            struct Node *n = new_node(ND_MEMBER);
            n->lhs = lhs;
            n->member = m;
            n->ty = m->ty;
            tok = tok->next;
            return n;
        }
        m = m->next;
    }
    error_name(tok, "no such member");
    return NULL;
}

struct Node *call(void) {
    struct Node *n = new_node(ND_CALL);
    struct Token *name_tok = tok;
    n->name = tok->str;
    tok = tok->next;
    skip("(");
    struct Node head;
    head.next = NULL;
    struct Node *cur = &head;
    int count = 0;
    while (!equal(")")) {
        if (count > 0)
            skip(",");
        cur->next = assign();
        cur = cur->next;
        count = count + 1;
    }
    skip(")");
    n->args = head.next;
    struct Function *f = find_func(n->name);
    if (!f)
        error_name(name_tok, "call to an undeclared function");
    if (f)
        n->ty = f->ret;
    else
        n->ty = type_int();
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
    if (tok->kind == TK_STR) {
        struct Node *n = new_string(tok->str);
        tok = tok->next;
        return n;
    }
    if (tok->kind == TK_IDENT) {
        if (tok->next->kind == TK_PUNCT && strcmp(tok->next->str, "(") == 0)
            return call();
        struct Var *v = find_var(tok->str);
        if (!v)
            error_name(tok, "undefined variable");
        tok = tok->next;
        return new_var_node(v);
    }
    error_wanted(tok, "an expression");
    return NULL;
}

struct Node *postfix(void) {
    struct Node *n = primary();
    int more = 1;
    while (more) {
        if (consume("[")) {
            struct Node *idx = expr();
            skip("]");
            n = new_unary(ND_DEREF, new_add(n, idx));
        } else if (consume(".")) {
            n = struct_ref(n);
        } else if (consume("->")) {
            n = new_unary(ND_DEREF, n);
            n = struct_ref(n);
        } else {
            more = 0;
        }
    }
    return n;
}

struct Node *unary(void) {
    if (consume("+"))
        return unary();
    if (consume("-"))
        return new_unary(ND_NEG, unary());
    if (consume("*"))
        return new_unary(ND_DEREF, unary());
    if (consume("&"))
        return new_unary(ND_ADDR, unary());
    if (consume("sizeof")) {
        if (equal("(") && is_typename_tok(tok->next)) {
            skip("(");
            struct Type *ty = declspec();
            char *unused = NULL;
            ty = declarator(ty, &unused);
            skip(")");
            return new_num(ty->size);
        }
        struct Node *n = unary();
        return new_num(n->ty->size);
    }
    if (consume("!"))
        return new_unary(ND_NOT, unary());
    return postfix();
}

struct Node *logand(void) {
    struct Node *n = equality();
    while (consume("&&"))
        n = new_binary(ND_LOGAND, n, equality());
    return n;
}

struct Node *logor(void) {
    struct Node *n = logand();
    while (consume("||"))
        n = new_binary(ND_LOGOR, n, logand());
    return n;
}

struct Node *assign(void) {
    struct Node *n = logor();
    if (consume("="))
        n = new_assign(n, assign());
    return n;
}

struct Node *expr(void) {
    return assign();
}

struct Node *stmt(void) {
    if (consume("return")) {
        struct Node *n = new_node(ND_RETURN);
        if (!equal(";"))
            n->lhs = expr();
        skip(";");
        return n;
    }
    if (consume("if")) {
        struct Node *n = new_node(ND_IF);
        skip("(");
        n->cond = expr();
        skip(")");
        n->then = stmt();
        if (consume("else"))
            n->els = stmt();
        return n;
    }
    if (consume("while")) {
        struct Node *n = new_node(ND_FOR);
        skip("(");
        n->cond = expr();
        skip(")");
        n->then = stmt();
        return n;
    }
    if (consume("for")) {
        struct Node *n = new_node(ND_FOR);
        struct Var *saved = scope;
        skip("(");
        if (is_typename_tok(tok)) {
            n->init = declaration();
        } else {
            if (!equal(";")) {
                n->init = new_node(ND_EXPR_STMT);
                n->init->lhs = expr();
            }
            skip(";");
        }
        if (!equal(";"))
            n->cond = expr();
        skip(";");
        if (!equal(")"))
            n->inc = expr();
        skip(")");
        n->then = stmt();
        scope = saved;
        return n;
    }
    if (equal("{"))
        return compound_stmt();
    if (consume(";"))
        return new_node(ND_BLOCK);
    struct Node *n = new_node(ND_EXPR_STMT);
    n->lhs = expr();
    skip(";");
    return n;
}

struct Node *declaration(void) {
    struct Type *base = declspec();
    struct Node head;
    head.next = NULL;
    struct Node *cur = &head;
    int first = 1;
    while (!equal(";")) {
        if (!first)
            skip(",");
        first = 0;
        char *name = NULL;
        struct Type *ty = declarator(base, &name);
        if (!name)
            error_wanted(tok, "a variable name");
        struct Var *v = new_lvar(name, ty);
        if (consume("=")) {
            struct Node *e = new_node(ND_EXPR_STMT);
            e->lhs = new_assign(new_var_node(v), assign());
            cur->next = e;
            cur = e;
        }
    }
    skip(";");
    struct Node *blk = new_node(ND_BLOCK);
    blk->body = head.next;
    return blk;
}

struct Node *compound_stmt(void) {
    skip("{");
    struct Node head;
    head.next = NULL;
    struct Node *cur = &head;
    struct Var *saved = scope;
    while (!equal("}")) {
        if (tok->kind == TK_EOF)
            error_expected(tok, "}");
        if (is_typename_tok(tok))
            cur->next = declaration();
        else
            cur->next = stmt();
        cur = cur->next;
    }
    skip("}");
    scope = saved;
    struct Node *n = new_node(ND_BLOCK);
    n->body = head.next;
    return n;
}

void function(struct Type *ret, char *name) {
    struct Function *fn = calloc(1, sizeof(struct Function));
    fn->name = name;
    fn->ret = ret;
    locals = NULL;
    scope = NULL;
    skip("(");
    int first = 1;
    while (!equal(")")) {
        if (!first)
            skip(",");
        first = 0;
        if (equal("void") && strcmp(tok->next->str, ")") == 0) {
            skip("void");
        } else if (!consume("...")) {
            struct Type *pty = declspec();
            char *pname = NULL;
            pty = declarator(pty, &pname);
            if (!pname)
                pname = "";
            if (fn->nparams >= 6)
                error_tok(tok, "more than 6 parameters are not supported");
            struct Var *v = new_lvar(pname, pty);
            v->is_param = 1;
            fn->params[fn->nparams] = v;
            fn->nparams = fn->nparams + 1;
        }
    }
    skip(")");
    fn->next = funcs;
    funcs = fn;
    if (consume(";"))
        return;
    fn->body = compound_stmt();
    int offset = 0;
    struct Var *v = locals;
    while (v) {
        int size = v->ty->size;
        int al = v->ty->align;
        if (v->is_param && size < 8) {
            size = 8;
            al = 8;
        }
        offset = align_to(offset + size, al);
        v->offset = 0 - offset;
        v = v->all;
    }
    fn->stack_size = align_to(offset, 16);
}

void toplevel(void) {
    struct Type *base = declspec();
    if (consume(";"))
        return;
    int first = 1;
    while (!consume(";")) {
        if (!first)
            skip(",");
        first = 0;
        char *name = NULL;
        struct Type *ty = declarator(base, &name);
        if (!name)
            error_wanted(tok, "a name");
        if (equal("(")) {
            function(ty, name);
            return;
        }
        new_gvar(name, ty);
    }
}

struct Program *parse(struct Token *t) {
    tok = t;
    struct Program *prog = calloc(1, sizeof(struct Program));
    while (tok->kind != TK_EOF)
        toplevel();
    prog->funcs = funcs;
    prog->globals = globals;
    return prog;
}
PC_EOF
cat > $PC/ptr.c <<'PC_EOF'
#include "cc.h"

struct Node *new_add(struct Node *lhs, struct Node *rhs) {
    if (is_integer(lhs->ty) && is_integer(rhs->ty))
        return new_binary(ND_ADD, lhs, rhs);
    if (has_base(lhs->ty) && has_base(rhs->ty))
        error("cannot add two pointers");
    if (!has_base(lhs->ty)) {
        struct Node *t = lhs;
        lhs = rhs;
        rhs = t;
    }
    rhs = new_binary(ND_MUL, rhs, new_num(lhs->ty->base->size));
    struct Node *n = new_binary(ND_ADD, lhs, rhs);
    n->ty = pointer_to(lhs->ty->base);
    return n;
}

struct Node *new_sub(struct Node *lhs, struct Node *rhs) {
    if (is_integer(lhs->ty) && is_integer(rhs->ty))
        return new_binary(ND_SUB, lhs, rhs);
    if (has_base(lhs->ty) && is_integer(rhs->ty)) {
        rhs = new_binary(ND_MUL, rhs, new_num(lhs->ty->base->size));
        struct Node *n = new_binary(ND_SUB, lhs, rhs);
        n->ty = pointer_to(lhs->ty->base);
        return n;
    }
    if (has_base(lhs->ty) && has_base(rhs->ty)) {
        struct Node *n = new_binary(ND_SUB, lhs, rhs);
        n->ty = type_int();
        return new_binary(ND_DIV, n, new_num(lhs->ty->base->size));
    }
    error("invalid operands to binary -");
    return NULL;
}
PC_EOF
cat > $PC/types.c <<'PC_EOF'
#include "cc.h"

struct Type *new_type(int kind, int size, int align) {
    struct Type *ty = calloc(1, sizeof(struct Type));
    ty->kind = kind;
    ty->size = size;
    ty->align = align;
    return ty;
}

struct Type *type_int(void) {
    return new_type(TY_INT, 4, 4);
}

struct Type *type_char(void) {
    return new_type(TY_CHAR, 1, 1);
}

struct Type *type_long(void) {
    return new_type(TY_LONG, 8, 8);
}

struct Type *type_void(void) {
    return new_type(TY_VOID, 1, 1);
}

struct Type *pointer_to(struct Type *base) {
    struct Type *ty = new_type(TY_PTR, 8, 8);
    ty->base = base;
    return ty;
}

struct Type *array_of(struct Type *base, int len) {
    struct Type *ty = new_type(TY_ARRAY, base->size * len, base->align);
    ty->base = base;
    ty->len = len;
    return ty;
}

int has_base(struct Type *ty) {
    return ty->kind == TY_PTR || ty->kind == TY_ARRAY;
}

int is_integer(struct Type *ty) {
    return ty->kind == TY_INT || ty->kind == TY_CHAR || ty->kind == TY_LONG;
}

struct Type *arith_type(struct Type *a, struct Type *b) {
    if (a->size == 8 || b->size == 8)
        return type_long();
    return type_int();
}
PC_EOF
cat > $PC/vars.c <<'PC_EOF'
#include "cc.h"

void gen_prologue(int size) {
    printf("  push %%rbp\n");
    printf("  mov %%rsp, %%rbp\n");
    printf("  sub $%d, %%rsp\n", size);
}

void gen_epilogue(void) {
    printf("  mov %%rbp, %%rsp\n");
    printf("  pop %%rbp\n");
    printf("  ret\n");
}

void gen_var_addr(struct Var *v) {
    if (v->is_global) {
        printf("  lea %s(%%rip), %%rax\n", v->name);
        return;
    }
    printf("  lea %d(%%rbp), %%rax\n", v->offset);
}
PC_EOF
cat > $PC/selfhost.sh <<'PC_EOF'
#!/bin/sh
# Stage 1 is gcc's build of this compiler (./prog). Stage 2 is that compiler compiling its own
# source; stage 3 is stage 2 compiling the same source again.
set -e

build_stage() {
    compiler=$1
    dir=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    for f in *.c; do
        "$compiler" "$f" > "$dir/${f%.c}.s"
    done
    (cd "$dir" && for s in *.s; do as "$s" -o "${s%.s}.o"; done && gcc *.o -o cc)
}

gcc -std=c23 -Wall -Wextra *.c -o prog
build_stage ./prog s2
build_stage ./s2/cc s3
cmp s2/cc s3/cc && echo "stage 2 and stage 3 are identical"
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
cat > $PC/run-tests.sh <<'PC_EOF'
#!/bin/sh
# run-tests.sh: compile every tests/*.c with $CC (default ./prog), run it, and compare its exit
# status with the "// exit: N" on the file's first line.
CC=${CC:-./prog}
tmp=$(mktemp -d)
pass=0
fail=0
for t in tests/*.c; do
    want=$(sed -n '1s,^// exit: ,,p' "$t")
    if "$CC" "$t" > "$tmp/t.s" 2> /dev/null && gcc "$tmp/t.s" -o "$tmp/t" 2> /dev/null; then
        "$tmp/t" > /dev/null
        got=$?
    else
        got=compile-error
    fi
    if [ "$got" = "$want" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL $t: want $want, got $got"
    fi
done
rm -rf "$tmp"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
PC_EOF
}

# pc_exam NAME: the finished compiler in exam/NAME (kept if it is already there), and the test programs for NAME.
pc_exam() {
  X=/home/learner/lab/project-compiler/exam/$1
  mkdir -p $X/tests
  [ -f $X/cc.h ] || pc_final $X
  case $1 in
  mod)
cat > $X/tests/mod1.c <<'PC_EOF'
// exit: 2
int main() { return 17 % 5; }
PC_EOF
cat > $X/tests/mod2.c <<'PC_EOF'
// exit: 3
int main() { return 10 % 3 + 100 % 7 % 4; }
PC_EOF
cat > $X/tests/mod3.c <<'PC_EOF'
// exit: 20
int main() { int x = 29; return x % 10 * 2 + x / 10; }
PC_EOF
cat > $X/tests/mod4.c <<'PC_EOF'
// exit: 4
int main() { return -7 % 3 + 5; }
PC_EOF
    ;;
  compound)
cat > $X/tests/cmp1.c <<'PC_EOF'
// exit: 5
int main() { int x = 3; x += 4; x -= 2; return x; }
PC_EOF
cat > $X/tests/cmp2.c <<'PC_EOF'
// exit: 7
int main() { int a[2]; a[1] = 5; a[1] += 2; return a[1]; }
PC_EOF
cat > $X/tests/cmp3.c <<'PC_EOF'
// exit: 10
int main() { int s = 0; for (int i = 1; i <= 4; i = i + 1) s += i; return s; }
PC_EOF
cat > $X/tests/cmp4.c <<'PC_EOF'
// exit: 8
int main() { int x = 10; x -= 3 - 1; return x; }
PC_EOF
    ;;
  dowhile)
cat > $X/tests/do1.c <<'PC_EOF'
// exit: 6
int main() { int i = 5; do { i = i + 1; } while (i < 3); return i; }
PC_EOF
cat > $X/tests/do2.c <<'PC_EOF'
// exit: 10
int main() { int n = 0; int s = 0; do { n = n + 1; s = s + n; } while (n < 4); return s; }
PC_EOF
cat > $X/tests/do3.c <<'PC_EOF'
// exit: 3
int main() { int i = 0; do i = i + 1; while (i < 3); return i; }
PC_EOF
    ;;
  esac
}
