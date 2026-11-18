---
id: open-read-write
title: open, read, write
summary: "open turns a path into a descriptor, and read and write move bytes through it. Both can move fewer bytes than you asked for, so real code wraps them in a loop that handles the short count."
minutes: 18
objectives:
  - Open a file with open and the right flags, and create one with a mode
  - Move bytes with read and write, checking the count each returns
  - Handle a short read or write by looping until the work is done
sources:
  - title: "open(2) manual page"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "read(2) manual page"
    url: https://man7.org/linux/man-pages/man2/read.2.html
  - title: "write(2) manual page"
    url: https://man7.org/linux/man-pages/man2/write.2.html
resources:
  - title: "The Linux Programming Interface: universal I/O and partial reads"
    url: https://man7.org/tlpi/
    kind: book
    note: Why read and write can transfer fewer bytes than requested, and the loop that copes.
---

A stdio stream starts from a path with `fopen`. The layer below starts with **`open`**,
declared in `<fcntl.h>`: you give it a path and a set of flags, and it returns a file
descriptor, or `-1` on failure. Everything after that, reading bytes, writing bytes,
seeking, mapping, is done through that integer. This lesson is the raw read and write
calls, and the one surprise that catches everyone the first time: they are allowed to do
less than you asked.

## Opening a file

`open`'s second argument is a set of flags combined with `|`. Exactly one of them says
the access direction, and the rest modify it:

```text
  O_RDONLY     read only
  O_WRONLY     write only
  O_RDWR       read and write
  O_CREAT      create the file if it does not exist   (then the mode matters)
  O_TRUNC      truncate an existing file to length 0
  O_EXCL       with O_CREAT, fail if the file already exists
  O_APPEND     every write goes to the current end of the file
```

When `O_CREAT` can make a new file, a third argument gives its **mode**, the permission
bits, written in octal: `0644` is the usual owner-read-write, others-read. Here is a
program that creates a file and writes a short request line to it:

```c
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    int fd = open("packet.bin", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return 1;
    const char *data = "GET /index\n";
    write(fd, data, strlen(data));
    close(fd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
$ od -An -c packet.bin
   G   E   T       /   i   n   d   e   x  \n
```

`O_WRONLY | O_CREAT | O_TRUNC` is the "open for writing, fresh" combination `fopen(path,
"w")` uses under the hood. The file has eleven bytes, and `od -An -c` shows them as
characters. Always close a descriptor you are done with: they are a limited resource, and
a long-running program that leaks them eventually cannot open anything.

## read and write return a count

**`read(fd, buf, n)`** reads up to `n` bytes into `buf` and returns how many it actually
read: a positive count, `0` at end of file, or `-1` on error. **`write(fd, buf, n)`**
writes up to `n` bytes and returns how many it actually wrote. The words *up to* are the
whole lesson. A `read` of a 4-byte buffer over an eleven-byte file does not return 11; it
returns at most 4 each time, and the last read returns what is left:

```c
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(void) {
    int fd = open("packet.bin", O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }
    char buf[4];
    ssize_t n;
    while ((n = read(fd, buf, sizeof buf)) > 0)
        printf("read returned %zd\n", n);
    printf("read returned %zd (end of file)\n", n);
    close(fd);
    return 0;
}
```

```console
$ ./prog
read returned 4
read returned 4
read returned 3
read returned 0 (end of file)
```

Eleven bytes came out as 4, 4 and 3, then a `0` that means end of file. The return type
is **`ssize_t`**, a signed size: signed so that `-1` can mean error, and you print it with
`%zd`. The count 3 on the last real read is a **short count**: fewer bytes than the
buffer could hold. Here it happened because the file ended, but a short count is normal
whenever the source cannot give you everything at once, a pipe that has only part of a
message, a socket, a terminal. Code that assumes `read` fills the buffer is wrong the
first time it meets one of those.

## The loop that copes

Because every transfer can be short, moving a known amount of data means looping until
the count is reached, not calling `read` or `write` once. For writing, a short write
means some bytes went and the rest did not, so you advance past what went and write again:

```c
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: %s src dst\n", argv[0]); return 2; }
    int in = open(argv[1], O_RDONLY);
    if (in < 0) { perror("open src"); return 1; }
    int out = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (out < 0) { perror("open dst"); return 1; }

    char buf[4096];
    ssize_t n;
    while ((n = read(in, buf, sizeof buf)) > 0) {
        ssize_t off = 0;
        while (off < n) {                                   /* keep writing until n bytes are out */
            ssize_t w = write(out, buf + off, (size_t)(n - off));
            if (w < 0) { perror("write"); return 1; }
            off += w;
        }
    }
    if (n < 0) { perror("read"); return 1; }
    close(in);
    close(out);
    return 0;
}
```

```console
$ ./prog src.txt dst.txt
$ cat dst.txt
cache: 42 misses
$ cmp src.txt dst.txt && echo identical
identical
```

The outer loop reads a block at a time until `read` returns 0; the inner loop writes that
whole block even if a single `write` moves only part of it. This is the shape of every
correct copy, drain or forward in C: read what you can, write all of it, repeat. `cmp`
confirms the copy is byte-for-byte identical. The `4096`-byte buffer is a common choice
because it matches a memory page and a typical filesystem block, but correctness does not
depend on the size: a 4-byte buffer would copy the same bytes, just with more trips to the
kernel.

```quiz
id: read-return
question: "`read(fd, buf, 4096)` is called on a descriptor with 100 bytes left to read. What can it return?"
options:
  - text: Any value from 1 to 100, and you must use the returned count rather than assume 4096 or 100.
    correct: true
    why: read transfers up to the requested amount and returns how many bytes it actually moved; a short count is legal and common.
  - text: Always 100, since that is how many bytes remain.
    why: That often happens for a regular file, but read is only required to return up to the request; a pipe or socket may give fewer, so you must check.
  - text: Always 4096, zero-filling the rest.
    why: read never pads; it returns the real count, which may be less than the buffer size.
  - text: "-1, because the buffer is larger than the data."
    why: A larger buffer is fine; -1 means an error, and asking for more than is available is not one.
explain: read returns the actual number of bytes read, up to what you asked for. Treat any positive count as valid and loop; 0 means end of file and -1 means error.
```

```quiz
id: trace-short-count
question: "A 10-byte file is read in a loop with `char buf[4];` and `read(fd, buf, 4)`. What sequence of return values does the loop see before it stops?"
options:
  - text: "4, 4, 2, 0"
    correct: true
    why: Two full 4-byte reads move 8 bytes, the third returns the remaining 2, and the fourth returns 0 at end of file.
  - text: "4, 4, 4, 0"
    why: Only 10 bytes exist, so the third read cannot return 4; it returns the 2 that are left.
  - text: "10, 0"
    why: The buffer holds 4 bytes, so no single read can return 10; it returns at most 4 at a time.
  - text: "4, 4, 2"
    why: The loop needs the final 0 to learn it has reached end of file and stop; without reading it, it would not know to stop.
explain: "Reads return 4, 4 and 2 (the short final count), then 0 for end of file. The short count and the terminating 0 are both normal."
```

## Build it yourself

```task
id: copy-filter
title: Copy standard input to standard output
goal: |
  In `~/lab/files-and-descriptors/copy`, write `main.c` that copies everything on
  standard input to standard output using the raw `read` and `write` calls (descriptors
  0 and 1), not stdio. Handle a short `read` by looping until end of file, and a short
  `write` by looping until the whole block is out. The output must be byte-for-byte equal
  to the input: for the input `line one\nline two\n` it prints exactly that, and a line
  with no trailing newline is copied with none added.
hints:
  - "`read(STDIN_FILENO, buf, sizeof buf)` returns the count; loop while it is `> 0`."
  - "After a `read` of `n` bytes, write them with an inner loop that advances by each `write`'s return until `n` bytes are out."
  - "Return 0 at end of input; no stdio and no final newline of your own."
folder: /home/learner/lab/files-and-descriptors/copy
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/copy
  cd /home/learner/lab/files-and-descriptors/copy
  [ -f main.c ] || cat > main.c <<'C'
  #include <unistd.h>

  int main(void) {
      /* TODO: read from fd 0 and write to fd 1 until end of input */
      return 0;
  }
  C
checks:
  - name: it copies two lines through unchanged
    run: printf 'line one\nline two\n' | cy-run /home/learner/lab/files-and-descriptors/copy
    expect: |-
      line one
      line two
  - name: a line without a trailing newline is copied unchanged
    run: printf 'partial line' | cy-run /home/learner/lab/files-and-descriptors/copy
    expect: partial line
  - name: it preserves the exact byte count
    run: printf 'abcdef' | cy-run /home/learner/lab/files-and-descriptors/copy | wc -c
    expect: "6"
solution: |
  cd /home/learner/lab/files-and-descriptors/copy
  cat > main.c <<'C'
  #include <unistd.h>

  int main(void) {
      char buf[4096];
      ssize_t n;
      while ((n = read(STDIN_FILENO, buf, sizeof buf)) > 0) {
          ssize_t off = 0;
          while (off < n) {
              ssize_t w = write(STDOUT_FILENO, buf + off, (size_t)(n - off));
              if (w < 0) return 1;
              off += w;
          }
      }
      return n < 0 ? 1 : 0;
  }
  C
  cy-build .
```

````mistakes
The most expensive version of this mistake is asking `read` for more bytes than the
buffer holds. The count argument is a promise about the buffer's size, and the kernel
believes it. Here a program reads 64 bytes into an 8-byte array:

```c
int fd = open("packet.bin", O_RDONLY);
char buf[8];
read(fd, buf, 64);     /* asks for 64 bytes into an 8-byte buffer */
```

Built under the address sanitizer and run on a file of at least 64 bytes, it writes 56
bytes past the end of `buf` and is caught at once:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined main.c -o prog
$ ./prog
=================================================================
==29922==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x7bdaffcf0028
WRITE of size 64 at 0x7bdaffcf0028 thread T0
    #0 ... in read
    #1 ... in main /home/learner/cap/mov/main.c:7
```

The size you pass to `read` must be the real room in the buffer, usually `sizeof buf`,
never a larger number you hope the data will not reach. The same rule applies to `write`:
pass the number of valid bytes you have, not the buffer's full size, or you leak whatever
uninitialized memory follows your data.
````
