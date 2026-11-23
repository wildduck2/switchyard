---
id: minimizing
title: Minimizing a crash
summary: "Shrink a 106-byte crashing input to the 21 bytes that matter with libFuzzer's minimizer, read what is left and keep it as a regression test."
minutes: 18
objectives:
  - Reduce a crashing input with -minimize_crash and know when it has stopped
  - Read a minimized input to see what the bug actually needs
  - Keep the minimized crash as a regression test that fails before the fix and passes after
sources:
  - title: "libFuzzer: Minimizing a crash input"
    url: https://llvm.org/docs/LibFuzzer.html#minimizing-a-crash
  - title: "AddressSanitizer"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
  - title: "AFL++ fuzzing in depth: minimizing"
    url: https://aflplus.plus/docs/fuzzing_in_depth/
resources:
  - title: "Delta debugging"
    url: https://en.wikipedia.org/wiki/Delta_debugging
    kind: article
    note: The general idea behind every input minimizer, a bug report's best friend.
---

A fuzzer finds a crash by accident, so the input it saves is full of accidents: bytes
the mutator happened to leave behind, padding that has nothing to do with the bug. The
file in front of you can be a hundred bytes of which four matter. You cannot see which
four by looking, and neither can the developer you send the bug to. *Minimizing*, also
called shrinking or test case reduction, removes everything that is not needed for the
crash, and what remains is the bug stated as simply as it can be.

## A crash with noise in it

Here is a crashing input for the `SET`, `GET` and `DEL` parser from the last lesson, 106
bytes long. The task at the end of this lesson sets up `~/lab/fuzzing/kv-min` with the
parser and this input as `crash.bin`, and these captures ran there on an Arm host. Build
the fuzz target first:

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
$ wc -c crash.bin
106 crash.bin
$ od -An -c crash.bin
   S   E   T       s   e   s   s   i   o   n   -   t   o   k   e
   n   -   0   0   ;   s   e   s   s   i   o   n   -   t   o   k
   e   n   -   0   1   ;   s   e   s   s   i   o   n   -   t   o
   k   e   n   -   0   2   ;   s   e   s   s   i   o   n   -   t
   o   k   e   n   -   0   3   ;   s   e   s   s   i   o   n   -
   t   o   k   e   n   -   0   4   ;   s   e   s   s   i   o   n
   -   t   o   k   e   n   -   0   5   ;
$ ./kv_fuzz crash.bin 2>&1 | grep -E "WRITE|kv_exec"
WRITE of size 102 at 0xfbff99700030 thread T0
    #1 0xaaaad19351a4 in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:23:9
    #0 0xaaaad1934e3c in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:14
```

`od -An -c` prints each byte as a character, with `\0` and octal escapes for the
unprintable ones. The input is the verb `SET`, a space, and a long value. ASan says the
write was 102 bytes into a 16-byte buffer. The crash is real, and the question is which
parts of the 106 bytes it needs.

## Let the fuzzer shrink it

libFuzzer has a minimizer built in. Give it the crashing file and tell it where to write
the result:

```console
$ ./kv_fuzz -minimize_crash=1 -runs=5000 -exact_artifact_path=min.bin crash.bin 2>&1 | grep -E 'minimizing crash input|failed to minimize'
CRASH_MIN: minimizing crash input: 'crash.bin' (106 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (79 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (48 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (38 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (35 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (31 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (28 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (24 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (22 bytes)
CRASH_MIN: minimizing crash input: 'min.bin' (21 bytes)
CRASH_MIN: failed to minimize beyond min.bin (21 bytes), exiting
```

The three options do three jobs. `-minimize_crash=1` switches the engine from fuzzing to
minimizing, `-runs=5000` is how many attempts it makes at each round (more attempts, a
better chance of a smaller result), and `-exact_artifact_path=min.bin` is where the
result goes. The log is the algorithm. Each round tries to delete bytes or replace them
with simpler ones, and keeps a change only if the program still crashes. It stops when a
whole round makes no progress, `failed to minimize beyond min.bin (21 bytes)`. That is a
local minimum, not a proof that nothing smaller exists, which is why the run count
matters. The steps differ from run to run, but the result is stable on this input. Ten
runs of it gave 21 bytes every time.

## Read the result

```console
$ od -An -c min.bin
   S   E   T       s   e   o   n   o   k   e   n   s   i   o  \0
  \0  \0  \0   k   e
$ ./kv_fuzz min.bin 2>&1 | grep -E "WRITE|kv_exec"
WRITE of size 17 at 0xfbffafd00030 thread T0
    #1 0xaaaaab0551a4 in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:23:9
    #0 0xaaaaab054e3c in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:14
```

Twenty-one bytes, `SET`, a space, and seventeen bytes of rubbish. The minimizer has chopped
the readable `session-token` text into scraps and zero bytes, which tells you the content
of the value does not matter. Only two facts do. The verb is `SET`, and the value is
seventeen bytes long, one more than the 16-byte `slot`. The report agrees:
`WRITE of size 17`. A developer reading `min.bin` sees the boundary at once. A reader of
the 106-byte file sees a mess.

You can confirm the boundary without any tool but `head`, which cuts a file to its first
N bytes. Twenty-one bytes still crash and twenty do not, since `SET ` is 4 bytes and 20
bytes leaves a value of exactly 16:

```console
$ head -c 21 crash.bin > c21.bin; head -c 20 crash.bin > c20.bin
$ ./kv_fuzz c21.bin >/dev/null 2>&1; echo "21 bytes: exit $?"
21 bytes: exit 1
$ ./kv_fuzz c20.bin >/dev/null 2>&1; echo "20 bytes: exit $?"
20 bytes: exit 0
```

That is a minimizer in miniature, and it is the idea behind all of them. Change the input,
rerun, and keep the change if the failure survives.

## Why the sanitizer stays on

Run the 21-byte file through the ordinary build `cy-run` makes, GCC with Ubuntu's default
stack protector and no sanitizer:

```console
$ cy-run . min.bin
*** stack smashing detected ***: terminated
[1]    171117 abort      cy-run . min.bin
$ echo $?
134
```

On this Arm host the stack protector caught it, because GCC for Arm puts the canary right
after `slot`, so even one byte too many lands on it. On x86-64 the same build printed
`handled 17` and exited 0, and nothing noticed the overrun. This is the undefined behavior
of the earlier modules, behaving differently on each machine. A minimal reproducer is the
case where an unsanitized build is most likely to hide the bug, since a big overrun
tramples something visible and a small one may not, and even when the protector fires it
says only that the stack was smashed, not where. Replay and minimize with the same
sanitized fuzz build that found it.

## Keep it as a regression test

A minimized crash is the best regression test the bug will ever get: tiny, deterministic
and specific. Commit it, and a `tests/crashes/` folder next to the code is a common home,
then replay it as part of the ordinary build. Fix the parser first, in `kv.c`:

```c
    case VERB_SET: {
        char slot[16];
        if (n > sizeof slot) return -1;
        memcpy(slot, arg, n);
```

Then rebuild and replay. The minimized file and the original both run clean.

```console
$ clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
$ ./kv_fuzz min.bin 2>&1 | grep Executed
Executed min.bin in 0 ms
$ ./kv_fuzz min.bin >/dev/null 2>&1; echo "exit $?"
exit 0
$ ./kv_fuzz crash.bin >/dev/null 2>&1; echo "exit $?"
exit 0
```

The same file failed before the fix and passes after, which is the definition of a
regression test. To shrink a whole corpus instead of one crash, libFuzzer has `-merge=1`
and AFL++ has `afl-cmin`, and for one crashing file AFL++ has `afl-tmin`. They do the same
job from the other side, keeping the inputs that matter and dropping the rest.

```quiz
id: why-minimize
question: Why minimize a crash before reporting it or fixing it?
options:
  - text: The smallest input that still crashes shows what the bug needs and nothing else, and makes a better regression test.
    correct: true
    why: Everything the minimizer removed was noise. What remains is the cause, stated as plainly as the input can state it.
  - text: A smaller input makes the program run faster after the fix.
    why: The fix is in the code, not the input. The input is only evidence.
  - text: The fuzzer refuses to replay a crash file until it has been minimized.
    why: Replay works on any file. Minimizing is optional.
  - text: Minimizing proves the crash is not a false positive.
    why: A sanitizer report is not a false positive just because the input is large. Minimizing is about clarity.
explain: A minimized input removes the accidents of how the fuzzer found the bug, leaving the facts that cause it. That is clearer to read and a tighter test.
```

```quiz
id: boundary-trace
question: "`kv_exec` has `char slot[16]` and copies the whole value after `SET `. A file is `SET ` followed by exactly 16 bytes. Under ASan, what happens?"
options:
  - text: "Nothing: the copy fills the array and stops at its end, and the call returns normally."
    correct: true
    why: Sixteen bytes into a 16-byte array is in bounds. The 21-byte file, with 17, was the first to overflow.
  - text: A stack-buffer-overflow, because the copy has no room for a terminating NUL.
    why: memcpy copies exactly n bytes and writes no terminator, so 16 bytes fit.
  - text: Undefined behaviour that ASan may or may not report.
    why: There is no undefined behaviour here. The write is within the array.
  - text: A heap-buffer-overflow in `memcpy`.
    why: "`slot` is on the stack, and the copy stays inside it."
explain: Sixteen bytes exactly fills `slot`. The minimized crash needed seventeen, which is why `head -c 20` was clean and `head -c 21` was not.
```

```quiz
id: minimizer-stop
question: "libFuzzer's minimizer prints `failed to minimize beyond min.bin (21 bytes), exiting`. What does that mean?"
options:
  - text: A full round of attempts found no smaller input that still crashes. The result is a local minimum, and more attempts might shave further.
    correct: true
    why: It stops when a whole round makes no progress. That is not a proof that nothing smaller exists.
  - text: The minimizer ran out of memory.
    why: It reports that separately. "failed to minimize beyond" is a normal way to finish.
  - text: The crash no longer reproduces, so min.bin is not a valid crash input.
    why: The file was only kept because it still crashed. The message is about further shrinking.
  - text: 21 is the proven smallest possible crashing size.
    why: The minimizer is a search, not a proof. A larger -runs may find smaller.
explain: The minimizer removes bytes while the crash survives. When no attempt in a full round makes it smaller, it stops and reports where it got to.
```

## Shrink a crash

```task
id: shrink-crash
title: Minimize the crashing input
goal: |
  In `~/lab/fuzzing/kv-min` the parser, its harness (`fuzz/fuzz.c`) and a 106-byte crashing
  input `crash.bin` are already there. Build the fuzzer, then minimize the crash into
  `min.bin`:

  ```
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
  ./kv_fuzz -minimize_crash=1 -runs=5000 -exact_artifact_path=min.bin crash.bin
  ```

  `min.bin` must still crash the parser and be much smaller than `crash.bin`. Look at it
  with `od -An -c min.bin`: what two things does it say the bug needs?
hints:
  - "Build the fuzzer binary first. The minimizer is the same program you fuzz with, run with different options."
  - "`-exact_artifact_path=min.bin` sends the result to `min.bin` instead of a `minimized-from-...` name."
  - "If the result is still large, run it again on `min.bin` itself, or raise `-runs`."
folder: /home/learner/lab/fuzzing/kv-min
setup: |
  @include shared/kv.sh
  mk_kv /home/learner/lab/fuzzing/kv-min
  mk_kv_crash /home/learner/lab/fuzzing/kv-min
checks:
  - name: min.bin still crashes the parser
    run: |
      cd /home/learner/lab/fuzzing/kv-min || exit 1
      [ -f min.bin ] || exit 1
      clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o /tmp/kv-min-check 2>/dev/null || { echo build failed; exit 1; }
      /tmp/kv-min-check min.bin 2>&1 | grep -q 'in kv_exec' && echo min.bin crashes
    expect: min.bin crashes
  - name: it is far smaller than the original
    run: |
      cd /home/learner/lab/fuzzing/kv-min || exit 1
      [ -f min.bin ] || exit 1
      s=$(wc -c < min.bin)
      [ "$s" -ge 1 ] && [ "$s" -le 24 ] && echo small
    expect: small
  - name: it still starts with the verb SET
    run: |
      cd /home/learner/lab/fuzzing/kv-min || exit 1
      [ -f min.bin ] || exit 1
      [ "$(head -c 4 min.bin)" = "SET " ] && echo verb kept
    expect: verb kept
solution: |
  cd /home/learner/lab/fuzzing/kv-min
  clang -std=c23 -g -fsanitize=fuzzer,address fuzz/fuzz.c kv.c -o kv_fuzz
  ./kv_fuzz -minimize_crash=1 -runs=5000 -exact_artifact_path=min.bin crash.bin > /dev/null 2>&1
  wc -c min.bin
  od -An -c min.bin
```

````mistakes
Two ways minimizing goes quietly wrong.

Minimizing with a build that does not crash. The minimizer needs the failure to reproduce.
Run it against the unsanitized program and it cannot tell a good deletion from a bad one,
because every input "passes". Always give it the same `fuzzer,address` build that found
the crash, and check first that the file crashes:

```console
$ ./kv_fuzz crash.bin 2>&1 | grep -E "WRITE|kv_exec"
WRITE of size 102 at 0xfbff99700030 thread T0
    #1 0xaaaad19351a4 in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:23:9
    #0 0xaaaad1934e3c in kv_exec /home/learner/lab/fuzzing/kv-min/kv.c:14
```

Trusting an unsanitized replay. On x86-64 the 21-byte file made the ordinary build print
a perfectly normal result, `handled 17`, and on Arm the stack protector only happened to
catch it. "It did not crash" is the answer you get from the build that cannot see the
bug. Replay a
crash with the sanitizer on, or you may close a real bug as "cannot reproduce".
````
