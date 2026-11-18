# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_pktio: a packet-I/O library whose options struct needs a field added without breaking old callers
prepare_pktio() {
  d=/home/learner/lab/advanced-c-design/pktio
  put "$d/pktio.h" <<'H'
#ifndef PKTIO_H
#define PKTIO_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t size;      /* the caller sets this to sizeof(pktio_opts) */
    int      timeout_ms;
} pktio_opts;

int pktio_timeout(const pktio_opts *o);
int pktio_retries(const pktio_opts *o);

#endif
H
  put "$d/pktio.c" <<'C'
#include "pktio.h"

int pktio_timeout(const pktio_opts *o) {
    if (o->size >= offsetof(pktio_opts, timeout_ms) + sizeof o->timeout_ms && o->timeout_ms > 0)
        return o->timeout_ms;
    return 5000;
}

/* TODO: honor an options field `retries` */
int pktio_retries(const pktio_opts *o) {
    (void)o;
    return 3;
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "pktio.h"

int main(void) {
    pktio_opts o = { .size = (uint32_t)sizeof o, .timeout_ms = 250 };
    printf("timeout=%d retries=%d\n", pktio_timeout(&o), pktio_retries(&o));
    return 0;
}
C
}
