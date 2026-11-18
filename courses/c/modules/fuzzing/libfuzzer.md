---
id: libfuzzer
title: libFuzzer
summary: "Write a fuzz target for a parser, build it with Clang's libFuzzer and AddressSanitizer, read the crash it finds, fix the bug and run it clean."
minutes: 22
objectives:
  - Write a fuzz target, LLVMFuzzerTestOneInput, that drives a parser with arbitrary bytes
  - Build it with -fsanitize=fuzzer,address and read the report and crash file the fuzzer leaves
  - Fix the bug and confirm the target runs clean for a bounded time
sources:
  - title: "libFuzzer: a library for coverage-guided fuzz testing"
    url: https://llvm.org/docs/LibFuzzer.html
  - title: "AddressSanitizer"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
  - title: "Clang: SanitizerCoverage"
    url: https://clang.llvm.org/docs/SanitizerCoverage.html
resources:
  - title: "Google fuzzing tutorial: structure-aware fuzzing"
    url: https://github.com/google/fuzzing/blob/master/docs/structure-aware-fuzzing.md
    kind: guide
    note: Where the next lessons are heading, from the people who built libFuzzer.
---

You have written parsers by now: a function that takes bytes from somewhere you do not
control and decides what they mean. Every one of them makes assumptions about its input,
and every assumption is a place for a bug. You can write tests for the inputs you think
of. **Fuzzing** is the other half: a program generates inputs you did not think of, by the
million, and watches for the program to crash. With the sanitizers from the earlier
modules switched on, "crash" includes an out-of-bounds read that would otherwise pass
silently. This lesson uses **libFuzzer**, the fuzzing engine built into Clang.

## How a fuzzer finds a bug

A fuzzer that only fed in random bytes would waste almost all its time on input the
parser rejects in the first line. libFuzzer is **coverage-guided**: the compiler
instruments every branch of your code with a counter, and the engine watches which
counters each input moves.

```text
  corpus (inputs worth keeping)
       |
       v
  pick one, mutate it ---------> run the target on the new input
       ^                                  |
       |                                  v
       +---- reached new code? <---- crash? stop and save it
              yes: keep it
```

An input that reaches a branch no earlier input reached goes into the **corpus**, the
fuzzer's memory, and later inputs are mutations of it: flip a bit, change a byte, splice
two entries. Over a few thousand rounds the engine climbs through the parser one branch
at a time, with no knowledge of the format.

## A parser with a bug

The target is a small parser for one framed record: a length byte followed by that many
bytes of payload. It copies the payload into a local buffer and adds it up.

```c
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
```

It works on the input you would think to try. A length of 5 and five bytes spelling
`hello` give the sum of those letters:

```console
$ printf '\005hello' > ok.bin
$ cy-run . ok.bin
sum 532
```

Spot the flaw yourself before reading on. The length byte comes from the input and the
code trusts it: it never checks that `n` bytes actually follow, and never checks that `n`
fits in the 16-byte `name`. Two bugs, one root cause.

## The fuzz target

A **fuzz target** (or harness) is the function the engine calls once per input. Its name
and signature are fixed by libFuzzer:

```c
#include <stddef.h>
#include <stdint.h>

#include "../rec.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    rec_parse(data, size);
    return 0;
}
```

The engine passes a buffer and its length, and the target hands them to the code under
test. A good target follows four rules: it returns `0` (other values are reserved), it
never calls `exit` or reads from the terminal, it keeps no state between calls so the
same input always behaves the same way, and it stays fast, because speed is how many
inputs the engine can try. The harness lives in its own `fuzz/` folder so the course's
`cy-*` graders, which compile the `.c` files at the top of a project, do not try to link
a program with no `main`.

## Build and run

libFuzzer is part of LLVM, so it is a Clang feature. Two sanitizer flags do the work:
`fuzzer` links the engine (which supplies `main`) and instruments the code for coverage,
and `address` adds AddressSanitizer so a bad memory access stops the program.

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
$ ./rec_fuzz -max_total_time=10 > run.log 2>&1
$ head -9 run.log
INFO: Running with entropic power schedule (0xFF, 100).
INFO: Seed: 3466866359
INFO: Loaded 1 modules   (5 inline 8-bit counters): 5 [0x5559f7c8de90, 0x5559f7c8de95), 
INFO: Loaded 1 PC tables (5 PCs): 5 [0x5559f7c8de98,0x5559f7c8dee8), 
INFO: -max_len is not provided; libFuzzer will not generate inputs larger than 4096 bytes
INFO: A corpus is not provided, starting from an empty corpus
=================================================================
==92370==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7b94235e0051 at pc 0x5559f7bfefcf bp 0x7ffdd58ea1d0 sp 0x7ffdd58e9990
READ of size 10 at 0x7b94235e0051 thread T0
```

`-max_total_time=10` is the bound: the fuzzer stops by itself after ten seconds if it
finds nothing. Always bound a run in a script; an unbounded fuzzer never returns. The
`INFO` lines say the code has 5 coverage counters (it is a tiny function), that the seed
for the random choices is `3466866359`, and that there is no starting corpus. Then the
bug: ASan reports a heap buffer overflow, found at once. The stack says where:

```console
$ grep -E "READ|rec_parse|LLVMFuzzerTestOneInput" run.log
READ of size 10 at 0x7b94235e0051 thread T0
    #1 0x5559f7c45760 in rec_parse /home/learner/lab/fuzzing/rec/rec.c:9:5
    #2 0x5559f7c45560 in LLVMFuzzerTestOneInput /home/learner/lab/fuzzing/rec/fuzz/fuzz.c:7:5
```

Line 9 of `rec.c` is the `memcpy`, reading ten bytes. The engine hands the target each
input in a heap block of exactly `size` bytes, so a read one byte past the end lands in
ASan's red zone. The last lines of the log name the input that did it:

```console
$ tail -3 run.log
\012
artifact_prefix='./'; Test unit written to ./crash-adc83b19e793491b1c6ea0fd8b46cd9f32e592fc
Base64: Cg==
$ od -An -tx1 crash-*
 0a
```

The saved **crash file** is one byte, `0a`: a length of 10 followed by nothing. That is
the whole bug, found in a fraction of a second.

## Why the sanitizer matters

Compile the same function the ordinary way and give it the same input, and nothing
happens:

```console
$ cy-run . crash-adc83b19e793491b1c6ea0fd8b46cd9f32e592fc
sum 598
```

The plain program read ten bytes from a 4096-byte stack buffer, found whatever was there
and printed a sum. This is the **undefined behaviour** from earlier modules: the program
is wrong, but this build has no way to notice. Build libFuzzer without ASan and the
engine is just as blind:

```console
$ clang -std=c23 -g -fsanitize=fuzzer fuzz/fuzz.c rec.c -o rec_noasan
$ ./rec_noasan -seed=1 -runs=100000 2>&1 | tail -1
Done 100000 runs in 0 second(s)
```

A fuzzer finds what the build can detect. That is why the fuzzing flags are always
`fuzzer,address`, and often `fuzzer,address,undefined`.

## Fix it, then replay

Replay the saved input with the engine: given a file instead of options, it runs the
target on that file once. Then check the input in the fixed code:

```c
    size_t n = data[0];
    char name[16];
    if (n > size - 1 || n > sizeof name) return -1;
    memcpy(name, data + 1, n);
```

`size - 1` cannot wrap because `size < 1` already returned. Rebuild, replay the crash
file, and run for ten seconds:

```console
$ ./rec_fuzz crash-adc83b19e793491b1c6ea0fd8b46cd9f32e592fc 2>&1 | grep Executed
Executed crash-adc83b19e793491b1c6ea0fd8b46cd9f32e592fc in 0 ms
$ ./rec_fuzz -max_total_time=10 2>&1 | grep -E '^(#.*DONE|Done)'
#21858716	DONE   cov: 6 ft: 11 corp: 8/59b lim: 4096 exec/s: 1987156 rss: 569Mb
Done 21858716 runs in 11 second(s)
```

Twenty-one million inputs in eleven seconds, no crash, and the crash file now runs
cleanly. That is **a clean bounded run**: it does not prove the parser correct, only
that the fuzzer could not break it in that time. The same flags give you a reproducible
run: `-seed=1` fixes the random choices and `-runs=200000` fixes the work done, so a
test script can say "this exits 0" without depending on how fast the machine is.

```quiz
id: harness-rules
question: Which of these is a mistake in a libFuzzer target?
options:
  - text: Calling `exit(1)` when the parser reports an error.
    correct: true
    why: The engine calls the target millions of times in one process; exiting ends the whole run. Return 0 and let a real bug crash.
  - text: Returning 0 after every call.
    why: That is what the target should do; other return values are reserved.
  - text: Passing `data` and `size` straight to the parser.
    why: That is the whole job of a simple target.
  - text: Putting the target in a file with no `main`.
    why: The engine supplies `main`, so the target file must not define one.
explain: A target is called once per input, many times per process. It returns 0, keeps no state between calls and never exits.
```

```quiz
id: fixed-trace
question: With the fixed `rec_parse` (the `n > size - 1` check in place), what does it return for the three bytes `05 41 42`?
options:
  - text: "-1, because the length byte says 5 but only 2 bytes follow."
    correct: true
    why: n is 5 and size - 1 is 2, so 5 > 2 and the function returns -1 before touching memory.
  - text: "131, the sum of 0x41 and 0x42."
    why: That would be the answer if the length byte were 2. The check rejects a length that overruns the input.
  - text: "Undefined behaviour, because the read runs past the end."
    why: That was the original code. The check makes the function return before the memcpy.
  - text: "0, because the frame is incomplete."
    why: An empty payload sums to 0, but this frame is rejected, not treated as empty.
explain: The check compares the claimed length (5) with the bytes actually present (2) and rejects the frame, so memcpy never runs.
```

```quiz
id: why-asan
question: You build the target with `-fsanitize=fuzzer` only, run it for a minute and it finds nothing. What can you conclude?
options:
  - text: "Nothing about memory safety: without ASan the build cannot see an out-of-bounds read, so the bug may still be there."
    correct: true
    why: The same code crashed at once with ASan. A fuzzer finds only what the build can detect.
  - text: The parser has no bugs, because the fuzzer ran for a minute.
    why: The run says nothing about bugs the build cannot detect; the earlier example found the bug instantly with ASan and missed it without.
  - text: libFuzzer cannot find memory bugs at all.
    why: It finds them well when paired with ASan.
  - text: The corpus was empty, so no input was tried.
    why: An empty corpus is normal; the engine generates inputs from nothing.
explain: Coverage guidance finds the input, the sanitizer notices the bug. Take away the sanitizer and the bad read goes by silently.
```

## Write the target

```task
id: write-harness
title: Write the fuzz target
goal: |
  In `~/lab/fuzzing/rec-harness` the parser `rec.c` is already written, with its bug. The
  harness file `fuzz/fuzz.c` is empty. Write it: define `LLVMFuzzerTestOneInput` so it
  passes the engine's `data` and `size` to `rec_parse` and returns `0`.

  Then build it with Clang and run it for a bounded time:

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
  ./rec_fuzz -seed=1 -runs=100000
  ```

  The checks build your harness themselves, so the exact binary name does not matter.
hints:
  - "The signature is `int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)`. Include `<stddef.h>`, `<stdint.h>` and `\"../rec.h\"`."
  - "The body is one call to `rec_parse(data, size)` and `return 0;`."
  - "If the run reports nothing, check that you built with `address`, not only `fuzzer`."
folder: /home/learner/lab/fuzzing/rec-harness
setup: |
  @include shared/rec.sh
  mk_rec /home/learner/lab/fuzzing/rec-harness
  mk_rec_stub /home/learner/lab/fuzzing/rec-harness
checks:
  - name: the file defines the fuzz entry point once
    run: grep -c 'int LLVMFuzzerTestOneInput' /home/learner/lab/fuzzing/rec-harness/fuzz/fuzz.c
    expect: "1"
  - name: it builds with libFuzzer and AddressSanitizer
    run: |
      cd /home/learner/lab/fuzzing/rec-harness || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o /tmp/rec-harness-check 2>/dev/null && echo built
    expect: built
  - name: running it reaches the parser and finds the bug
    run: |
      cd /home/learner/lab/fuzzing/rec-harness || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o /tmp/rec-harness-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/rec-harness-check -seed=1 -runs=100000 -artifact_prefix=/tmp/rec-harness- 2>&1 | grep -q 'in rec_parse' && echo found in rec_parse
    expect: found in rec_parse
    timeout: 25
solution: |
  cd /home/learner/lab/fuzzing/rec-harness
  cat > fuzz/fuzz.c <<'C'
  #include <stddef.h>
  #include <stdint.h>

  #include "../rec.h"

  int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
      rec_parse(data, size);
      return 0;
  }
  C
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
  ./rec_fuzz -seed=1 -runs=100000 2>&1 | grep -E 'ERROR|rec_parse'
```

## Fix what it found

```task
id: fix-rec-parse
title: Fix the parser until the fuzzer is quiet
goal: |
  In `~/lab/fuzzing/rec-fix` the harness is written and the parser is broken. Build it,
  run it, and read the report. Then fix `rec_parse` in `rec.c`: a frame whose length byte
  claims more bytes than the input holds, or more than the 16 bytes of `name`, is
  malformed and must return `-1`. A valid frame still returns the sum of its payload.

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
  ./rec_fuzz -seed=1 -runs=200000
  ```
hints:
  - "The report names the `memcpy` line. The length `n` is read from the input, so compare it with what is really there before copying."
  - "Two comparisons: `n > size - 1` (more than the input holds) and `n > sizeof name` (more than the buffer holds). Return `-1` for either."
  - "Keep the `if (size < 1) return -1;` guard above them: it is what stops `size - 1` from wrapping."
folder: /home/learner/lab/fuzzing/rec-fix
setup: |
  @include shared/rec.sh
  mk_rec /home/learner/lab/fuzzing/rec-fix
  mk_rec_harness /home/learner/lab/fuzzing/rec-fix
checks:
  - name: the fuzzer runs clean for a bounded run
    run: |
      cd /home/learner/lab/fuzzing/rec-fix || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o /tmp/rec-fix-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/rec-fix-check -seed=1 -runs=200000 -artifact_prefix=/tmp/rec-fix- >/dev/null 2>&1 && echo clean
    expect: clean
    timeout: 25
  - name: valid frames parse and malformed ones are rejected
    run: |
      cy-test /home/learner/lab/fuzzing/rec-fix <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include <string.h>
      #include "rec.h"
      static int parse(const uint8_t *bytes, size_t n) {
          uint8_t *exact = malloc(n);
          memcpy(exact, bytes, n);
          int r = rec_parse(exact, n);
          free(exact);
          return r;
      }
      CY_TEST(valid) {
          const uint8_t a[] = {3, 'a', 'b', 'c'};
          CY_ASSERT_EQ(parse(a, sizeof a), 294);
          const uint8_t z[] = {0};
          CY_ASSERT_EQ(parse(z, sizeof z), 0);
          CY_ASSERT_EQ(rec_parse(a, 0), -1);
      }
      CY_TEST(overrun) {
          const uint8_t short_frame[] = {5, 1};
          CY_ASSERT_EQ(parse(short_frame, sizeof short_frame), -1);
          uint8_t big[1 + 17] = {17};
          CY_ASSERT_EQ(parse(big, sizeof big), -1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/fuzzing/rec-fix
  cat > rec.c <<'C'
  #include "rec.h"

  #include <string.h>

  int rec_parse(const uint8_t *data, size_t size) {
      if (size < 1) return -1;
      size_t n = data[0];
      char name[16];
      if (n > size - 1 || n > sizeof name) return -1;
      memcpy(name, data + 1, n);
      int sum = 0;
      for (size_t i = 0; i < n; i++) sum += (unsigned char)name[i];
      return sum;
  }
  C
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
  ./rec_fuzz -seed=1 -runs=200000 2>&1 | grep -E '^(#.*DONE|Done)'
```

````mistakes
Three build mistakes you will meet in the first ten minutes, each with the real message.

Building with GCC. libFuzzer belongs to LLVM, so GCC does not know the flag:

```console
$ gcc -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c rec.c -o rec_fuzz
gcc: error: unrecognized argument to '-fsanitize=' option: 'fuzzer'
```

Use `clang` for the fuzz build. GCC is still the right compiler for the product itself.

Leaving out `fuzzer`. Without it nothing supplies `main`:

```console
$ clang -std=c23 -g -fsanitize=address fuzz/fuzz.c rec.c -o rec_fuzz
/usr/bin/x86_64-linux-gnu-ld.bfd: /lib/x86_64-linux-gnu/Scrt1.o: in function `_start':
(.text+0x1b): undefined reference to `main'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

Defining your own `main` in the harness file. The engine already has one, so the link
fails the other way:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/withmain.c rec.c -o rec_wm
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/withmain-9432d0.o: in function `main':
/home/learner/lab/fuzzing/rec/fuzz/withmain.c:11: multiple definition of `main'; /usr/lib/llvm-21/lib/clang/21/lib/linux/libclang_rt.fuzzer-x86_64.a(FuzzerMain.cpp.o):(.text.main+0x0): first defined here
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

The "undefined" and "multiple" pair is the tell: one means the engine is missing, the
other that you supplied a second copy.
````
