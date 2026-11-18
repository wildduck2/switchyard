# shared/closures-solve.sh: the finished upvalue.c for the 'closures' lesson.
L=/home/learner/lab/project-vm/vm

solve_closures() {
  cat > $L/upvalue.c <<'QL_EOF'
#include "memory.h"
#include "object.h"
#include "vm.h"

ObjUpvalue *upvalue_new(Value *slot) {
  ObjUpvalue *u = ALLOCATE_OBJ(ObjUpvalue, OBJ_UPVALUE);
  u->location = slot;
  u->closed = NIL_VAL;
  u->next = nullptr;
  return u;
}

ObjClosure *closure_new(ObjFunction *function) {
  ObjUpvalue **upvalues = ALLOCATE(ObjUpvalue *, function->upvalue_count);
  for (int i = 0; i < function->upvalue_count; i++) upvalues[i] = nullptr;
  ObjClosure *c = ALLOCATE_OBJ(ObjClosure, OBJ_CLOSURE);
  c->function = function;
  c->upvalues = upvalues;
  c->upvalue_count = function->upvalue_count;
  return c;
}

/* One open upvalue per stack slot, kept sorted from the top of the stack down. */
ObjUpvalue *capture_upvalue(Value *local) {
  ObjUpvalue *prev = nullptr;
  ObjUpvalue *u = vm.open_upvalues;
  while (u != nullptr && u->location > local) {
    prev = u;
    u = u->next;
  }
  if (u != nullptr && u->location == local) return u;
  ObjUpvalue *created = upvalue_new(local);
  created->next = u;
  if (prev == nullptr) vm.open_upvalues = created;
  else prev->next = created;
  return created;
}

/* Every variable at or above `last` is about to leave the stack: move its value into the upvalue. */
void close_upvalues(Value *last) {
  while (vm.open_upvalues != nullptr && vm.open_upvalues->location >= last) {
    ObjUpvalue *u = vm.open_upvalues;
    u->closed = *u->location;
    u->location = &u->closed;
    vm.open_upvalues = u->next;
  }
}
QL_EOF
}
