# the length-prefixed record parser the first two lessons fuzz, one folder per task
# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# mk_rec DIR: the parser and a file-reading main, with the bug in
mk_rec() {
  put "$1/rec.h" <<'H'
#ifndef REC_H
#define REC_H

#include <stddef.h>
#include <stdint.h>

/* Parse one framed record: a length byte, then that many payload bytes.
   Returns the payload's byte sum, or -1 for an empty frame. */
int rec_parse(const uint8_t *data, size_t size);

#endif
H
  put "$1/rec.c" <<'C'
#include "rec.h"

#include <string.h>

int rec_parse(const uint8_t *data, size_t size) {
    if (size < 1) return -1;
    size_t n = data[0];
    char name[16];
    memcpy(name, data + 1, n);
    int sum = 0;
    for (size_t i = 0; i < n; i++) sum += (unsigned char)name[i];
    return sum;
}
C
  put "$1/main.c" <<'C'
#include <stdio.h>

#include "rec.h"

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (f == nullptr) return 2;
    uint8_t buf[4096];
    size_t n = fread(buf, 1, sizeof buf, f);
    fclose(f);
    printf("sum %d\n", rec_parse(buf, n));
    return 0;
}
C
}

# mk_rec_harness DIR: a working harness for the parser
mk_rec_harness() {
  put "$1/fuzz/fuzz.c" <<'C'
#include <stddef.h>
#include <stdint.h>

#include "../rec.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    rec_parse(data, size);
    return 0;
}
C
}

# mk_rec_stub DIR: an empty harness file for the learner to fill in
mk_rec_stub() {
  put "$1/fuzz/fuzz.c" <<'C'
/* TODO: define LLVMFuzzerTestOneInput so the fuzzer can drive rec_parse */
C
}
