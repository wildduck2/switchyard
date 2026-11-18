# shared/gc-solve.sh: the finished gc.c for the 'gc' lesson.
L=/home/learner/lab/project-vm/vm

solve_gc() {
  cat > $L/gc.c <<'QL_EOF'
#include "compiler.h"
#include "memory.h"
#include "object.h"
#include "table.h"
#include "vm.h"

#define GC_HEAP_GROW_FACTOR 2

void gc_mark_object(Obj *o) {
  if (o == nullptr || o->is_marked) return;
  o->is_marked = true;
  if (vm.gray_capacity < vm.gray_count + 1) {
    vm.gray_capacity = GROW_CAPACITY(vm.gray_capacity);
    /* plain realloc: the worklist must never trigger a collection itself */
    vm.gray_stack = (Obj **)realloc(vm.gray_stack, sizeof(Obj *) * vm.gray_capacity);
    if (vm.gray_stack == nullptr) exit(1);
  }
  vm.gray_stack[vm.gray_count++] = o;
}

void gc_mark_value(Value v) {
  if (IS_OBJ(v)) gc_mark_object(AS_OBJ(v));
}

static void mark_array(ValueArray *a) {
  for (int i = 0; i < a->count; i++) gc_mark_value(a->values[i]);
}

/* Black: mark everything this object points at. */
static void blacken(Obj *o) {
  switch (o->type) {
  case OBJ_UPVALUE: gc_mark_value(((ObjUpvalue *)o)->closed); break;
  case OBJ_FUNCTION: {
    ObjFunction *f = (ObjFunction *)o;
    gc_mark_object((Obj *)f->name);
    mark_array(&f->chunk.constants);
    break;
  }
  case OBJ_CLOSURE: {
    ObjClosure *c = (ObjClosure *)o;
    gc_mark_object((Obj *)c->function);
    for (int i = 0; i < c->upvalue_count; i++) gc_mark_object((Obj *)c->upvalues[i]);
    break;
  }
  case OBJ_NATIVE:
  case OBJ_STRING: break;
  }
}

static void mark_roots(void) {
  for (Value *slot = vm.stack; slot < vm.stack_top; slot++) gc_mark_value(*slot);
  for (int i = 0; i < vm.frame_count; i++) gc_mark_object((Obj *)vm.frames[i].closure);
  for (ObjUpvalue *u = vm.open_upvalues; u != nullptr; u = u->next) gc_mark_object((Obj *)u);
  table_mark(&vm.globals);
  compiler_mark_roots();
}

static void trace_references(void) {
  while (vm.gray_count > 0) blacken(vm.gray_stack[--vm.gray_count]);
}

static void sweep(void) {
  Obj *prev = nullptr;
  Obj *o = vm.objects;
  while (o != nullptr) {
    if (o->is_marked) {
      o->is_marked = false;
      prev = o;
      o = o->next;
    } else {
      Obj *dead = o;
      o = o->next;
      if (prev != nullptr) prev->next = o;
      else vm.objects = o;
      object_free(dead);
    }
  }
}

void collect_garbage(void) {
  mark_roots();
  trace_references();
  table_remove_white(&vm.strings);
  sweep();
  vm.next_gc = vm.bytes_allocated * GC_HEAP_GROW_FACTOR;
  vm.collections++;
}
QL_EOF
}
