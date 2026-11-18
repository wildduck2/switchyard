# shared/scanner-solve.sh: the finished scanner.c for the 'scanner' lesson.
L=/home/learner/lab/project-vm/vm

solve_scanner() {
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
}
