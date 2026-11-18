---
id: afl
title: AFL++
summary: "Instrument a program with AFL++'s compiler, seed it with one valid input, run afl-fuzz for a bounded time and read its status screen and the crash it saves."
minutes: 22
objectives:
  - Build an instrumented target with afl-cc and AddressSanitizer
  - Run afl-fuzz with a seed directory and an output directory, bounded in time
  - Read the status screen and replay a saved crash file against the target
sources:
  - title: "AFL++ documentation"
    url: https://aflplus.plus/docs/
  - title: "AFL++ fuzzing in depth"
    url: https://aflplus.plus/docs/fuzzing_in_depth/
  - title: "AddressSanitizer"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
resources:
  - title: "AFL++ environment variables"
    url: https://aflplus.plus/docs/env_variables/
    kind: reference
    note: Every AFL_ variable, including the two this sandbox needs.
---

libFuzzer calls a function inside its own process. That is fast, but it asks you to
write a harness, and it can only fuzz code you can call as a function. **AFL++**
(American Fuzzy Lop, plus plus) comes at the same problem from the outside: it runs your
whole program as a separate process, once per input, and watches what happens. If the
program reads a file or standard input, AFL++ can fuzz it, with no harness at all. Real
projects use both, because they find different bugs, and this lesson shows the AFL++
workflow on the same `rec_parse` you fixed in the last one, with its bug put back.

## How AFL++ works

Three pieces make it fast enough to be useful:

- **Instrumentation.** You compile the target with `afl-cc`, a wrapper around Clang that
  adds coverage counters at every branch. The fuzzer reads those counters back to learn
  which inputs reached new code, just as libFuzzer does.
- **A fork server.** Starting a process per input would cost more than running it. The
  instrumented program starts once, stops at the top of `main`, and the fuzzer asks it to
  `fork` a fresh copy for every input.
- **A queue.** Inputs that reached new code join the queue and are mutated in turn. The
  queue starts with the **seed corpus** you give it: a directory of small, valid inputs.

The program under test is the same `main.c` plus `rec.c` that you built before. `main.c`
reads the file named on the command line, which is what makes it fuzzable by AFL++.

## Build the target

Compile with `afl-cc` the way you would with `clang`. Set `AFL_USE_ASAN=1` to add
AddressSanitizer as well, so a memory bug that would otherwise pass silently aborts the
program:

```console
$ AFL_USE_ASAN=1 afl-cc -std=c23 -g main.c rec.c -o rec_afl
```

A binary built with plain `gcc` or `clang` has no counters, and AFL++ cannot learn
anything from it. `afl-showmap` runs the program once and prints the coverage counters it
touched, so it is also the quickest way to confirm that the build is instrumented:

```console
$ printf '\005hello' > in/seed
$ afl-showmap -o map.txt -- ./rec_afl in/seed 2>&1 | tail -2
[+] Hash of coverage map: d2f64f4d9abbab55
[+] Captured 6 tuples (map size 17, highest value 4, total values 9) in 'map.txt'.
$ cat map.txt
000005:1
000008:1
000010:1
000012:1
000014:4
000015:1
```

Each line is a **tuple**: a branch id and how many times it ran, bucketed. Six branches
were hit. Run the same command on a program built by plain `cc` and it fails before
reading a single input, because there is nothing to talk to:

```console
$ cc -std=c23 -o plain main.c rec.c
$ afl-showmap -o map2.txt -- ./plain in/seed 2>&1 | grep handshake
handshake with the injected code. You can try the following:
[-] PROGRAM ABORT : Fork server handshake failed
```

## Seeds

AFL++ needs a start. Put one small, valid input in a directory:

```console
$ mkdir in
$ printf '\005hello' > in/seed
```

The seed is a length byte `05` and five letters, a frame `rec_parse` accepts. Keep seeds
small and valid: the fuzzer's job is to mutate from "correct" toward "broken", and a seed
the target already crashes on would be a dead start. An empty directory stops the run:

```console
$ afl-fuzz -i empty -o out4 -V 5 -- ./rec_afl @@
[*] Scanning 'empty'...
[-] Looks like there are no valid test cases in the input directory! The fuzzer
    needs one or more test case to start with - ideally, a small file under
    1 kB or so. The cases must be stored as regular files directly in the
    input directory.

[-] PROGRAM ABORT : No usable test cases in 'empty'
         Location : read_testcases(), src/afl-fuzz-init.c:865
```

## Run it

The command line has four parts: `-i` the seed directory, `-o` the output directory,
`-V 12` to stop after twelve seconds (always bound a run), and the target after `--`. The
`@@` in the target's arguments is a placeholder: AFL++ replaces it with the path of the
file holding the current input.

```console
$ AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 afl-fuzz -i in -o out -V 12 -- ./rec_afl @@
```

Two environment variables are in front. AFL++ normally insists that the machine be tuned
for fuzzing: the CPU governor set to `performance`, and crash reports not piped to a
helper program. A sandbox cannot change either, so these two variables tell AFL++ to
carry on anyway. Without the second, it refuses to start:

```console
$ afl-fuzz -i in -o out2 -V 5 -- ./rec_afl @@
[-] Your system is configured to send core dump notifications to an
    external utility. This will cause issues: there will be an extended delay
    between stumbling upon a crash and having this information relayed to the
    fuzzer via the standard waitpid() API.
    If you're just experimenting, set 'AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1'.

[-] PROGRAM ABORT : Pipe at the beginning of 'core_pattern'
         Location : check_crash_handling(), src/afl-fuzz-init.c:2609
```

On your own machine you would fix the cause rather than skip the check.

## The status screen

A run draws a live screen, captured here a few seconds in:

```text
          american fuzzy lop ++4.33c {default} (./rec_afl) [explore]
┌─ process timing ────────────────────────────────────┬─ overall results ────┐
│        run time : 0 days, 0 hrs, 0 min, 7 sec       │  cycles done : 0     │
│   last new find : 0 days, 0 hrs, 0 min, 1 sec       │ corpus count : 6     │
│last saved crash : 0 days, 0 hrs, 0 min, 7 sec       │saved crashes : 1     │
│ last saved hang : none seen yet                     │  saved hangs : 0     │
├─ cycle progress ─────────────────────┬─ map coverage┴──────────────────────┤
│  now processing : 0.0 (0.0%)         │    map density : 35.29% / 41.18%    │
│  runs timed out : 0 (0.00%)          │ count coverage : 51.86 bits/tuple   │
├─ stage progress ─────────────────────┼─ findings in depth ─────────────────┤
│  now trying : havoc                  │ favored items : 1 (16.67%)          │
│ stage execs : 612/3200 (19.12%)      │  new edges on : 2 (33.33%)          │
│ total execs : 662                    │ total crashes : 1 (1 saved)         │
│  exec speed : 82.57/sec (slow!)      │  total tmouts : 354 (0 saved)       │
├─ fuzzing strategy yields ────────────┴─────────────┬─ item geometry ───────┤
│   bit flips : 0/0, 0/0, 0/0                        │    levels : 2         │
│  byte flips : 0/0, 0/0, 0/0                        │   pending : 6         │
│ arithmetics : 0/0, 0/0, 0/0                        │  pend fav : 1         │
│  known ints : 0/0, 0/0, 0/0                        │ own finds : 5         │
│  dictionary : 0/0, 0/0, 0/0, 0/0                   │  imported : 0         │
│havoc/splice : 0/0, 0/0                             │ stability : 100.00%   │
│py/custom/rq : unused, unused, unused, unused       ├───────────────────────┘
│    trim/eff : 33.33%/1, n/a                        │          [cpu000: 21%]
└─ strategy: explore ────────── state: started :-) ──┘
```

You do not need every box. Five matter:

- **corpus count** is the queue: the one seed plus five inputs AFL++ found that reached
  new code.
- **saved crashes** is the number you are here for. One crash, seven seconds in.
- **map density** is how much of the coverage map the target has touched; here 35% of a
  tiny map, because `rec_parse` is tiny.
- **exec speed** is inputs per second. 82 is slow, and the screen says so: ASan makes
  every process start expensive. libFuzzer ran twenty million inputs in eleven seconds on
  this same code, because it never starts a process.
- **cycles done** counts full passes through the queue. A fuzzer that has gone many
  cycles without a "last new find" has run out of ideas, which is the cue to improve the
  seeds.

## What it left behind

Everything goes to the `-o` directory, under a folder named for the fuzzer instance,
`default`:

```console
$ ls out/default
cmdline  crashes  fastresume.bin  fuzz_bitmap  fuzzer_setup  fuzzer_stats  hangs  plot_data  queue  target_hash
$ ls out/default/crashes
README.txt  id:000000,sig:06,src:000000,time:65,execs:11,op:quick,pos:0
$ od -An -tx1 out/default/crashes/id:000000*
 be 68 65 6c
```

`queue/` holds the inputs that reached new code, `hangs/` the ones that ran too long, and
`crashes/` the ones that killed the program. The file name is a record of how it was made:
`sig:06` is signal 6 (`SIGABRT`, which is how ASan stops the program), `src:000000` is the
queue entry it came from, `time:65` is milliseconds into the run and `op:quick` is the
kind of mutation. The four bytes show it: the seed's length byte `05` became `be`, which
is 190, and the rest of the input is too short for that length. The same bug as before.

Replay the file against the target to see the report:

```console
$ ./rec_afl out/default/crashes/id:000000* 2>&1 | grep -E 'ERROR|rec_parse|SUMMARY'
==92117==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x7be676300030 at pc 0x560d97adc702 bp 0x7ffd0858b9b0
    #1 0x560d97b22f9e in rec_parse /home/learner/lab/fuzzing/rec-afl/rec.c:9:5
    #0 0x560d97b22eaf in rec_parse /home/learner/lab/fuzzing/rec-afl/rec.c:5
SUMMARY: AddressSanitizer: stack-buffer-overflow (/home/learner/lab/fuzzing/rec-afl/rec_afl+0xd1701) (BuildId: 4cfda9e5031d6bffc46d489d84110ef577933fb0)
```

This time it is a stack overflow, not the heap read libFuzzer found: AFL++ runs the real
`main`, which reads the file into a 4096-byte stack buffer, so the "input" is no longer a
tight heap block and the overrun shows up at the write into `name` instead. Different
harness, different report, same flaw.

## Choosing between them

| | libFuzzer | AFL++ |
| --- | --- | --- |
| Runs the target | in the fuzzer's process | as a child process per input |
| You write | a function, `LLVMFuzzerTestOneInput` | nothing, or a small `main` that reads a file |
| Speed | millions of inputs per second | hundreds to thousands |
| Best for | library functions and parsers | whole programs, command-line tools |
| Crash handling | stops at the first crash | keeps going and saves every crash |

```quiz
id: afl-at-at
question: What does the `@@` in `afl-fuzz -i in -o out -- ./rec_afl @@` mean?
options:
  - text: AFL++ replaces it with the path of the file holding the current input.
    correct: true
    why: The target reads its input from a file named on the command line, so AFL++ writes each input to a file and substitutes its path.
  - text: It is the path of the seed directory.
    why: The seed directory is `-i`. `@@` stands for the per-run input file.
  - text: It makes AFL++ read the input from standard input.
    why: Without `@@`, AFL++ would feed the input on standard input. With it, the input goes into a file.
  - text: It turns AddressSanitizer on for that run.
    why: ASan is chosen at build time with AFL_USE_ASAN.
explain: "`@@` is a placeholder in the target's command line. AFL++ substitutes the path of the file it just wrote the current input to."
```

```quiz
id: afl-plain-build
question: You build the target with plain `gcc main.c rec.c -o rec_gcc` and run `afl-fuzz` on it. What happens?
options:
  - text: afl-fuzz stops with "No instrumentation detected", because nothing in the binary reports coverage.
    correct: true
    why: Only a binary built with afl-cc carries the coverage counters AFL++ reads.
  - text: It fuzzes normally, because AFL++ instruments binaries as they run.
    why: That needs a separate mode (QEMU or Frida). With a normal run it needs the compiler's instrumentation.
  - text: It finds the same crash, but twice as fast.
    why: Without coverage there is no guidance, and a plain build also lacks ASan.
  - text: It builds an instrumented copy in `out/`.
    why: afl-fuzz never rebuilds your program.
explain: AFL++ learns from coverage counters that afl-cc puts into the binary. A plain build has none, so afl-fuzz refuses it.
```

```quiz
id: afl-crash-name
question: A saved crash is named `id:000003,sig:11,src:000001,time:4210,execs:880,op:havoc`. What does `sig:11` tell you?
options:
  - text: The target died of signal 11, SIGSEGV, an invalid memory access.
    correct: true
    why: The field is the signal number that killed the process. 11 is SIGSEGV; the earlier crash was 6, SIGABRT from ASan.
  - text: It was the eleventh crash found.
    why: The count is in `id:`; this one is the fourth, id 3.
  - text: The input is 11 bytes long.
    why: Nothing in the name records the length.
  - text: It came from the eleventh queue entry.
    why: The queue entry is `src:`, which is 1 here.
explain: The file name records its own history. `sig` is the fatal signal, `src` the queue entry it was mutated from, `op` the mutation and `time` the milliseconds into the run.
```

## Fuzz the target with AFL++

```task
id: afl-run
title: Build, seed and run AFL++
goal: |
  In `~/lab/fuzzing/rec-afl` the parser and its file-reading `main.c` are written, with
  the bug in. Use AFL++ to find it:

  1. Build an instrumented, ASan-enabled program called `rec_afl` from `main.c` and `rec.c`.
  2. Put one valid seed, a length byte of 5 followed by `hello`, in a directory `in/`.
  3. Run `afl-fuzz` for 15 seconds with the output in `out/`.

  Remember the two environment variables for the sandbox, and `-V` to bound the run. Add
  `AFL_NO_UI=1` if you want a plain log instead of the status screen.
hints:
  - "`AFL_USE_ASAN=1 afl-cc -std=c23 -g main.c rec.c -o rec_afl` builds the target."
  - "`printf '\\005hello' > in/seed` writes the seed after `mkdir -p in`."
  - "`AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 afl-fuzz -i in -o out -V 15 -- ./rec_afl @@`"
folder: /home/learner/lab/fuzzing/rec-afl
setup: |
  @include shared/rec.sh
  mk_rec /home/learner/lab/fuzzing/rec-afl
checks:
  - name: rec_afl is built with AFL++ instrumentation
    run: |
      cd /home/learner/lab/fuzzing/rec-afl || exit 1
      printf '\005hello' > /tmp/afl-check-seed
      afl-showmap -q -o /dev/null -- ./rec_afl /tmp/afl-check-seed >/dev/null 2>&1 && echo instrumented
    expect: instrumented
  - name: the seed directory holds valid inputs the target accepts
    run: |
      cd /home/learner/lab/fuzzing/rec-afl || exit 1
      [ -d in ] && [ -n "$(ls in)" ] || exit 1
      for f in in/*; do ./rec_afl "$f" >/dev/null 2>&1 || exit 1; done
      echo seeds ok
    expect: seeds ok
  - name: the run saved at least one crash
    run: |
      cd /home/learner/lab/fuzzing/rec-afl || exit 1
      n=$(ls out/default/crashes 2>/dev/null | grep -c '^id:')
      [ "$n" -ge 1 ] && echo found
    expect: found
  - name: a saved crash reproduces against the target
    run: |
      cd /home/learner/lab/fuzzing/rec-afl || exit 1
      c=$(ls out/default/crashes/id:* 2>/dev/null | head -1)
      [ -n "$c" ] || exit 1
      ./rec_afl "$c" >/dev/null 2>&1
      [ $? -ne 0 ] && echo reproduces
    expect: reproduces
solution: |
  cd /home/learner/lab/fuzzing/rec-afl
  AFL_USE_ASAN=1 afl-cc -std=c23 -g main.c rec.c -o rec_afl
  mkdir -p in
  printf '\005hello' > in/seed
  AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 AFL_NO_UI=1 afl-fuzz -i in -o out -V 15 -- ./rec_afl @@ > /dev/null 2>&1
  ls out/default/crashes
```

````mistakes
Three AFL++ stops, each with its real message.

Starting without the sandbox variables. The refusal is about the machine, not your
program:

```console
$ afl-fuzz -i in -o out2 -V 5 -- ./rec_afl @@
[-] PROGRAM ABORT : Pipe at the beginning of 'core_pattern'
         Location : check_crash_handling(), src/afl-fuzz-init.c:2609
```

Set `AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1` (and `AFL_SKIP_CPUFREQ=1`) in a sandbox.

Fuzzing a binary AFL++ did not build:

```console
$ AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 AFL_NO_UI=1 afl-fuzz -i in -o out3 -V 5 -- ./plain @@
[-] PROGRAM ABORT : No instrumentation detected
         Location : check_binary(), src/afl-fuzz-init.c:3213
```

Rebuild with `afl-cc`.

Pointing `-i` at a directory with no files:

```console
$ afl-fuzz -i empty -o out4 -V 5 -- ./rec_afl @@
[-] PROGRAM ABORT : No usable test cases in 'empty'
         Location : read_testcases(), src/afl-fuzz-init.c:865
```

Give it a seed.
````
