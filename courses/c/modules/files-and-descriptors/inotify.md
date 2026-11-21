---
id: inotify
title: File locks and inotify
summary: "A file lock keeps cooperating processes from writing over each other, and fcntl locks a byte range. inotify turns changes to files and directories into events your program can read."
minutes: 18
objectives:
  - Lock a byte range of a file with fcntl and see a second process be refused
  - Explain that fcntl locks are advisory, so only processes that also lock are held back
  - Watch a directory for changes with inotify and read the events it reports
sources:
  - title: "fcntl(2): file locks (F_SETLK)"
    url: https://man7.org/linux/man-pages/man2/fcntl.2.html
  - title: "inotify(7) manual page"
    url: https://man7.org/linux/man-pages/man7/inotify.7.html
  - title: "The Linux Programming Interface: file locking and monitoring file events"
    url: https://man7.org/tlpi/
resources:
  - title: "flock(2): whole-file advisory locks"
    url: https://man7.org/linux/man-pages/man2/flock.2.html
    kind: reference
    note: The simpler whole-file lock, and how its semantics differ from fcntl's byte-range locks.
---

Two topics share this lesson because both are about coordination through the filesystem. A
*file lock* lets cooperating processes take turns writing a shared file instead of corrupting
it by writing at once. And *inotify* tells a process when a file or directory changes, instead
of the process polling it in a loop. Both work through descriptors you already know how to
open, and both come up the moment more than one program touches the same files.

## Locking a byte range with fcntl

`fcntl(fd, F_SETLK, &lock)` places a lock described by a `struct flock`. The fields pick a
byte range, with `l_whence`, `l_start` and `l_len`, and a type, `F_WRLCK` for an exclusive
write lock, `F_RDLCK` for a shared read lock and `F_UNLCK` to release. `F_SETLK` is the
non-blocking form. If the range is already locked by another process, it fails at once instead
of waiting, and its blocking cousin is `F_SETLKW`. In this `main.c` the parent locks the first
16 bytes, then a child tries for the same range and is refused:

```c
#include <fcntl.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int fd = open("ledger.dat", O_RDWR | O_CREAT, 0644);
    if (fd < 0) { perror("open"); return 1; }

    struct flock lock = {
        .l_type = F_WRLCK, .l_whence = SEEK_SET, .l_start = 0, .l_len = 16
    };
    if (fcntl(fd, F_SETLK, &lock) < 0) { perror("fcntl"); return 1; }
    printf("parent locked bytes 0..15\n");
    fflush(stdout);               /* flush before fork so the line is not copied */

    pid_t pid = fork();
    if (pid == 0) {
        struct flock want = {
            .l_type = F_WRLCK, .l_whence = SEEK_SET, .l_start = 0, .l_len = 16
        };
        if (fcntl(fd, F_SETLK, &want) < 0)
            printf("child: bytes 0..15 are already locked\n");
        else
            printf("child got the lock\n");
        fflush(stdout);
        _exit(0);
    }
    waitpid(pid, nullptr, 0);

    lock.l_type = F_UNLCK;
    fcntl(fd, F_SETLK, &lock);
    printf("parent released the lock\n");
    close(fd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
parent locked bytes 0..15
child: bytes 0..15 are already locked
parent released the lock
```

The child's `F_SETLK` returned `-1` because the parent held the range, and because it is the
non-blocking form, it failed instead of waiting. A child does not inherit its parent's `fcntl`
locks, so it is refused even though it shares the descriptor. Had the child called `perror` on
that failure, it would have printed `Resource temporarily unavailable`, the text for `EAGAIN`,
which Linux uses to mean "locked by someone else, try later". The `fflush` before the `fork` is
the buffer discipline from the processes module, and the extra `fflush` in the child is there
because `_exit` does not flush stdio.

The critical thing to understand is that these locks are *advisory*. The lock does not stop
another process from opening the file and writing byte 0 with `write`. It only stops another
process that also calls `fcntl` to lock the range. Advisory locks are a convention that works
when everyone follows it, like a sign-up sheet, and a process that ignores the sheet writes
anyway. So locks protect a file only among programs that agree to check them.

## Watching for changes with inotify

Polling a file to see whether it changed, statting it over and over, is wasteful and slow to
react. `inotify` replaces the poll with events. `inotify_init` returns a descriptor, and
`inotify_add_watch(fd, path, mask)` registers interest in a file or directory, where the mask
names the events you care about, such as `IN_CREATE` for a new entry, `IN_CLOSE_WRITE` for a
file closed after being written, and `IN_DELETE`. You then `read` the descriptor, and each read
delivers one or more `struct inotify_event` records describing what happened. The watch must be
in place before the change, so you set it up, then cause the change. In this `main.c` a child
writes and closes a file in a watched directory:

```c
#include <stdio.h>
#include <sys/inotify.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int in = inotify_init();
    if (in < 0) { perror("inotify_init"); return 1; }
    if (inotify_add_watch(in, "watched", IN_CLOSE_WRITE) < 0) { perror("inotify_add_watch"); return 1; }

    pid_t pid = fork();
    if (pid == 0) {
        FILE *f = fopen("watched/new.txt", "w");    /* create, write, close */
        fputs("data\n", f);
        fclose(f);
        _exit(0);
    }

    char buf[4096];
    ssize_t n = read(in, buf, sizeof buf);          /* blocks until an event arrives */
    for (char *q = buf; q < buf + n; ) {
        struct inotify_event *ev = (struct inotify_event *)q;
        if (ev->mask & IN_CLOSE_WRITE)
            printf("file written and closed: %s\n", ev->name);
        q += sizeof(struct inotify_event) + ev->len;
    }
    waitpid(pid, nullptr, 0);
    close(in);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ mkdir watched
$ ./prog
file written and closed: new.txt
```

The `read` blocked until the child closed the file, then returned one event. Without the
`mkdir`, `inotify_add_watch` fails with `ENOENT`, which is why its return is checked, since a
read with no watch at all would block forever. The loop over the buffer is the part people get
wrong. A single `read` can deliver several events packed back to back, each a fixed
`struct inotify_event` followed by a variable-length name of `ev->len` bytes, so you advance by
`sizeof(struct inotify_event) + ev->len` to reach the next one. The blocking `read` is bounded
here because the child is guaranteed to cause the event. A program watching for a change that
might never come needs a way to stop waiting, which the event-loop module provides.

```quiz
id: advisory-locks
question: "Process A holds an `fcntl` write lock on a file. Process B does not call `fcntl` at all and just `write`s to the file. What stops B?"
options:
  - text: Nothing, because fcntl locks are advisory and hold back only processes that also lock the range.
    correct: true
    why: An advisory lock is a convention, and a process that never calls fcntl is not checked and writes freely.
  - text: The kernel blocks B's write until A releases the lock.
    why: That would be a mandatory lock, which Linux no longer supports. fcntl locks do not stop a process that ignores them.
  - text: "B's write fails with `EAGAIN`."
    why: EAGAIN is what B would get from its own fcntl F_SETLK, and a plain write is not checked against the lock at all.
  - text: B's open fails.
    why: The lock does not affect opening the file. Only another fcntl lock attempt on the range is refused.
explain: fcntl locks are advisory. They coordinate only among processes that all use fcntl, and a process that writes without locking is not stopped.
```

```quiz
id: inotify-watch-timing
question: "A program wants an `IN_CREATE` event for a file a child will make. It forks the child first, and only then calls `inotify_add_watch` in the parent. What is the risk?"
options:
  - text: The child may create the file before the watch exists, so the event is missed and the parent's read blocks.
    correct: true
    why: inotify only reports events after the watch is added, and a change that happens before the watch is never delivered.
  - text: None, because inotify remembers changes from before the watch was added.
    why: inotify does not replay past events. Only changes after add_watch are reported, so order matters.
  - text: The watch will report the event twice.
    why: The event is not duplicated. The real danger is missing it entirely if it happens before the watch.
  - text: "`inotify_add_watch` will fail because a child exists."
    why: Having a child does not affect add_watch. The problem is the timing of the watch against the change.
explain: Add the watch before the change happens. inotify reports only events after the watch is in place, so set up the watch, then cause the change.
```

## Build it yourself

```task
id: watch-create
title: Report a created file
goal: |
  In `~/lab/files-and-descriptors/watch`, write `main.c` that sets an `inotify` watch for
  `IN_CREATE` on the directory `spool`, then forks a child that creates `spool/job.txt`
  and exits. The parent reads one event and prints the created name:

  ```
  created: job.txt
  ```

  Add the watch before forking, so the event is not missed, and read exactly one event's
  worth so the program always finishes.
hints:
  - "`inotify_init()` then `inotify_add_watch(in, \"spool\", IN_CREATE)` before the fork."
  - "The child does `open(\"spool/job.txt\", O_WRONLY | O_CREAT | O_TRUNC, 0644)` then closes it and `_exit(0)`."
  - "Walk the read buffer, where each event is a `struct inotify_event` and then `ev->len` name bytes, and print `ev->name` when `ev->mask & IN_CREATE`."
folder: /home/learner/lab/files-and-descriptors/watch
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/watch/spool
  cd /home/learner/lab/files-and-descriptors/watch
  rm -f spool/job.txt
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: watch spool for IN_CREATE, fork a child that creates spool/job.txt,
         read one event, print "created: job.txt" */
      return 0;
  }
  C
checks:
  - name: it reports the created file
    run: |
      cd /home/learner/lab/files-and-descriptors/watch
      rm -f spool/job.txt
      cy-run /home/learner/lab/files-and-descriptors/watch
    expect: "created: job.txt"
solution: |
  cd /home/learner/lab/files-and-descriptors/watch
  cat > main.c <<'C'
  #include <fcntl.h>
  #include <stdio.h>
  #include <sys/inotify.h>
  #include <sys/wait.h>
  #include <unistd.h>

  int main(void) {
      int in = inotify_init();
      if (in < 0) { perror("inotify_init"); return 1; }
      if (inotify_add_watch(in, "spool", IN_CREATE) < 0) { perror("add_watch"); return 1; }
      pid_t pid = fork();
      if (pid == 0) {
          int fd = open("spool/job.txt", O_WRONLY | O_CREAT | O_TRUNC, 0644);
          close(fd);
          _exit(0);
      }
      char buf[4096];
      ssize_t n = read(in, buf, sizeof buf);
      for (char *q = buf; q < buf + n; ) {
          struct inotify_event *ev = (struct inotify_event *)q;
          if (ev->mask & IN_CREATE)
              printf("created: %s\n", ev->name);
          q += sizeof(struct inotify_event) + ev->len;
      }
      waitpid(pid, nullptr, 0);
      close(in);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The `read` on an inotify descriptor has a rule the byte files do not. The buffer must be large
enough to hold at least one whole event, name included, or the read fails outright. A one-byte
buffer cannot, and the error is not a short read but `EINVAL`. `tinybuf.c` causes one event
itself and then reads it into one byte:

```c
#include <fcntl.h>
#include <stdio.h>
#include <sys/inotify.h>
#include <unistd.h>

int main(void) {
    int in = inotify_init();
    if (in < 0) { perror("inotify_init"); return 1; }
    if (inotify_add_watch(in, ".", IN_CREATE) < 0) { perror("inotify_add_watch"); return 1; }
    close(open("made.txt", O_WRONLY | O_CREAT | O_TRUNC, 0644));   /* cause one event */
    char buf[1];                      /* too small for one event */
    ssize_t n = read(in, buf, sizeof buf);
    if (n < 0) perror("read");
    close(in);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra tinybuf.c -o tinybuf
$ ./tinybuf
read: Invalid argument
```

`Invalid argument` is `EINVAL`, because the buffer is smaller than the next event needs. With
no event pending, the same `read` would simply block, and the failure comes only when there is
an event to deliver. Because a name can be long, give the read a generous buffer, a few
kilobytes at least, sized so that `sizeof(struct inotify_event) + NAME_MAX + 1` fits several
times over. This is the opposite of the byte files, where any buffer size is legal and a short
read is routine. An inotify read is all or nothing per event.
````
