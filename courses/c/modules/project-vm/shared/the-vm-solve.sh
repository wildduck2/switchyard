# shared/the-vm-solve.sh: the finished run.c for the 'the-vm' lesson.
L=/home/learner/lab/project-vm/vm

solve_the_vm() {
  cat > $L/run.c <<'QL_EOF'

#include "vm.h"

static Value peek(int distance) { return vm.stack_top[-1 - distance]; }

InterpretResult run(void) {
#define CONSTANTS (vm.chunk->constants.values)
#define IP (vm.ip)
#define SLOTS (vm.stack)
#define READ_BYTE() (*IP++)
#define READ_SHORT() (IP += 2, (uint16_t)((IP[-2] << 8) | IP[-1]))
#define READ_CONSTANT() (CONSTANTS[READ_BYTE()])
#define BINARY_OP(make, op) \
  do { \
    if (!IS_NUMBER(peek(0)) || !IS_NUMBER(peek(1))) { \
      runtime_error("Operands must be numbers."); \
      return INTERPRET_RUNTIME_ERROR; \
    } \
    double b = AS_NUMBER(pop()); \
    double a = AS_NUMBER(pop()); \
    push(make(a op b)); \
  } while (false)

  for (;;) {
    switch (READ_BYTE()) {
    case OP_CONSTANT: {
      push(READ_CONSTANT());
      break;
    }
    case OP_NIL: {
      push(NIL_VAL);
      break;
    }
    case OP_TRUE: {
      push(BOOL_VAL(true));
      break;
    }
    case OP_FALSE: {
      push(BOOL_VAL(false));
      break;
    }
    case OP_POP: {
      pop();
      break;
    }
    case OP_GET_LOCAL: {
      push(SLOTS[READ_BYTE()]);
      break;
    }
    case OP_SET_LOCAL: {
      SLOTS[READ_BYTE()] = peek(0);
      break;
    }
    case OP_EQUAL: {
      Value b = pop();
      Value a = pop();
      push(BOOL_VAL(values_equal(a, b)));
      break;
    }
    case OP_GREATER: {
      BINARY_OP(BOOL_VAL, >);
      break;
    }
    case OP_LESS: {
      BINARY_OP(BOOL_VAL, <);
      break;
    }
    case OP_ADD: {
      {
        BINARY_OP(NUMBER_VAL, +);
      }
      break;
    }
    case OP_SUBTRACT: {
      BINARY_OP(NUMBER_VAL, -);
      break;
    }
    case OP_MULTIPLY: {
      BINARY_OP(NUMBER_VAL, *);
      break;
    }
    case OP_DIVIDE: {
      BINARY_OP(NUMBER_VAL, /);
      break;
    }
    case OP_NOT: {
      push(BOOL_VAL(is_falsey(pop())));
      break;
    }
    case OP_NEGATE: {
      if (!IS_NUMBER(peek(0))) {
        runtime_error("Operand must be a number.");
        return INTERPRET_RUNTIME_ERROR;
      }
      push(NUMBER_VAL(-AS_NUMBER(pop())));
      break;
    }
    case OP_PRINT: {
      value_print(pop());
      printf("\n");
      break;
    }
    case OP_JUMP: {
      uint16_t offset = READ_SHORT();
      IP += offset;
      break;
    }
    case OP_JUMP_IF_FALSE: {
      uint16_t offset = READ_SHORT();
      if (is_falsey(peek(0))) IP += offset;
      break;
    }
    case OP_LOOP: {
      uint16_t offset = READ_SHORT();
      IP -= offset;
      break;
    }
    case OP_RETURN: {
      return INTERPRET_OK;
    }
    default: return INTERPRET_RUNTIME_ERROR;
    }
  }

#undef READ_BYTE
#undef READ_SHORT
#undef READ_CONSTANT
#undef READ_STRING
#undef BINARY_OP
#undef CONSTANTS
#undef IP
#undef SLOTS
}
QL_EOF
}
