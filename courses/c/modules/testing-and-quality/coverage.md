---
id: coverage
title: Coverage
summary: "Measure which lines and branches your tests actually run, with gcov for GCC builds and llvm-cov for Clang builds, and read the gaps the reports point at."
minutes: 18
objectives:
  - Build with coverage, run the tests, and read a gcov annotated source
  - Tell line coverage from branch coverage, and see why 100% lines can still miss a branch
  - Produce the same measurement with clang and llvm-cov
sources:
  - title: "GCC: gcov, a test coverage program"
    url: https://gcc.gnu.org/onlinedocs/gcc/Gcov.html
  - title: "Clang: Source-based code coverage"
    url: https://clang.llvm.org/docs/SourceBasedCodeCoverage.html
  - title: "llvm-cov command guide"
    url: https://llvm.org/docs/CommandGuide/llvm-cov.html
resources:
  - title: "GCC: program instrumentation options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
    kind: reference
    note: What `--coverage` expands to, and the other instrumentation flags near it.
---

A passing test suite tells you the code you tested is right. It says nothing about the code you
forgot to test. **Coverage** is the measurement that fills that gap: build the program with
instrumentation, run the tests, and the tools report which lines and branches actually executed.
The uncovered ones are the lines no test exercised, which is exactly where a bug can hide in
plain sight. This lesson measures the `parse_port` function from the first lesson, using both
compilers' tools.

## gcov: coverage for a GCC build

GCC's coverage flag is **`--coverage`**, which instruments the build to record how often each
line runs. It writes a `.gcno` notes file when it compiles and a `.gcda` data file when the
program exits. The companion tool **`gcov`** reads both and annotates the source. Start with a
deliberately thin test that checks only valid ports, so the error paths never run:

```c
// test_partial.c
#include "t.h"
#include "parse_port.h"
int main(void) {
    CHECK(parse_port("8080") == 8080);
    CHECK(parse_port("0") == 0);
    return SUMMARY();
}
```

```console
$ gcc --coverage -std=c23 -c parse_port.c
$ gcc --coverage -std=c23 -c test_partial.c
$ gcc --coverage parse_port.o test_partial.o -o test_cov
$ ./test_cov >/dev/null
$ gcov -b parse_port.c
File 'parse_port.c'
Lines executed:72.73% of 11
Branches executed:100.00% of 12
Taken at least once:58.33% of 12
No calls
Creating 'parse_port.c.gcov'
```

`gcov` wrote `parse_port.c.gcov`, the source with a count in front of each line. The `-b` flag
added the branch lines. Here is the body:

```text
        2:    3:int parse_port(const char *s) {
        2:    4:    if (s == nullptr || *s == '\0')
branch  0 taken 100% (fallthrough)
branch  1 taken 0%
branch  2 taken 0% (fallthrough)
branch  3 taken 100%
    #####:    5:        return -1;
        2:    6:    long v = 0;
        7:    7:    for (const char *p = s; *p; p++) {
branch  0 taken 71%
branch  1 taken 29% (fallthrough)
        5:    8:        if (*p < '0' || *p > '9')
branch  0 taken 100% (fallthrough)
branch  1 taken 0%
branch  2 taken 0% (fallthrough)
branch  3 taken 100%
    #####:    9:            return -1;
        5:   10:        v = v * 10 + (*p - '0');
        5:   11:        if (v > 65535)
branch  0 taken 0% (fallthrough)
branch  1 taken 100%
    #####:   12:            return -1;
        -:   13:    }
        2:   14:    return (int)v;
```

The left column is the count. A number is how many times the line ran, `-` marks a line with no
executable code, and **`#####`** marks a line that never ran at all. The three `#####` lines are
the three `return -1` statements: this test only passed valid ports, so no error path fired.
That is the report doing its job, pointing straight at the untested behaviour.

## Lines are not branches

Add the missing cases, an empty string, an overflow, a non-digit, a null, and run again:

```console
$ gcov -b parse_port.c
File 'parse_port.c'
Lines executed:100.00% of 11
Branches executed:100.00% of 12
Taken at least once:83.33% of 12
No calls
```

Every line now runs, so **line coverage** is 100%. But look at the last number: `Taken at least
once: 83.33%`. That is **branch coverage**, and it is lower. A line like `if (s == nullptr || *s
== '\0')` is one line but several branches, one for each way the condition can go. The tests ran
the line, but never with `s` actually null, so the `s == nullptr` branch stayed untaken:

```text
        6:    4:    if (s == nullptr || *s == '\0')
branch  0 taken 100% (fallthrough)
branch  1 taken 0%
```

`branch 1 taken 0%` is the null case nobody tested. This is the central lesson of coverage: 100%
of lines is not 100% of behaviour. Branch coverage is the stricter measure, and chasing it to
100% forces a test for every way each decision can go.

## llvm-cov: coverage for a Clang build

Clang measures coverage differently, and more precisely: it maps counts to regions of the source,
not just lines. You build with two flags, run with an environment variable naming the raw data
file, merge the raw data, then report. The flags are **`-fprofile-instr-generate`** (count at run
time) and **`-fcoverage-mapping`** (record which code each count belongs to):

```console
$ clang -std=c23 -fprofile-instr-generate -fcoverage-mapping parse_port.c test_partial.c -o llcov
$ LLVM_PROFILE_FILE=port.profraw ./llcov >/dev/null
$ llvm-profdata merge -sparse port.profraw -o port.profdata
$ llvm-cov report ./llcov -instr-profile=port.profdata parse_port.c
Filename                                                        Regions    Missed Regions     Cover   Functions  Missed Functions  Executed       Lines      Missed Lines     Cover    Branches   Missed Branches     Cover
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
/home/learner/lab/testing-and-quality/coverage/parse_port.c          17                 3    82.35%           1                 0   100.00%          13                 3    76.92%          12                 5    58.33%
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
TOTAL                                                                17                 3    82.35%           1                 0   100.00%          13                 3    76.92%          12                 5    58.33%
```

The report gives region, line and branch coverage at once (this is the thin test again, so the
numbers match gcov's gaps: `Lines` 76.92% and `Branches` 58.33% are the same gaps as before). To see the gaps in context, `llvm-cov show` prints the source with a
count per line, and a `0` is llvm-cov's `#####`:

```console
$ llvm-cov show ./llcov -instr-profile=port.profdata parse_port.c
    3|      2|int parse_port(const char *s) {
    4|      2|    if (s == nullptr || *s == '\0')
    5|      0|        return -1;
    6|      2|    long v = 0;
    7|      7|    for (const char *p = s; *p; p++) {
    8|      5|        if (*p < '0' || *p > '9')
    9|      0|            return -1;
   10|      5|        v = v * 10 + (*p - '0');
   11|      5|        if (v > 65535)
   12|      0|            return -1;
   13|      5|    }
   14|      2|    return (int)v;
```

The first column is the line number, the second the execution count. The three `0` lines are the
same three error returns gcov flagged. The two tools agree; which you reach for depends on which
compiler built the program. One caution: coverage is only meaningful on an unoptimized build. At
`-O2` the optimizer merges and moves code, so counts stop lining up with your source.

```quiz
id: hash-meaning
question: In a `gcov` annotated file, a line is marked `#####`. What does that mean?
options:
  - text: The line holds executable code that never ran during the instrumented run.
    correct: true
    why: "`#####` marks executable lines with a zero count: code no test reached."
  - text: The line has no executable code, such as a brace or a declaration.
    why: That line is marked `-`, not `#####`.
  - text: The line ran but one of its branches was never taken.
    why: An untaken branch shows under the line as `branch N taken 0%`; the line count itself is nonzero.
  - text: The line was optimized away by the compiler.
    why: Coverage builds are unoptimized; `#####` means reached-zero-times, not removed.
explain: "`#####` is a reached-zero-times executable line. It is the uncovered code your tests never ran."
```

```quiz
id: trace-line-vs-branch
question: "A function is `int f(int x){ if (x > 0 || x == -1) return 1; return 0; }`. A test calls `f(5)` and `f(0)` only. gcov reports 100% lines executed. Is every branch taken?"
options:
  - text: "No. Both returns run, so all lines are covered, but `x == -1` is never the deciding branch, so branch coverage is below 100%."
    correct: true
    why: "`f(5)` takes the first operand true; `f(0)` makes both operands false and returns 0. The `x == -1` branch is never the one that decides, so it stays untaken though every line ran."
  - text: "Yes. 100% line coverage means every branch was taken."
    why: Line coverage counts lines, not the ways each condition can go; a short-circuit `||` hides an untaken branch behind a covered line.
  - text: "No, and the uncovered line would show as `#####`."
    why: Every line did run, so none is `#####`; the gap is a branch, shown as `taken 0%`, not a line.
  - text: "Yes, because `||` is a single branch."
    why: "`||` is two branches; `x == -1` is a separate decision the tests never exercised."
explain: Line coverage can reach 100% while a branch inside a compound condition stays untaken. Branch coverage is the measure that catches it.
```

## Close the coverage gap

```task
id: cover-parse-port
title: Write tests until no line is uncovered
goal: |
  `~/lab/testing-and-quality/coverage` has a correct `parse_port.c`, its header, the `t.h`
  framework, and a `test.c` that checks only two valid ports. Built with `--coverage`, that test
  leaves the three `return -1` error lines marked `#####`.

  Add checks to `test.c` until every line of `parse_port.c` runs: exercise the empty string, a
  value over 65535, a non-digit, and a null pointer, as well as valid ports. The check builds
  with `--coverage`, runs your tests, and passes only when `parse_port.c` has zero uncovered
  lines and your tests all pass.
hints:
  - "Each `return -1` sits on its own line, so a line stays `#####` until a test drives `parse_port` down that path."
  - "The four error paths are: `nullptr`, the empty string `\"\"`, a non-digit like `\"8a\"`, and an overflow like `\"70000\"`."
folder: /home/learner/lab/testing-and-quality/coverage
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/coverage
  cd /home/learner/lab/testing-and-quality/coverage
  [ -f parse_port.h ] || cat > parse_port.h <<'C'
  #ifndef PARSE_PORT_H
  #define PARSE_PORT_H
  int parse_port(const char *s);   /* 0..65535, or -1 if s is not a valid port */
  #endif
  C
  [ -f parse_port.c ] || cat > parse_port.c <<'C'
  #include "parse_port.h"

  int parse_port(const char *s) {
      if (s == nullptr || *s == '\0')
          return -1;
      long v = 0;
      for (const char *p = s; *p; p++) {
          if (*p < '0' || *p > '9')
              return -1;
          v = v * 10 + (*p - '0');
          if (v > 65535)
              return -1;
      }
      return (int)v;
  }
  C
  [ -f t.h ] || cat > t.h <<'C'
  #ifndef T_H
  #define T_H
  #include <stdio.h>
  static int t_checks = 0;
  static int t_failed = 0;
  #define CHECK(cond)                                                     \
      do {                                                                \
          t_checks++;                                                     \
          if (!(cond)) {                                                  \
              t_failed++;                                                 \
              printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);      \
          }                                                               \
      } while (0)
  #define SUMMARY()                                                       \
      (printf("%d checks, %d failed\n", t_checks, t_failed), t_failed ? 1 : 0)
  #endif
  C
  [ -f test.c ] || cat > test.c <<'C'
  #include "t.h"
  #include "parse_port.h"

  int main(void) {
      CHECK(parse_port("8080") == 8080);
      CHECK(parse_port("0") == 0);
      /* TODO: add checks for the empty string, an overflow, a non-digit and a null */
      return SUMMARY();
  }
  C
checks:
  - name: every line of parse_port.c is covered and the tests pass
    run: |
      cd /home/learner/lab/testing-and-quality/coverage || exit 1
      d=$(mktemp -d)
      cp parse_port.c parse_port.h t.h test.c "$d"/ 2>/dev/null
      cd "$d"
      gcc --coverage -std=c23 -c parse_port.c >/dev/null 2>&1
      gcc --coverage -std=c23 -c test.c >/dev/null 2>&1
      gcc --coverage parse_port.o test.o -o cov >/dev/null 2>&1
      ./cov > out.txt 2>&1
      gcov parse_port.c >/dev/null 2>&1
      n=$(grep -c '#####' parse_port.c.gcov)
      pass=$(grep -c ', 0 failed' out.txt)
      cd /home/learner && rm -rf "$d"
      if [ "$n" = 0 ] && [ "$pass" = 1 ]; then echo ok; else echo "uncovered=$n pass=$pass"; fi
    expect: ok
solution: |
  cd /home/learner/lab/testing-and-quality/coverage
  cat > test.c <<'C'
  #include "t.h"
  #include "parse_port.h"

  int main(void) {
      CHECK(parse_port("8080") == 8080);
      CHECK(parse_port("0") == 0);
      CHECK(parse_port("65535") == 65535);
      CHECK(parse_port("") == -1);
      CHECK(parse_port("70000") == -1);
      CHECK(parse_port("8a") == -1);
      CHECK(parse_port(nullptr) == -1);
      return SUMMARY();
  }
  C
  gcc --coverage -std=c23 parse_port.c test.c -o cov && ./cov
```

````mistakes
Running `gcov` before the instrumented build, or in the wrong directory, reports nothing useful
because the `.gcno` notes and `.gcda` data are not there:

```console
$ gcov parse_port.c
parse_port.gcno:cannot open notes file
parse_port.gcda:cannot open data file, assuming not executed
No executable lines
```

`gcov` needs the `.gcno` from a `--coverage` compile and the `.gcda` from a run, both beside the
source. A stale `.gcda` is the opposite trap: the data file accumulates counts across runs, so an
old one left in place folds a deleted test's counts into the new report. When numbers stop making
sense, clear the coverage data and start clean with `rm -f *.gcda *.gcno *.gcov`.

Chasing a coverage percentage for its own sake is the other trap. A test that calls a function
and asserts nothing lifts the number without testing anything. Coverage tells you what you did
*not* test; it cannot tell you that what you did test was checked.
````
