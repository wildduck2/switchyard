---
id: structure-aware
title: Structure-aware fuzzing
summary: "Get past a checksum that random mutation can never satisfy by building valid frames in the fuzz target, or by teaching libFuzzer a custom mutator."
minutes: 24
objectives:
  - Explain why a checksum or length field stops a byte-level fuzzer at the front door
  - Write a fuzz target that builds a valid frame from the fuzzer's bytes
  - Write a custom mutator that keeps a frame valid while it mutates the payload
sources:
  - title: "libFuzzer: Custom mutators"
    url: https://llvm.org/docs/LibFuzzer.html#custom-mutators
  - title: "Structure-aware fuzzing with libFuzzer"
    url: https://github.com/google/fuzzing/blob/master/docs/structure-aware-fuzzing.md
  - title: "man 3 memcpy"
    url: https://man7.org/linux/man-pages/man3/memcpy.3.html
resources:
  - title: "Fuzzing Book: fuzzing with grammars"
    url: https://www.fuzzingbook.org/html/Grammars.html
    kind: book
    note: The grammar-based end of the same idea, with runnable examples.
---

Last lesson a dictionary got the fuzzer past a keyword. Some formats put up a harder
wall, a value computed from the other bytes, such as a *checksum*, a hash, a length that
must match the data or a signature. Change one byte of the payload with the fuzzer's mutator and the
checksum is wrong. The parser rejects the input on its first check, and the fuzzer gets
nothing for its trouble. *Structure-aware fuzzing* is the answer. Instead of mutating raw
bytes, let the fuzzer choose the content and have your code build the valid container
around it.

## A format with a checksum

The target is a framed packet, a type byte, a length byte, the payload, and a 4-byte
check over everything before it. The task at the end of this lesson sets the project up in
`~/lab/fuzzing/pkt`, with `pkt.h`, `pkt.c`, a file-reading `main.c` and a naive harness in
`fuzz/fuzz.c`, and these captures ran there on an Arm host.

```text
  byte:    0       1       2 ... 1+len      2+len ... 5+len
        +------+-------+----------------+------------------+
        | type |  len  |    payload     |  check (4, BE)   |
        +------+-------+----------------+------------------+
        '------------- checked --------'
```

Here is the parser from `pkt.c`. A frame is accepted only if its size matches `len` and
the check matches, and then it dispatches on the type. `PKT_OVERHEAD` is 6, the two header
bytes and the four check bytes:

```c
static uint32_t check(const uint8_t *p, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++) h = (h ^ p[i]) * 16777619u;
    return h;
}

int pkt_parse(const uint8_t *data, size_t size) {
    if (size < PKT_OVERHEAD) return -1;
    size_t n = data[1];
    if (size != n + PKT_OVERHEAD) return -1;
    uint32_t want = 0;
    for (int i = 0; i < 4; i++) want = (want << 8) | data[n + 2 + i];
    if (check(data, n + 2) != want) return -1;
    switch (data[0]) {
    case 1:
        return 1;
    case 2: {
        int sum = 0;
        for (size_t i = 0; i < n; i++) sum += data[2 + i];
        return sum >= 0 ? 2 : -1;
    }
    case 3: {
        char name[8];
        memcpy(name, data + 2, n);
        return name[0] ? 3 : -1;
    }
    default:
        return -1;
    }
}
```

`check` is *FNV-1a*, a simple 32-bit hash. The bug is in type 3. It copies `n` bytes
into an 8-byte `name`, and `n` can be up to 255. The companion function `pkt_encode`
does the reverse, building a valid frame, check included, from a type and a payload. It
is part of the library, so you can call it from a harness.

## The naive harness stalls

Feed the raw bytes straight to the parser, as in the first lesson. That is what the
naive `fuzz/fuzz.c` does:

```c
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    pkt_parse(data, size);
    return 0;
}
```

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c pkt.c -o pkt_fuzz
$ ./pkt_fuzz -seed=1 -runs=500000 2>&1 | grep -E 'INITED|DONE|Done|ERROR'
#2	INITED cov: 3 ft: 4 corp: 1/1b exec/s: 0 rss: 33Mb
#500000	DONE   cov: 10 ft: 18 corp: 11/528b lim: 4096 exec/s: 0 rss: 96Mb
Done 500000 runs in 0 second(s)
```

Half a million inputs, `cov: 10`, no crash. Mutating a byte changes the hash, so a
random input matches the 32-bit check with probability about one in four billion. The
fuzzer never gets to the `switch`, so it never reaches type 3.

## Build the frame in the harness

The fix is to stop feeding raw frames. Let the fuzzer's bytes mean "type, then payload",
and have the harness wrap them in a correct frame. This is the new `fuzz/fuzz.c`, which is
also the task's answer:

```c
#include <stddef.h>
#include <stdint.h>

#include "../pkt.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    if (size < 1) return 0;
    uint8_t frame[PKT_MAX];
    size_t n = pkt_encode(data[0], data + 1, size - 1, frame);
    pkt_parse(frame, n);
    return 0;
}
```

The first input byte is the type, the rest is the payload, and `pkt_encode` writes the
length and the right checksum around them. Every input the fuzzer makes is now a frame
the parser accepts, so every mutation tests the parser's logic instead of its checksum:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c pkt.c -o pkt_fuzz
$ ./pkt_fuzz -seed=1 -runs=500000 2>&1 | grep -E 'INITED|DONE|Done|ERROR|WRITE|pkt_parse|LLVMFuzzer|Test unit'
#2	INITED cov: 12 ft: 13 corp: 1/1b exec/s: 0 rss: 35Mb
==172029==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffabd206a8 at pc 0xaaaace7f0bcc bp 0xffffdf1531c0 sp 0xffffdf1529b0
WRITE of size 9 at 0xfbffabd206a8 thread T0
    #1 0xaaaace835ab0 in pkt_parse /home/learner/lab/fuzzing/pkt/pkt.c:38:9
    #2 0xaaaace834fd8 in LLVMFuzzerTestOneInput /home/learner/lab/fuzzing/pkt/fuzz/fuzz.c:10:5
    #0 0xaaaace835538 in pkt_parse /home/learner/lab/fuzzing/pkt/pkt.c:21
artifact_prefix='./'; Test unit written to ./crash-de8624908d56d0dc5e96c4798c94d3f43b671a6e
```

The same seed and run limit that found nothing now finds the overflow almost at once, a
9-byte write into the 8-byte `name` at line 38. Look at what the fuzzer saved:

```console
$ od -An -tx1 crash-*
 03 ff ff ff ff ff f7 fb 2d ff
$ cy-run . crash-*
type -1
```

Ten bytes, type `03`, then nine payload bytes. This is the fuzzer's input, in the harness's
own little language, "type, then payload", not a frame. The real program rejects it.
`cy-run` prints `type -1` because the file has no length or check. A crash file is always
a record of what the harness was given, so replay it with the fuzz binary, not with the
program:

```console
$ ./pkt_fuzz crash-* 2>&1 | grep -E 'ERROR|Executed'
==172103==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffb5300028 at pc 0xaaaab5860bcc bp 0xffffd7600240 sp 0xffffd75ffa30
```

## A custom mutator

The wrapper has one drawback. The corpus now holds fragments, not real frames, so you
cannot feed it to the actual program or to AFL++. The second technique keeps the corpus
made of whole, valid frames. libFuzzer lets you define
`LLVMFuzzerCustomMutator`, which the engine calls instead of its own byte mutations. It
receives an input, mutates it however you like and returns the new size. Here it
decodes the frame, lets libFuzzer's own `LLVMFuzzerMutate` change the payload, and
rebuilds the frame so the check is valid again. This is `fuzz/mut.c`:

```c
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "../pkt.h"

size_t LLVMFuzzerMutate(uint8_t *data, size_t size, size_t max_size);

size_t LLVMFuzzerCustomMutator(uint8_t *data, size_t size, size_t max_size, unsigned int seed) {
    if (max_size < PKT_OVERHEAD) return size;
    uint8_t type = 1;
    uint8_t payload[255];
    size_t n = 0;
    if (size >= PKT_OVERHEAD) {
        type = data[0];
        n = size - PKT_OVERHEAD;
        memcpy(payload, data + 2, n);
    }
    size_t cap = max_size - PKT_OVERHEAD < 255 ? max_size - PKT_OVERHEAD : 255;
    n = LLVMFuzzerMutate(payload, n, cap);
    if (seed & 1) type = (uint8_t)(1 + (seed >> 1) % 3);
    uint8_t frame[PKT_MAX];
    size_t total = pkt_encode(type, payload, n, frame);
    memcpy(data, frame, total);
    return total;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    pkt_parse(data, size);
    return 0;
}
```

The target is back to the plain one: it passes the bytes straight to `pkt_parse`,
because every input the mutator produces is already a valid frame. `seed` is a random
number the engine hands the mutator, used here to pick a new type now and then. Remove
the last crash file first, so the `crash-*` patterns below match only the new one:

```console
$ rm crash-*
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/mut.c pkt.c -o pkt_mut
$ ./pkt_mut -seed=1 -runs=500000 2>&1 | grep -E 'INFO: found|INITED|DONE|ERROR|WRITE|pkt_parse|Test unit'
INFO: found LLVMFuzzerCustomMutator (0xaaaabbd24e04). Disabling -len_control by default.
#2	INITED cov: 3 ft: 4 corp: 1/1b exec/s: 0 rss: 33Mb
==172161==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffa1b000e8 at pc 0xaaaabbce0c4c bp 0xffffe9fe1020 sp 0xffffe9fe0810
WRITE of size 73 at 0xfbffa1b000e8 thread T0
    #1 0xaaaabbd25d90 in pkt_parse /home/learner/lab/fuzzing/pkt/pkt.c:38:9
    #0 0xaaaabbd25818 in pkt_parse /home/learner/lab/fuzzing/pkt/pkt.c:21
artifact_prefix='./'; Test unit written to ./crash-4bc776aed7a46fd447f6676b3bc1585580f44dd1
$ wc -c crash-*
79 crash-4bc776aed7a46fd447f6676b3bc1585580f44dd1
$ cy-run . crash-*
*** stack smashing detected ***: terminated
[1]    172198 abort      cy-run . crash-*
```

This time the crash file is 79 bytes, a whole frame, type `03` and a 73-byte payload plus
the six bytes of overhead. It is a real packet, so the unsanitized program chokes on it
too, and the stack protector's `stack smashing detected` catches what the plain build can.
It also drops straight into a corpus for AFL++.

## Choosing a technique

- Wrapper harness. Simplest. Works when the format is a few fields around free-form
  bytes. The corpus holds fragments. Reach for this first.
- Custom mutator. More code, but the corpus is real files and the mutations respect
  the format. Worth it when you need to feed the corpus to other tools.
- Neither. If you control the code, a fuzz-only build that skips the checksum is
  possible, but it fuzzes a program that differs from the one you ship. Prefer the
  techniques above, which exercise the real check.

For richer formats the same idea scales up: libFuzzer has a C++ helper that carves
fields out of the input bytes (`FuzzedDataProvider`), and the protobuf mutator describes
a format in a schema. In C you slice the bytes yourself, as the harness above does with
`data[0]` and `data + 1`.

```quiz
id: why-naive-stalls
question: Why did 500000 inputs from the naive harness never reach the type-3 code?
options:
  - text: Almost every mutated input fails the 4-byte check, so the parser returns -1 before the `switch`.
    correct: true
    why: The check is a hash of the other bytes. A random change makes it wrong, and a wrong check is rejected at once.
  - text: The fuzzer cannot produce the byte 3.
    why: It can, trivially. The byte is useless without a matching length and check.
  - text: The parser has no bugs.
    why: It has one, in type 3, and the structure-aware harness found it in seconds.
  - text: 500000 inputs is too few for any fuzzer.
    why: The structure-aware harness found the bug with the same number.
explain: Coverage guidance cannot see past a checksum it cannot satisfy. The fix is to build inputs that already satisfy it.
```

```quiz
id: harness-trace
question: The wrapper harness receives the 3 input bytes `02 41 42`. How many bytes does it pass to `pkt_parse`?
options:
  - text: "8: the type 2, the 2-byte payload `41 42`, and the 6 bytes of header and check around them."
    correct: true
    why: pkt_encode takes data[0] as the type and the remaining 2 bytes as the payload, then adds 2 header bytes and a 4-byte check, 2 + 2 + 4 = 8.
  - text: "3, the same bytes the engine gave it."
    why: The harness rewrites the input into a frame. It does not pass the raw bytes through.
  - text: "5: the payload plus the 4-byte check."
    why: The type and length bytes are in the frame too.
  - text: "It is undefined, because `data[0]` is read before `size` is checked."
    why: The `size < 1` guard runs first, and size is 3 here, so the read is fine.
explain: "The frame is type, length, payload, check: 1 + 1 + 2 + 4 = 8 bytes for a 2-byte payload, which is `PKT_OVERHEAD` plus the payload length."
```

```quiz
id: replay-which
question: "Your wrapper harness saves `crash-9f3a`, 11 bytes. You run `./prog crash-9f3a` (the real program) and it prints `type -1`. What does that tell you?"
options:
  - text: "Nothing is wrong: the file is the harness's input, not a frame, so the program rejects it. Replay it with the fuzz binary instead."
    correct: true
    why: The wrapper turned those bytes into a frame before calling the parser. The program gets them raw and the check fails.
  - text: The crash was a false positive, because the program did not crash.
    why: The program was given a different input than the harness built. The bug is real.
  - text: The program has a second, unrelated bug in its error path.
    why: Returning -1 for a bad frame is correct behaviour.
  - text: The fuzzer wrote a corrupted file.
    why: The file is exactly what the engine passed to the harness.
explain: A crash file records the input to LLVMFuzzerTestOneInput. With a wrapper harness that is not the same thing the program parses, so replay it through the harness.
```

## Write the structure-aware harness

```task
id: wrap-frames
title: Wrap the fuzzer's bytes in a valid frame
goal: |
  In `~/lab/fuzzing/pkt` the parser `pkt.c` and its encoder are written, and the harness
  `fuzz/fuzz.c` is the naive one that sends raw bytes to `pkt_parse`, so it never gets past
  the checksum. Rewrite `LLVMFuzzerTestOneInput` so that:

  - an input shorter than one byte returns `0` right away,
  - the first byte is the packet type and the rest is the payload,
  - it builds a valid frame with `pkt_encode` and passes that to `pkt_parse`.

  Then build and run it for a bounded time:

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c pkt.c -o pkt_fuzz
  ./pkt_fuzz -seed=1 -runs=500000
  ```
hints:
  - "`uint8_t frame[PKT_MAX];` is a buffer big enough for any frame. `pkt_encode(type, payload, n, frame)` fills it and returns the frame's length."
  - "The type is `data[0]` and the payload is `data + 1` with `size - 1` bytes, once you know `size >= 1`."
  - "Without the `size < 1` guard the harness computes `size - 1` on an empty input, which wraps around. ASan reports a read in `pkt_encode`."
folder: /home/learner/lab/fuzzing/pkt
setup: |
  @include shared/pkt.sh
  mk_pkt /home/learner/lab/fuzzing/pkt
checks:
  - name: the harness builds frames with pkt_encode
    run: grep -q 'pkt_encode' /home/learner/lab/fuzzing/pkt/fuzz/fuzz.c && echo uses the encoder
    expect: uses the encoder
  - name: with it the fuzzer gets past the check and finds the overflow
    run: |
      cd /home/learner/lab/fuzzing/pkt || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c pkt.c -o /tmp/pkt-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/pkt-check -seed=1 -runs=500000 -artifact_prefix=/tmp/pkt-check- 2>&1 | grep -q 'in pkt_parse' && echo found in pkt_parse
    expect: found in pkt_parse
    timeout: 25
solution: |
  cd /home/learner/lab/fuzzing/pkt
  cat > fuzz/fuzz.c <<'C'
  #include <stddef.h>
  #include <stdint.h>

  #include "../pkt.h"

  int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
      if (size < 1) return 0;
      uint8_t frame[PKT_MAX];
      size_t n = pkt_encode(data[0], data + 1, size - 1, frame);
      pkt_parse(frame, n);
      return 0;
  }
  C
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c pkt.c -o pkt_fuzz
  ./pkt_fuzz -seed=1 -runs=500000 2>&1 | grep -E 'ERROR|pkt_parse'
```

````mistakes
A harness is code too, and a bug in it looks like a bug in the library.

Forgetting the size guard. The engine passes a zero-length input early on. `size - 1`
is a `size_t`, so on an empty input it wraps to a huge number, `pkt_encode` clamps it
to 255 and copies 255 bytes out of an empty buffer. Here is the wrapper with its first
line of body left out, as `fuzz/nosize.c`:

```c
#include <stddef.h>
#include <stdint.h>

#include "../pkt.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    uint8_t frame[PKT_MAX];
    size_t n = pkt_encode(data[0], data + 1, size - 1, frame);
    pkt_parse(frame, n);
    return 0;
}
```

The report points into the library, not at the harness:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/nosize.c pkt.c -o pkt_ns
$ ./pkt_ns -seed=1 -runs=1000 2>&1 | grep -E 'ERROR|READ|pkt_encode|LLVMFuzzer'
==172255==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1f839e0011 at pc 0xaaaad4930a98 bp 0xffffc4b373e0 sp 0xffffc4b36bd0
READ of size 255 at 0xfc1f839e0011 thread T0
    #1 0xaaaad4975248 in pkt_encode /home/learner/lab/fuzzing/pkt/pkt.c:15:5
    #2 0xaaaad4974f38 in LLVMFuzzerTestOneInput /home/learner/lab/fuzzing/pkt/fuzz/nosize.c:8:16
```

Read frame #2. The call that fed `pkt_encode` the wrong length is in the harness, line 8 of
`nosize.c`. When the top frame is library code but the caller is your harness, check the
harness first.

Replaying a wrapper crash with the real program. The saved file is the harness's input, so
`cy-run . crash-*` printed `type -1` and told you nothing. Replay with the fuzz binary:
`./pkt_fuzz crash-*`.
````
