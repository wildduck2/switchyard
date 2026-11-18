# shared/fast-dispatch-solve.sh: the finished dispatch.h for the 'fast-dispatch' lesson.
L=/home/learner/lab/project-vm/vm

solve_fast_dispatch() {
  cat > $L/dispatch.h <<'QL_EOF'
#ifndef QL_DISPATCH_H
#define QL_DISPATCH_H

#include "chunk.h"

/* The interpreter loop is written once with these four macros; this header decides how a
 * handler ends and how the next opcode is reached. */
#if defined(__GNUC__) || defined(__clang__)
/* Labels as values: a table of one address per opcode, and every handler jumps straight to
 * the next one instead of going back to a shared switch. */
#define LABEL_ADDR(name, kind) &&L_##name,
#define VM_BEGIN \
  static const void *const dispatch_table[] = {OPCODE_LIST(LABEL_ADDR)}; \
  NEXT;
#define VM_END
#define CASE(op) L_##op:
#define NEXT goto *dispatch_table[READ_BYTE()]
#else
#define VM_BEGIN \
  for (;;) { \
    switch (READ_BYTE()) {
#define VM_END \
    default: return INTERPRET_RUNTIME_ERROR; \
    } \
  }
#define CASE(op) case op:
#define NEXT break
#endif

#endif
QL_EOF
}
