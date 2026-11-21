---
id: corpora-and-dictionaries
title: Corpora and dictionaries
summary: "Fuzz a parser that guards its bug behind a keyword lookup, watch the fuzzer get nowhere, then reach the bug with a seed corpus and a dictionary."
minutes: 22
objectives:
  - Explain what a seed corpus and a dictionary give a fuzzer that coverage guidance alone cannot
  - Write a libFuzzer dictionary file and a seed corpus directory and pass them to the fuzzer
  - Read the cov and ft counters and know that the corpus directory grows as the fuzzer learns
sources:
  - title: "libFuzzer: Corpus"
    url: https://llvm.org/docs/LibFuzzer.html#corpus
  - title: "libFuzzer: Dictionaries"
    url: https://llvm.org/docs/LibFuzzer.html#dictionaries
  - title: "AFL++ fuzzing in depth: dictionaries"
    url: https://aflplus.plus/docs/fuzzing_in_depth/
resources:
  - title: "Google fuzzing: good fuzz targets and corpora"
    url: https://github.com/google/fuzzing/blob/master/docs/good-fuzz-target.md
    kind: guide
    note: Short rules for targets and seeds from a team that runs fuzzers at scale.
---

Coverage guidance is clever, but it can only climb a hill it can see. If the first line
of a parser checks for a keyword and rejects everything else, then almost every mutation
the fuzzer makes dies there, the coverage counters never move, and the fuzzer has no
signal to follow. Two things fix that, and both are just data, a *corpus* of inputs
that already get past the front door, and a *dictionary* of the words the parser looks
for. This lesson shows the failure first, with real numbers, and then the fix.

## A parser that hides its bug

The target is a one-line command language, `SET <value>`, `GET <key>` or `DEL <key>`.
The parser finds the first space, hashes the verb in front of it and switches on the
hash, the way a generated keyword table such as gperf's does. The task at the end of this
lesson sets the project up in `~/lab/fuzzing/kv`, and the captures here ran there on an
Arm host. This is the core of `kv.c`, after a `hash` function that computes the classic
djb2 hash, `h = h * 33 + byte` starting from 5381:

```c
enum : uint32_t { VERB_SET = 193469745u, VERB_GET = 193456677u, VERB_DEL = 193453402u };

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
```

The bug is the old one. `SET` copies `n` bytes of the value into a 16-byte slot without
checking `n`. But it sits behind a door. To reach the `memcpy` the input must begin with
the three letters `SET` and a space, and the code tests for them by comparing a 32-bit
hash, which gives the fuzzer nothing to learn from. A hash of `SEU` is no closer to the
hash of `SET` than a hash of `zzz` is. Build the harness in `fuzz/fuzz.c`, which passes
each input to `kv_exec`, and run libFuzzer with no help and three hundred thousand inputs.
libFuzzer prints its six `INFO` lines, a line for every input it keeps and the whole ASan
report when it finds one, so the blocks in this lesson keep the lines that matter, and
each `…` marks lines cut:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
$ ./kv_fuzz -seed=1 -runs=300000
…
#2	INITED cov: 6 ft: 7 corp: 1/1b exec/s: 0 rss: 33Mb
…
#300000	DONE   cov: 10 ft: 32 corp: 17/397b lim: 2963 exec/s: 0 rss: 67Mb
Done 300000 runs in 0 second(s)
```

No crash. Read the progress line. `cov` is the number of coverage points the fuzzer has
reached, 10 here, `ft` is the number of features, finer-grained facts such as "this
branch ran twice", and `corp: 17/397b` is the corpus the fuzzer built, 17 inputs and 397
bytes. It stalled at `cov: 10`. A bug the fuzzer cannot reach is a bug it cannot find, so
a clean run here proves very little.

## Give it a dictionary

A *dictionary* is a text file of tokens. libFuzzer pastes them into inputs while it
mutates, so it tries `SET` and `GET` in front of the data without having to guess the
letters. One token per line, in double quotes:

```console
$ printf '"SET"\n"GET"\n"DEL"\n' > kv.dict
$ cat kv.dict
"SET"
"GET"
"DEL"
$ ./kv_fuzz -seed=1 -runs=300000 -dict=kv.dict
Dictionary: 3 entries
…
#2	INITED cov: 6 ft: 7 corp: 1/1b exec/s: 0 rss: 34Mb
…
==168395==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffaff735f0 at pc 0xaaaab47b0b4c bp 0xffffdc6b5d20 sp 0xffffdc6b5510
WRITE of size 20 at 0xfbffaff735f0 thread T0
…
    #1 0xaaaab47f51a4 in kv_exec /home/learner/lab/fuzzing/kv/kv.c:23:9
    #2 0xaaaab47f4d80 in LLVMFuzzerTestOneInput /home/learner/lab/fuzzing/kv/fuzz/fuzz.c:7:5
…
    #0 0xaaaab47f4e3c in kv_exec /home/learner/lab/fuzzing/kv/kv.c:14
…
artifact_prefix='./'; Test unit written to ./crash-67181ab6cc1b72b1baad448d7599d461172d271f
```

Same seed, same number of runs, and now the fuzzer finds the overflow, a 20-byte write
into the 16-byte `slot`. The `#0` line under the stack names the frame that owns `slot`. The dictionary line `Dictionary: 3 entries` confirms the file
parsed. The file format has a few more features:

```text
# a comment
verb_set="SET "
verb_get="GET "
newline="\x0a"
```

A line may start with a name, `verb_set=`, which the fuzzer ignores and humans read. A
token may include a trailing space, and `\xNN` writes a byte by value. A line with no
quotes is an error:

```console
$ printf 'SET\nGET\n' > bad.dict
$ ./kv_fuzz -runs=1 -dict=bad.dict 2>&1 | head -2
ParseDictionaryFile: error in line 1
		SET
```

Dictionaries are useful for any format with keywords or magic numbers, the `<html>` tags
of HTML, the `GET` and `POST` of HTTP, the `RIFF` header of a media file. AFL++ reads the
same file format with `afl-fuzz -x kv.dict`.

## Give it a corpus

A *corpus* is a directory of example inputs, one per file. Name it on the command line
and libFuzzer runs every file first, then mutates from them. Seeds that get through the
front door mean the fuzzer starts inside the parser:

```console
$ mkdir corpus
$ printf 'SET color red\n' > corpus/set1
$ printf 'GET color\n' > corpus/get1
$ cat corpus/set1 corpus/get1
SET color red
GET color
$ ./kv_fuzz -seed=1 -runs=300000 corpus
…
INFO: seed corpus: files: 2 min: 10b max: 14b total: 24b rss: 31Mb
#3	INITED cov: 9 ft: 10 corp: 2/24b exec/s: 0 rss: 32Mb
…
==169054==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbff9d323a30 at pc 0xaaaab1f90b4c bp 0xffffe99ce180 sp 0xffffe99cd970
WRITE of size 17 at 0xfbff9d323a30 thread T0
…
    #1 0xaaaab1fd51a4 in kv_exec /home/learner/lab/fuzzing/kv/kv.c:23:9
    #2 0xaaaab1fd4d80 in LLVMFuzzerTestOneInput /home/learner/lab/fuzzing/kv/fuzz/fuzz.c:7:5
…
    #0 0xaaaab1fd4e3c in kv_exec /home/learner/lab/fuzzing/kv/kv.c:14
…
artifact_prefix='./'; Test unit written to ./crash-12fb7fff4ed9e2f7f8980e6a5429f46ae09c0faa
```

Compare the `INITED` lines. With no corpus the fuzzer started at `cov: 6`, and with two
seeds it starts at `cov: 9`, already past the verb switch, and it needs only to lengthen the value
by a byte to cause a 17-byte write. The seed choice matters: with a single `GET` seed
and nothing else, the same run finds nothing, because `GET` leads to a branch with no
bug in it.

## The corpus is the fuzzer's memory

libFuzzer writes into the first corpus directory. Every input that reached new coverage
is saved there as a file named by its hash. Before that run the directory held two files:

```console
$ ls corpus | wc -l
14
```

Twelve new inputs were saved before the crash. A later run starts from all of them
instead of from scratch. Here one of those later runs, with `-max_len=20` so no input is
long enough to reach the overflow, adds a few more and ends clean:

```console
$ ./kv_fuzz -seed=1 -runs=100000 -max_len=20 -dict=kv.dict corpus
Dictionary: 3 entries
…
INFO: seed corpus: files: 14 min: 1b max: 17b total: 111b rss: 34Mb
#15	INITED cov: 12 ft: 28 corp: 10/71b exec/s: 0 rss: 34Mb
…
#100000	DONE   cov: 14 ft: 30 corp: 12/74b lim: 20 exec/s: 0 rss: 41Mb
Done 100000 runs in 0 second(s)
$ ls corpus | wc -l
21
```

Coverage rose from 12 to 14 and the directory from 14 files to 21. The directory is worth
keeping: commit it, and a run of `./kv_fuzz -runs=0 corpus` replays every file once and
stops. That is a fast regression test, with no mutation, that every input the fuzzer ever
found interesting still behaves:

```console
$ ./kv_fuzz -runs=0 corpus
…
INFO: seed corpus: files: 21 min: 1b max: 17b total: 139b rss: 33Mb
#22	INITED cov: 14 ft: 30 corp: 12/74b exec/s: 0 rss: 34Mb
#22	DONE   cov: 14 ft: 30 corp: 12/74b lim: 17 exec/s: 0 rss: 34Mb
Done 22 runs in 0 second(s)
```

## What makes a good corpus

- Small and valid. A few dozen bytes per seed, because mutation time is spent per byte.
- Diverse. One seed per feature of the format, one `SET`, one `GET`, one `DEL`. A fuzzer
  cannot invent a feature the seeds never show it.
- Real. Test fixtures, files from a bug report, samples from the format's own test
  suite. They already reach the interesting branches.
- Checked in. A corpus that lives only on one machine is lost the day it matters.

```quiz
id: dict-vs-corpus
question: "The fuzzer stalls at `cov: 10` because the parser checks a 32-bit hash of the verb. Which change helps the most?"
options:
  - text: Adding a dictionary with the verbs, or a seed that already starts with `SET `.
    correct: true
    why: Either one puts the keyword in front of the parser without the fuzzer having to guess it through a hash.
  - text: Running the same fuzzer for ten times as many inputs.
    why: A hash comparison gives no signal, so more random inputs only get the same nowhere.
  - text: Building with `-O3` so the target runs faster.
    why: Speed does not change that the keyword is unreachable by guessing.
  - text: Removing AddressSanitizer.
    why: ASan only makes bugs visible. It never stops the fuzzer reaching code.
explain: "Coverage guidance needs a signal. A hash comparison has none, so the fuzzer needs the keyword supplied, from a dictionary or from a seed that contains it."
```

```quiz
id: dict-format
question: Which line is a valid libFuzzer dictionary entry for the keyword `PUT` followed by a space?
options:
  - text: "\"PUT \""
    correct: true
    why: Entries are double-quoted strings, one per line. The trailing space goes inside the quotes.
  - text: "PUT "
    why: "An unquoted line is rejected with `ParseDictionaryFile: error in line 1`."
  - text: "'PUT '"
    why: Single quotes are not accepted. Entries are double-quoted.
  - text: "PUT\\x20"
    why: Without the surrounding quotes this is not an entry.
explain: A dictionary entry is a double-quoted string, optionally preceded by `name=`. Escapes such as `\x20` go inside the quotes.
```

```quiz
id: kv-trace
question: With the parser above, what does `kv_exec` return for the line `SET !0123456789abcde` (a `!` and fifteen more characters), or is it undefined?
options:
  - text: "-1. The value is exactly 16 bytes, so the copy fits, and a value starting with `!` is rejected."
    correct: true
    why: n is 16, which fits slot[16] exactly. slot[0] is '!', so the function returns -1. Nothing is out of bounds.
  - text: "16, the number of bytes copied."
    why: That is the result for a value not starting with `!`.
  - text: "Undefined behaviour: the copy overflows by one byte."
    why: The overflow starts at 17 bytes. A 16-byte copy fills the array without passing its end.
  - text: "-1, because the verb was not recognized."
    why: SET is recognized. The -1 comes from the leading `!`.
explain: Sixteen bytes into a 16-byte array is in bounds. The `!` check then rejects the value. The fuzzer found the 17th byte.
```

## Build a corpus and a dictionary

```task
id: kv-seeds
title: Reach the SET path with a dictionary and a corpus
goal: |
  In `~/lab/fuzzing/kv` the parser and its harness (`fuzz/fuzz.c`) are written, and the
  overflow in the `SET` path is still there. Build the fuzzer:

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
  ```

  Then give it what it needs, in two forms:

  1. A dictionary `kv.dict` with the three verbs `SET`, `GET` and `DEL`, one quoted token per line.
  2. A corpus directory `corpus/` with at least two valid commands, one of them a `SET`.

  Run it once with `-dict=kv.dict` and once with `corpus`, both with `-seed=1 -runs=300000`.
hints:
  - "A dictionary line is a quoted token: `\"SET\"`. Write the file with `printf '\"SET\"\\n\"GET\"\\n\"DEL\"\\n' > kv.dict`."
  - "A seed is just a file holding one command: `printf 'SET color red\\n' > corpus/set1`, and the same for `GET color`."
  - "The run output says `Dictionary: 3 entries` when the file parsed, and the report names `in kv_exec` when the overflow is hit."
folder: /home/learner/lab/fuzzing/kv
setup: |
  @include shared/kv.sh
  mk_kv /home/learner/lab/fuzzing/kv
checks:
  - name: the dictionary parses with at least three entries
    run: |
      cd /home/learner/lab/fuzzing/kv || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o /tmp/kv-dict-check 2>/dev/null || { echo build failed; exit 1; }
      n=$(/tmp/kv-dict-check -runs=0 -dict=kv.dict 2>&1 | sed -n 's/^Dictionary: \([0-9]*\) entries.*/\1/p')
      [ "${n:-0}" -ge 3 ] && echo dictionary ok
    expect: dictionary ok
  - name: the corpus holds at least two commands the parser accepts
    run: |
      cd /home/learner/lab/fuzzing/kv || exit 1
      cy-build . >/dev/null || exit 1
      count=0
      for f in corpus/*; do
        [ -f "$f" ] || continue
        [ "$(./prog "$f" 2>/dev/null)" = "handled -1" ] && continue
        count=$((count + 1))
      done
      [ "$count" -ge 2 ] && echo corpus ok
    expect: corpus ok
  - name: with the dictionary alone the fuzzer reaches the overflow
    run: |
      cd /home/learner/lab/fuzzing/kv || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o /tmp/kv-dict-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/kv-dict-check -seed=1 -runs=300000 -artifact_prefix=/tmp/kv-dict- -dict=kv.dict 2>&1 | grep -q 'in kv_exec' && echo found in kv_exec
    expect: found in kv_exec
    timeout: 25
  - name: with the corpus alone the fuzzer reaches the overflow
    run: |
      cd /home/learner/lab/fuzzing/kv || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o /tmp/kv-corpus-check 2>/dev/null || { echo build failed; exit 1; }
      cp -r corpus /tmp/kv-corpus-copy 2>/dev/null || exit 1
      /tmp/kv-corpus-check -seed=1 -runs=300000 -artifact_prefix=/tmp/kv-corpus- /tmp/kv-corpus-copy 2>&1 | grep -q 'in kv_exec' && echo found in kv_exec
      rm -rf /tmp/kv-corpus-copy
    expect: found in kv_exec
    timeout: 25
solution: |
  cd /home/learner/lab/fuzzing/kv
  printf '"SET"\n"GET"\n"DEL"\n' > kv.dict
  mkdir -p corpus
  printf 'SET color red\n' > corpus/set1
  printf 'GET color\n' > corpus/get1
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
  ./kv_fuzz -seed=1 -runs=300000 -dict=kv.dict 2>&1 | grep -E 'Dictionary|ERROR'
  ./kv_fuzz -seed=1 -runs=300000 corpus 2>&1 | grep -E 'seed corpus|ERROR'
```

````mistakes
Dictionary and corpus mistakes are quiet until you read the first lines of the run.

An entry with no quotes. libFuzzer stops at the first bad line instead of skipping it:

```console
$ printf 'SET\nGET\n' > bad.dict
$ ./kv_fuzz -runs=1 -dict=bad.dict 2>&1 | head -2
ParseDictionaryFile: error in line 1
		SET
```

A path that is wrong. Both a missing dictionary and a missing corpus stop the run, with
different messages:

```console
$ ./kv_fuzz -runs=1 -dict=nope.dict 2>&1 | head -2
ParseDictionaryFile: file does not exist or is empty
$ ./kv_fuzz -runs=1 nocorpus 2>&1 | head -2
ERROR: The required directory "nocorpus" does not exist
```

A seed the parser rejects. If the corpus holds only `GET` lines, the run is clean but it
never enters the `SET` path. The signal to watch is `cov` at the `INITED` line: if it is
barely higher than with no corpus, the seeds are not reaching the code you care about.
````
