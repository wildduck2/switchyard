---
id: profiling-with-perf
title: "Profiling with perf"
summary: "Finding where a program spends its CPU: what sampling is, counting with perf stat, sampling with perf record, reading the result with perf report and perf annotate, watching a whole machine with perf top, and drawing a flame graph from the stacks."
minutes: 40
objectives:
  - Say what a sampling profiler does, and how much it costs
  - Count events with `perf stat`
  - Sample where a program spends its CPU with `perf record`, and read it with `perf report` and `perf annotate`
  - Say why a program needs frame pointers and symbols to be profiled well
  - Draw a sample as a flame graph, and read one
sources:
  - title: "perf-stat(1)"
    url: https://man7.org/linux/man-pages/man1/perf-stat.1.html
  - title: "perf-record(1)"
    url: https://man7.org/linux/man-pages/man1/perf-record.1.html
  - title: "perf-report(1)"
    url: https://man7.org/linux/man-pages/man1/perf-report.1.html
  - title: "perf-top(1)"
    url: https://man7.org/linux/man-pages/man1/perf-top.1.html
  - title: "Flame Graphs"
    url: https://www.brendangregg.com/flamegraphs.html
resources:
  - title: "perf Examples"
    url: https://www.brendangregg.com/perf.html
    kind: guide
    note: "One-liners for nearly everything perf can do."
  - title: "FlameGraph"
    url: https://github.com/brendangregg/FlameGraph
    kind: tool
    note: "The scripts this lesson uses to draw the graph."
---

## From which program to which line

`top` says that a program is using a whole CPU. It can't say what the program is doing with it. A **profiler** can. `perf` is the one built into the kernel's source tree, and it works on any program, with no change and no restart.

It works by **sampling**: 99 times a second, the kernel stops whichever CPU is running, writes down what function it was in and how it got there, and lets it carry on. Functions that use a lot of time get caught a lot. Nothing's being timed, so a sample at 99 Hz costs very little, and you can run it in production. The odd number is deliberate, as a round number can fall into step with something that happens exactly 100 times a second, and then you'd only ever see that one thing.

`perf` lives in the virtual machine here, with its own kernel. It's tied to a kernel version, so you may need `linux-tools-$(uname -r)` on your own machines:

```console runnable
$ vm

$ perf --version
perf version 7.0.14

$ cat /proc/sys/kernel/perf_event_paranoid
4
```

Ubuntu sets `perf_event_paranoid` to 4, which stops ordinary users profiling anything at all, because the counters can leak information across programs. So this lesson uses `sudo`. On your own machine, you could lower it for a while with `sysctl`.

## A program to profile

This program does three things in a loop, and it's hard to guess by reading it which takes longest:

```sh runnable
mkdir -p ~/lab/perf && cd ~/lab/perf
cat > busy.c <<'EOD'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define N 20000

static unsigned long hash_record(const char *s) {
    unsigned long h = 5381;
    while (*s)
        h = h * 33 + (unsigned char)*s++;
    return h;
}

static int compare(const void *a, const void *b) {
    return strcmp(a, b);
}

static void sort_records(char (*r)[32]) {
    qsort(r, N, 32, compare);
}

static unsigned long checksum_records(char (*r)[32]) {
    unsigned long total = 0;
    for (int round = 0; round < 120; round++)
        for (int i = 0; i < N; i++)
            total += hash_record(r[i]);
    return total;
}

static void fill_records(char (*r)[32], unsigned seed) {
    for (int i = 0; i < N; i++)
        snprintf(r[i], 32, "record-%u-%d", seed * (i + 1), i);
}

int main(void) {
    char (*r)[32] = malloc(N * 32);
    unsigned long total = 0;
    for (unsigned seed = 1; seed <= 8; seed++) {
        fill_records(r, seed);
        sort_records(r);
        total += checksum_records(r);
    }
    printf("%lu\n", total);
    free(r);
    return 0;
}
EOD
gcc -g -O1 -fno-inline -fno-omit-frame-pointer -mno-omit-leaf-frame-pointer -o busy busy.c
```

Four of those compile flags are for the profiler:

| Flag | Gives |
| --- | --- |
| `-g` | Debug information, so `perf` can match an address to a line of source |
| `-fno-omit-frame-pointer` | Keeps a register that links each function's stack frame to the one before, so `perf` can walk the stack |
| `-mno-omit-leaf-frame-pointer` | Asks for the same in functions that call no others. gcc still leaves it out of one that needs no stack at all, such as `hash_record` here, and you'll see below what that costs |
| `-fno-inline` | Keeps every function a function of its own. Even at `-O1`, gcc copies a `static` function that is called from only one place into its caller, and then the profile names only the caller |

Most distributions now compile their packages with frame pointers for this reason. Where they don't, `--call-graph dwarf` can rebuild the stack another way, at the cost of much bigger files, as you'll see.

## Counting: perf stat

`perf stat` counts events while a program runs and adds them up. It's the profiler's version of `time`:

```console runnable
$ cd ~/lab/perf

$ sudo perf stat ./busy
3012805397958384664

 Performance counter stats for './busy':

               367      context-switches                 #     70.8 cs/sec  cs_per_second
                 2      cpu-migrations                   #      0.4 migrations/sec  migrations_per_second
               535      page-faults                      #    103.2 faults/sec  page_faults_per_second
           5184.80 msec task-clock                       #      0.9 CPUs  CPUs_utilized
   <not supported>      cpu-cycles                       #      nan GHz  cycles_frequency

       5.924798185 seconds time elapsed

       4.944866000 seconds user
       0.313131000 seconds sys
```

Each line is a count, then after the `#` a rate worked out from it, with the name of the metric that worked it out. `<not supported>` is the VM speaking. `cpu-cycles` comes from a counter in the real CPU's **performance monitoring unit**, and this CPU is emulated, so it has none. Anything the kernel counts itself, like `task-clock` and `page-faults`, works everywhere. On real hardware, or a cloud machine that exposes them, you'd see cycles and instructions and how many instructions finish per cycle, which says much about whether a program is doing real work or stalling on memory. `perf list` shows what a machine offers.

## Sampling: perf record

`perf record` runs the program and writes what it caught to `perf.data`:

```console runnable
$ sudo perf record -F 99 -g -e cpu-clock -- ./busy
3012805397958384664
[ perf record: Woken up 1 times to write data ]
[ perf record: Captured and wrote 0.060 MB perf.data (478 samples) ]
```

| Option | Means |
| --- | --- |
| `-F 99` | 99 samples a second |
| `-g` | Record the call stack, not only the current function |
| `-e cpu-clock` | Sample on a timer. On real hardware, you'd leave this out and it'd use cycles |
| `-p PID` | Attach to a running program |
| `-a` | Sample everything on the machine |

For a program that's already running, attach for a while. This writes no output until the `sleep` finishes:

```console
$ sudo perf record -F 99 -g -p 2841 -- sleep 30
```

## Reading it: perf report

`perf report` opens a full-screen browser, and `--stdio` prints instead. `--sort symbol` gives one line for each function, with its share of the samples, and `--no-children` counts only time spent in a function itself:

```console runnable
$ sudo perf report --stdio --no-children --sort symbol -g none 2>/dev/null | grep -v '^#' | grep . | head -n 8
    57.53%  [.] hash_record            -      -
    16.53%  [.] checksum_records       -      -
     8.79%  [.] 0x0000000000199fff     -      -
     1.05%  [.] 0x0000000000064d20     -      -
     0.63%  [.] compare                -      -
     0.63%  [k] kernel_init_pages      -      -
     0.63%  [.] 0x0000000000064d68     -      -
     0.63%  [.] 0x000000000006ddfc     -      -
```

`[.]` is user code, and `[k]` is the kernel. The two `-` columns at the end are `IPC`, instructions per cycle, and how much of the code that figure covers. `perf` fills them in only from the CPU's records of the branches it took, which an emulated CPU doesn't keep.

The bare addresses, such as `0x0000000000199fff`, are places in the C library. Ubuntu's `libc.so.6` carries the names of the functions it exports, but not of the internal ones that do much of the work, such as the copy of `strcmp` it picks for this CPU, so `perf` can only say where in the file a sample landed. The library's debug symbols, in the `libc6-dbg` package, would name them; this machine has no network to fetch it, and the program's own functions are the ones that matter here.

So the checksum's inner function takes most of the time, and the checksum itself the next largest share. If you'd guessed the sort, as most people do, that's the case for measuring first, as the next report shows.

**Self time** and **total time** answer different questions:

| Mode | Counts | Answers |
| --- | --- | --- |
| `--no-children` | Time in the function itself | Which function is doing the work? |
| `--children`, the default | Time in it and everything it calls | Which part of the program costs the most? |

`main` has nearly no self time, and nearly 100% with children. The first column is the total, the second the self time. The C library's start-up functions, which call `main`, would top the list too, so `grep` keeps only the program's own:

```console runnable
$ sudo perf report --stdio --children --sort symbol -g none 2>/dev/null | grep -E '\] (main|hash_record|[a-z]+_records) '
    99.16%     0.00%  [.] main                             -      -
    57.74%    57.53%  [.] hash_record                      -      -
    16.53%    16.53%  [.] checksum_records                 -      -
    12.97%     0.00%  [.] sort_records                     -      -
    11.51%     0.21%  [.] fill_records                     -      -
```

The sort costs about an eighth of the program: hours spent making it faster would have bought little. But one line is wrong. Every call to `hash_record` comes from `checksum_records`, so the checksum's total should include all of `hash_record`'s time, and it's no more than its own.

`-g caller` on the same command shows the paths that led to a function. `-S hash_record` keeps only that one, and as every line would then name it, `perf` leaves the name out:

```console runnable
$ sudo perf report --stdio --no-children --sort symbol -g caller -S hash_record 2>/dev/null | grep -v '^#' | grep . | head -n 8
    57.53%  -      -
            |
            ---__libc_start_main
               0x7f276ce2a601
               main
               hash_record
```

That matters when a common function, say `malloc`, is hot: you want to know who's calling it. Here it shows the mistake: the path goes from `main` straight to `hash_record`, and `checksum_records` is missing.

## When frame pointers aren't enough

`perf` walked each stack by the frame pointers: the register points at the current function's frame, the frame holds the address its caller will return to and the caller's frame, and so on down. A function sets up its frame as it starts. `hash_record` uses no stack at all, and gcc gave it no frame, the flag notwithstanding, as the start of its machine code shows:

```console runnable
$ objdump -d busy | grep -A 3 '<hash_record>:'
0000000000001200 <hash_record>:
    1200:	0f b6 17             	movzbl (%rdi),%edx
    1203:	84 d2                	test   %dl,%dl
    1205:	74 35                	je     123c <hash_record+0x3c>
```

No `push %rbp`. So while the loop runs, the register still points at `checksum_records`' frame, the first return address `perf` finds there leads into `main`, and every sample in `hash_record` skips the function that called it. A distribution built with frame pointers has functions like this too.

`--call-graph dwarf` doesn't need them. With each sample it copies a slice of the stack, and works out the callers afterwards from the unwinding tables that the compiler puts in every program. It costs much bigger files:

```console runnable
$ sudo perf record -F 99 --call-graph dwarf -e cpu-clock -o dwarf.data -- ./busy
3012805397958384664
[ perf record: Woken up 16 times to write data ]
[ perf record: Captured and wrote 3.957 MB dwarf.data (491 samples) ]

$ sudo perf report -i dwarf.data --stdio --no-children --sort symbol -g caller -S hash_record 2>/dev/null | grep -v '^#' | grep . | head -n 8
    54.58%  -      -
            |
            ---__libc_start_main
               0x7773eb42a600
               main
               checksum_records
               hash_record

$ sudo perf report -i dwarf.data --stdio --children --sort symbol -g none 2>/dev/null | grep -E '\] (main|hash_record|[a-z]+_records) '
    99.19%     0.00%  [.] main                             -      -
    74.54%    19.76%  [.] checksum_records                 -      -
    54.79%    54.58%  [.] hash_record                      -      -
    13.24%     0.00%  [.] sort_records                     -      -
    11.41%     0.00%  [.] fill_records                     -      -
```

`-o dwarf.data` writes a file of its own, so `-i` reads it back. It's 66 times the size of `perf.data`, for about as many samples. Now `checksum_records` sits in the path, and its total covers `hash_record`'s time: three-quarters of the program.

## Reading one function: perf annotate

`perf annotate` shows the function itself, with the share of its samples on each instruction, and the source lines they came from, thanks to `-g`. The `grep` drops its empty lines, and the `sed` prints from the function's start to its first `ret`:

```console runnable
$ sudo perf annotate --stdio -s hash_record 2>/dev/null | grep -vE '^ *: *$' | sed -n '/<hash_record>:/,/ret/p' | cut -c 1-70
         : 5    0000000000001200 <hash_record>:
         : 7    #define N 20000
         : 9    static unsigned long hash_record(const char *s) {
         : 10   unsigned long h = 5381;
         : 11   while (*s)
    3.64 :   1200:   movzbl (%rdi),%edx
    0.00 :   1203:   test   %dl,%dl
    0.00 :   1205:   je     123c <hash_record+0x3c>
         : 15   unsigned long h = 5381;
    3.27 :   1207:   mov    $0x1505,%eax
    0.00 :   120c:   nopw   0x0(%rax,%rax,1)
    0.00 :   1215:   data16 cs nopw 0x0(%rax,%rax,1)
         : 19   h = h * 33 + (unsigned char)*s++;
   86.55 :   1220:   mov    %rax,%rcx
    0.00 :   1223:   shl    $0x5,%rcx
    0.00 :   1227:   add    %rcx,%rax
    0.00 :   122a:   add    $0x1,%rdi
    0.00 :   122e:   movzbl %dl,%edx
    0.00 :   1231:   add    %rdx,%rax
         : 26   while (*s)
    0.00 :   1234:   movzbl (%rdi),%edx
    0.00 :   1237:   test   %dl,%dl
    0.00 :   1239:   jne    1220 <hash_record+0x20>
    6.55 :   123b:   ret
```

The numbers after the colon on the source lines are line numbers in `perf`'s own listing, not in `busy.c`.

Almost all the time is in the loop, which you probably knew, and it's nine instructions. So to go faster, call it less, rather than rewriting it.

Which instruction gets the blame is the part to read with care. On real hardware, a sample tends to land just after the instruction that was slow, so a high percent on one line often belongs to the line before it. This emulated CPU is stranger: it translates the code in short runs and can only stop between them, so every sample in the loop lands on its first instruction.

## The whole machine: perf top

`perf top` is `top` for functions. It samples everything, and shows a live list. `-a` on `perf record` is the same idea saved to a file, which is how you find kernel time that belongs to no single program:

```console
$ sudo perf top -e cpu-clock
```

```console runnable
$ sudo perf record -F 99 -a -g -e cpu-clock -o all.data -- sleep 5 2>&1 | tail -n 1
[ perf record: Captured and wrote 0.294 MB all.data (1032 samples) ]

$ sudo perf report -i all.data --stdio --no-children --sort comm -g none 2>/dev/null | grep -v '^#' | grep . | head -n 4
    97.87%  swapper
     1.65%  sleep
     0.19%  perf-exec
     0.10%  gmain
```

`swapper` is the name of the idle task, and a machine with nothing to do spends its samples there, so this one's quiet.

## Missing names

A profile full of bare addresses or `[unknown]` means something's missing:

| You see | The cause | The fix |
| --- | --- | --- |
| `0x000055d0...` for your functions | No symbols, as the binary was stripped | Build with `-g`, or install a `-dbgsym` package |
| Addresses inside a library, or `[libc.so.6]` in a stack | The library names only what it exports | Install its debug symbols, such as `libc6-dbg` |
| A stack only one or two frames deep | No frame pointers | `-fno-omit-frame-pointer`, or `--call-graph dwarf` |
| A caller missing from the middle of a stack | The sampled function set up no frame | `--call-graph dwarf` |
| Kernel functions as raw addresses | `/proc/kallsyms` is hidden | Run with `sudo` |
| `[unknown]` for Java, Python, Node | Code made at run time | Use the runtime's own support: `perf-PID.map` files |

## A flame graph

A long `perf report` shows the top of the list well, and how they relate badly. A **flame graph** draws every sampled stack at once:

```figure flame-graph
A flame graph of the program. The bottom bar, the full width, is main. Above it are three bars side by side: checksum_records at about 75 percent of the width, sort_records at about 13 percent, and fill_records at about 11 percent. Above checksum_records is hash_record, at about 55 percent. Above sort_records is qsort, and above that compare. Each bar's width is its share of the samples, and each bar sits on the function that called it. The order from left to right means nothing.
```

| Read | Means |
| --- | --- |
| **Width** | Share of the samples. Wide means expensive |
| **Height** | How deep the calls go. Tall isn't bad |
| **A wide bar with nothing on top** | Time in that function itself. Look for these first |
| **Left to right** | Alphabetical. It's not time passing |
| **Colour** | Random warm shades, to tell bars apart |

There's no Ubuntu package for the two Perl scripts that draw it, and the virtual machine has no network, so they're on the node, pinned to one version. Type `exit` first, as this part runs outside the guest. `perf script` prints every sample as text, and the two scripts turn that into a picture. It reads `dwarf.data`, whose stacks have `checksum_records` in them:

```console runnable
$ exit
logout

$ vm run 'cd /home/learner/lab/perf && perf script -i dwarf.data 2>/dev/null' > perf.txt

$ stackcollapse-perf.pl perf.txt > folded.txt

$ sort -t' ' -k2 -rn folded.txt | sed -n 1,4p | cut -c 1-90
busy;_start;__libc_start_main;[libc.so.6];main;checksum_records;hash_record 2707070680
busy;_start;__libc_start_main;[libc.so.6];main;checksum_records 979797970
busy;_start;__libc_start_main;[libc.so.6];main;fill_records;snprintf;__snprintf_chk;[libc.
busy;_start;__libc_start_main;[libc.so.6];main;fill_records;snprintf;__snprintf_chk;[libc.

$ flamegraph.pl --title 'busy' folded.txt > flame.svg

$ ls -l flame.svg | cut -d' ' -f5
45026
```

`-i` names the file to read, which matters here even for `perf.data`. When its standard input is a pipe, as it is under `vm run`, `perf script` reads the samples from that pipe instead of from the file, and in a terminal it would sit waiting for them. `perf report` does the same.

The middle file is worth knowing. Each line of it is one distinct stack, with a semicolon between frames and its weight at the end. That's the samples' **period** added up: the CPU time each sample stands for, in nanoseconds, 10101010 at 99 a second. Divide by it for a count of samples. `[libc.so.6]` is a frame in the C library that has no name, as in the report. That **folded** form is easy to work with. `grep` a function out of it, or compare two of them with `difffolded.pl` from a good day and a bad one.

Copy `flame.svg` to a machine with a browser and open it there, where you can hover over a bar to see its name and click to zoom in.

## The commands

| Command | What it does |
| --- | --- |
| `perf stat CMD` | Counts events during a program |
| `perf list` | Events this machine offers |
| `perf record -F 99 -g -e cpu-clock -- CMD` | Samples a program |
| `perf record -F 99 -g -p PID -- sleep 30` | Samples a running program for 30 seconds |
| `perf record -a -g -- sleep 5` | Samples the whole machine |
| `perf record --call-graph dwarf -- CMD` | Samples stacks without needing frame pointers |
| `perf report --stdio --no-children` | Time spent in each function itself |
| `perf report --stdio --children` | Time including what it called |
| `perf annotate --stdio -s FUNCTION` | Samples per instruction |
| `perf top` | A live list of functions |
| `perf script` | Every sample, as text |
| `stackcollapse-perf.pl` | Turns that into folded stacks |
| `flamegraph.pl` | Turns folded stacks into an SVG |

```quiz
id: pf-sample
question: "How does `perf record -F 99` find out where a program spends its time?"
options:
  - "It adds a timer to each function when it's compiled"
  - text: "99 times a second it interrupts the CPU and records which function is running, so busy functions get caught more often"
    correct: true
  - "It runs the program in an emulator"
  - "It reads the program's log"
explain: "That's sampling. Nothing's timed, so it costs little, and it needs no change to the program."
```

```quiz
id: pf-self
question: "`perf report` shows `main` at 99% with children, and 0.02% self. What does that mean?"
options:
  - "`main` is the slow part"
  - text: "Nearly everything runs under `main`, but it does almost no work itself, so look at the functions it calls"
    correct: true
  - "`perf` has failed to read the stack"
  - "The program ran for 99% of the time"
explain: "Self time is the time in the function itself. `--children` adds what it calls."
```

```quiz
id: pf-not-supported
question: "`perf stat` shows `<not supported>` for `cpu-cycles` in a virtual machine. Why?"
options:
  - "`perf` needs a newer version"
  - text: "Cycles come from the CPU's performance counters, and this emulated CPU doesn't expose any"
    correct: true
  - "The program ran too quickly"
  - "It needs `-g`"
explain: "Events from the kernel, like `task-clock`, work anywhere. So `cpu-clock` is what you sample on in a VM like this."
```

```quiz
id: pf-frames
question: "A profile's stacks are only one or two frames deep. What's the likely cause?"
options:
  - "The program has very few functions"
  - "`-F` is too low"
  - text: "It was built with no frame pointers, so `perf` can't walk the stack. Rebuild with `-fno-omit-frame-pointer`, or use `--call-graph dwarf`"
    correct: true
  - "`perf.data` is full"
explain: "`-g` asks for a stack, and frame pointers are what make it possible to find cheaply."
```

```quiz
id: pf-missing-caller
question: "`perf report -g caller` shows `main` calling `hash_record`, but the source shows only `checksum_records` calls it. What happened?"
options:
  - "The compiler moved `hash_record` into `main`"
  - text: "`hash_record` set up no stack frame of its own, so the walk by frame pointers went from it straight to the frame of `checksum_records` and found the return address into `main`"
    correct: true
  - "`perf` sampled too slowly to see `checksum_records`"
  - "`checksum_records` ran on another CPU"
explain: "A function that needs no stack often gets no frame, even with frame pointers on. `--call-graph dwarf` works out the callers another way and puts `checksum_records` back."
```

```quiz
id: pf-flame
question: "In a flame graph, what does a very wide bar with nothing on top of it mean?"
options:
  - "A function called many times"
  - text: "A function that used that share of the samples in itself, so it's a good place to start"
    correct: true
  - "A function that ran first"
  - "A function that returned an error"
explain: "Width is share of samples. Nothing above means no calls took that time, so the function itself did."
```

```quiz
id: pf-axis
question: "What does left to right mean in a flame graph?"
options:
  - "Earlier to later"
  - "Fast to slow"
  - text: "Nothing: bars are sorted alphabetically so that matching stacks merge"
    correct: true
  - "Which CPU it ran on"
explain: "It's not a timeline. Only width and which bar a bar sits on carry meaning."
```

```mistakes
- **Guessing instead of measuring.** Most people guess wrong, as this lesson's program shows, and speeding up the wrong function gains nothing.
- **Reading a flame graph as a timeline.** Left to right is alphabetical.
- **Treating tall as slow.** Height is depth. Width is cost.
- **Profiling an optimised, stripped binary and blaming `perf` for bare addresses.** Build with `-g` and frame pointers, or get the debug package.
- **Using a sample rate of exactly 100.** It can fall in step with anything else on a 100 Hz timer. Use 99.
- **Forgetting that `perf` only sees CPU.** A program waiting on a disk or a lock takes no samples at all, so it looks cheap. Tracing, in the next lesson, finds waits.
- **Installing a mismatched `linux-tools` package.** `perf` wants the tools for the running kernel.
```

## Practice

The first task finds the hot function in a program you didn't write, and the second reads a folded file with nothing but text tools.

```task
id: pf-hot
title: Find the hot function
goal: |
  In the virtual machine, `/usr/local/bin/mystery` runs for a few seconds, using one CPU. Profile it with `perf`, and write the name of the function with the highest self time to `/home/learner/hot.txt`, in the virtual machine, with nothing else on the line.
setup: |
  vm stop
  vm run 'mkdir -p /usr/local/src/mystery; cd /usr/local/src/mystery; printf "%s\n" "#include <stdio.h>" "static unsigned long a(unsigned long x) { for (int i = 0; i < 100; i++) x = x * 31 + i; return x; }" "static unsigned long parse_config(unsigned long x) { for (int i = 0; i < 400; i++) x = a(x); return x; }" "static unsigned long render_page(unsigned long x) { for (int i = 0; i < 100000; i++) x = x * 17 + (x >> 3) + i; return x; }" "int main(void) { unsigned long t = 1; for (int r = 0; r < 300; r++) { t += parse_config(t); t += render_page(t); } printf(\"%lu\n\", t); return 0; }" > m.c; gcc -g -O0 -fno-omit-frame-pointer -o /usr/local/bin/mystery m.c'
hints:
  - '`sudo perf record -F 99 -g -e cpu-clock -- mystery`, then `sudo perf report --stdio --no-children --sort symbol -g none`.'
  - 'Self time, so use `--no-children`, and read the top row.'
checks:
  - name: the answer
    run: |
      vm run 'cat /home/learner/hot.txt'
    expect: |
      render_page
    timeout: 300
solution: |
  vm run 'cd /home/learner && perf record -F 99 -g -e cpu-clock -- mystery > /dev/null 2>&1'
  vm run 'cd /home/learner && perf report -i perf.data --stdio --no-children --sort symbol -g none 2>/dev/null | grep -v "^#" | grep . | head -n 3'
  vm run 'echo render_page > /home/learner/hot.txt'
```

```task
id: pf-folded
title: Read folded stacks
goal: |
  `/home/learner/folded.txt` holds folded stacks from a web server, one per line, with a sample count at the end of each. Using text tools, write `/home/learner/folded-verdict.txt`, with three lines:

  1. The total number of samples.
  2. The name of the function with the most **self** samples: the last frame on each line, added up across lines.
  3. How many samples include the function `json_encode` anywhere in the stack.
setup: |
  printf '%s\n' 'httpd;main;serve;handle;db_query;recv 410' 'httpd;main;serve;handle;db_query 12' 'httpd;main;serve;handle;render;json_encode;memcpy 230' 'httpd;main;serve;handle;render;json_encode 188' 'httpd;main;serve;handle;render;template_fill 96' 'httpd;main;serve;log_request;write 44' 'httpd;main;serve;log_request;memcpy 280' > /home/learner/folded.txt
  rm -f /home/learner/folded-verdict.txt
hints:
  - 'The count is the last word on each line, and the frames are split by `;`.'
  - '`memcpy` appears on two lines, so add them up.'
  - '`awk` with an array keyed on the last frame does it.'
checks:
  - name: the answers
    run: |
      cat /home/learner/folded-verdict.txt
    expect: |
      1260
      memcpy
      418
solution: |
  awk '{ s += $NF } END { print s }' /home/learner/folded.txt > /home/learner/folded-verdict.txt
  awk '{ n = split($1, f, ";"); c[f[n]] += $2 } END { for (k in c) print c[k], k }' /home/learner/folded.txt | sort -rn | head -n 1 | cut -d' ' -f2 >> /home/learner/folded-verdict.txt
  awk '/json_encode/ { s += $NF } END { print s }' /home/learner/folded.txt >> /home/learner/folded-verdict.txt
```
