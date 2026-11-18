# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_counter: a counter whose struct is public and must become opaque
prepare_counter() {
  d=/home/learner/lab/advanced-c-design/exam/counter
  put "$d/counter.h" <<'H'
#ifndef COUNTER_H
#define COUNTER_H

typedef struct counter {
    int hits;
    int misses;
} counter;

void counter_init(counter *c);
void counter_hit(counter *c);

#endif
H
  put "$d/counter.c" <<'C'
#include "counter.h"

void counter_init(counter *c) {
    c->hits = 0;
    c->misses = 0;
}

void counter_hit(counter *c) { c->hits++; }
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "counter.h"

int main(void) {
    counter *c = counter_new();
    counter_hit(c);
    counter_hit(c);
    counter_miss(c);
    printf("hits=%d misses=%d\n", counter_hits(c), counter_misses(c));
    counter_free(c);
    return 0;
}
C
}

# prepare_msg: a constructor that leaks on its error paths
prepare_msg() {
  d=/home/learner/lab/advanced-c-design/exam/msg
  put "$d/msg.h" <<'H'
#ifndef MSG_H
#define MSG_H

typedef enum { MSG_OK = 0, MSG_ERR_NOMEM, MSG_ERR_EMPTY, MSG_ERR_TOO_LONG } msg_err;

typedef struct {
    char *from;
    char *text;
} msg;

/* *out is the new message on success and null on any failure */
[[nodiscard]] msg_err msg_make(const char *from, const char *text, msg **out);
void msg_free(msg *m);

#endif
H
  put "$d/msg.c" <<'C'
#include "msg.h"

#include <stdlib.h>
#include <string.h>

msg_err msg_make(const char *from, const char *text, msg **out) {
    *out = nullptr;
    msg *m = calloc(1, sizeof *m);
    if (!m) return MSG_ERR_NOMEM;
    m->from = strdup(from);
    if (!m->from) return MSG_ERR_NOMEM;
    if (text[0] == '\0') return MSG_ERR_EMPTY;
    if (strlen(text) > 16) return MSG_ERR_TOO_LONG;
    m->text = strdup(text);
    if (!m->text) return MSG_ERR_NOMEM;
    *out = m;
    return MSG_OK;
}

void msg_free(msg *m) {
    if (!m) return;
    free(m->from);
    free(m->text);
    free(m);
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "msg.h"

int main(void) {
    msg *m;
    if (msg_make("ada", "hello", &m) != MSG_OK) return 1;
    printf("%s: %s\n", m->from, m->text);
    msg_free(m);
    return 0;
}
C
}

# prepare_absval: type-specific absolute values that need a generic front macro
prepare_absval() {
  d=/home/learner/lab/advanced-c-design/exam/absval
  put "$d/absval.h" <<'H'
#ifndef ABSVAL_H
#define ABSVAL_H

static inline int    abs_int(int x)       { return x < 0 ? -x : x; }
static inline long   abs_long(long x)     { return x < 0 ? -x : x; }
static inline double abs_double(double x) { return x < 0 ? -x : x; }

/* TODO: absval(x) picks abs_int, abs_long or abs_double from the type of x */

#endif
H
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "absval.h"

int main(void) {
    printf("%d %ld %.1f\n", absval(-3), absval(-40000000000L), absval(-2.5));
    return 0;
}
C
}
