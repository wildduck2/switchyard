# shared/the-language.sh: project-vm checkpoint for the 'the-language' lesson.
# prepare_the_language lays down the whole VM as this lesson starts: every earlier piece as a working
# reference, written unconditionally so a setup is also a reset and the module verifies in sequence.
# The one file this lesson asks for (source.c) is a stub, written only if absent so a returning
# learner keeps their work.
L=/home/learner/lab/project-vm/vm

prepare_the_language() {
  mkdir -p $L
  rm -f $L/chunk.c $L/chunk.h $L/compiler.c $L/compiler.h $L/debug.c $L/debug.h $L/dispatch.h $L/frame.c $L/gc.c $L/memory.c $L/memory.h $L/object.c $L/object.h $L/run.c $L/scanner.c $L/scanner.h $L/table.c $L/table.h $L/upvalue.c $L/value.c $L/value.h $L/vm.c $L/vm.h $L/prog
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

int main(int argc, char **argv) {
  const char *path = nullptr;
  for (int i = 1; i < argc; i++) {
    if (argv[i][0] != '-') path = argv[i];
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
  printf("bytes=%zu lines=%d\n", len, source_lines(src, len));
  free(src);
  return status;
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
  [ -f $L/source.c ] || cat > $L/source.c <<'QL_EOF'
#include "source.h"

/* TODO: read all of f into a growing malloc'd buffer, NUL-terminate it, set *len. */
char *source_read(FILE *f, size_t *len) {
  (void)f;
  *len = 0;
  char *buf = malloc(1);
  if (buf == nullptr) exit(1);
  buf[0] = '\0';
  return buf;
}

/* TODO: count the lines. */
int source_lines(const char *src, size_t len) {
  (void)src;
  (void)len;
  return 0;
}
QL_EOF
}
