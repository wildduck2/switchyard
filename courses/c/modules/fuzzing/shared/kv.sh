# the command-line parser the corpora, dictionaries and minimizing lessons fuzz
# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# mk_kv DIR: the parser, a file-reading main and a working harness, with the bug in
mk_kv() {
  put "$1/kv.h" <<'H'
#ifndef KV_H
#define KV_H

#include <stddef.h>
#include <stdint.h>

/* Run one command line: "SET <value>", "GET <key>" or "DEL <key>".
   Returns the number of bytes handled, or -1 for a bad line or a value starting with '!'. */
int kv_exec(const uint8_t *line, size_t size);

#endif
H
  put "$1/kv.c" <<'C'
#include "kv.h"

#include <string.h>

/* djb2 hashes of the verbs, so a lookup is one switch */
enum : uint32_t { VERB_SET = 193469745u, VERB_GET = 193456677u, VERB_DEL = 193453402u };

static uint32_t hash(const uint8_t *s, size_t n) {
    uint32_t h = 5381;
    for (size_t i = 0; i < n; i++) h = h * 33 + s[i];
    return h;
}

int kv_exec(const uint8_t *line, size_t size) {
    size_t sp = 0;
    while (sp < size && line[sp] != ' ') sp++;
    if (sp == size) return -1;
    const uint8_t *arg = line + sp + 1;
    size_t n = size - sp - 1;
    switch (hash(line, sp)) {
    case VERB_SET: {
        char slot[16];
        memcpy(slot, arg, n);
        return slot[0] == '!' ? -1 : (int)n;
    }
    case VERB_GET:
    case VERB_DEL:
        return (int)n;
    default:
        return -1;
    }
}
C
  put "$1/main.c" <<'C'
#include <stdio.h>

#include "kv.h"

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (f == nullptr) return 2;
    uint8_t buf[4096];
    size_t n = fread(buf, 1, sizeof buf, f);
    fclose(f);
    printf("handled %d\n", kv_exec(buf, n));
    return 0;
}
C
  put "$1/fuzz/fuzz.c" <<'C'
#include <stddef.h>
#include <stdint.h>

#include "../kv.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    kv_exec(data, size);
    return 0;
}
C
}

# mk_kv_crash DIR: a 106-byte crashing input, "SET " plus a long value
mk_kv_crash() {
  if [ -e "$1/crash.bin" ]; then return; fi
  mkdir -p "$1"
  printf 'SET ' > "$1/crash.bin"
  i=0
  while [ $i -lt 6 ]; do
    printf 'session-token-%02d;' "$i" >> "$1/crash.bin"
    i=$((i + 1))
  done
}
