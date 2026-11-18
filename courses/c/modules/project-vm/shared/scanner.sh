# shared/scanner.sh: project-vm checkpoint for the 'scanner' lesson.
# prepare_scanner lays down the whole VM as this lesson starts: every earlier piece as a working
# reference, written unconditionally so a setup is also a reset and the module verifies in sequence.
# The one file this lesson asks for (scanner.c) is a stub, written only if absent so a returning
# learner keeps their work.
L=/home/learner/lab/project-vm/vm

prepare_scanner() {
  mkdir -p $L
  rm -f $L/chunk.c $L/chunk.h $L/compiler.c $L/compiler.h $L/debug.c $L/debug.h $L/dispatch.h $L/frame.c $L/gc.c $L/memory.c $L/memory.h $L/object.c $L/object.h $L/run.c $L/table.c $L/table.h $L/upvalue.c $L/value.c $L/value.h $L/vm.c $L/vm.h $L/prog
  cat > $L/common.h <<'QL_EOF'
#ifndef QL_COMMON_H
#define QL_COMMON_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#endif
QL_EOF
  cat > $L/main.c <<'QL_EOF'
#include <string.h>

#include "common.h"
#include "source.h"
#include "scanner.h"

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
  const char *path = nullptr;
  for (int i = 1; i < argc; i++) {
    if (argv[i][0] != '-') path = argv[i];
    else if (strcmp(argv[i], "--tokens") == 0) want_tokens = true;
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
  if (want_tokens) tokens(src);
  else printf("bytes=%zu lines=%d\n", len, source_lines(src, len));
  free(src);
  return status;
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
  [ -f $L/scanner.c ] || cat > $L/scanner.c <<'QL_EOF'
#include "scanner.h"

void scanner_init(Scanner *s, const char *source) {
  s->start = source;
  s->current = source;
  s->line = 1;
}

/* TODO: skip whitespace and comments, then return the next token. */
Token scanner_next(Scanner *s) {
  return (Token){TOK_EOF, s->current, 0, s->line};
}
QL_EOF
}
