---
id: fuzzing-the-projects
title: Fuzzing your parsers
summary: "Run the whole fuzzing loop on a JSON validator with two hidden bugs: harness, crash, minimize, fix, replay as a regression test, and a clean bounded run."
minutes: 25
objectives:
  - Fuzz a recursive-descent parser end to end and read the two different bug reports it produces
  - Explain why a sanitizer reports a bug only at the first byte it can see, and what padding hides
  - Fix each bug, keep its crash input as a regression test and finish with a clean bounded run
sources:
  - title: "libFuzzer: a library for coverage-guided fuzz testing"
    url: https://llvm.org/docs/LibFuzzer.html
  - title: "AddressSanitizer algorithm"
    url: https://github.com/google/sanitizers/wiki/AddressSanitizerAlgorithm
  - title: "RFC 8259: The JSON Data Interchange Format"
    url: https://www.rfc-editor.org/rfc/rfc8259
resources:
  - title: "Google OSS-Fuzz: ideal integration"
    url: https://google.github.io/oss-fuzz/advanced-topics/ideal-integration/
    kind: guide
    note: How real projects keep fuzz targets and crash corpora in their repositories.
---

You now have every part of the loop: a harness, a fuzzer, a corpus and a dictionary,
a minimizer, and the habit of reading a sanitizer report. A parser is where the loop
pays best. It takes bytes from a stranger, it has branches for every kind of malformed
input, and its bugs are usually the memory kind that ASan names exactly. This lesson runs
the whole loop once on a JSON validator, from a harness to a clean run. When you write
your own lexers and parsers later, this is the sequence to run on them.

## The target

`json_valid(text, size)` answers one question. Is this byte range one well-formed JSON
value? It is a recursive-descent parser, one function per kind of value, calling each
other. It does not build a tree, it only checks. The text does not need a trailing NUL,
which matters, because that is how a fuzzer hands you bytes. The task at the end of this
lesson sets the project up in `~/lab/fuzzing/json`, with `json.c`, a file-reading `main.c`
and the harness in `fuzz/fuzz.c`, and these captures ran there on an Arm host.

```console
$ printf '{"a":[1,2.5e3,"x\\n"],"ok":true}' > good.json
$ printf '[1,2' > bad.json
$ cy-run . good.json
valid
$ cy-run . bad.json
invalid
```

Two details of the code matter for what follows. Nesting is tracked in a small parser
state that records which bracket was opened at each level, for checking that closers
match. Here is the struct and the start of `container`, with `...` standing for the rest
of the function:

```c
typedef struct {
    const char *p;
    const char *end;
    int depth;
    char kind[32];   /* the bracket opened at each nesting level */
} Parser;

static bool container(Parser *s) {
    char open = *s->p++;
    char close = open == '[' ? ']' : '}';
    s->kind[s->depth++] = open;
    ...
```

And a string may contain a `\uXXXX` escape, a backslash, `u` and four hex digits. In
`string`:

```c
            if (*s->p == 'u') {
                for (int i = 1; i <= 4; i++)
                    if (!isxdigit((unsigned char)s->p[i])) return false;
                s->p += 4;
            }
```

You may already see both bugs. The point of the exercise is to find them the other way.

## Step 1: the harness

The harness in `fuzz/fuzz.c` is as small as the first lesson's, with one cast, since the
parser wants `const char *`:

```c
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    json_valid((const char *)data, size);
    return 0;
}
```

Build with the same flags and run two million inputs:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o json_fuzz
$ ./json_fuzz -seed=1 -runs=2000000 2>&1 | grep -E 'ERROR|WRITE|overflows|Test unit'
==172850==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffa68e48d8 at pc 0xaaaadc9b6c2c bp 0xffffc40f9450 sp 0xffffc40f9448
WRITE of size 1 at 0xfbffa68e48d8 thread T0
    [32, 88) 's' (line 118) <== Memory access at offset 88 overflows this variable
artifact_prefix='./'; Test unit written to ./crash-975499ce1b448ae3c9f3335ff351bdd3eb30f9fa
```

A one-byte write past the end of `s`, the `Parser` variable in `json_valid`. ASan prints
the variable's layout. `s` occupies offsets 32 to 88 of the frame, and the write was at
offset 88.
That is `kind`, and the write is `kind[depth]` with a depth that has gone past the array.
The input nests brackets deeper than 32 levels, and nothing stops it.

## Step 2: minimize

Keep the crash input and shrink it, as in the minimizing lesson:

```console
$ mv crash-* depth.crash
$ ./json_fuzz -minimize_crash=1 -runs=5000 -exact_artifact_path=depth.min depth.crash 2>&1 | grep -E 'minimizing crash input|failed to minimize'
CRASH_MIN: minimizing crash input: 'depth.crash' (37 bytes)
CRASH_MIN: failed to minimize beyond depth.min (37 bytes), exiting
$ od -An -c depth.min
   [   [   [   [   [   [   [   [   [   [   [   [   [   [   [   [
*
   [   [   [   [   [
```

On this host the fuzzer's own crash was already minimal, and on x86-64 the same run saved
39 bytes that shrank to the same 37. `od` prints a `*` for lines that repeat the one
above. Thirty-seven opening brackets and nothing else. But the array holds 32. Why not
33? Check the boundary:

```console
$ head -c 36 depth.min > d36.bin
$ ./json_fuzz d36.bin >/dev/null 2>&1; echo "36 brackets: exit $?"
36 brackets: exit 0
$ ./json_fuzz depth.min >/dev/null 2>&1; echo "37 brackets: exit $?"
37 brackets: exit 1
```

Thirty-three through thirty-six brackets write past `kind` and nothing reports it. The
reason is layout. The `Parser` struct is 56 bytes, and `kind` starts at byte 20. A small
program, `sz.c`, prints both. Put it in a folder of its own, such as `~/sz`, because
`cy-run` builds every `.c` file in the project folder and a second `main` would break it:

```c
#include <stdio.h>
#include <stddef.h>
typedef struct { const char *p; const char *end; int depth; char kind[32]; } Parser;
int main(void) { printf("sizeof %zu, kind at %zu\n", sizeof(Parser), offsetof(Parser, kind)); }
```

```console
$ gcc -std=c23 sz.c -o sz && ./sz
sizeof 56, kind at 20
```

`kind` ends at byte 52, and the compiler pads the struct to 56 so its 8-byte pointers
stay aligned. The writes to `kind[32]` through `kind[35]` land in those four padding
bytes, which belong to the struct and have no red zone around them. ASan only sees the
first byte outside the variable, `kind[36]`. This is the bug class the first lesson
warned about in a smaller form: a sanitizer reports what its shadow memory can express,
and an overflow that stays inside the object's padding is undetected. The bug starts at
depth 32, and the fuzzer's evidence starts at depth 36. Fix the code, not the evidence.

## Step 3: fix and replay

Refuse to nest deeper than the array, in `container`:

```c
    if (s->depth >= (int)sizeof s->kind) return false;
    s->kind[s->depth++] = open;
```

A document nested more than 32 deep is now reported invalid, which RFC 8259 allows, since
a parser may set a limit on nesting. Rebuild and replay the minimized crash, then fuzz
again with the same seed:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o json_fuzz
$ ./json_fuzz depth.min >/dev/null 2>&1; echo "replay depth.min: exit $?"
replay depth.min: exit 0
$ ./json_fuzz -seed=1 -runs=2000000 2>&1 | grep -E 'ERROR|READ|^    #[0-3] .*json.c|located|Test unit'
==173368==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1fb27ea634 at pc 0xaaaae81f6684 bp 0xffffe0bb8200 sp 0xffffe0bb81f8
READ of size 1 at 0xfc1fb27ea634 thread T0
    #0 0xaaaae81f6680 in string /home/learner/lab/fuzzing/json/json.c:56:26
    #1 0xaaaae81f5b38 in value /home/learner/lab/fuzzing/json/json.c:108:22
    #2 0xaaaae81f57e0 in json_valid /home/learner/lab/fuzzing/json/json.c:120:10
0xfc1fb27ea634 is located 0 bytes after 4-byte region [0xfc1fb27ea630,0xfc1fb27ea634)
allocated by thread T0 here:
artifact_prefix='./'; Test unit written to ./crash-49fbdef7749d27f44cd88b5cb57669183f0b5ac2
```

The first bug no longer fires, so the fuzzer moved on to the second, a heap read one byte
past a 4-byte input, in `string`, line 56. This is the other kind of overflow, and it
only shows up because libFuzzer gives the target a heap block of exactly `size` bytes.
The input, four bytes, kept under a name of its own for the replay later:

```console
$ od -An -c crash-*
   "   \   u   f
$ mv crash-* escape.crash
```

A quote, then a backslash, `u` and one hex digit at the very end. The code saw `\u` and
checked the four digits after it without first checking that four bytes were left. The
test `s->p[i]` for `i` up to 4 read beyond the end of the input. On x86-64 the same run
found a 5-byte input instead, `"\"\u`, with the same flaw. Make sure the bytes exist
before reading them:

```c
            if (*s->p == 'u') {
                if (s->end - s->p < 5) return false;
                for (int i = 1; i <= 4; i++)
```

`s->p` points at the `u`, and the digits need `u` plus four more bytes, five in all.

## Step 4: replay both, then run clean

Rebuild, and both crash files now run clean, and a bounded run finds nothing:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o json_fuzz
$ ./json_fuzz depth.min >/dev/null 2>&1; echo "replay depth.min: exit $?"
replay depth.min: exit 0
$ ./json_fuzz escape.crash >/dev/null 2>&1; echo "replay escape.crash: exit $?"
replay escape.crash: exit 0
$ ./json_fuzz -seed=1 -runs=2000000 2>&1 | grep -E '^(#.*DONE|Done)'
#2000000	DONE   cov: 81 ft: 407 corp: 196/26Kb lim: 4096 exec/s: 500000 rss: 483Mb
Done 2000000 runs in 4 second(s)
```

Two million inputs in four seconds. Add `undefined` to the sanitizer list to also catch
signed overflow and misaligned access in the same run. The build is slower, but the
parser passes:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address,undefined fuzz/fuzz.c json.c -o json_fuzz_ub
$ ./json_fuzz_ub -seed=1 -runs=2000000 2>&1 | grep -E '^(#.*DONE|Done)|runtime error'
#2000000	DONE   cov: 270 ft: 1681 corp: 207/18Kb lim: 4096 exec/s: 166666 rss: 479Mb
Done 2000000 runs in 12 second(s)
```

There is no `runtime error` line, so UBSan found nothing. The higher `cov` is not a better
result, since the UBSan build has more instrumentation points to count. Keep `depth.min` and
`escape.crash` in the repository, in a `tests/crashes/` folder, and replay them with
`./json_fuzz tests/crashes/*` in the ordinary test run. That is the regression
test, and it fails before each fix and passes after.

## Making it a habit

- Fuzz anything that takes bytes you did not write, lexers, parsers, decoders,
  deserializers, command-line option parsers.
- Bound every run, with `-runs=N` and `-seed=S` for a test that must be repeatable and
  `-max_total_time=T` for a longer soak. Never an unbounded fuzzer in a script.
- Keep the corpus and the crash files in the repository, with a dictionary beside them
  if the format has keywords.
- Fuzz for more than crashes. A harness can also check a property, such as "parsing
  what you printed gives the same value", and call `abort()` when it breaks. Memory bugs
  are the cheap catch; wrong answers are the next level.

```quiz
id: depth-33-36
question: The nesting bug starts at depth 32, but the fuzzer's minimized crash has 37 brackets. Why not 33?
options:
  - text: The writes to `kind[32]` through `kind[35]` land in padding inside the struct, which has no red zone, so ASan first reports the write at `kind[36]`.
    correct: true
    why: kind ends at byte 52 of a 56-byte struct. The padding is part of the object, so ASan sees nothing until the write leaves it.
  - text: The minimizer is not allowed to produce fewer than 37 bytes.
    why: It stops when it can shrink no further and the crash survives. 36 brackets does not crash.
  - text: The parser needs five closing brackets as well.
    why: The input has no closers. Opening 37 brackets is enough to write out of bounds.
  - text: ASan is off for the first 36 writes to warm up.
    why: ASan checks every access from the start. The bytes in question are inside the object.
explain: A sanitizer can only flag memory it has marked as off limits. Padding inside a struct is not marked, so an overflow into it goes unseen until it crosses into the red zone.
```

```quiz
id: json-trace
question: "With the fixes in place, what does `json_valid` return for the 5 bytes `\"\\u12` (a quote, a backslash, `u`, `1`, `2`)?"
options:
  - text: false. Only 3 bytes follow the backslash, and `\u` needs `u` plus four hex digits.
    correct: true
    why: After the backslash, the pointer is at `u` with only 3 bytes left, fewer than the 5 the check demands, so the function returns false before reading further.
  - text: true, since `1` and `2` are valid hex digits.
    why: Two digits are not enough. An escape needs four, and the string has no closing quote either.
  - text: Undefined behaviour, because the loop reads `s->p[3]` and `s->p[4]`.
    why: That was the original bug. The new check returns before the loop runs.
  - text: true, because strings may end without a closing quote.
    why: A string needs a closing quote in JSON, and this one has neither the quote nor four digits.
explain: The added check `s->end - s->p < 5` rejects the escape when fewer than five bytes remain, so the loop never reads past the end.
```

```quiz
id: runs-seed
question: A CI job runs `./json_fuzz -seed=1 -runs=2000000` and expects exit 0. Why use `-runs` and `-seed` instead of `-max_total_time=30`?
options:
  - text: They make the work and the random choices fixed, so the result does not depend on how fast the machine is.
    correct: true
    why: A time limit gives a fast machine more inputs than a slow one, so the same job can pass on one and fail on the other.
  - text: -max_total_time is not supported by libFuzzer.
    why: It is supported and is the right choice for a soak run. It is just not repeatable.
  - text: -seed makes the fuzzer find more bugs.
    why: It fixes the random choices. It does not make them better.
  - text: -runs disables AddressSanitizer so the run is faster.
    why: -runs only stops after N executions. The sanitizer stays on.
explain: A time limit measures the machine as much as the code. A run count with a seed does the same work every time, which is what a test needs.
```

## Fuzz and fix the validator

```task
id: fix-json
title: Fuzz the JSON validator clean
goal: |
  In `~/lab/fuzzing/json` the validator (`json.c`), a file-reading `main.c` and a harness
  (`fuzz/fuzz.c`) are written, and `json_valid` has two memory bugs. Find them with
  the fuzzer and fix both in `json.c`:

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o json_fuzz
  ./json_fuzz -seed=1 -runs=2000000
  ```

  After the fixes the validator must still accept good JSON and reject bad JSON. A document nested
  deeper than the parser can track is rejected, not crashed on. Run the fuzzer until it is clean.
hints:
  - "The first report is a stack overflow in `container` at the `kind[...]` write. The array holds 32 entries, so refuse to open a 33rd level: `if (s->depth >= (int)sizeof s->kind) return false;` before the write."
  - "The second is a heap read in `string`, in the `\\u` branch. Before looping over the four digits, check that `s->end - s->p` is at least 5 (the `u` and four digits)."
  - "Re-run the fuzzer after each fix. The second bug stays hidden until the first is fixed."
folder: /home/learner/lab/fuzzing/json
setup: |
  @include shared/json.sh
  mk_json /home/learner/lab/fuzzing/json
checks:
  - name: the fuzzer runs clean on two seeds
    run: |
      cd /home/learner/lab/fuzzing/json || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o /tmp/json-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/json-check -seed=1 -runs=1000000 -artifact_prefix=/tmp/json-check- >/dev/null 2>&1 || { echo crash; exit 1; }
      /tmp/json-check -seed=2 -runs=1000000 -artifact_prefix=/tmp/json-check- >/dev/null 2>&1 || { echo crash; exit 1; }
      echo clean
    expect: clean
    timeout: 28
  - name: good JSON is accepted, bad JSON and too-deep nesting are handled without a crash
    run: |
      cy-test /home/learner/lab/fuzzing/json <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "json.h"
      static bool valid(const char *s) {
          size_t n = strlen(s);
          char *b = malloc(n ? n : 1);
          memcpy(b, s, n);
          bool r = json_valid(b, n);
          free(b);
          return r;
      }
      CY_TEST(accepts) {
          CY_ASSERT(valid("{\"a\":[1,2.5e3,\"x\\n\"],\"ok\":true}"));
          CY_ASSERT(valid("\"\\u00e9\""));
          CY_ASSERT(valid("[[[[]]]]"));
      }
      CY_TEST(rejects) {
          CY_ASSERT(!valid("[1,"));
          CY_ASSERT(!valid("\"\\u12"));
          CY_ASSERT(!valid("\"\\u"));
          CY_ASSERT(!valid("\"\\u00e"));
      }
      CY_TEST(deep) {
          char *b = malloc(100);
          memset(b, '[', 100);
          (void)json_valid(b, 100);
          free(b);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/fuzzing/json
  cat > json.c <<'C'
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
                  if (s->end - s->p < 5) return false;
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
      if (s->depth >= (int)sizeof s->kind) return false;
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
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c json.c -o json_fuzz
  ./json_fuzz -seed=1 -runs=2000000 2>&1 | grep -E '^(#.*DONE|Done)'
```

````mistakes
Two mistakes that make a fuzz result mean less than it looks.

Stopping at the first fix. The second bug was invisible while the first was alive:

```console
$ ./json_fuzz -seed=1 -runs=2000000 2>&1 | grep -E 'ERROR|WRITE'
==172850==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffa68e48d8 at pc 0xaaaadc9b6c2c bp 0xffffc40f9450 sp 0xffffc40f9448
WRITE of size 1 at 0xfbffa68e48d8 thread T0
```

A fuzzer stops at the first crash. After every fix, run it again. The run that comes back
clean, for a fixed seed and run count, is the one that tells you something.

Trusting the depth the fuzzer found. The minimized crash was 37 brackets, and a fix that
guarded `depth >= 37` would silence this input and leave 32 through 36 writing into the
padding. The report says where the sanitizer saw the first violation, not where the bug
begins. Fix the cause in the code: the array holds 32, so the guard is 32.
````
