# shared/functions-solve.sh: the finished frame.c for the 'functions' lesson.
L=/home/learner/lab/project-vm/vm

solve_functions() {
  cat > $L/frame.c <<'QL_EOF'
#include "memory.h"
#include "object.h"
#include "vm.h"

ObjFunction *function_new(void) {
  ObjFunction *f = ALLOCATE_OBJ(ObjFunction, OBJ_FUNCTION);
  f->arity = 0;
  f->name = nullptr;
  chunk_init(&f->chunk);
  return f;
}

ObjNative *native_new(NativeFn fn) {
  ObjNative *n = ALLOCATE_OBJ(ObjNative, OBJ_NATIVE);
  n->fn = fn;
  return n;
}

static bool call(ObjFunction *function, int argc) {
  if (argc != function->arity) {
    runtime_error("Expected %d arguments but got %d.", function->arity, argc);
    return false;
  }
  if (vm.frame_count == FRAMES_MAX) {
    runtime_error("Stack overflow.");
    return false;
  }
  CallFrame *frame = &vm.frames[vm.frame_count++];
  frame->function = function;
  frame->ip = function->chunk.code;
  frame->slots = vm.stack_top - argc - 1; /* the callee sits just below its arguments */
  return true;
}

bool call_value(Value callee, int argc) {
  if (IS_OBJ(callee)) {
    switch (OBJ_TYPE(callee)) {
    case OBJ_FUNCTION: return call(AS_FUNCTION(callee), argc);
    case OBJ_NATIVE: {
      Value result;
      if (!AS_NATIVE(callee)(argc, vm.stack_top - argc, &result)) return false;
      vm.stack_top -= argc + 1;
      push(result);
      return true;
    }
    default: break;
    }
  }
  runtime_error("Can only call functions.");
  return false;
}

/* Pop the current frame. False when it was the last one, which ends the program. */
bool frame_return(Value result) {
  CallFrame *frame = &vm.frames[--vm.frame_count];
  if (vm.frame_count == 0) {
    pop();
    return false;
  }
  vm.stack_top = frame->slots;
  push(result);
  return true;
}
QL_EOF
}
