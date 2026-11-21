---
id: descriptors
title: Descriptors vs streams
summary: "A file descriptor is the small integer the kernel hands you for an open file, and a stdio stream wraps one in a buffer. This lesson shows the two layers, and how fileno and fdopen move between them."
minutes: 14
objectives:
  - Describe a file descriptor as an index into the kernel's open-file table
  - Name the three standard descriptors and get one from a stream with fileno
  - Wrap a descriptor in a buffered stream with fdopen, and say when each layer flushes
sources:
  - title: "The Linux Programming Interface: file I/O"
    url: https://man7.org/tlpi/
  - title: "fileno(3) manual page"
    url: https://man7.org/linux/man-pages/man3/fileno.3.html
  - title: "Modern C, 3rd edition: Input, output, and file manipulation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "fopen(3): the modes fdopen accepts"
    url: https://man7.org/linux/man-pages/man3/fopen.3.html
    kind: reference
    note: The mode strings, and the rule that fdopen's mode must agree with how the descriptor was opened.
---

The I/O module worked entirely with `FILE *`, through `fopen`, `fprintf` and `fread`. Under
every one of those sits something smaller and more direct. When the kernel opens a file for
you, it does not hand back a `FILE *` or a pointer of any kind. It hands back a *file
descriptor*, a small non-negative integer that indexes a per-process table of open files the
kernel keeps on your behalf. Every system call that touches a file, from `read` to `mmap`,
names the file by that integer. A `FILE *` stream is a library object built on top of one.
This module is about the layer the descriptor lives in, and this first lesson is about seeing
both layers at once.

## Three descriptors are already open

Before `main` runs, three descriptors are open, and `<unistd.h>` gives them names:

```text
  0  STDIN_FILENO    standard input
  1  STDOUT_FILENO   standard output
  2  STDERR_FILENO   standard error
```

Your program does not choose those integers. They are what was set up before your program
got control, the descriptors the shell passed on when it started it, and what the shell
rewires when you type `< in.txt` or `2> err.log`. The stdio streams you already know are
thin wrappers around them. `stdin` wraps descriptor 0, `stdout` wraps 1 and `stderr` wraps 2.
The `fileno` function, from `<stdio.h>` once POSIX features are enabled, reaches through a
stream and returns the descriptor underneath it:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <unistd.h>

int main(void) {
    printf("fileno(stdin)  = %d\n", fileno(stdin));
    printf("fileno(stdout) = %d\n", fileno(stdout));
    printf("fileno(stderr) = %d\n", fileno(stderr));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
fileno(stdin)  = 0
fileno(stdout) = 1
fileno(stderr) = 2
```

The `#define _POSIX_C_SOURCE 200809L` before the includes matters here. `fileno` is a POSIX
function, not an ISO C one, so under strict `-std=c23` the header hides it until you ask for
the POSIX names with that macro. Leave it out, and GCC says
`implicit declaration of function 'fileno'`. The raw calls the next lessons start with,
`open`, `read` and `write`, are declared without it in glibc, but the stdio bridges `fileno`
and `fdopen` need it.

## The buffer is the difference

A descriptor is only a number, and it holds no data of its own. A *stream* adds a buffer, the
block of memory the I/O module showed collecting your writes before they go to the kernel in
bulk. That buffer is the main difference between the two layers, and you can watch it. The raw
call `write` sends bytes straight to a descriptor with no buffer in the way, while `printf`
goes through `stdout`'s buffer first:

```c
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    printf("1 via stdio (buffered)\n");
    const char *s = "2 via write() (unbuffered)\n";
    write(STDOUT_FILENO, s, strlen(s));
    printf("3 via stdio (buffered)\n");
    return 0;
}
```

Run it with its output going to a pipe, which, as the buffering lesson showed, makes `stdout`
fully buffered:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog | cat
2 via write() (unbuffered)
1 via stdio (buffered)
3 via stdio (buffered)
```

The source writes 1, 2 and 3 top to bottom, but 2 comes out first. The two `printf` lines sat
in `stdout`'s buffer, waiting for it to fill or for the program to exit, while the `write` went
straight to descriptor 1 the instant it was called. You are not watching a race. You are
watching two layers, a buffered stream and the bare descriptor beneath it, both pointed at the
same place. Mixing `printf` and `write(1, ...)` in one program is a reliable way to scramble
your own output, and the fix is the familiar `fflush(stdout)` before the `write`, or staying
in one layer.

## fdopen: a stream on a descriptor you already hold

`fileno` goes down, from a stream to its descriptor. `fdopen` goes up. Give it a descriptor
and a mode string, and it builds a buffered `FILE *` around it, so you can use `fprintf` and
`fwrite` on a file you opened with a raw system call. Here `open`, the next lesson's subject,
returns a descriptor for a new file, and `fdopen` wraps it so that the rest of the code can
write to it the comfortable way:

```c
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(void) {
    int fd = open("report.txt", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    FILE *f = fdopen(fd, "w");
    fprintf(f, "cache hit ratio: %.2f\n", 0.87);
    printf("stream wraps fd %d\n", fileno(f));
    fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
stream wraps fd 3
$ cat report.txt
cache hit ratio: 0.87
```

The new descriptor is `3`, because 0, 1 and 2 were taken, and the kernel always hands out the
lowest free number. `fdopen` wrapped it, `fprintf` buffered the line, and `fclose` flushed the
buffer and closed the descriptor in one step. That last point matters. Once a descriptor is
owned by a stream, close the stream with `fclose`, not the descriptor with `close`. Closing
both is a double close, and closing only the descriptor leaves the stream's buffer unflushed.
This short program skips the error checks on `open` and `fdopen` to keep the two layers in
view, and real code checks both.

```quiz
id: what-is-a-descriptor
question: What is a file descriptor?
options:
  - text: A small non-negative integer that indexes the kernel's per-process table of open files.
    correct: true
    why: The kernel returns this integer when it opens a file, and every file system call names the file by it.
  - text: A pointer to a buffer holding the file's contents.
    why: That is closer to a stdio stream's buffer. A descriptor is only an integer and holds no data itself.
  - text: The file's location on disk, like an inode number.
    why: An inode identifies a file on a filesystem, and a descriptor identifies an open file within one process and is chosen by the kernel.
  - text: Another name for a `FILE *` stream.
    why: A stream wraps a descriptor and adds a buffer, and the descriptor is the integer underneath, which fileno returns.
explain: A descriptor is an integer index into a kernel table. Streams are built on top of descriptors, and fileno reaches through a stream to get the integer.
```

```quiz
id: trace-mixed-layers
question: "A program runs `printf(\"A\\n\"); write(STDOUT_FILENO, \"B\\n\", 2); printf(\"C\\n\");` and is run as `./p | cat`. In what order do the lines appear?"
options:
  - text: "`B`, then `A`, then `C`."
    correct: true
    why: Through a pipe stdout is fully buffered, so A and C wait in the buffer until exit, and the raw write of B goes straight to the descriptor at once.
  - text: "`A`, `B`, `C`, in source order."
    why: That is what a line-buffered terminal would show. Through a pipe the buffered printf lines are held back and the raw write overtakes them.
  - text: "`C`, `B`, `A`."
    why: The printf lines keep their order relative to each other. Only the unbuffered write jumps ahead.
  - text: Only `B`, because the printf output is lost.
    why: Exit flushes stdout, so A and C do appear, after B.
explain: "`write` goes straight to descriptor 1, and the `printf` lines sit in stdout's buffer until exit. The order is B, A, C."
```

## Build it yourself

```task
id: both-layers
title: Print from both layers
goal: |
  In `~/lab/files-and-descriptors/streams`, write `main.c` that first writes the exact
  line `raw write to fd 1` to standard output using `write` on `STDOUT_FILENO`, not `printf`,
  then prints the descriptors behind `stdout` and `stderr` with `fileno`, so that the program
  prints exactly:

  ```
  raw write to fd 1
  fileno(stdout) = 1
  fileno(stderr) = 2
  ```

  The `write` goes out at once and the `printf` lines flush at exit, so the order is
  stable. The check uses `cy-run`, which prints only standard output.
hints:
  - "`write(STDOUT_FILENO, s, strlen(s));` needs `<unistd.h>` and `<string.h>`, and the newline goes in the string."
  - "`fileno` needs `#define _POSIX_C_SOURCE 200809L` above the includes under `-std=c23`."
  - "Write the raw line first, then the two `printf` calls."
folder: /home/learner/lab/files-and-descriptors/streams
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/streams
  cd /home/learner/lab/files-and-descriptors/streams
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("TODO: write the raw line, then the two fileno lines\n");
      return 0;
  }
  C
checks:
  - name: it prints the raw line then the two descriptors
    run: cy-run /home/learner/lab/files-and-descriptors/streams
    expect: |-
      raw write to fd 1
      fileno(stdout) = 1
      fileno(stderr) = 2
solution: |
  cd /home/learner/lab/files-and-descriptors/streams
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <string.h>
  #include <unistd.h>

  int main(void) {
      const char *line = "raw write to fd 1\n";
      write(STDOUT_FILENO, line, strlen(line));
      printf("fileno(stdout) = %d\n", fileno(stdout));
      printf("fileno(stderr) = %d\n", fileno(stderr));
      return 0;
  }
  C
  cy-build .
```

````mistakes
Under strict `-std=c23`, forgetting the POSIX feature macro hides `fileno`, and the two
compilers word the result differently. `nofileno.c` has no `#define`:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    printf("fileno(stdout) = %d\n", fileno(stdout));
    printf("fileno(stderr) = %d\n", fileno(stderr));
    return 0;
}
```

GCC reports an implicit declaration, once, at the first use:

```console
$ gcc -std=c23 -Wall -Wextra nofileno.c -o prog
nofileno.c: In function 'main':
nofileno.c:5:37: error: implicit declaration of function 'fileno' [-Wimplicit-function-declaration]
    5 |     printf("fileno(stdout) = %d\n", fileno(stdout));
      |                                     ^~~~~~
```

Clang calls it an undeclared identifier instead, and flags every use:

```console
$ clang -std=c23 -Wall -Wextra nofileno.c -o prog
nofileno.c:5:37: error: use of undeclared identifier 'fileno'
    5 |     printf("fileno(stdout) = %d\n", fileno(stdout));
      |                                     ^~~~~~
nofileno.c:6:37: error: use of undeclared identifier 'fileno'
    6 |     printf("fileno(stderr) = %d\n", fileno(stderr));
      |                                     ^~~~~~
2 errors generated.
```

Both are telling you the declaration is missing, not that the function is. Add
`#define _POSIX_C_SOURCE 200809L` as the first line, before any `#include`, and the header
reveals `fileno` and `fdopen`. The macro must come first because the headers read it as they
are included.
````
