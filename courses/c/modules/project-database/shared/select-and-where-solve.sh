solve_select_and_where() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/compile.c" <<'DB_EOF'
#include <stdio.h>
#include <string.h>
#include "vm.h"

/* Jumps that cannot be filled in yet are remembered here and patched when the target is known. */
typedef struct {
    int at[32];
    int n;
} patches;

static bool patch_add(patches *l, int at) {
    if (at < 0 || l->n == 32) return false;
    l->at[l->n++] = at;
    return true;
}

static void patch_all(program *p, const patches *l, int target) {
    for (int i = 0; i < l->n; i++) p->code[l->at[i]].jump = target;
}

/* The jump that fires when `column op literal` is false: the opposite comparison. */
static opcode jump_if_not(cmp_op op) {
    static const opcode inverse[] = {OP_JNE, OP_JEQ, OP_JGE, OP_JGT, OP_JLE, OP_JLT};
    return inverse[op];
}

/* Load a literal into a register. */
static void emit_literal(program *p, const value *v, int reg) {
    int at = prog_emit(p, v->is_text ? OP_TEXT : OP_INT, reg, 0, 0);
    if (v->is_text) strcpy(p->code[at].text, v->text);
    else p->code[at].num = v->num;
}

/* Code that falls through when e is true and jumps (to be patched into f) when it is false. */
static bool emit_cond(program *p, const expr *e, patches *f) {
    switch (e->kind) {
    case EX_AND:
        return emit_cond(p, e->l, f) && emit_cond(p, e->r, f);
    case EX_OR: {
        patches left_false = {0}, left_true = {0};
        if (!emit_cond(p, e->l, &left_false)) return false;
        if (!patch_add(&left_true, prog_emit(p, OP_GOTO, 0, 0, 0))) return false; /* l held: skip r */
        patch_all(p, &left_false, p->n);                                         /* l failed: try r */
        if (!emit_cond(p, e->r, f)) return false;
        patch_all(p, &left_true, p->n);
        return true;
    }
    case EX_CMP:
        prog_emit(p, OP_COLUMN, (int)e->col, 0, 0);
        emit_literal(p, &e->lit, 1);
        return patch_add(f, prog_emit(p, jump_if_not(e->op), 0, 1, 0));
    }
    return false;
}

static void emit_columns(program *p, const sql_stmt *s) {
    for (int k = 0; k < s->ncols; k++) prog_emit(p, OP_COLUMN, (int)s->cols[k], 4 + k, 0);
}

static bool compile_select(const sql_stmt *s, program *p, char *err, size_t errsz) {
    const expr *w = s->where;
    /* Rows come out of the tree in id order, so only another order needs the sorter. */
    bool sort = s->has_order && !(s->order_col == COL_ID && !s->desc);
    /* WHERE id = 7 needs no scan: ask the tree for that one key. */
    bool point = w && !sort && w->kind == EX_CMP && w->col == COL_ID && w->op == CMP_EQ;
    patches skip = {0};
    int start, top = 0;

    if (point) {
        emit_literal(p, &w->lit, 0);
        start = prog_emit(p, OP_SEEK, 0, 0, 0);
    } else {
        start = prog_emit(p, OP_REWIND, 0, 0, 0);
        top = p->n;
        if (w && !emit_cond(p, w, &skip)) {
            snprintf(err, errsz, "WHERE is too complicated");
            return false;
        }
    }

    if (sort) {
        prog_emit(p, OP_COLUMN, (int)s->order_col, 3, 0); /* the sort key, then the shown columns */
        emit_columns(p, s);
        prog_emit(p, OP_SORT_ADD, 4, s->ncols, 3);
    } else {
        emit_columns(p, s);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
    }

    if (!point) {
        patch_all(p, &skip, p->n); /* a row that failed WHERE lands on Next */
        int next = prog_emit(p, OP_NEXT, 0, 0, 0);
        p->code[next].jump = top;
    }
    p->code[start].jump = p->n; /* empty table, or no such id: skip to what follows the loop */

    if (sort) {
        prog_emit(p, OP_SORT, s->desc, 0, 0);
        int again = prog_emit(p, OP_SORT_NEXT, 0, 4, 0);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
        int back = prog_emit(p, OP_GOTO, 0, 0, 0);
        p->code[back].jump = again;
        p->code[again].jump = p->n;
    }
    prog_emit(p, OP_HALT, 0, 0, 0);
    return true;
}

bool compile(const sql_stmt *s, program *p, char *err, size_t errsz) {
    if (s->kind == SQL_INSERT) {
        int at = prog_emit(p, OP_INT, 0, 0, 0);
        if (at >= 0) p->code[at].num = s->r.id;
        at = prog_emit(p, OP_TEXT, 1, 0, 0);
        if (at >= 0) strcpy(p->code[at].text, s->r.name);
        at = prog_emit(p, OP_INT, 2, 0, 0);
        if (at >= 0) p->code[at].num = s->r.age;
        prog_emit(p, OP_INSERT, 0, 1, 2);
        prog_emit(p, OP_HALT, 0, 0, 0);
    } else if (!compile_select(s, p, err, errsz)) {
        return false;
    }
    if (p->n == 0 || p->code[p->n - 1].op != OP_HALT) {
        snprintf(err, errsz, "out of memory");
        return false;
    }
    return true;
}
DB_EOF
}
