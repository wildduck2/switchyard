---
id: lseek-and-dup
title: lseek and dup2
summary: "Every descriptor carries a file offset, and lseek moves it so you can read any part of a file without reading what comes before. dup2 points one descriptor at another's file, which is how a shell redirects output."
minutes: 16
objectives:
  - Move a descriptor's file offset with lseek and read from any position
  - Find a file's size by seeking to its end
  - Redirect a descriptor onto another open file with dup2, as a shell does
sources:
  - title: "lseek(2) manual page"
    url: https://man7.org/linux/man-pages/man2/lseek.2.html
  - title: "dup2(2) manual page"
    url: https://man7.org/linux/man-pages/man2/dup.2.html
  - title: "The Linux Programming Interface: file offset and duplicating descriptors"
    url: https://man7.org/tlpi/
resources:
  - title: "open(2): the file offset and O_APPEND"
    url: https://man7.org/linux/man-pages/man2/open.2.html
    kind: reference
    note: How the kernel tracks the offset in the open file description, and why O_APPEND ignores it for writes.
---

Each open descriptor carries a number you have not had to think about yet, the *file offset*,
the position where the next `read` or `write` will start. Every `read` and `write` advances it
by the count transferred, which is why reading a file in a loop walks through it from front to
back. This lesson is about moving that offset yourself, so that you can read record 500
without reading the 499 before it, and about `dup2`, the call that makes two descriptors share
one open file, which is the mechanism behind every `>` and `|` you have ever typed.

## Seeking to a position

`lseek(fd, offset, whence)` sets the offset and returns the new position. `whence` says what
the offset is measured from:

```text
  SEEK_SET   from the start of the file   (offset is an absolute position)
  SEEK_CUR   from the current offset       (offset is a relative move)
  SEEK_END   from the end of the file      (offset is usually 0 or negative)
```

A file of fixed-size records is the clearest case. To reach record `k`, seek to `k` times the
record size and read from there. `records.bin` holds four 8-byte records, and this `main.c`
jumps straight to record 2, counting from 0:

```c
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(void) {
    int fd = open("records.bin", O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }

    off_t end = lseek(fd, 0, SEEK_END);              /* seek to end: the return is the size */
    printf("file is %lld bytes\n", (long long)end);

    lseek(fd, 2 * 8, SEEK_SET);                      /* absolute: start of record 2 */
    char rec[8];
    read(fd, rec, sizeof rec);
    printf("record 2: %.8s\n", rec);

    close(fd);
    return 0;
}
```

```console
$ printf AAAAAAAABBBBBBBBCCCCCCCCDDDDDDDD > records.bin
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
file is 32 bytes
record 2: CCCCCCCC
```

Two idioms are in that code. `lseek(fd, 0, SEEK_END)` returns the file's size, because the end
is that many bytes from the start, and it is the raw equivalent of the `fseek` and `ftell` pair
the I/O module used. And `lseek(fd, 2 * 8, SEEK_SET)` is random access. The offset jumps to
byte 16 and the next `read` begins there, with no reading of the records before it. The
return type is `off_t`, a signed file-size type, 64 bits on 64-bit Linux, and you cast it to
`long long` to print it portably. `%.8s` prints at most 8 characters, because the record has
no `'\0'` of its own.

## dup2: point one descriptor at another's file

The shell's `prog > out.txt` runs `prog` with its standard output already connected to
`out.txt`, and the program never knows. The tool that does this is `dup2`. `dup2(old, new)`
makes `new` refer to the same open file as `old`, closing whatever `new` pointed at first.
Point descriptor 1 at an open file, and every `printf`, every `write(1, ...)` and every
library that writes to standard output lands in that file instead.

This is most useful across a `fork`, the pattern from the processes module. Fork a child,
redirect its standard output in the child, then `exec` the program whose output you want
captured. The parent is untouched. This `main.c` captures `echo` in `child.log`:

```c
#include <fcntl.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    pid_t pid = fork();
    if (pid < 0) { _exit(1); }
    if (pid == 0) {
        int fd = open("child.log", O_WRONLY | O_CREAT | O_TRUNC, 0644);
        dup2(fd, STDOUT_FILENO);                     /* fd 1 now points at child.log */
        close(fd);                                   /* the extra descriptor is no longer needed */
        char *argv[] = { "echo", "measured 128 requests/s", nullptr };
        execvp("echo", argv);
        _exit(127);
    }
    waitpid(pid, nullptr, 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
$ cat child.log
measured 128 requests/s
```

`./prog` itself printed nothing. `echo` wrote to its standard output, as it always does, with
no idea it had been redirected. The `dup2(fd, STDOUT_FILENO)` ran before the `exec`, so by the
time `echo` took over, descriptor 1 already pointed at `child.log`. After `dup2`, the original
`fd` and descriptor 1 both refer to the same file, so the `close(fd)` drops the spare and
leaves only descriptor 1, which is exactly what `echo` writes to. Doing the redirection in the
child keeps the parent's own standard output intact.

```quiz
id: lseek-size
question: "What does `lseek(fd, 0, SEEK_END)` return?"
options:
  - text: The size of the file in bytes, because the end is that far from the start.
    correct: true
    why: lseek returns the resulting offset, and seeking 0 bytes from the end leaves the offset at the file's length.
  - text: Always 0, since the offset argument is 0.
    why: The offset is measured from whence, and from SEEK_END a 0 offset is the end of the file, not position 0.
  - text: The number of bytes still unread from the current position.
    why: lseek with SEEK_END ignores the current position and reports the end's absolute offset, which is the size.
  - text: "-1, because you cannot seek to the end without reading first."
    why: Seeking to the end is always allowed and is the standard way to measure a file's size.
explain: Seeking 0 bytes from SEEK_END puts the offset at the end of the file, and lseek returns that offset, which is the file's size.
```

```quiz
id: dup2-order
question: "A child does `dup2(fd, STDOUT_FILENO)` then `execvp(\"echo\", argv)` where `fd` is an open file. Where does echo's output go?"
options:
  - text: Into the file `fd` refers to, because descriptor 1 was redirected before exec replaced the program.
    correct: true
    why: dup2 made descriptor 1 point at the file, and exec preserves open descriptors, so echo writes to the redirected descriptor 1.
  - text: To the terminal, because echo always writes to the terminal.
    why: echo writes to descriptor 1 whatever it points at, and the redirection before exec sent descriptor 1 to the file.
  - text: Nowhere, because exec discards the redirection done before it.
    why: exec keeps open descriptors and their redirections across the image replacement, which is why this pattern works.
  - text: Into `fd`, but not descriptor 1, so echo sees nothing.
    why: After dup2 both fd and descriptor 1 point at the same file, and echo writes to descriptor 1, so the output lands in the file.
explain: dup2 redirects descriptor 1 before exec, and exec preserves open descriptors, so the exec'd program's standard output goes to the redirected file.
```

## Build it yourself

```task
id: tail-bytes
title: Print the last five bytes
goal: |
  In `~/lab/files-and-descriptors/tail`, write `main.c` that opens `data.txt`, uses
  `lseek` to position the offset at the last five bytes of the file, reads them, and
  writes them to standard output with no trailing newline of your own. If the file is
  shorter than five bytes, print the whole file. For a `data.txt` holding `abcdefghij`
  it prints `fghij`.
hints:
  - "`lseek(fd, 0, SEEK_END)` gives the size, and you choose how many bytes to show from it."
  - "`lseek(fd, -want, SEEK_END)` backs the offset up to the last `want` bytes."
  - "Write exactly the bytes `read` returned, using `write(STDOUT_FILENO, ...)`."
folder: /home/learner/lab/files-and-descriptors/tail
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/tail
  cd /home/learner/lab/files-and-descriptors/tail
  [ -f data.txt ] || printf 'abcdefghij' > data.txt
  [ -f main.c ] || cat > main.c <<'C'
  #include <unistd.h>

  int main(void) {
      /* TODO: open data.txt, seek to the last five bytes, print them */
      return 0;
  }
  C
checks:
  - name: it prints the last five bytes
    run: cy-run /home/learner/lab/files-and-descriptors/tail
    expect: fghij
  - name: a short file prints whole
    run: |
      cd /home/learner/lab/files-and-descriptors/tail
      printf 'hi' > data.txt
      cy-run /home/learner/lab/files-and-descriptors/tail
      printf 'abcdefghij' > data.txt
    expect: hi
solution: |
  cd /home/learner/lab/files-and-descriptors/tail
  cat > main.c <<'C'
  #include <fcntl.h>
  #include <stdio.h>
  #include <unistd.h>

  int main(void) {
      int fd = open("data.txt", O_RDONLY);
      if (fd < 0) { perror("open"); return 1; }
      off_t size = lseek(fd, 0, SEEK_END);
      off_t want = size < 5 ? size : 5;
      lseek(fd, -want, SEEK_END);
      char buf[5];
      ssize_t n = read(fd, buf, (size_t)want);
      if (n > 0) write(STDOUT_FILENO, buf, (size_t)n);
      close(fd);
      return 0;
  }
  C
  cy-build .
```

````mistakes
`dup2`'s argument order is easy to reverse, and reversing it throws away your descriptor for
the file instead of redirecting the output. The call is `dup2(oldfd, newfd)`, and `newfd` is
the one that gets changed to refer to `oldfd`'s file. To send standard output to a log file
you opened as `fd`, the redirection is:

```c
dup2(fd, STDOUT_FILENO);    /* right: descriptor 1 now refers to the log file */
```

Writing the arguments the other way round closes `fd`'s file, points `fd` at the terminal and
leaves descriptor 1 unchanged, so the program keeps printing to the screen while the file
stays empty:

```c
dup2(STDOUT_FILENO, fd);    /* wrong: clobbers fd, leaves standard output alone */
```

There is no compiler error, because both are valid `int`s, and the output goes to the wrong
place. Read it as "make the second one point where the first one does", and keep the
descriptor you are overwriting on the right.
````
