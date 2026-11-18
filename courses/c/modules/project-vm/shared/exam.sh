# shared/exam.sh: the finished VM for the exam practical, with three hooks left open: extra.c
# (natives), modulo.inc (the OP_MODULO handler) and for_stmt.inc (the for statement).
# exam_prepare NAME writes the whole project into exam/NAME unless it is already there.
write_final_vm() {
  X=$1
  mkdir -p "$X"
  cat > "$X"/chunk.c <<'QL_EOF'
#include "chunk.h"

#include "memory.h"
#include "vm.h"

void chunk_init(Chunk *c) {
  c->count = 0;
  c->capacity = 0;
  c->code = nullptr;
  c->lines = nullptr;
  value_array_init(&c->constants);
}

void chunk_free(Chunk *c) {
  FREE_ARRAY(uint8_t, c->code, c->capacity);
  FREE_ARRAY(int, c->lines, c->capacity);
  value_array_free(&c->constants);
  chunk_init(c);
}

void chunk_write(Chunk *c, uint8_t byte, int line) {
  if (c->capacity < c->count + 1) {
    int old = c->capacity;
    c->capacity = GROW_CAPACITY(old);
    c->code = GROW_ARRAY(uint8_t, c->code, old, c->capacity);
    c->lines = GROW_ARRAY(int, c->lines, old, c->capacity);
  }
  c->code[c->count] = byte;
  c->lines[c->count] = line;
  c->count++;
}

int chunk_add_constant(Chunk *c, Value v) {
  push(v); /* keep it reachable while the array may grow */
  value_array_write(&c->constants, v);
  pop();
  return c->constants.count - 1;
}
QL_EOF
  cat > "$X"/chunk.h <<'QL_EOF'
#ifndef QL_CHUNK_H
#define QL_CHUNK_H

#include "common.h"
#include "value.h"

/* Operand shapes, used by the disassembler. */
enum { K_SIMPLE, K_CONST, K_BYTE, K_JUMP, K_LOOP, K_CLOSURE };

#define OPCODE_LIST(X) \
  X(OP_CONSTANT, K_CONST) X(OP_NIL, K_SIMPLE) X(OP_TRUE, K_SIMPLE) X(OP_FALSE, K_SIMPLE) \
  X(OP_POP, K_SIMPLE) \
  X(OP_GET_LOCAL, K_BYTE) X(OP_SET_LOCAL, K_BYTE) \
  X(OP_GET_GLOBAL, K_CONST) X(OP_DEFINE_GLOBAL, K_CONST) X(OP_SET_GLOBAL, K_CONST) \
  X(OP_GET_UPVALUE, K_BYTE) X(OP_SET_UPVALUE, K_BYTE) \
  X(OP_EQUAL, K_SIMPLE) X(OP_GREATER, K_SIMPLE) X(OP_LESS, K_SIMPLE) \
  X(OP_MODULO, K_SIMPLE) \
  X(OP_ADD, K_SIMPLE) X(OP_SUBTRACT, K_SIMPLE) X(OP_MULTIPLY, K_SIMPLE) \
  X(OP_DIVIDE, K_SIMPLE) X(OP_NOT, K_SIMPLE) X(OP_NEGATE, K_SIMPLE) X(OP_PRINT, K_SIMPLE) \
  X(OP_JUMP, K_JUMP) X(OP_JUMP_IF_FALSE, K_JUMP) X(OP_LOOP, K_LOOP) \
  X(OP_CALL, K_BYTE) \
  X(OP_CLOSURE, K_CLOSURE) X(OP_CLOSE_UPVALUE, K_SIMPLE) \
  X(OP_RETURN, K_SIMPLE)

typedef enum {
#define X(name, kind) name,
  OPCODE_LIST(X)
#undef X
  OP__COUNT
} OpCode;

typedef struct {
  int count;
  int capacity;
  uint8_t *code;
  int *lines;
  ValueArray constants;
} Chunk;

void chunk_init(Chunk *c);
void chunk_free(Chunk *c);
void chunk_write(Chunk *c, uint8_t byte, int line);
int chunk_add_constant(Chunk *c, Value v);

#endif
QL_EOF
  cat > "$X"/common.h <<'QL_EOF'
#ifndef QL_COMMON_H
#define QL_COMMON_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#endif
QL_EOF
  cat > "$X"/compiler.c <<'QL_EOF'
#include "compiler.h"

#include "memory.h"
#include "object.h"
#include "scanner.h"
#include "vm.h"

typedef struct {
  Token current;
  Token previous;
  bool had_error;
  bool panic_mode;
} Parser;

typedef enum {
  PREC_NONE,
  PREC_ASSIGNMENT, /* = */
  PREC_OR,         /* or */
  PREC_AND,        /* and */
  PREC_EQUALITY,   /* == != */
  PREC_COMPARISON, /* < > <= >= */
  PREC_TERM,       /* + - */
  PREC_FACTOR,     /* * / */
  PREC_UNARY,      /* ! - */
  PREC_CALL,       /* () */
  PREC_PRIMARY
} Precedence;

typedef void (*ParseFn)(bool can_assign);

typedef struct {
  ParseFn prefix;
  ParseFn infix;
  Precedence precedence;
} ParseRule;

typedef struct {
  Token name;
  int depth; /* -1 while its initializer is still being compiled */
  bool is_captured;
} Local;

typedef struct {
  uint8_t index;
  bool is_local;
} Upvalue;

typedef enum { TYPE_FUNCTION, TYPE_SCRIPT } FunctionType;

typedef struct Compiler {
  struct Compiler *enclosing;
  ObjFunction *function;
  FunctionType type;
  Local locals[256];
  int local_count;
  Upvalue upvalues[256];
  int scope_depth;
} Compiler;

static Parser parser;
static Scanner scanner;
static Compiler *current = nullptr;
static Chunk *current_chunk(void) { return &current->function->chunk; }

static void error_at(Token *token, const char *message) {
  if (parser.panic_mode) return;
  parser.panic_mode = true;
  fprintf(stderr, "[line %d] Error", token->line);
  if (token->type == TOK_EOF) fprintf(stderr, " at end");
  else if (token->type != TOK_ERROR) fprintf(stderr, " at '%.*s'", token->length, token->start);
  fprintf(stderr, ": %s\n", message);
  parser.had_error = true;
}

static void error(const char *message) { error_at(&parser.previous, message); }
static void error_at_current(const char *message) { error_at(&parser.current, message); }

static void advance(void) {
  parser.previous = parser.current;
  for (;;) {
    parser.current = scanner_next(&scanner);
    if (parser.current.type != TOK_ERROR) break;
    error_at_current(parser.current.start);
  }
}

static void consume(TokenType type, const char *message) {
  if (parser.current.type == type) {
    advance();
    return;
  }
  error_at_current(message);
}

static bool check(TokenType type) { return parser.current.type == type; }

static bool match(TokenType type) {
  if (!check(type)) return false;
  advance();
  return true;
}

static void emit_byte(uint8_t byte) { chunk_write(current_chunk(), byte, parser.previous.line); }

static void emit_bytes(uint8_t a, uint8_t b) {
  emit_byte(a);
  emit_byte(b);
}

static void emit_loop(int loop_start) {
  emit_byte(OP_LOOP);
  int offset = current_chunk()->count - loop_start + 2;
  if (offset > UINT16_MAX) error("Loop body too large.");
  emit_byte((offset >> 8) & 0xff);
  emit_byte(offset & 0xff);
}

/* Emit a jump with a placeholder distance; patch_jump fills it in once the target is known. */
static int emit_jump(uint8_t op) {
  emit_byte(op);
  emit_byte(0xff);
  emit_byte(0xff);
  return current_chunk()->count - 2;
}

static void patch_jump(int offset) {
  int jump = current_chunk()->count - offset - 2;
  if (jump > UINT16_MAX) error("Too much code to jump over.");
  current_chunk()->code[offset] = (jump >> 8) & 0xff;
  current_chunk()->code[offset + 1] = jump & 0xff;
}

static void emit_return(void) {
  emit_byte(OP_NIL);
  emit_byte(OP_RETURN);
}

static uint8_t make_constant(Value value) {
  int index = chunk_add_constant(current_chunk(), value);
  if (index > UINT8_MAX) {
    error("Too many constants in one chunk.");
    return 0;
  }
  return (uint8_t)index;
}

static void emit_constant(Value value) { emit_bytes(OP_CONSTANT, make_constant(value)); }

static void init_compiler(Compiler *compiler, FunctionType type) {
  compiler->enclosing = current;
  compiler->function = nullptr;
  compiler->type = type;
  compiler->local_count = 0;
  compiler->scope_depth = 0;
  compiler->function = function_new();
  current = compiler;
  if (type != TYPE_SCRIPT) current->function->name = string_copy(parser.previous.start, parser.previous.length);
  /* slot 0 belongs to the callee itself */
  Local *local = &current->locals[current->local_count++];
  local->depth = 0;
  local->is_captured = false;
  local->name.start = "";
  local->name.length = 0;
}

static ObjFunction *end_compiler(void) {
  emit_return();
  ObjFunction *function = current->function;
  current = current->enclosing;
  return function;
}

static void begin_scope(void) { current->scope_depth++; }

static void end_scope(void) {
  current->scope_depth--;
  while (current->local_count > 0 && current->locals[current->local_count - 1].depth > current->scope_depth) {
    if (current->locals[current->local_count - 1].is_captured) emit_byte(OP_CLOSE_UPVALUE);
    else emit_byte(OP_POP);
    current->local_count--;
  }
}

static void expression(void);
static void statement(void);
static void declaration(void);
static ParseRule *get_rule(TokenType type);

static void parse_precedence(Precedence precedence) {
  advance();
  ParseFn prefix = get_rule(parser.previous.type)->prefix;
  if (prefix == nullptr) {
    error("Expect expression.");
    return;
  }
  bool can_assign = precedence <= PREC_ASSIGNMENT;
  prefix(can_assign);
  while (precedence <= get_rule(parser.current.type)->precedence) {
    advance();
    get_rule(parser.previous.type)->infix(can_assign);
  }
  if (can_assign && match(TOK_EQUAL)) error("Invalid assignment target.");
}

static uint8_t identifier_constant(Token *name) {
  return make_constant(OBJ_VAL(string_copy(name->start, name->length)));
}

static bool identifiers_equal(Token *a, Token *b) {
  return a->length == b->length && memcmp(a->start, b->start, a->length) == 0;
}

static int resolve_local(Compiler *compiler, Token *name) {
  for (int i = compiler->local_count - 1; i >= 0; i--) {
    Local *local = &compiler->locals[i];
    if (identifiers_equal(name, &local->name)) {
      if (local->depth == -1) error("Can't read local variable in its own initializer.");
      return i;
    }
  }
  return -1;
}

static int add_upvalue(Compiler *compiler, uint8_t index, bool is_local) {
  int count = compiler->function->upvalue_count;
  for (int i = 0; i < count; i++) {
    Upvalue *u = &compiler->upvalues[i];
    if (u->index == index && u->is_local == is_local) return i;
  }
  if (count == 256) {
    error("Too many closure variables in function.");
    return 0;
  }
  compiler->upvalues[count].is_local = is_local;
  compiler->upvalues[count].index = index;
  return compiler->function->upvalue_count++;
}

/* Find name in an enclosing function: as a local there (captured), or as one of its upvalues. */
static int resolve_upvalue(Compiler *compiler, Token *name) {
  if (compiler->enclosing == nullptr) return -1;
  int local = resolve_local(compiler->enclosing, name);
  if (local != -1) {
    compiler->enclosing->locals[local].is_captured = true;
    return add_upvalue(compiler, (uint8_t)local, true);
  }
  int upvalue = resolve_upvalue(compiler->enclosing, name);
  if (upvalue != -1) return add_upvalue(compiler, (uint8_t)upvalue, false);
  return -1;
}

static void add_local(Token name) {
  if (current->local_count == 256) {
    error("Too many local variables in function.");
    return;
  }
  Local *local = &current->locals[current->local_count++];
  local->name = name;
  local->depth = -1;
  local->is_captured = false;
}

static void declare_variable(void) {
  if (current->scope_depth == 0) return;
  Token *name = &parser.previous;
  for (int i = current->local_count - 1; i >= 0; i--) {
    Local *local = &current->locals[i];
    if (local->depth != -1 && local->depth < current->scope_depth) break;
    if (identifiers_equal(name, &local->name)) error("Already a variable with this name in this scope.");
  }
  add_local(*name);
}

static uint8_t parse_variable(const char *message) {
  consume(TOK_IDENTIFIER, message);
  declare_variable();
  if (current->scope_depth > 0) return 0;
  return identifier_constant(&parser.previous);
}

static void mark_initialized(void) {
  if (current->scope_depth == 0) return;
  current->locals[current->local_count - 1].depth = current->scope_depth;
}

static void define_variable(uint8_t global) {
  if (current->scope_depth > 0) {
    mark_initialized();
    return;
  }
  emit_bytes(OP_DEFINE_GLOBAL, global);
}

static void and_(bool can_assign) {
  (void)can_assign;
  int end_jump = emit_jump(OP_JUMP_IF_FALSE);
  emit_byte(OP_POP);
  parse_precedence(PREC_AND);
  patch_jump(end_jump);
}

static void or_(bool can_assign) {
  (void)can_assign;
  int else_jump = emit_jump(OP_JUMP_IF_FALSE);
  int end_jump = emit_jump(OP_JUMP);
  patch_jump(else_jump);
  emit_byte(OP_POP);
  parse_precedence(PREC_OR);
  patch_jump(end_jump);
}

static void binary(bool can_assign) {
  (void)can_assign;
  TokenType op = parser.previous.type;
  ParseRule *rule = get_rule(op);
  parse_precedence((Precedence)(rule->precedence + 1));
  switch (op) {
  case TOK_BANG_EQUAL: emit_bytes(OP_EQUAL, OP_NOT); break;
  case TOK_EQUAL_EQUAL: emit_byte(OP_EQUAL); break;
  case TOK_GREATER: emit_byte(OP_GREATER); break;
  case TOK_GREATER_EQUAL: emit_bytes(OP_LESS, OP_NOT); break;
  case TOK_LESS: emit_byte(OP_LESS); break;
  case TOK_LESS_EQUAL: emit_bytes(OP_GREATER, OP_NOT); break;
  case TOK_PLUS: emit_byte(OP_ADD); break;
  case TOK_MINUS: emit_byte(OP_SUBTRACT); break;
  case TOK_STAR: emit_byte(OP_MULTIPLY); break;
  case TOK_SLASH: emit_byte(OP_DIVIDE); break;
  case TOK_PERCENT: emit_byte(OP_MODULO); break;
  default: return;
  }
}

static uint8_t argument_list(void) {
  uint8_t argc = 0;
  if (!check(TOK_RIGHT_PAREN)) {
    do {
      expression();
      if (argc == 255) error("Can't have more than 255 arguments.");
      argc++;
    } while (match(TOK_COMMA));
  }
  consume(TOK_RIGHT_PAREN, "Expect ')' after arguments.");
  return argc;
}

static void call(bool can_assign) {
  (void)can_assign;
  uint8_t argc = argument_list();
  emit_bytes(OP_CALL, argc);
}

static void literal(bool can_assign) {
  (void)can_assign;
  switch (parser.previous.type) {
  case TOK_FALSE: emit_byte(OP_FALSE); break;
  case TOK_NIL: emit_byte(OP_NIL); break;
  case TOK_TRUE: emit_byte(OP_TRUE); break;
  default: return;
  }
}

static void grouping(bool can_assign) {
  (void)can_assign;
  expression();
  consume(TOK_RIGHT_PAREN, "Expect ')' after expression.");
}

static void number(bool can_assign) {
  (void)can_assign;
  double value = strtod(parser.previous.start, nullptr);
  emit_constant(NUMBER_VAL(value));
}

static void string(bool can_assign) {
  (void)can_assign;
  emit_constant(OBJ_VAL(string_copy(parser.previous.start + 1, parser.previous.length - 2)));
}

static void named_variable(Token name, bool can_assign) {
  uint8_t get_op, set_op;
  int arg = resolve_local(current, &name);
  if (arg != -1) {
    get_op = OP_GET_LOCAL;
    set_op = OP_SET_LOCAL;
  } else if ((arg = resolve_upvalue(current, &name)) != -1) {
    get_op = OP_GET_UPVALUE;
    set_op = OP_SET_UPVALUE;
  } else {
    arg = identifier_constant(&name);
    get_op = OP_GET_GLOBAL;
    set_op = OP_SET_GLOBAL;
  }
  if (can_assign && match(TOK_EQUAL)) {
    expression();
    emit_bytes(set_op, (uint8_t)arg);
  } else {
    emit_bytes(get_op, (uint8_t)arg);
  }
}

static void variable(bool can_assign) { named_variable(parser.previous, can_assign); }

static void unary(bool can_assign) {
  (void)can_assign;
  TokenType op = parser.previous.type;
  parse_precedence(PREC_UNARY);
  switch (op) {
  case TOK_BANG: emit_byte(OP_NOT); break;
  case TOK_MINUS: emit_byte(OP_NEGATE); break;
  default: return;
  }
}

static ParseRule rules[TOK_EOF + 1] = {
    [TOK_LEFT_PAREN] = {grouping, call, PREC_CALL},
    [TOK_MINUS] = {unary, binary, PREC_TERM},
    [TOK_PLUS] = {nullptr, binary, PREC_TERM},
    [TOK_SLASH] = {nullptr, binary, PREC_FACTOR},
    [TOK_STAR] = {nullptr, binary, PREC_FACTOR},
    [TOK_PERCENT] = {nullptr, binary, PREC_FACTOR},
    [TOK_BANG] = {unary, nullptr, PREC_NONE},
    [TOK_BANG_EQUAL] = {nullptr, binary, PREC_EQUALITY},
    [TOK_EQUAL_EQUAL] = {nullptr, binary, PREC_EQUALITY},
    [TOK_GREATER] = {nullptr, binary, PREC_COMPARISON},
    [TOK_GREATER_EQUAL] = {nullptr, binary, PREC_COMPARISON},
    [TOK_LESS] = {nullptr, binary, PREC_COMPARISON},
    [TOK_LESS_EQUAL] = {nullptr, binary, PREC_COMPARISON},
    [TOK_IDENTIFIER] = {variable, nullptr, PREC_NONE},
    [TOK_STRING] = {string, nullptr, PREC_NONE},
    [TOK_NUMBER] = {number, nullptr, PREC_NONE},
    [TOK_AND] = {nullptr, and_, PREC_AND},
    [TOK_FALSE] = {literal, nullptr, PREC_NONE},
    [TOK_NIL] = {literal, nullptr, PREC_NONE},
    [TOK_OR] = {nullptr, or_, PREC_OR},
    [TOK_TRUE] = {literal, nullptr, PREC_NONE},
};

static ParseRule *get_rule(TokenType type) { return &rules[type]; }

static void expression(void) { parse_precedence(PREC_ASSIGNMENT); }

static void block(void) {
  while (!check(TOK_RIGHT_BRACE) && !check(TOK_EOF)) declaration();
  consume(TOK_RIGHT_BRACE, "Expect '}' after block.");
}

static void function(FunctionType type) {
  Compiler compiler;
  init_compiler(&compiler, type);
  begin_scope();
  consume(TOK_LEFT_PAREN, "Expect '(' after function name.");
  if (!check(TOK_RIGHT_PAREN)) {
    do {
      current->function->arity++;
      if (current->function->arity > 255) error_at_current("Can't have more than 255 parameters.");
      uint8_t param = parse_variable("Expect parameter name.");
      define_variable(param);
    } while (match(TOK_COMMA));
  }
  consume(TOK_RIGHT_PAREN, "Expect ')' after parameters.");
  consume(TOK_LEFT_BRACE, "Expect '{' before function body.");
  block();
  ObjFunction *function = end_compiler();
  emit_bytes(OP_CLOSURE, make_constant(OBJ_VAL(function)));
  for (int i = 0; i < function->upvalue_count; i++) {
    emit_byte(compiler.upvalues[i].is_local ? 1 : 0);
    emit_byte(compiler.upvalues[i].index);
  }
}

static void fun_declaration(void) {
  uint8_t global = parse_variable("Expect function name.");
  mark_initialized(); /* a function may refer to itself */
  function(TYPE_FUNCTION);
  define_variable(global);
}

static void var_declaration(void) {
  uint8_t global = parse_variable("Expect variable name.");
  if (match(TOK_EQUAL)) expression();
  else emit_byte(OP_NIL);
  consume(TOK_SEMICOLON, "Expect ';' after variable declaration.");
  define_variable(global);
}

static void expression_statement(void) {
  expression();
  consume(TOK_SEMICOLON, "Expect ';' after expression.");
  emit_byte(OP_POP);
}

static void if_statement(void) {
  consume(TOK_LEFT_PAREN, "Expect '(' after 'if'.");
  expression();
  consume(TOK_RIGHT_PAREN, "Expect ')' after condition.");
  int then_jump = emit_jump(OP_JUMP_IF_FALSE);
  emit_byte(OP_POP);
  statement();
  int else_jump = emit_jump(OP_JUMP);
  patch_jump(then_jump);
  emit_byte(OP_POP);
  if (match(TOK_ELSE)) statement();
  patch_jump(else_jump);
}

static void while_statement(void) {
  int loop_start = current_chunk()->count;
  consume(TOK_LEFT_PAREN, "Expect '(' after 'while'.");
  expression();
  consume(TOK_RIGHT_PAREN, "Expect ')' after condition.");
  int exit_jump = emit_jump(OP_JUMP_IF_FALSE);
  emit_byte(OP_POP);
  statement();
  emit_loop(loop_start);
  patch_jump(exit_jump);
  emit_byte(OP_POP);
}

#include "for_stmt.inc"

static void print_statement(void) {
  expression();
  consume(TOK_SEMICOLON, "Expect ';' after value.");
  emit_byte(OP_PRINT);
}

static void return_statement(void) {
  if (current->type == TYPE_SCRIPT) error("Can't return from top-level code.");
  if (match(TOK_SEMICOLON)) {
    emit_return();
  } else {
    expression();
    consume(TOK_SEMICOLON, "Expect ';' after return value.");
    emit_byte(OP_RETURN);
  }
}

/* After an error, skip to a statement boundary so one mistake does not bury the rest. */
static void synchronize(void) {
  parser.panic_mode = false;
  while (parser.current.type != TOK_EOF) {
    if (parser.previous.type == TOK_SEMICOLON) return;
    switch (parser.current.type) {
    case TOK_FUN:
    case TOK_VAR:
    case TOK_IF:
    case TOK_WHILE:
    case TOK_FOR:
    case TOK_PRINT:
    case TOK_RETURN: return;
    default: break;
    }
    advance();
  }
}

static void declaration(void) {
  if (match(TOK_FUN)) fun_declaration();
  else
  if (match(TOK_VAR)) var_declaration();
  else
    statement();
  if (parser.panic_mode) synchronize();
}

static void statement(void) {
  if (match(TOK_PRINT)) {
    print_statement();
  } else if (match(TOK_IF)) {
    if_statement();
  } else if (match(TOK_WHILE)) {
    while_statement();
  } else if (match(TOK_FOR)) {
    for_statement();
  } else if (match(TOK_RETURN)) {
    return_statement();
  } else if (match(TOK_LEFT_BRACE)) {
    begin_scope();
    block();
    end_scope();
  } else {
    expression_statement();
  }
}

ObjFunction *compile(const char *source) {
  scanner_init(&scanner, source);
  current = nullptr;
  Compiler compiler;
  init_compiler(&compiler, TYPE_SCRIPT);
  parser.had_error = false;
  parser.panic_mode = false;
  advance();
  while (!match(TOK_EOF)) declaration();
  ObjFunction *function = end_compiler();
  return parser.had_error ? nullptr : function;
}

void compiler_mark_roots(void) {
  for (Compiler *c = current; c != nullptr; c = c->enclosing) gc_mark_object((Obj *)c->function);
}
QL_EOF
  cat > "$X"/compiler.h <<'QL_EOF'
#ifndef QL_COMPILER_H
#define QL_COMPILER_H

#include "chunk.h"
#include "object.h"

/* Compile source into bytecode. Errors go to stderr and make it return failure. */
ObjFunction *compile(const char *source);
void compiler_mark_roots(void);

#endif
QL_EOF
  cat > "$X"/debug.c <<'QL_EOF'
#include "debug.h"

#include "object.h"

static const char *const op_names[] = {
#define X(name, kind) #name,
    OPCODE_LIST(X)
#undef X
};

static const uint8_t op_kinds[] = {
#define X(name, kind) kind,
    OPCODE_LIST(X)
#undef X
};

void disassemble_chunk(Chunk *c, const char *name) {
  printf("== %s ==\n", name);
  for (int offset = 0; offset < c->count;) offset = disassemble_instruction(c, offset);
  for (int i = 0; i < c->constants.count; i++) {
    Value v = c->constants.values[i];
    if (IS_FUNCTION(v)) {
      ObjFunction *f = AS_FUNCTION(v);
      printf("\n");
      disassemble_chunk(&f->chunk, f->name->chars);
    }
  }
}

int disassemble_instruction(Chunk *c, int offset) {
  printf("%04d ", offset);
  if (offset > 0 && c->lines[offset] == c->lines[offset - 1]) printf("   | ");
  else printf("%4d ", c->lines[offset]);

  uint8_t op = c->code[offset];
  if (op >= OP__COUNT) {
    printf("Unknown opcode %d\n", op);
    return offset + 1;
  }
  const char *name = op_names[op];
  switch (op_kinds[op]) {
  case K_CONST: {
    uint8_t k = c->code[offset + 1];
    printf("%-16s %4d '", name, k);
    value_print(c->constants.values[k]);
    printf("'\n");
    return offset + 2;
  }
  case K_BYTE: printf("%-16s %4d\n", name, c->code[offset + 1]); return offset + 2;
  case K_JUMP:
  case K_LOOP: {
    int jump = (c->code[offset + 1] << 8) | c->code[offset + 2];
    int dest = op_kinds[op] == K_JUMP ? offset + 3 + jump : offset + 3 - jump;
    printf("%-16s %4d -> %d\n", name, offset, dest);
    return offset + 3;
  }
  case K_CLOSURE: {
    uint8_t k = c->code[offset + 1];
    printf("%-16s %4d ", name, k);
    value_print(c->constants.values[k]);
    printf("\n");
    ObjFunction *f = AS_FUNCTION(c->constants.values[k]);
    offset += 2;
    for (int i = 0; i < f->upvalue_count; i++) {
      int is_local = c->code[offset++];
      int index = c->code[offset++];
      printf("%04d    |                     %s %d\n", offset - 2, is_local ? "local" : "upvalue", index);
    }
    return offset;
  }
  default: printf("%s\n", name); return offset + 1;
  }
}
QL_EOF
  cat > "$X"/debug.h <<'QL_EOF'
#ifndef QL_DEBUG_H
#define QL_DEBUG_H

#include "chunk.h"

void disassemble_chunk(Chunk *c, const char *name);
int disassemble_instruction(Chunk *c, int offset);

#endif
QL_EOF
  cat > "$X"/dispatch.h <<'QL_EOF'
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
  cat > "$X"/frame.c <<'QL_EOF'
#include "memory.h"
#include "object.h"
#include "vm.h"

ObjFunction *function_new(void) {
  ObjFunction *f = ALLOCATE_OBJ(ObjFunction, OBJ_FUNCTION);
  f->arity = 0;
  f->upvalue_count = 0;
  f->name = nullptr;
  chunk_init(&f->chunk);
  return f;
}

ObjNative *native_new(NativeFn fn) {
  ObjNative *n = ALLOCATE_OBJ(ObjNative, OBJ_NATIVE);
  n->fn = fn;
  return n;
}

static bool call(ObjClosure *closure, int argc) {
  if (argc != closure->function->arity) {
    runtime_error("Expected %d arguments but got %d.", closure->function->arity, argc);
    return false;
  }
  if (vm.frame_count == FRAMES_MAX) {
    runtime_error("Stack overflow.");
    return false;
  }
  CallFrame *frame = &vm.frames[vm.frame_count++];
  frame->closure = closure;
  frame->ip = closure->function->chunk.code;
  frame->slots = vm.stack_top - argc - 1; /* the callee sits just below its arguments */
  return true;
}

bool call_value(Value callee, int argc) {
  if (IS_OBJ(callee)) {
    switch (OBJ_TYPE(callee)) {
    case OBJ_CLOSURE: return call(AS_CLOSURE(callee), argc);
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
  cat > "$X"/gc.c <<'QL_EOF'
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
  cat > "$X"/main.c <<'QL_EOF'
#include <string.h>

#include "common.h"
#include "source.h"
#include "scanner.h"
#include "compiler.h"
#include "debug.h"
#include "vm.h"

static void tokens(const char *src) {
  Scanner s;
  scanner_init(&s, src);
  for (;;) {
    Token t = scanner_next(&s);
    printf("%4d %-14s '%.*s'\n", t.line, token_name(t.type), t.length, t.start);
    if (t.type == TOK_EOF) break;
  }
}

int main(int argc, char **argv) {
  bool want_tokens = false;
  bool want_dis = false;
  bool stress = false;
  const char *path = nullptr;
  for (int i = 1; i < argc; i++) {
    if (argv[i][0] != '-') path = argv[i];
    else if (strcmp(argv[i], "--tokens") == 0) want_tokens = true;
    else if (strcmp(argv[i], "--dis") == 0) want_dis = true;
    else if (strcmp(argv[i], "--gc-stress") == 0) stress = true;
  }
  FILE *f = path != nullptr ? fopen(path, "rb") : stdin;
  if (f == nullptr) {
    fprintf(stderr, "Could not open %s\n", path);
    return 74;
  }
  size_t len;
  char *src = source_read(f, &len);
  if (f != stdin) fclose(f);

  int status = 0;
  if (want_tokens) {
    tokens(src);
  } else if (want_dis) {
    vm_init();
    ObjFunction *fn = compile(src);
    if (fn == nullptr) status = 65;
    else disassemble_chunk(&fn->chunk, "<script>");
    vm_free();
  } else {
    vm_init();
    vm.gc_stress = stress;
    InterpretResult result = interpret(src);
    vm_free();
    if (result == INTERPRET_COMPILE_ERROR) status = 65;
    if (result == INTERPRET_RUNTIME_ERROR) status = 70;
  }
  free(src);
  return status;
}
QL_EOF
  cat > "$X"/memory.c <<'QL_EOF'
#include "memory.h"

#include "object.h"
#include "vm.h"

void *reallocate(void *ptr, size_t old_size, size_t new_size) {
  vm.bytes_allocated += new_size - old_size;
  if (new_size > old_size) {
    if (vm.gc_stress) collect_garbage();
    if (vm.bytes_allocated > vm.next_gc) collect_garbage();
  }
  if (new_size == 0) {
    free(ptr);
    return nullptr;
  }
  void *p = realloc(ptr, new_size);
  if (p == nullptr) exit(1);
  return p;
}

void object_free(Obj *o) {
  switch (o->type) {
  case OBJ_STRING: {
    ObjString *s = (ObjString *)o;
    reallocate(o, sizeof(ObjString) + s->length + 1, 0);
    break;
  }
  case OBJ_FUNCTION: {
    ObjFunction *f = (ObjFunction *)o;
    chunk_free(&f->chunk);
    FREE(ObjFunction, o);
    break;
  }
  case OBJ_NATIVE: FREE(ObjNative, o); break;
  case OBJ_CLOSURE: {
    ObjClosure *c = (ObjClosure *)o;
    FREE_ARRAY(ObjUpvalue *, c->upvalues, c->upvalue_count);
    FREE(ObjClosure, o);
    break;
  }
  case OBJ_UPVALUE: FREE(ObjUpvalue, o); break;
  }
}

void objects_free(void) {
  Obj *o = vm.objects;
  while (o != nullptr) {
    Obj *next = o->next;
    object_free(o);
    o = next;
  }
  vm.objects = nullptr;
  free(vm.gray_stack);
}
QL_EOF
  cat > "$X"/memory.h <<'QL_EOF'
#ifndef QL_MEMORY_H
#define QL_MEMORY_H

#include "common.h"
#include "value.h"

#define ALLOCATE(type, count) (type *)reallocate(nullptr, 0, sizeof(type) * (count))
#define FREE(type, ptr) reallocate(ptr, sizeof(type), 0)
#define GROW_CAPACITY(cap) ((cap) < 8 ? 8 : (cap) * 2)
#define GROW_ARRAY(type, ptr, old, count) \
  (type *)reallocate(ptr, sizeof(type) * (old), sizeof(type) * (count))
#define FREE_ARRAY(type, ptr, old) reallocate(ptr, sizeof(type) * (old), 0)

void *reallocate(void *ptr, size_t old_size, size_t new_size);
void object_free(Obj *o);
void objects_free(void);
void collect_garbage(void);
void gc_mark_object(Obj *o);
void gc_mark_value(Value v);

#endif
QL_EOF
  cat > "$X"/object.c <<'QL_EOF'
#include "object.h"

#include "memory.h"
#include "table.h"
#include "vm.h"

Obj *allocate_object(size_t size, ObjType type) {
  Obj *o = (Obj *)reallocate(nullptr, 0, size);
  o->type = type;
  o->is_marked = false;
  o->next = vm.objects;
  vm.objects = o;
  return o;
}

/* FNV-1a */
uint32_t hash_string(const char *chars, int length) {
  uint32_t hash = 2166136261u;
  for (int i = 0; i < length; i++) {
    hash ^= (uint8_t)chars[i];
    hash *= 16777619;
  }
  return hash;
}

static ObjString *make_string(const char *chars, int length, uint32_t hash) {
  ObjString *s = (ObjString *)allocate_object(sizeof(ObjString) + length + 1, OBJ_STRING);
  s->length = length;
  s->hash = hash;
  memcpy(s->chars, chars, length);
  s->chars[length] = '\0';
  return s;
}

ObjString *string_copy(const char *chars, int length) {
  uint32_t hash = hash_string(chars, length);
  ObjString *interned = table_find_string(&vm.strings, chars, length, hash);
  if (interned != nullptr) return interned;
  ObjString *s = make_string(chars, length, hash);
  push(OBJ_VAL(s)); /* reachable while the table may grow */
  table_set(&vm.strings, s, NIL_VAL);
  pop();
  return s;
}

ObjString *string_concat(ObjString *a, ObjString *b) {
  int length = a->length + b->length;
  /* build the bytes aside first: the result may be a string that already exists */
  char *buf = malloc(length + 1);
  if (buf == nullptr) exit(1);
  memcpy(buf, a->chars, a->length);
  memcpy(buf + a->length, b->chars, b->length);
  ObjString *s = string_copy(buf, length);
  free(buf);
  return s;
}
QL_EOF
  cat > "$X"/object.h <<'QL_EOF'
#ifndef QL_OBJECT_H
#define QL_OBJECT_H

#include "chunk.h"
#include "common.h"
#include "value.h"

typedef enum {
  OBJ_STRING,
  OBJ_FUNCTION,
  OBJ_NATIVE,
  OBJ_CLOSURE,
  OBJ_UPVALUE,
} ObjType;

/* Every heap object starts with this header, so any object pointer can be read as an Obj*. */
struct Obj {
  ObjType type;
  bool is_marked;
  Obj *next; /* the VM's list of every object */
};

typedef struct ObjString {
  Obj obj;
  int length;
  uint32_t hash;
  char chars[]; /* flexible array member: the bytes live in the same allocation */
} ObjString;

typedef struct {
  Obj obj;
  int arity;
  int upvalue_count;
  Chunk chunk;
  ObjString *name;
} ObjFunction;

typedef bool (*NativeFn)(int argc, Value *args, Value *result);

typedef struct {
  Obj obj;
  NativeFn fn;
} ObjNative;

typedef struct ObjUpvalue {
  Obj obj;
  Value *location; /* the live stack slot, or &closed after the variable leaves the stack */
  Value closed;
  struct ObjUpvalue *next;
} ObjUpvalue;

typedef struct {
  Obj obj;
  ObjFunction *function;
  ObjUpvalue **upvalues;
  int upvalue_count;
} ObjClosure;

#define OBJ_TYPE(v) (AS_OBJ(v)->type)
#define IS_STRING(v) (IS_OBJ(v) && OBJ_TYPE(v) == OBJ_STRING)
#define AS_STRING(v) ((ObjString *)AS_OBJ(v))
#define AS_CSTRING(v) (((ObjString *)AS_OBJ(v))->chars)
#define IS_FUNCTION(v) (IS_OBJ(v) && OBJ_TYPE(v) == OBJ_FUNCTION)
#define AS_FUNCTION(v) ((ObjFunction *)AS_OBJ(v))
#define IS_NATIVE(v) (IS_OBJ(v) && OBJ_TYPE(v) == OBJ_NATIVE)
#define AS_NATIVE(v) (((ObjNative *)AS_OBJ(v))->fn)
#define IS_CLOSURE(v) (IS_OBJ(v) && OBJ_TYPE(v) == OBJ_CLOSURE)
#define AS_CLOSURE(v) ((ObjClosure *)AS_OBJ(v))

Obj *allocate_object(size_t size, ObjType type);
#define ALLOCATE_OBJ(type, object_type) (type *)allocate_object(sizeof(type), object_type)

uint32_t hash_string(const char *chars, int length);
ObjString *string_copy(const char *chars, int length);
ObjString *string_concat(ObjString *a, ObjString *b);

ObjFunction *function_new(void);
ObjNative *native_new(NativeFn fn);
ObjUpvalue *upvalue_new(Value *slot);
ObjClosure *closure_new(ObjFunction *function);

#endif
QL_EOF
  cat > "$X"/run.c <<'QL_EOF'
#include <math.h>

#include "vm.h"

#include "dispatch.h"
#include "memory.h"
#include "object.h"

static Value peek(int distance) { return vm.stack_top[-1 - distance]; }

static void concatenate(void) {
  ObjString *b = AS_STRING(peek(0));
  ObjString *a = AS_STRING(peek(1));
  ObjString *result = string_concat(a, b);
  pop();
  pop();
  push(OBJ_VAL(result));
}

InterpretResult run(void) {
  CallFrame *frame = &vm.frames[vm.frame_count - 1];
#define CONSTANTS (frame->closure->function->chunk.constants.values)
#define IP (frame->ip)
#define SLOTS (frame->slots)
#define READ_BYTE() (*IP++)
#define READ_SHORT() (IP += 2, (uint16_t)((IP[-2] << 8) | IP[-1]))
#define READ_CONSTANT() (CONSTANTS[READ_BYTE()])
#define READ_STRING() AS_STRING(READ_CONSTANT())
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

  VM_BEGIN
  CASE(OP_CONSTANT) {
    push(READ_CONSTANT());
    NEXT;
  }
  CASE(OP_NIL) {
    push(NIL_VAL);
    NEXT;
  }
  CASE(OP_TRUE) {
    push(BOOL_VAL(true));
    NEXT;
  }
  CASE(OP_FALSE) {
    push(BOOL_VAL(false));
    NEXT;
  }
  CASE(OP_POP) {
    pop();
    NEXT;
  }
  CASE(OP_GET_LOCAL) {
    push(SLOTS[READ_BYTE()]);
    NEXT;
  }
  CASE(OP_SET_LOCAL) {
    SLOTS[READ_BYTE()] = peek(0);
    NEXT;
  }
  CASE(OP_GET_GLOBAL) {
    ObjString *name = READ_STRING();
    Value value;
    if (!table_get(&vm.globals, name, &value)) {
      runtime_error("Undefined variable '%s'.", name->chars);
      return INTERPRET_RUNTIME_ERROR;
    }
    push(value);
    NEXT;
  }
  CASE(OP_DEFINE_GLOBAL) {
    table_set(&vm.globals, READ_STRING(), peek(0));
    pop();
    NEXT;
  }
  CASE(OP_SET_GLOBAL) {
    ObjString *name = READ_STRING();
    if (table_set(&vm.globals, name, peek(0))) {
      table_delete(&vm.globals, name); /* it was not defined: undo the accidental insert */
      runtime_error("Undefined variable '%s'.", name->chars);
      return INTERPRET_RUNTIME_ERROR;
    }
    NEXT;
  }
  CASE(OP_GET_UPVALUE) {
    push(*frame->closure->upvalues[READ_BYTE()]->location);
    NEXT;
  }
  CASE(OP_SET_UPVALUE) {
    *frame->closure->upvalues[READ_BYTE()]->location = peek(0);
    NEXT;
  }
  CASE(OP_EQUAL) {
    Value b = pop();
    Value a = pop();
    push(BOOL_VAL(values_equal(a, b)));
    NEXT;
  }
  CASE(OP_GREATER) {
    BINARY_OP(BOOL_VAL, >);
    NEXT;
  }
  CASE(OP_LESS) {
    BINARY_OP(BOOL_VAL, <);
    NEXT;
  }
  CASE(OP_ADD) {
    if (IS_STRING(peek(0)) && IS_STRING(peek(1))) {
      concatenate();
    } else
    {
      BINARY_OP(NUMBER_VAL, +);
    }
    NEXT;
  }
  CASE(OP_SUBTRACT) {
    BINARY_OP(NUMBER_VAL, -);
    NEXT;
  }
  CASE(OP_MULTIPLY) {
    BINARY_OP(NUMBER_VAL, *);
    NEXT;
  }
  CASE(OP_DIVIDE) {
    BINARY_OP(NUMBER_VAL, /);
    NEXT;
  }
  CASE(OP_MODULO) {
#include "modulo.inc"
    NEXT;
  }
  CASE(OP_NOT) {
    push(BOOL_VAL(is_falsey(pop())));
    NEXT;
  }
  CASE(OP_NEGATE) {
    if (!IS_NUMBER(peek(0))) {
      runtime_error("Operand must be a number.");
      return INTERPRET_RUNTIME_ERROR;
    }
    push(NUMBER_VAL(-AS_NUMBER(pop())));
    NEXT;
  }
  CASE(OP_PRINT) {
    value_print(pop());
    printf("\n");
    NEXT;
  }
  CASE(OP_JUMP) {
    uint16_t offset = READ_SHORT();
    IP += offset;
    NEXT;
  }
  CASE(OP_JUMP_IF_FALSE) {
    uint16_t offset = READ_SHORT();
    if (is_falsey(peek(0))) IP += offset;
    NEXT;
  }
  CASE(OP_LOOP) {
    uint16_t offset = READ_SHORT();
    IP -= offset;
    NEXT;
  }
  CASE(OP_CALL) {
    int argc = READ_BYTE();
    if (!call_value(peek(argc), argc)) return INTERPRET_RUNTIME_ERROR;
    frame = &vm.frames[vm.frame_count - 1];
    NEXT;
  }
  CASE(OP_CLOSURE) {
    ObjFunction *function = AS_FUNCTION(READ_CONSTANT());
    ObjClosure *closure = closure_new(function);
    push(OBJ_VAL(closure));
    for (int i = 0; i < closure->upvalue_count; i++) {
      uint8_t is_local = READ_BYTE();
      uint8_t index = READ_BYTE();
      if (is_local) closure->upvalues[i] = capture_upvalue(frame->slots + index);
      else closure->upvalues[i] = frame->closure->upvalues[index];
    }
    NEXT;
  }
  CASE(OP_CLOSE_UPVALUE) {
    close_upvalues(vm.stack_top - 1);
    pop();
    NEXT;
  }
  CASE(OP_RETURN) {
    Value result = pop();
    close_upvalues(frame->slots);
    if (!frame_return(result)) return INTERPRET_OK;
    frame = &vm.frames[vm.frame_count - 1];
    NEXT;
  }
  VM_END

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
  cat > "$X"/scanner.c <<'QL_EOF'
#include "scanner.h"

#include <string.h>

void scanner_init(Scanner *s, const char *source) {
  s->start = source;
  s->current = source;
  s->line = 1;
}

static bool is_alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }
static bool is_digit(char c) { return c >= '0' && c <= '9'; }
static bool at_end(Scanner *s) { return *s->current == '\0'; }
static char advance(Scanner *s) { return *s->current++; }
static char peek(Scanner *s) { return *s->current; }
static char peek_next(Scanner *s) { return at_end(s) ? '\0' : s->current[1]; }

static bool match(Scanner *s, char expected) {
  if (at_end(s) || *s->current != expected) return false;
  s->current++;
  return true;
}

static Token make(Scanner *s, TokenType type) {
  return (Token){type, s->start, (int)(s->current - s->start), s->line};
}

static Token error_token(Scanner *s, const char *message) {
  return (Token){TOK_ERROR, message, (int)strlen(message), s->line};
}

static void skip_space(Scanner *s) {
  for (;;) {
    switch (peek(s)) {
    case ' ': case '\r': case '\t': advance(s); break;
    case '\n': s->line++; advance(s); break;
    case '/':
      if (peek_next(s) != '/') return;
      while (peek(s) != '\n' && !at_end(s)) advance(s);
      break;
    default: return;
    }
  }
}

static Token string(Scanner *s) {
  while (peek(s) != '"' && !at_end(s)) {
    if (peek(s) == '\n') s->line++;
    advance(s);
  }
  if (at_end(s)) return error_token(s, "Unterminated string.");
  advance(s); /* the closing quote */
  return make(s, TOK_STRING);
}

static Token number(Scanner *s) {
  while (is_digit(peek(s))) advance(s);
  if (peek(s) == '.' && is_digit(peek_next(s))) {
    advance(s);
    while (is_digit(peek(s))) advance(s);
  }
  return make(s, TOK_NUMBER);
}

static const struct { const char *word; TokenType type; } keywords[] = {
    {"and", TOK_AND},   {"else", TOK_ELSE},     {"false", TOK_FALSE}, {"fun", TOK_FUN},
    {"for", TOK_FOR},
    {"if", TOK_IF},     {"nil", TOK_NIL},       {"or", TOK_OR},       {"print", TOK_PRINT},
    {"return", TOK_RETURN}, {"true", TOK_TRUE}, {"var", TOK_VAR},     {"while", TOK_WHILE},
};

static Token identifier(Scanner *s) {
  while (is_alpha(peek(s)) || is_digit(peek(s))) advance(s);
  int len = (int)(s->current - s->start);
  for (size_t i = 0; i < sizeof keywords / sizeof keywords[0]; i++)
    if ((int)strlen(keywords[i].word) == len && memcmp(s->start, keywords[i].word, len) == 0)
      return make(s, keywords[i].type);
  return make(s, TOK_IDENTIFIER);
}

Token scanner_next(Scanner *s) {
  skip_space(s);
  s->start = s->current;
  if (at_end(s)) return make(s, TOK_EOF);
  char c = advance(s);
  if (is_alpha(c)) return identifier(s);
  if (is_digit(c)) return number(s);
  switch (c) {
  case '(': return make(s, TOK_LEFT_PAREN);
  case ')': return make(s, TOK_RIGHT_PAREN);
  case '{': return make(s, TOK_LEFT_BRACE);
  case '}': return make(s, TOK_RIGHT_BRACE);
  case ',': return make(s, TOK_COMMA);
  case '-': return make(s, TOK_MINUS);
  case '+': return make(s, TOK_PLUS);
  case ';': return make(s, TOK_SEMICOLON);
  case '/': return make(s, TOK_SLASH);
  case '*': return make(s, TOK_STAR);
  case '%': return make(s, TOK_PERCENT);
  case '!': return make(s, match(s, '=') ? TOK_BANG_EQUAL : TOK_BANG);
  case '=': return make(s, match(s, '=') ? TOK_EQUAL_EQUAL : TOK_EQUAL);
  case '<': return make(s, match(s, '=') ? TOK_LESS_EQUAL : TOK_LESS);
  case '>': return make(s, match(s, '=') ? TOK_GREATER_EQUAL : TOK_GREATER);
  case '"': return string(s);
  }
  return error_token(s, "Unexpected character.");
}
QL_EOF
  cat > "$X"/scanner.h <<'QL_EOF'
#ifndef QL_SCANNER_H
#define QL_SCANNER_H

#define TOKEN_LIST(X) \
  X(LEFT_PAREN) X(RIGHT_PAREN) X(LEFT_BRACE) X(RIGHT_BRACE) X(COMMA) X(MINUS) X(PLUS) \
  X(PERCENT) X(FOR) \
  X(SEMICOLON) X(SLASH) X(STAR) X(BANG) X(BANG_EQUAL) X(EQUAL) X(EQUAL_EQUAL) \
  X(GREATER) X(GREATER_EQUAL) X(LESS) X(LESS_EQUAL) X(IDENTIFIER) X(STRING) X(NUMBER) \
  X(AND) X(ELSE) X(FALSE) X(FUN) X(IF) X(NIL) X(OR) X(PRINT) X(RETURN) X(TRUE) X(VAR) \
  X(WHILE) X(ERROR) X(EOF)

typedef enum {
#define X(name) TOK_##name,
  TOKEN_LIST(X)
#undef X
} TokenType;

typedef struct {
  TokenType type;
  const char *start; /* points into the source; not NUL-terminated */
  int length;
  int line;
} Token;

typedef struct {
  const char *start;
  const char *current;
  int line;
} Scanner;

void scanner_init(Scanner *s, const char *source);
Token scanner_next(Scanner *s);

static inline const char *token_name(TokenType t) {
  static const char *const names[] = {
#define X(name) #name,
      TOKEN_LIST(X)
#undef X
  };
  return names[t];
}

#endif
QL_EOF
  cat > "$X"/source.c <<'QL_EOF'
#include "source.h"

char *source_read(FILE *f, size_t *len) {
  size_t cap = 256, n = 0;
  char *buf = malloc(cap);
  if (buf == nullptr) exit(1);
  size_t got;
  while ((got = fread(buf + n, 1, cap - n - 1, f)) > 0) {
    n += got;
    if (n + 1 >= cap) {
      cap *= 2;
      buf = realloc(buf, cap);
      if (buf == nullptr) exit(1);
    }
  }
  buf[n] = '\0';
  *len = n;
  return buf;
}

int source_lines(const char *src, size_t len) {
  int lines = 0;
  for (size_t i = 0; i < len; i++)
    if (src[i] == '\n') lines++;
  if (len > 0 && src[len - 1] != '\n') lines++;
  return lines;
}
QL_EOF
  cat > "$X"/source.h <<'QL_EOF'
#ifndef QL_SOURCE_H
#define QL_SOURCE_H

#include "common.h"

/* Read a whole stream into a malloc'd, NUL-terminated buffer; *len is the byte count. */
char *source_read(FILE *f, size_t *len);

/* Lines in the text: one per newline, plus one for a last line with no newline. */
int source_lines(const char *src, size_t len);

#endif
QL_EOF
  cat > "$X"/table.c <<'QL_EOF'
#include "table.h"

#include "memory.h"

#define TABLE_MAX_LOAD 0.75

void table_init(Table *t) {
  t->count = 0;
  t->capacity = 0;
  t->entries = nullptr;
}

void table_free(Table *t) {
  FREE_ARRAY(Entry, t->entries, t->capacity);
  table_init(t);
}

/* The slot for key: its own, or the first tombstone/empty slot on its probe path. */
static Entry *find_entry(Entry *entries, int capacity, ObjString *key) {
  uint32_t index = key->hash & (capacity - 1);
  Entry *tombstone = nullptr;
  for (;;) {
    Entry *e = &entries[index];
    if (e->key == nullptr) {
      if (IS_NIL(e->value)) return tombstone != nullptr ? tombstone : e;
      if (tombstone == nullptr) tombstone = e;
    } else if (e->key == key) {
      return e;
    }
    index = (index + 1) & (capacity - 1);
  }
}

static void adjust_capacity(Table *t, int capacity) {
  Entry *entries = ALLOCATE(Entry, capacity);
  for (int i = 0; i < capacity; i++) {
    entries[i].key = nullptr;
    entries[i].value = NIL_VAL;
  }
  t->count = 0;
  for (int i = 0; i < t->capacity; i++) {
    Entry *e = &t->entries[i];
    if (e->key == nullptr) continue;
    Entry *dest = find_entry(entries, capacity, e->key);
    dest->key = e->key;
    dest->value = e->value;
    t->count++;
  }
  FREE_ARRAY(Entry, t->entries, t->capacity);
  t->entries = entries;
  t->capacity = capacity;
}

bool table_get(Table *t, ObjString *key, Value *out) {
  if (t->count == 0) return false;
  Entry *e = find_entry(t->entries, t->capacity, key);
  if (e->key == nullptr) return false;
  *out = e->value;
  return true;
}

bool table_set(Table *t, ObjString *key, Value value) {
  if (t->count + 1 > t->capacity * TABLE_MAX_LOAD) adjust_capacity(t, GROW_CAPACITY(t->capacity));
  Entry *e = find_entry(t->entries, t->capacity, key);
  bool is_new = e->key == nullptr;
  if (is_new && IS_NIL(e->value)) t->count++; /* reusing a tombstone keeps the count */
  e->key = key;
  e->value = value;
  return is_new;
}

bool table_delete(Table *t, ObjString *key) {
  if (t->count == 0) return false;
  Entry *e = find_entry(t->entries, t->capacity, key);
  if (e->key == nullptr) return false;
  e->key = nullptr;
  e->value = BOOL_VAL(true); /* the tombstone */
  return true;
}

ObjString *table_find_string(Table *t, const char *chars, int length, uint32_t hash) {
  if (t->count == 0) return nullptr;
  uint32_t index = hash & (t->capacity - 1);
  for (;;) {
    Entry *e = &t->entries[index];
    if (e->key == nullptr) {
      if (IS_NIL(e->value)) return nullptr;
    } else if (e->key->length == length && e->key->hash == hash &&
               memcmp(e->key->chars, chars, length) == 0) {
      return e->key;
    }
    index = (index + 1) & (t->capacity - 1);
  }
}

void table_mark(Table *t) {
  for (int i = 0; i < t->capacity; i++) {
    gc_mark_object((Obj *)t->entries[i].key);
    gc_mark_value(t->entries[i].value);
  }
}

/* The string table holds its keys weakly: drop any string nothing else reached. */
void table_remove_white(Table *t) {
  for (int i = 0; i < t->capacity; i++) {
    Entry *e = &t->entries[i];
    if (e->key != nullptr && !e->key->obj.is_marked) table_delete(t, e->key);
  }
}
QL_EOF
  cat > "$X"/table.h <<'QL_EOF'
#ifndef QL_TABLE_H
#define QL_TABLE_H

#include "common.h"
#include "object.h"
#include "value.h"

typedef struct {
  ObjString *key; /* nullptr: empty, or a tombstone when value is true */
  Value value;
} Entry;

typedef struct {
  int count; /* live entries plus tombstones */
  int capacity;
  Entry *entries;
} Table;

void table_init(Table *t);
void table_free(Table *t);
bool table_get(Table *t, ObjString *key, Value *out);
bool table_set(Table *t, ObjString *key, Value value);
bool table_delete(Table *t, ObjString *key);
ObjString *table_find_string(Table *t, const char *chars, int length, uint32_t hash);
void table_mark(Table *t);
void table_remove_white(Table *t);

#endif
QL_EOF
  cat > "$X"/upvalue.c <<'QL_EOF'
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
  cat > "$X"/value.c <<'QL_EOF'
#include "value.h"

#include "memory.h"
#include "object.h"

void value_array_init(ValueArray *a) {
  a->count = 0;
  a->capacity = 0;
  a->values = nullptr;
}

void value_array_write(ValueArray *a, Value v) {
  if (a->capacity < a->count + 1) {
    int old = a->capacity;
    a->capacity = GROW_CAPACITY(old);
    a->values = GROW_ARRAY(Value, a->values, old, a->capacity);
  }
  a->values[a->count++] = v;
}

void value_array_free(ValueArray *a) {
  FREE_ARRAY(Value, a->values, a->capacity);
  value_array_init(a);
}

static void print_object(Value v) {
  switch (OBJ_TYPE(v)) {
  case OBJ_STRING: printf("%s", AS_CSTRING(v)); break;
  case OBJ_FUNCTION:
    if (AS_FUNCTION(v)->name == nullptr) printf("<script>");
    else printf("<fn %s>", AS_FUNCTION(v)->name->chars);
    break;
  case OBJ_NATIVE: printf("<native fn>"); break;
  case OBJ_CLOSURE:
    if (AS_CLOSURE(v)->function->name == nullptr) printf("<script>");
    else printf("<fn %s>", AS_CLOSURE(v)->function->name->chars);
    break;
  case OBJ_UPVALUE: printf("upvalue"); break;
  }
}

void value_print(Value v) {
  switch (v.type) {
  case VAL_BOOL: printf(AS_BOOL(v) ? "true" : "false"); break;
  case VAL_NIL: printf("nil"); break;
  case VAL_NUMBER: printf("%g", AS_NUMBER(v)); break;
  case VAL_OBJ: print_object(v); break;
  }
}

bool values_equal(Value a, Value b) {
  if (a.type != b.type) return false;
  switch (a.type) {
  case VAL_BOOL: return AS_BOOL(a) == AS_BOOL(b);
  case VAL_NIL: return true;
  case VAL_NUMBER: return AS_NUMBER(a) == AS_NUMBER(b);
  case VAL_OBJ: return AS_OBJ(a) == AS_OBJ(b);
  }
  return false;
}

bool is_falsey(Value v) { return IS_NIL(v) || (IS_BOOL(v) && !AS_BOOL(v)); }
QL_EOF
  cat > "$X"/value.h <<'QL_EOF'
#ifndef QL_VALUE_H
#define QL_VALUE_H

#include "common.h"

typedef struct Obj Obj;

typedef enum {
  VAL_BOOL,
  VAL_NIL,
  VAL_NUMBER,
  VAL_OBJ,
} ValueType;

typedef struct {
  ValueType type;
  union {
    bool boolean;
    double number;
    Obj *obj;
  } as;
} Value;

#define BOOL_VAL(b) ((Value){VAL_BOOL, {.boolean = (b)}})
#define NIL_VAL ((Value){VAL_NIL, {.number = 0}})
#define NUMBER_VAL(n) ((Value){VAL_NUMBER, {.number = (n)}})
#define OBJ_VAL(o) ((Value){VAL_OBJ, {.obj = (Obj *)(o)}})

#define AS_BOOL(v) ((v).as.boolean)
#define AS_NUMBER(v) ((v).as.number)
#define AS_OBJ(v) ((v).as.obj)

#define IS_BOOL(v) ((v).type == VAL_BOOL)
#define IS_NIL(v) ((v).type == VAL_NIL)
#define IS_NUMBER(v) ((v).type == VAL_NUMBER)
#define IS_OBJ(v) ((v).type == VAL_OBJ)

typedef struct {
  int count;
  int capacity;
  Value *values;
} ValueArray;

void value_array_init(ValueArray *a);
void value_array_write(ValueArray *a, Value v);
void value_array_free(ValueArray *a);

void value_print(Value v);
bool values_equal(Value a, Value b);
bool is_falsey(Value v);

#endif
QL_EOF
  cat > "$X"/vm.c <<'QL_EOF'
#include "vm.h"

#include <stdarg.h>
#include <time.h>

#include "compiler.h"
#include "memory.h"
#include "object.h"

VM vm;

static void reset_stack(void) {
  vm.stack_top = vm.stack;
  vm.frame_count = 0;
  vm.open_upvalues = nullptr;
}

void runtime_error(const char *fmt, ...) {
  va_list args;
  va_start(args, fmt);
  vfprintf(stderr, fmt, args);
  va_end(args);
  fputc('\n', stderr);
  for (int i = vm.frame_count - 1; i >= 0; i--) {
    CallFrame *frame = &vm.frames[i];
    ObjFunction *function = frame->closure->function;
    size_t instruction = frame->ip - function->chunk.code - 1;
    fprintf(stderr, "[line %d] in ", function->chunk.lines[instruction]);
    if (function->name == nullptr) fprintf(stderr, "script\n");
    else fprintf(stderr, "%s()\n", function->name->chars);
  }
  reset_stack();
}

void push(Value v) { *vm.stack_top++ = v; }

Value pop(void) { return *--vm.stack_top; }

static bool clock_native(int argc, Value *args, Value *result) {
  (void)argc;
  (void)args;
  *result = NUMBER_VAL((double)clock() / CLOCKS_PER_SEC);
  return true;
}

static bool heap_native(int argc, Value *args, Value *result) {
  (void)argc;
  (void)args;
  *result = NUMBER_VAL((double)vm.bytes_allocated);
  return true;
}

static bool collections_native(int argc, Value *args, Value *result) {
  (void)argc;
  (void)args;
  *result = NUMBER_VAL(vm.collections);
  return true;
}

void define_native(const char *name, NativeFn fn) {
  push(OBJ_VAL(string_copy(name, (int)strlen(name))));
  push(OBJ_VAL(native_new(fn)));
  table_set(&vm.globals, AS_STRING(vm.stack[0]), vm.stack[1]);
  pop();
  pop();
}

void vm_init(void) {
  reset_stack();
  vm.objects = nullptr;
  vm.bytes_allocated = 0;
  vm.next_gc = 1024 * 1024;
  vm.collections = 0;
  vm.gray_count = 0;
  vm.gray_capacity = 0;
  vm.gray_stack = nullptr;
  table_init(&vm.globals);
  table_init(&vm.strings);
  define_native("clock", clock_native);
  define_native("heap", heap_native);
  define_native("collections", collections_native);
  extra_init();
}

void vm_free(void) {
  table_free(&vm.globals);
  table_free(&vm.strings);
  objects_free();
}

InterpretResult interpret(const char *source) {
  ObjFunction *function = compile(source);
  if (function == nullptr) return INTERPRET_COMPILE_ERROR;
  push(OBJ_VAL(function));
  ObjClosure *closure = closure_new(function);
  pop();
  push(OBJ_VAL(closure));
  call_value(OBJ_VAL(closure), 0);
  return run();
}
QL_EOF
  cat > "$X"/vm.h <<'QL_EOF'
#ifndef QL_VM_H
#define QL_VM_H

#include "chunk.h"
#include "common.h"
#include "object.h"
#include "table.h"
#include "value.h"

#define FRAMES_MAX 64
#define STACK_MAX (FRAMES_MAX * 256)

typedef struct {
  ObjClosure *closure;
  uint8_t *ip;   /* where this call is up to */
  Value *slots;  /* the first stack slot this call owns */
} CallFrame;

typedef struct {
  CallFrame frames[FRAMES_MAX];
  int frame_count;
  Value stack[STACK_MAX];
  Value *stack_top;
  Table globals;
  Table strings;
  ObjUpvalue *open_upvalues;
  Obj *objects;
  size_t bytes_allocated;
  size_t next_gc;
  int collections;
  bool gc_stress;
  int gray_count;
  int gray_capacity;
  Obj **gray_stack;
} VM;

typedef enum { INTERPRET_OK, INTERPRET_COMPILE_ERROR, INTERPRET_RUNTIME_ERROR } InterpretResult;

extern VM vm;

void vm_init(void);
void vm_free(void);
InterpretResult interpret(const char *source);
InterpretResult run(void);
void push(Value v);
Value pop(void);
void runtime_error(const char *fmt, ...);
void define_native(const char *name, NativeFn fn);
void extra_init(void);

bool call_value(Value callee, int argc);
bool frame_return(Value result);
ObjUpvalue *capture_upvalue(Value *local);
void close_upvalues(Value *last);

#endif
QL_EOF
  cat > "$X"/extra.c <<'QL_EOF'
#include "vm.h"

/* extra_init runs at the end of vm_init: register natives here with define_native(name, fn). */
void extra_init(void) {}
QL_EOF
  cat > "$X"/modulo.inc <<'QL_EOF'
/* The body of OP_MODULO: pop the right operand, then the left, push the remainder. */
QL_EOF
  cat > "$X"/for_stmt.inc <<'QL_EOF'
/* for_statement: compile  for ( init ; condition ; increment ) body  using the helpers above
 * (begin_scope, emit_jump, patch_jump, emit_loop, var_declaration, expression_statement ...). */
static void for_statement(void) {
  error("'for' is not implemented yet.");
}
QL_EOF
  echo "-lm" > "$X/ldflags"
}

exam_prepare() {
  X=/home/learner/lab/project-vm/exam/$1
  [ -f "$X/main.c" ] || write_final_vm "$X"
}
