# shared/compiler.sh: project-vm checkpoint for the 'compiler' lesson.
# prepare_compiler lays down the whole VM as this lesson starts: every earlier piece as a working
# reference, written unconditionally so a setup is also a reset and the module verifies in sequence.
# The one file this lesson asks for (compiler.c) is a stub, written only if absent so a returning
# learner keeps their work.
L=/home/learner/lab/project-vm/vm

prepare_compiler() {
  mkdir -p $L
  rm -f $L/dispatch.h $L/frame.c $L/gc.c $L/object.c $L/object.h $L/run.c $L/table.c $L/table.h $L/upvalue.c $L/vm.c $L/vm.h $L/prog
  cat > $L/chunk.c <<'QL_EOF'
#include "chunk.h"

#include "memory.h"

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
  value_array_write(&c->constants, v);
  return c->constants.count - 1;
}
QL_EOF
  cat > $L/chunk.h <<'QL_EOF'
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
  cat > $L/common.h <<'QL_EOF'
#ifndef QL_COMMON_H
#define QL_COMMON_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#endif
QL_EOF
  cat > $L/compiler.h <<'QL_EOF'
#ifndef QL_COMPILER_H
#define QL_COMPILER_H

#include "chunk.h"

/* Compile source into bytecode. Errors go to stderr and make it return failure. */
bool compile(const char *source, Chunk *chunk);

#endif
QL_EOF
  cat > $L/debug.c <<'QL_EOF'
#include "debug.h"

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
  default: printf("%s\n", name); return offset + 1;
  }
}
QL_EOF
  cat > $L/debug.h <<'QL_EOF'
#ifndef QL_DEBUG_H
#define QL_DEBUG_H

#include "chunk.h"

void disassemble_chunk(Chunk *c, const char *name);
int disassemble_instruction(Chunk *c, int offset);

#endif
QL_EOF
  cat > $L/main.c <<'QL_EOF'
#include <string.h>

#include "common.h"
#include "source.h"
#include "scanner.h"
#include "compiler.h"
#include "debug.h"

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
  const char *path = nullptr;
  for (int i = 1; i < argc; i++) {
    if (argv[i][0] != '-') path = argv[i];
    else if (strcmp(argv[i], "--tokens") == 0) want_tokens = true;
    else if (strcmp(argv[i], "--dis") == 0) want_dis = true;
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
    Chunk chunk;
    chunk_init(&chunk);
    if (!compile(src, &chunk)) status = 65;
    else disassemble_chunk(&chunk, "script");
    chunk_free(&chunk);
  } else {
    printf("bytes=%zu lines=%d\n", len, source_lines(src, len));
  }
  free(src);
  return status;
}
QL_EOF
  cat > $L/memory.c <<'QL_EOF'
#include "memory.h"

void *reallocate(void *ptr, size_t old_size, size_t new_size) {
  (void)old_size;
  if (new_size == 0) {
    free(ptr);
    return nullptr;
  }
  void *p = realloc(ptr, new_size);
  if (p == nullptr) exit(1);
  return p;
}
QL_EOF
  cat > $L/memory.h <<'QL_EOF'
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

#endif
QL_EOF
  cat > $L/scanner.c <<'QL_EOF'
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
  case '!': return make(s, match(s, '=') ? TOK_BANG_EQUAL : TOK_BANG);
  case '=': return make(s, match(s, '=') ? TOK_EQUAL_EQUAL : TOK_EQUAL);
  case '<': return make(s, match(s, '=') ? TOK_LESS_EQUAL : TOK_LESS);
  case '>': return make(s, match(s, '=') ? TOK_GREATER_EQUAL : TOK_GREATER);
  case '"': return string(s);
  }
  return error_token(s, "Unexpected character.");
}
QL_EOF
  cat > $L/scanner.h <<'QL_EOF'
#ifndef QL_SCANNER_H
#define QL_SCANNER_H

#define TOKEN_LIST(X) \
  X(LEFT_PAREN) X(RIGHT_PAREN) X(LEFT_BRACE) X(RIGHT_BRACE) X(COMMA) X(MINUS) X(PLUS) \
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
  cat > $L/source.c <<'QL_EOF'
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
  cat > $L/source.h <<'QL_EOF'
#ifndef QL_SOURCE_H
#define QL_SOURCE_H

#include "common.h"

/* Read a whole stream into a malloc'd, NUL-terminated buffer; *len is the byte count. */
char *source_read(FILE *f, size_t *len);

/* Lines in the text: one per newline, plus one for a last line with no newline. */
int source_lines(const char *src, size_t len);

#endif
QL_EOF
  cat > $L/value.c <<'QL_EOF'
#include "value.h"

#include "memory.h"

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

void value_print(Value v) {
  switch (v.type) {
  case VAL_BOOL: printf(AS_BOOL(v) ? "true" : "false"); break;
  case VAL_NIL: printf("nil"); break;
  case VAL_NUMBER: printf("%g", AS_NUMBER(v)); break;
  }
}

bool values_equal(Value a, Value b) {
  if (a.type != b.type) return false;
  switch (a.type) {
  case VAL_BOOL: return AS_BOOL(a) == AS_BOOL(b);
  case VAL_NIL: return true;
  case VAL_NUMBER: return AS_NUMBER(a) == AS_NUMBER(b);
  }
  return false;
}

bool is_falsey(Value v) { return IS_NIL(v) || (IS_BOOL(v) && !AS_BOOL(v)); }
QL_EOF
  cat > $L/value.h <<'QL_EOF'
#ifndef QL_VALUE_H
#define QL_VALUE_H

#include "common.h"

typedef enum {
  VAL_BOOL,
  VAL_NIL,
  VAL_NUMBER,
} ValueType;

typedef struct {
  ValueType type;
  union {
    bool boolean;
    double number;
  } as;
} Value;

#define BOOL_VAL(b) ((Value){VAL_BOOL, {.boolean = (b)}})
#define NIL_VAL ((Value){VAL_NIL, {.number = 0}})
#define NUMBER_VAL(n) ((Value){VAL_NUMBER, {.number = (n)}})

#define AS_BOOL(v) ((v).as.boolean)
#define AS_NUMBER(v) ((v).as.number)

#define IS_BOOL(v) ((v).type == VAL_BOOL)
#define IS_NIL(v) ((v).type == VAL_NIL)
#define IS_NUMBER(v) ((v).type == VAL_NUMBER)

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
  [ -f $L/compiler.c ] || cat > $L/compiler.c <<'QL_EOF'
#include "compiler.h"

#include "scanner.h"

/* TODO: a single-pass compiler. Read tokens with scanner_next, emit bytecode into chunk. */
bool compile(const char *source, Chunk *chunk) {
  (void)source;
  (void)chunk;
  return true;
}
QL_EOF
}
