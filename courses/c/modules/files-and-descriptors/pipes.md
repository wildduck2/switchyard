---
id: pipes
title: Pipes and FIFOs
summary: "A pipe is a one-way byte channel between two descriptors, the plumbing behind the shell's |. A FIFO is a pipe with a name on disk, so unrelated processes can meet on it."
minutes: 17
objectives:
  - Create a pipe and pass bytes from a child to a parent across fork
  - Close the ends you do not use, and detect end of input on a pipe
  - Create a named pipe with mkfifo and connect two separate processes through it
sources:
  - title: "pipe(2) manual page"
    url: https://man7.org/linux/man-pages/man2/pipe.2.html
  - title: "mkfifo(3) manual page"
    url: https://man7.org/linux/man-pages/man3/mkfifo.3.html
  - title: "The Linux Programming Interface: pipes and FIFOs"
    url: https://man7.org/tlpi/
resources:
  - title: "pipe(7): capacity, atomic writes, and the SIGPIPE rule"
    url: https://man7.org/linux/man-pages/man7/pipe.7.html
    kind: reference
    note: What happens when the buffer fills, when all readers close, and how much a single write delivers atomically.
---

A *pipe* is the simplest way for two processes to pass bytes, a one-way channel with a read
end and a write end, each a descriptor. Bytes written to the write end come out of the read
end in order, and that is the whole contract. It is what the shell builds when you write
`ls | wc -l`. `ls`'s standard output is the write end, and `wc`'s standard input is the read
end. This lesson creates one by hand, uses it across a `fork` the way the processes module
set up, and then gives it a name on disk so that processes that never shared a parent can
still find each other.

## One call, two descriptors

`pipe(fds)` takes an array of two `int`s and fills it in. `fds[0]` is the read end, and
`fds[1]` is the write end. The order is easy to remember, 0 for read and 1 for write, the same
as standard input being 0 and standard output being 1. After `fork`, both processes hold both
ends, because `fork` duplicates the descriptors, so to get a one-way channel, each side closes
the end it will not use. In this `main.c` the child writes and the parent reads:

```c
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int fds[2];
    if (pipe(fds) < 0) { perror("pipe"); return 1; }

    pid_t pid = fork();
    if (pid == 0) {
        close(fds[0]);                     /* child writes, so close the read end */
        const char *msg = "telemetry: cpu=0.42";
        write(fds[1], msg, strlen(msg));
        close(fds[1]);
        _exit(0);
    }
    close(fds[1]);                         /* parent reads, so close the write end */
    char buf[64];
    ssize_t n = read(fds[0], buf, sizeof buf);
    printf("parent read %zd bytes: %.*s\n", n, (int)n, buf);
    close(fds[0]);
    waitpid(pid, nullptr, 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
parent read 19 bytes: telemetry: cpu=0.42
```

The bytes the child wrote came out of the read end in the parent, nineteen of them. The `%.*s`
prints exactly `n` bytes, which matters because the pipe carries no terminator. A pipe is a
stream of bytes, not of strings, so you work with the count `read` gave you and never assume a
trailing `\0`. A single `read` got the whole message here because it was small and already
written, and a longer message could arrive in pieces, so real code loops as the last lesson
did.

## Closing the write end is what ends the read

A `read` on a pipe returns `0`, end of input, only when every copy of the write end is closed.
If any process still holds the write end open, a `read` on an empty pipe blocks, waiting for
bytes that might still come. This is why the parent above closed its own copy of `fds[1]`
before reading. If it had not, the pipe would still have a live write end, the parent's own,
and after the child finished, a parent reading to end of input would wait forever for data
that no one would send. The rule is firm. Close every end you are not going to use as soon as
you have forked, and end of input takes care of itself.

## A FIFO: a pipe with a name

A plain pipe only connects processes that inherited its descriptors, which in practice means a
parent and its children. To let two unrelated programs meet, you need a pipe with a name in the
filesystem. `mkfifo(path, mode)` creates one, a *FIFO*, also called a named pipe, a special
file that any process can `open`, one side for reading and one for writing, after which it
behaves exactly like a pipe. Opening it has one quirk worth knowing. Opening for reading blocks
until a writer opens it too, and the reverse, so the two sides meet at the open. This
`main.c` forks only to have two processes at once, and in real use they would be separate
programs started independently:

```c
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    unlink("chan");
    if (mkfifo("chan", 0644) < 0) { perror("mkfifo"); return 1; }

    pid_t pid = fork();
    if (pid == 0) {
        int wfd = open("chan", O_WRONLY);  /* blocks until a reader opens the FIFO */
        const char *msg = "queue depth 7\n";
        write(wfd, msg, strlen(msg));
        close(wfd);
        _exit(0);
    }
    int rfd = open("chan", O_RDONLY);      /* blocks until a writer opens the FIFO */
    char buf[64];
    ssize_t n = read(rfd, buf, sizeof buf);
    printf("read from FIFO: %.*s", (int)n, buf);
    close(rfd);
    waitpid(pid, nullptr, 0);
    unlink("chan");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
read from FIFO: queue depth 7
```

The FIFO `chan` is an entry in the directory. The writer and reader opened it by that name,
met at the open, and passed the line across. `unlink("chan")` removes the name afterward,
because the FIFO is not cleaned up for you the way an anonymous pipe is when its descriptors
close. The first `unlink` at the top clears a stale `chan` left by an earlier run so that
`mkfifo` does not fail with "File exists". The shell has a `mkfifo` command too, and `ls -l`
shows a FIFO with the type letter `p`:

```console
$ mkfifo demo.fifo
$ ls -l demo.fifo
prw-rw-r-- 1 learner learner 0 Nov 21 16:38 demo.fifo
$ rm demo.fifo
```

Its size is always 0, because the bytes pass through the kernel and never land on disk.

```quiz
id: pipe-ends
question: "After `pipe(fds)`, which descriptor do you read from, and which do you write to?"
options:
  - text: "Read from `fds[0]`, write to `fds[1]`."
    correct: true
    why: pipe fills index 0 with the read end and index 1 with the write end, matching stdin being 0 and stdout being 1.
  - text: "Read from `fds[1]`, write to `fds[0]`."
    why: The indices are reversed. 0 is the read end and 1 is the write end.
  - text: Either end can be read or written, because a pipe is bidirectional.
    why: A pipe is one-way, and data flows only from the write end fds[1] to the read end fds[0].
  - text: "`fds[0]` for both, and `fds[1]` is a backup."
    why: The two indices are the two distinct ends of one channel.
explain: "`fds[0]` is the read end and `fds[1]` is the write end, the same 0-read 1-write ordering as the standard descriptors."
```

```quiz
id: pipe-eof
question: "A parent forks a child that will write to a pipe, but the parent forgets to close its own copy of the write end. The child writes its data and exits. What happens when the parent reads to end of input?"
options:
  - text: The read blocks forever, because a write end is still open, the parent's own copy.
    correct: true
    why: read returns 0 only when every write end is closed, and the parent's unclosed copy keeps the pipe open for writing.
  - text: The read returns 0 as soon as the child exits.
    why: The child's exit closes the child's write end, but the parent still holds one, so the pipe is not fully closed for writing.
  - text: The read returns -1 with an error.
    why: There is no error. The read waits, because more data could still arrive through the open write end.
  - text: The parent reads its own copy of the write end's buffer.
    why: The write end is not a buffer you read. The read waits for end of input, which never comes while a write end is open.
explain: End of input on a pipe arrives only when all write ends are closed. The parent must close its own copy of the write end, or its read waits forever.
```

## Build it yourself

```task
id: pipe-count
title: Count bytes through a pipe
goal: |
  In `~/lab/files-and-descriptors/pipe`, write `main.c` that creates a pipe and forks. The
  child closes the read end, writes the exact bytes `queue depth 7\n` to the write end,
  closes it, and exits. The parent closes the write end, reads to end of input, and prints
  the total byte count and the message on one line:

  ```
  14 bytes: queue depth 7
  ```

  Close the ends you do not use so the parent's read reaches end of input.
hints:
  - "`pipe(fds)` gives the read end `fds[0]` and the write end `fds[1]`, so the child closes `fds[0]` and the parent closes `fds[1]`."
  - "Read in a loop that accumulates into the buffer until `read` returns 0, summing the counts."
  - "`printf(\"%zu bytes: %.*s\", total, (int)total, buf);` prints the count and the exact bytes."
folder: /home/learner/lab/files-and-descriptors/pipe
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/pipe
  cd /home/learner/lab/files-and-descriptors/pipe
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <unistd.h>

  int main(void) {
      /* TODO: pipe, fork, child writes "queue depth 7\n", parent counts and prints */
      return 0;
  }
  C
checks:
  - name: it reports the byte count and the message
    run: cy-run /home/learner/lab/files-and-descriptors/pipe
    expect: "14 bytes: queue depth 7"
solution: |
  cd /home/learner/lab/files-and-descriptors/pipe
  cat > main.c <<'C'
  #include <stdio.h>
  #include <string.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      int fds[2];
      if (pipe(fds) < 0) { perror("pipe"); return 1; }
      pid_t pid = fork();
      if (pid == 0) {
          close(fds[0]);
          const char *msg = "queue depth 7\n";
          write(fds[1], msg, strlen(msg));
          close(fds[1]);
          _exit(0);
      }
      close(fds[1]);
      char buf[256];
      size_t total = 0;
      ssize_t n;
      while ((n = read(fds[0], buf + total, sizeof buf - total)) > 0)
          total += (size_t)n;
      close(fds[0]);
      waitpid(pid, nullptr, 0);
      printf("%zu bytes: %.*s", total, (int)total, buf);
      return 0;
  }
  C
  cy-build .
```

````mistakes
Closing the read end while a writer keeps going is the other half of the end-of-input rule,
and it is not quiet. Writing to a pipe whose every read end is closed delivers a `SIGPIPE`,
whose default action is to kill the process on the spot. `sigpipe.c` closes its only read end
and then writes:

```c
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    int fds[2];
    if (pipe(fds) < 0) { perror("pipe"); return 1; }
    close(fds[0]);                      /* no reader left */
    const char *msg = "nobody is listening\n";
    write(fds[1], msg, strlen(msg));
    printf("after write\n");            /* never reached */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sigpipe.c -o sigpipe
$ ./sigpipe
$ echo "exit status: $?"
exit status: 141
```

Nothing printed, and the exit status is 141, which is 128 plus signal 13, `SIGPIPE`. The shell
reports a death by signal that way, and zsh prints no message for this one. The program was
terminated at the `write`, so `after write` never ran. This is the same thing that stops a
shell pipeline when the reader quits early, as in `yes | head`. Handling it deliberately
belongs to the signals module. The lesson here is that a pipe with no reader is a dead end,
and writing to it ends your program unless you arrange otherwise.
````
