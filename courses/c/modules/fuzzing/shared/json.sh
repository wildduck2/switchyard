# the JSON validator the last lesson fuzzes
# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# mk_json DIR: the validator, a file-reading main and a harness, with two bugs in
mk_json() {
  put "$1/json.h" <<'H'
#ifndef JSON_H
#define JSON_H

#include <stddef.h>

/* True when text[0..size) is one well-formed JSON value. The text need not end in a NUL. */
bool json_valid(const char *text, size_t size);

#endif
H
  put "$1/json.c" <<'C'
#include "json.h"

#include <ctype.h>
#include <string.h>

typedef struct {
    const char *p;
    const char *end;
    int depth;
    char kind[32];   /* the bracket opened at each nesting level */
} Parser;

static bool value(Parser *s);

static void skip_ws(Parser *s) {
    while (s->p < s->end && (*s->p == ' ' || *s->p == '\t' || *s->p == '\n' || *s->p == '\r')) s->p++;
}

static bool literal(Parser *s, const char *word) {
    size_t n = strlen(word);
    if ((size_t)(s->end - s->p) < n || memcmp(s->p, word, n) != 0) return false;
    s->p += n;
    return true;
}

static bool digits(Parser *s) {
    const char *start = s->p;
    while (s->p < s->end && isdigit((unsigned char)*s->p)) s->p++;
    return s->p > start;
}

static bool number(Parser *s) {
    if (s->p < s->end && *s->p == '-') s->p++;
    if (!digits(s)) return false;
    if (s->p < s->end && *s->p == '.') {
        s->p++;
        if (!digits(s)) return false;
    }
    if (s->p < s->end && (*s->p == 'e' || *s->p == 'E')) {
        s->p++;
        if (s->p < s->end && (*s->p == '+' || *s->p == '-')) s->p++;
        if (!digits(s)) return false;
    }
    return true;
}

static bool string(Parser *s) {
    s->p++;
    while (s->p < s->end && *s->p != '"') {
        if ((unsigned char)*s->p < 0x20) return false;
        if (*s->p == '\\') {
            s->p++;
            if (s->p >= s->end) return false;
            if (*s->p == 'u') {
                for (int i = 1; i <= 4; i++)
                    if (!isxdigit((unsigned char)s->p[i])) return false;
                s->p += 4;
            } else if (memchr("\"\\/bfnrt", *s->p, 8) == nullptr) {
                return false;
            }
        }
        s->p++;
    }
    if (s->p >= s->end) return false;
    s->p++;
    return true;
}

static bool container(Parser *s) {
    char open = *s->p++;
    char close = open == '[' ? ']' : '}';
    s->kind[s->depth++] = open;
    skip_ws(s);
    if (s->p < s->end && *s->p == close) {
        s->p++;
        s->depth--;
        return true;
    }
    for (;;) {
        if (open == '{') {
            skip_ws(s);
            if (s->p >= s->end || *s->p != '"' || !string(s)) return false;
            skip_ws(s);
            if (s->p >= s->end || *s->p != ':') return false;
            s->p++;
        }
        if (!value(s)) return false;
        skip_ws(s);
        if (s->p >= s->end) return false;
        if (*s->p == ',') {
            s->p++;
            continue;
        }
        if (*s->p == close && s->kind[s->depth - 1] == open) {
            s->p++;
            s->depth--;
            return true;
        }
        return false;
    }
}

static bool value(Parser *s) {
    skip_ws(s);
    if (s->p >= s->end) return false;
    switch (*s->p) {
    case '"': return string(s);
    case '[':
    case '{': return container(s);
    case 't': return literal(s, "true");
    case 'f': return literal(s, "false");
    case 'n': return literal(s, "null");
    default: return number(s);
    }
}

bool json_valid(const char *text, size_t size) {
    Parser s = { .p = text, .end = text + size, .depth = 0, .kind = {0} };
    if (!value(&s)) return false;
    skip_ws(&s);
    return s.p == s.end;
}
C
  put "$1/main.c" <<'C'
#include <stdio.h>

#include "json.h"

int main(int argc, char **argv) {
    FILE *f = argc > 1 ? fopen(argv[1], "rb") : stdin;
    if (f == nullptr) return 2;
    static char buf[1 << 16];
    size_t n = fread(buf, 1, sizeof buf, f);
    puts(json_valid(buf, n) ? "valid" : "invalid");
    return 0;
}
C
  put "$1/fuzz/fuzz.c" <<'C'
#include <stddef.h>
#include <stdint.h>

#include "../json.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    json_valid((const char *)data, size);
    return 0;
}
C
}
