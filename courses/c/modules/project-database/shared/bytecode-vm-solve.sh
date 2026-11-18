solve_bytecode_vm() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/vm.c" <<'DB_EOF'
#include <string.h>
#include "vm.h"

static value column_value(const row *r, int col) {
    value v = {0};
    if (col == COL_ID) v.num = r->id;
    else if (col == COL_AGE) v.num = r->age;
    else {
        v.is_text = true;
        strcpy(v.text, r->name);
    }
    return v;
}

static void print_value(const value *v, FILE *out) {
    if (v->is_text) fputs(v->text, out);
    else fprintf(out, "%lld", (long long)v->num);
}

static void emit_result(FILE *out, const value *first, int count) {
    fputc('(', out);
    for (int i = 0; i < count; i++) {
        if (i) fputs(", ", out);
        print_value(&first[i], out);
    }
    fputs(")\n", out);
}

int vm_run(const program *p, store *s, FILE *out, char *err, size_t errsz) {
    value regs[NREGS] = {0};
    cursor cur = {.s = s, .end = true};
    int rc = 0, pc = 0;

    while (rc == 0) {
        if (pc < 0 || pc >= p->n) {
            snprintf(err, errsz, "program ran off its end");
            rc = -1;
            break;
        }
        const insn *in = &p->code[pc++];
        switch (in->op) {
        case OP_HALT:
            goto done;
        case OP_INT:
            regs[in->a] = (value){.num = in->num};
            break;
        case OP_TEXT:
            regs[in->a] = (value){.is_text = true};
            strcpy(regs[in->a].text, in->text);
            break;
        case OP_REWIND:
            cursor_first(s, &cur);
            if (cur.end) pc = in->jump;
            break;
        case OP_COLUMN: {
            row r;
            if (!cursor_row(&cur, &r)) {
                snprintf(err, errsz, "Column with no row under the cursor");
                rc = -1;
                break;
            }
            regs[in->b] = column_value(&r, in->a);
            break;
        }
        case OP_NEXT:
            cursor_next(&cur);
            if (!cur.end) pc = in->jump;
            break;
        case OP_RESULT:
            emit_result(out, &regs[in->a], in->b);
            break;
        case OP_INSERT: {
            row r = {.id = (uint32_t)regs[in->a].num, .age = (uint32_t)regs[in->c].num};
            strcpy(r.name, regs[in->b].text);
            switch (store_insert(s, &r)) {
            case ST_OK: break;
            case ST_DUP: snprintf(err, errsz, "duplicate key %u", r.id); rc = -1; break;
            case ST_FULL: snprintf(err, errsz, "table full"); rc = -1; break;
            case ST_IO: snprintf(err, errsz, "I/O error"); rc = -1; break;
            }
            break;
        }
        }
    }
done:
    return rc;
}
DB_EOF
}
