# shared/compiler-solve.sh: the finished compiler.c for the 'compiler' lesson.
L=/home/learner/lab/project-vm/vm

solve_compiler() {
  cat > $L/compiler.c <<'QL_EOF'
#include "compiler.h"

#include "memory.h"
#include "scanner.h"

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

static Parser parser;
static Scanner scanner;
static Chunk *compiling_chunk;
static Chunk *current_chunk(void) { return compiling_chunk; }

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

static void emit_return(void) {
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

static void end_compiler(void) { emit_return(); }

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
  default: return;
  }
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
    [TOK_LEFT_PAREN] = {grouping, nullptr, PREC_NONE},
    [TOK_MINUS] = {unary, binary, PREC_TERM},
    [TOK_PLUS] = {nullptr, binary, PREC_TERM},
    [TOK_SLASH] = {nullptr, binary, PREC_FACTOR},
    [TOK_STAR] = {nullptr, binary, PREC_FACTOR},
    [TOK_BANG] = {unary, nullptr, PREC_NONE},
    [TOK_BANG_EQUAL] = {nullptr, binary, PREC_EQUALITY},
    [TOK_EQUAL_EQUAL] = {nullptr, binary, PREC_EQUALITY},
    [TOK_GREATER] = {nullptr, binary, PREC_COMPARISON},
    [TOK_GREATER_EQUAL] = {nullptr, binary, PREC_COMPARISON},
    [TOK_LESS] = {nullptr, binary, PREC_COMPARISON},
    [TOK_LESS_EQUAL] = {nullptr, binary, PREC_COMPARISON},
    [TOK_NUMBER] = {number, nullptr, PREC_NONE},
    [TOK_FALSE] = {literal, nullptr, PREC_NONE},
    [TOK_NIL] = {literal, nullptr, PREC_NONE},
    [TOK_TRUE] = {literal, nullptr, PREC_NONE},
};

static ParseRule *get_rule(TokenType type) { return &rules[type]; }

static void expression(void) { parse_precedence(PREC_ASSIGNMENT); }

static void expression_statement(void) {
  expression();
  consume(TOK_SEMICOLON, "Expect ';' after expression.");
  emit_byte(OP_POP);
}

static void print_statement(void) {
  expression();
  consume(TOK_SEMICOLON, "Expect ';' after value.");
  emit_byte(OP_PRINT);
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
    case TOK_PRINT:
    case TOK_RETURN: return;
    default: break;
    }
    advance();
  }
}

static void declaration(void) {
    statement();
  if (parser.panic_mode) synchronize();
}

static void statement(void) {
  if (match(TOK_PRINT)) {
    print_statement();
  } else {
    expression_statement();
  }
}

bool compile(const char *source, Chunk *chunk) {
  scanner_init(&scanner, source);
  compiling_chunk = chunk;
  parser.had_error = false;
  parser.panic_mode = false;
  advance();
  while (!match(TOK_EOF)) declaration();
  end_compiler();
  return !parser.had_error;
}
QL_EOF
}
