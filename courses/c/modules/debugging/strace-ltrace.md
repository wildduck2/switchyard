---
id: strace-ltrace
title: strace and ltrace
summary: "Watch a program from the outside: strace prints every system call it makes to the kernel, ltrace prints every library call, and the failing one usually names the bug without a debugger."
minutes: 14
objectives:
  - Trace a program's system calls with strace and spot the one that failed
  - Filter and summarize a trace with -e and -c
  - Trace library calls with ltrace, and say what separates a syscall from a library call
sources:
  - title: "strace(1)"
    url: https://man7.org/linux/man-pages/man1/strace.1.html
  - title: "ltrace(1)"
    url: https://man7.org/linux/man-pages/man1/ltrace.1.html
  - title: "Effective C, 2nd edition: Debugging, Testing, and Analysis"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "syscalls(2): the Linux system calls"
    url: https://man7.org/linux/man-pages/man2/syscalls.2.html
    kind: reference
    note: The full list of system calls, so you can look up any name strace prints.
---

A debugger looks inside a program. Sometimes the bug is at the program's edge: a file it
cannot open, a call that returns an error it ignores, a request to the kernel that fails.
For those you want to watch the program's *boundary*, every request it makes to the
outside world, in order, with the result. Two tools do this without a rebuild or a
debugger. **strace** prints every **system call** (a request to the kernel: open a file,
read bytes, allocate memory). **ltrace** prints every **library call** (a call into a
shared library such as the C library: `fopen`, `malloc`, `strcpy`). The failing line is
usually right there.

## strace: the kernel boundary

This program reads a config file and reports how many bytes it got, but it just fails:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    FILE *f = fopen("config.ini", "r");     /* relative path */
    if (f == NULL) { perror("open config"); return 1; }
    char *buf = malloc(128);
    size_t n = fread(buf, 1, 128, f);
    printf("read %zu bytes\n", n);
    free(buf);
    fclose(f);
    return 0;
}
```

```console
$ ./prog
open config: No such file or directory
```

`perror` says the file is missing, but not which path it looked for. `strace` shows the
exact system call and its result. `-e trace=openat` keeps only the open calls:

```console
$ strace -e trace=openat ./prog
openat(AT_FDCWD, "config.ini", O_RDONLY) = -1 ENOENT (No such file or directory)
open config: No such file or directory
```

There it is: the program asked the kernel to open `config.ini` relative to the current
directory (`AT_FDCWD`), and the kernel answered `-1 ENOENT`. The fix is a correct path.
Without the filter, `strace` prints every syscall, from the loader mapping libraries to
the final `exit`; the filter is how you find the one you care about in that stream.

When you want the shape of what a program does rather than each line, `-c` prints a
summary: how many of each syscall, how many failed, and the time in each. `%file` is a
shorthand for the syscalls that take a filename:

```console
$ strace -c -e trace=%file ./prog
read 10 bytes
% time     seconds  usecs/call     calls    errors syscall
------ ----------- ----------- --------- --------- ----------------
100.00    0.000003           1         3           openat
  0.00    0.000000           0         1         1 access
  0.00    0.000000           0         1           execve
------ ----------- ----------- --------- --------- ----------------
100.00    0.000003           0         5         1 total
```

The `errors` column is the one to scan: a syscall with a non-zero count there is a
request the kernel refused, and that is often the whole bug.

## ltrace: the library boundary

A system call crosses into the kernel. Most of what a C program does, though, is call
functions in shared libraries, and those never reach the kernel. `ltrace` traces *those*.
On the same program (with the file now present) it shows the C library calls with their
arguments and return values:

```console
$ ltrace -e "fopen+malloc+fread+free+fclose" ./prog
prog->fopen("config.ini", "r")                   = 0x5638f8c52010
prog->malloc(128)                                = 0x5638f8c521f0
prog->fread(0x5638f8c521f0, 1, 128, 0x5638f8c52010) = 10
prog->free(0x5638f8c521f0)                       = <void>
prog->fclose(0x5638f8c52010)                     = 0
read 10 bytes
+++ exited (status 0) +++
```

This is the program's story at the library level: it opened the file (a non-null `FILE
*`), allocated 128 bytes, read 10 into them, freed the block, and closed the file.
`ltrace` is how you confirm a library call got the arguments you meant and returned what
you expected, and how you check that every `malloc` has its `free`.

## Which boundary is which

The two tools watch two different lines. `fopen` is a C library function; it does its job
by making the `openat` *system call* to the kernel. So one `fopen` in your code is one
line in `ltrace` and, underneath, one `openat` line in `strace`. Use `ltrace` to check
what your code asked the library for, and `strace` to see what the library asked the
kernel for and how the kernel answered. When a program fails at the edge, trace the
boundary where the failure lives.

## Check yourself

```quiz
id: strace-enoent
question: "`strace` prints `openat(AT_FDCWD, \"config.ini\", O_RDONLY) = -1 ENOENT (No such file or directory)`. What does this one line tell you?"
options:
  - text: The program asked the kernel to open `config.ini` relative to the current directory, and the kernel refused because no such file exists.
    correct: true
    why: "`= -1 ENOENT` is the failed result, and `AT_FDCWD` means the path was resolved from the current directory."
  - text: The file was opened successfully and holds no data.
    why: "`= -1` is a failure; a success returns a non-negative file descriptor."
  - text: The program lacks permission to read the file.
    why: That would be `EACCES`; `ENOENT` means the file does not exist at that path.
  - text: The kernel crashed while opening the file.
    why: The kernel returned an ordinary error code to the program; nothing crashed.
explain: "A syscall line ends with its result. `= -1 ENOENT` means the open failed because the path does not exist, resolved from the current directory (`AT_FDCWD`)."
```

```quiz
id: syscall-vs-library
question: Your code calls `fopen("data", "r")`. Where does this call show up?
options:
  - text: As an `fopen` line in `ltrace`, and underneath, as an `openat` system call in `strace`.
    correct: true
    why: "`fopen` is a library function that performs its work by making the `openat` syscall."
  - text: Only in `strace`, because `fopen` is a system call.
    why: "`fopen` is a C library function, not a syscall; the syscall it makes is `openat`."
  - text: Only in `ltrace`, because `fopen` never reaches the kernel.
    why: "It does reach the kernel: `fopen` calls `openat` to actually open the file."
  - text: In neither, because `fopen` is resolved at compile time.
    why: "`fopen` is a real call at run time, visible to both tools at their respective boundaries."
explain: "`fopen` is a library call (one `ltrace` line) that does its job through the `openat` system call (one `strace` line). The two tools watch the two boundaries."
```

```quiz
id: strace-c-errors
question: In `strace -c` output, which column points fastest at a likely bug?
options:
  - text: "The `errors` column: a non-zero count is a syscall the kernel refused."
    correct: true
    why: Failed syscalls are where edge bugs live; the count flags them directly.
  - text: The `% time` column, because the slowest syscall is always the bug.
    why: Time shows where the program spends effort, not where it is wrong; a fast call can still fail.
  - text: The `usecs/call` column, because correctness is about speed.
    why: Per-call time is a performance figure, not a correctness one.
  - text: The `calls` column, because more calls means more bugs.
    why: A high call count is normal; it is failures, in the `errors` column, that signal trouble.
explain: "`strace -c` summarizes counts and errors per syscall. The `errors` column names the calls the kernel refused, which is where boundary bugs usually are."
```

## Build it yourself

```task
id: find-the-bad-path
title: Find the wrong path with strace
goal: |
  `~/lab/debugging/trace` reads `packets.dat` and should print

  ```
  read 12 bytes
  ```

  but it fails to open the file. The data file exists; the program opens the wrong name.
  Run it under `strace -e trace=openat ./prog` to see the exact path it tried and the
  `ENOENT`, then fix the path so it opens `packets.dat` and reads the 12 bytes.
hints:
  - "`strace -e trace=openat ./prog` prints the `openat(... ) = -1 ENOENT` line with the path the program actually asked for."
  - "Compare the name in the trace with the file the setup created; one letter is wrong."
folder: /home/learner/lab/debugging/trace
setup: |
  mkdir -p /home/learner/lab/debugging/trace
  printf '%s' 'twelve bytes' > /home/learner/lab/debugging/trace/packets.dat
  [ -f /home/learner/lab/debugging/trace/main.c ] && exit 0
  cat > /home/learner/lab/debugging/trace/main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  int main(void) {
      const char *path = "/home/learner/lab/debugging/trace/pakets.dat";  /* typo */
      FILE *f = fopen(path, "r");
      if (f == NULL) { perror("open packets"); return 1; }
      char buf[64];
      size_t n = fread(buf, 1, sizeof buf, f);
      fclose(f);
      printf("read %zu bytes\n", n);
      return 0;
  }
  C
checks:
  - name: the program opens the file and reports its size
    run: cy-run /home/learner/lab/debugging/trace
    expect: "read 12 bytes"
  - name: the path now names packets.dat
    run: grep -q 'packets\.dat' /home/learner/lab/debugging/trace/main.c
solution: |
  cd /home/learner/lab/debugging/trace
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  int main(void) {
      const char *path = "/home/learner/lab/debugging/trace/packets.dat";
      FILE *f = fopen(path, "r");
      if (f == NULL) { perror("open packets"); return 1; }
      char buf[64];
      size_t n = fread(buf, 1, sizeof buf, f);
      fclose(f);
      printf("read %zu bytes\n", n);
      return 0;
  }
  C
  gcc -std=c23 -g -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
`strace` without a filter is a firehose: a trivial program makes dozens of syscalls just
to start up, loading the dynamic linker and the C library before `main` runs. The opening
lines of any trace look like this, and none of it is your bug:

```console
$ strace ./prog
execve("./prog", ["./prog"], 0x7ffe0a94e9c0 /* 6 vars */) = 0
brk(NULL)                               = 0x55a115fea000
mmap(NULL, 8192, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) = 0x7fb8c8ff9000
access("/etc/ld.so.preload", R_OK)      = -1 ENOENT (No such file or directory)
openat(AT_FDCWD, "/etc/ld.so.cache", O_RDONLY|O_CLOEXEC) = 3
```

That first `access(...) = -1 ENOENT` alarms people, but it is the loader checking for an
optional file that normally does not exist. Do not debug the startup. Filter to the
syscalls you care about with `-e trace=openat` (or `%file`, `read`, `write`), and read
the result column of those.
````
