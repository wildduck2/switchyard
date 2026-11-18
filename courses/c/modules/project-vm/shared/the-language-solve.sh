# shared/the-language-solve.sh: the finished source.c for the 'the-language' lesson.
L=/home/learner/lab/project-vm/vm

solve_the_language() {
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
}
