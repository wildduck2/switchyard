---
id: toctou
title: "TOCTOU"
summary: "Checking a file with access() and then opening it leaves a window in which another process can swap the path for a symlink. Open once with O_NOFOLLOW, then check the descriptor you hold with fstat."
minutes: 20
objectives:
  - "Explain why a check followed by a use of the same path is a race"
  - "Replace access() then open() with open() then fstat() on the descriptor"
  - "Name the open flags that make file creation and symlink handling atomic"
sources:
  - title: "access(2)"
    url: https://man7.org/linux/man-pages/man2/access.2.html
  - title: "open(2)"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "stat(2), fstat and lstat"
    url: https://man7.org/linux/man-pages/man2/stat.2.html
  - title: "path_resolution(7)"
    url: https://man7.org/linux/man-pages/man7/path_resolution.7.html
resources:
  - title: "SEI CERT C: FIO45-C, avoid TOCTOU race conditions while accessing files"
    url: https://wiki.sei.cmu.edu/confluence/display/c/FIO45-C.+Avoid+TOCTOU+race+conditions+while+accessing+files
    kind: reference
    note: The rule behind this lesson, with the compliant open-then-fstat pattern.
  - title: "openat2(2)"
    url: https://man7.org/linux/man-pages/man2/openat2.2.html
    kind: reference
    note: The Linux call that refuses symlinks and path escapes for a whole lookup, not only the last component.
---

A program that accepts an uploaded file checks that the path is something it may read,
and then opens the path. Each step is reasonable alone. Together they contain a gap:
the check looked at the path as it was, the open looks at the path as it is, and the
two moments are not the same moment. This family of bug is called *TOCTOU*, time of
check to time of use, and it is the filesystem version of reading a value and then
acting on it after someone else changed it.

## A path is a name, looked up again every time

A path such as `upload.txt` is a name. Every system call that takes it walks the
directories and resolves the name again, and between two calls any other process with
write access to that directory can make the name mean something else. The timeline:

```text
your process                          another process
-----------------------------------   --------------------------------
access("upload.txt", R_OK)  -> ok     (upload.txt is a plain file)
                                      unlink("upload.txt")
   <- the window ->                   symlink("secret.txt", "upload.txt")
open("upload.txt", O_RDONLY)          (upload.txt now leads to secret.txt)
read(...)   -> the secret
```

The check passed for one file and the use acted on another. The classic setting is a
program that runs with more privilege than its caller, a *setuid* program, which
Linux starts with the file owner's privileges. `access()` answers "could the real
user, the one who ran me, read this?", and then `open()` runs with the effective
user's power. The attacker wins the race to point the checked name at a file that only
the privileged user can read. This lesson runs without privileges, so it shows the same
shape with a plain file and a symlink. The attacker is simulated by a function in the
program, so the window is deterministic instead of a matter of timing. Save this as
`main.c` in a folder of its own, such as `~/toctou`:

```c
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

/* stands in for a second process that wins the race */
static void attacker(const char *path) {
    unlink(path);
    symlink("secret.txt", path);
}

int main(void) {
    const char *path = "upload.txt";

    if (access(path, R_OK) != 0) {
        perror("access");
        return 1;
    }
    puts("check: upload.txt is readable");

    attacker(path); /* the window between check and use */

    int fd = open(path, O_RDONLY);
    char buf[64];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    buf[n] = '\0';
    printf("use: read \"%s\" through upload.txt\n", buf);
    close(fd);
    return 0;
}
```

```console
$ printf "hello from the user" > upload.txt
$ printf "root-only-token" > secret.txt
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
check: upload.txt is readable
use: read "root-only-token" through upload.txt
$ ls -l upload.txt | cut -d" " -f1,9-
lrwxrwxrwx upload.txt -> secret.txt
```

The program announced it was reading `upload.txt` and read `secret.txt`. The final `ls`
shows what the attacker did. The path is now a symbolic link. No compiler flag or
sanitizer catches this, because every line is correct. The bug is the design, because the
decision and the action use the path twice.

```warning
The manual page for `access(2)` says it outright: using it to check permission before
opening "creates a security hole" because of exactly this race. `access` has a narrow
legitimate use, telling a user whether a file is reachable, but never as the
permission check that guards an `open`.
```

## The fix: open once, then check what you hold

You cannot make two path lookups atomic, so use one. Open the file first, then ask
about the *descriptor*, the number the kernel gave you for the object it actually
opened. A descriptor cannot be re-pointed: it stays attached to that one file, whatever
happens to the name afterward. `fstat` reads the file's type and owner from the
descriptor, and the open flags close the gaps in the lookup itself. Replace `main.c` with
this version:

```c
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void attacker(const char *path) {
    unlink(path);
    symlink("secret.txt", path);
}

/* open first, then judge the object you actually hold */
static int open_upload(const char *path) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        errno = EINVAL;
        return -1;
    }
    return fd;
}

int main(int argc, char **) {
    const char *path = "upload.txt";
    if (argc > 1) attacker(path); /* any argument: the attacker wins the race */

    int fd = open_upload(path);
    if (fd < 0) {
        printf("refused: %s\n", strerror(errno));
        return 1;
    }
    char buf[64];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    buf[n] = '\0';
    printf("read \"%s\"\n", buf);
    close(fd);
    return 0;
}
```

The first program left `upload.txt` as the attacker's symlink, so remove it before you
write a fresh upload. Without the `rm`, the shell's `>` follows the link, writes the
user's text over `secret.txt`, and the new program refuses the link, which is the same
attack played through the shell:

```console
$ rm -f upload.txt; printf "hello from the user" > upload.txt
$ printf "root-only-token" > secret.txt
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
read "hello from the user"
$ ./prog race; echo "exit=$?"
refused: Too many levels of symbolic links
exit=1
$ rm -f upload.txt; mkdir upload.txt; ./prog; echo "exit=$?"
refused: Invalid argument
exit=1
```

Three cases, one function. A regular file is read. With the attacker's symlink in place,
`O_NOFOLLOW` makes the open itself fail with `ELOOP`, the error that prints as "Too many
levels of symbolic links". The kernel refused to follow the final path component, and no
time passed between deciding and acting because deciding is acting. When the path is a
directory, the open succeeds, since a directory can be opened read-only, and the `fstat`
on the descriptor shows `S_ISREG` is false, so the function refuses. Every decision is
made about the object the descriptor names. Two more flags earn their place here:

- `O_CLOEXEC` marks the descriptor close-on-exec, so a child process this program
  starts does not inherit the file.
- `O_EXCL` with `O_CREAT` makes creation atomic. The open fails if the path already
  exists, including as a symlink. This is the correct way to create a file you intend
  to own, and checking "does it exist?" first and then creating it is the same race.
  `mkstemp` builds on it for temporary files, and C11's `fopen(path, "wx")` is the
  portable spelling.

## Beyond the last component

`O_NOFOLLOW` guards only the final path component. A symlink in a directory earlier in
the path, `/tmp/work/upload.txt` where `work` was swapped, is still followed. Two
tools cover the rest:

- `openat(dirfd, name, ...)` resolves a name relative to a directory you already hold
  open. Open the directory once, check it, and every later lookup starts from that fixed
  place instead of from the root.
- `openat2` on Linux 5.6 and later takes a `RESOLVE_NO_SYMLINKS` flag, and
  `RESOLVE_BENEATH`, which refuses any path that climbs out of the directory, so the
  whole lookup is constrained and not only its last step.

The habit to build is general: when a program needs "check, then act", look for a way to
make the act itself fail when the check would have. Locking, atomic creation and
descriptor-based checks are all that move the decision into the operation.

## Check yourself

```quiz
id: toctou-which
question: "Which sequence contains a TOCTOU race?"
options:
  - text: "`if (access(p, W_OK) == 0) fd = open(p, O_WRONLY);`"
    correct: true
    why: "The path is resolved twice, and between the two calls it can be made to name a different file."
  - text: "`fd = open(p, O_WRONLY | O_NOFOLLOW); fstat(fd, &st);`"
    why: "The check is made on the descriptor, which cannot be re-pointed. This is the fix."
  - text: "`fd = open(p, O_WRONLY | O_CREAT | O_EXCL, 0600);`"
    why: "Existence is tested and the file created in one atomic operation, so there is no window."
  - text: "`fd = mkstemp(tmpl);`"
    why: "mkstemp creates the file atomically with O_EXCL. No separate check exists."
explain: "A check on a path followed by a use of the same path leaves a window. Opening first and checking the descriptor, or letting the open fail by itself, closes it."
```

```quiz
id: fstat-meaning
question: "Why is `fstat(fd, &st)` after `open` safe against the path being swapped, when `stat(path, &st)` before `open` is not?"
options:
  - text: "A descriptor stays attached to the one file the kernel opened, whatever happens to its name afterward."
    correct: true
    why: "fstat reads the object the descriptor refers to, so the answer cannot be changed by renaming or replacing the path."
  - text: "fstat is faster, so another process has no time to interfere."
    why: "Speed is not the property. A race is eliminated by structure, not by being quick."
  - text: "fstat locks the directory while it runs."
    why: "fstat takes no lock on the directory. It reads metadata of an already-open file."
  - text: "stat cannot follow symbolic links."
    why: "stat does follow them. The difference is that it resolves the path again."
explain: "The path is looked up once, at `open`. After that you hold the object, and `fstat` describes that object, not a name that may have moved."
```

```quiz
id: nofollow-trace
question: "`open(\"/var/app/in.txt\", O_RDONLY | O_NOFOLLOW)` where `/var/app/in.txt` is a symlink. What happens?"
options:
  - text: "The call fails with ELOOP and no file is opened."
    correct: true
    why: "O_NOFOLLOW refuses to follow a symlink in the last component and reports ELOOP."
  - text: "It opens the link target as usual, since O_NOFOLLOW only affects writes."
    why: "O_NOFOLLOW applies to the open of the final component for any access mode."
  - text: "It opens the symlink itself and read() returns the target path."
    why: "That needs O_PATH or readlink. A plain O_RDONLY | O_NOFOLLOW open of a symlink fails."
  - text: "It is undefined behavior."
    why: "The behavior is defined by POSIX and Linux: the open fails with ELOOP."
explain: "`O_NOFOLLOW` makes an open of a final-component symlink fail with `ELOOP`. A symlink earlier in the path is still followed, which is what `openat` and `openat2` handle."
```

## Open a report safely

```task
id: safe-open
title: Open once, then check the descriptor
goal: |
  In `~/lab/secure-coding/report`, `open_report(path)` in `report.c` checks the path
  with `access()` and then opens it. Rewrite it so it returns a read-only descriptor
  for a **regular file** and `-1` for anything else: a symlink, a directory, or a path
  that does not exist. It must make no `access()` call, must not follow a symlink in the
  last component, and the descriptor must be close-on-exec.
hints:
  - "`open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)`, and if it returns a negative number, return -1."
  - "Then `fstat(fd, &st)` and test `S_ISREG(st.st_mode)`. Close the descriptor and return -1 when it is not a regular file."
  - "`fstat` needs `<sys/stat.h>`. The starter already defines `_GNU_SOURCE` so the open flags are visible under `-std=c23`."
folder: /home/learner/lab/secure-coding/report
setup: |
  mkdir -p /home/learner/lab/secure-coding/report
  cd /home/learner/lab/secure-coding/report
  [ -f report.h ] || cat > report.h <<'H'
  int open_report(const char *path);
  H
  [ -f report.c ] || cat > report.c <<'C'
  #define _GNU_SOURCE
  #include <fcntl.h>
  #include <sys/stat.h>
  #include <unistd.h>
  #include "report.h"

  int open_report(const char *path) {
      if (access(path, R_OK) != 0) return -1;   /* TODO: check, then use, is a race */
      return open(path, O_RDONLY);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <unistd.h>
  #include "report.h"

  int main(int argc, char **argv) {
      if (argc < 2) return 1;
      int fd = open_report(argv[1]);
      if (fd < 0) {
          puts("refused");
          return 1;
      }
      char buf[64];
      ssize_t n = read(fd, buf, sizeof buf - 1);
      buf[n > 0 ? n : 0] = '\0';
      printf("report: %s\n", buf);
      close(fd);
      return 0;
  }
  M
checks:
  - name: a regular file opens, and a symlink, a directory and a missing path are refused
    run: |
      cy-test /home/learner/lab/secure-coding/report <<'T'
      #define _GNU_SOURCE
      #include <cy/assert.h>
      #include <fcntl.h>
      #include <stdio.h>
      #include <sys/stat.h>
      #include <unistd.h>
      #include "report.h"
      static char dir[] = "/tmp/cy-report-XXXXXX";
      static void paths(char *file, char *link, char *sub, char *none) {
          sprintf(file, "%s/r.txt", dir);
          sprintf(link, "%s/link", dir);
          sprintf(sub, "%s/sub", dir);
          sprintf(none, "%s/none", dir);
      }
      CY_TEST(cases) {
          CY_ASSERT(mkdtemp(dir) != nullptr);
          char file[64], link[64], sub[64], none[64];
          paths(file, link, sub, none);
          FILE *f = fopen(file, "w");
          CY_ASSERT(f != nullptr);
          fputs("quarterly", f);
          fclose(f);
          CY_ASSERT(symlink(file, link) == 0);
          CY_ASSERT(mkdir(sub, 0700) == 0);

          int fd = open_report(file);
          CY_ASSERT(fd >= 0);
          char buf[16] = {0};
          CY_ASSERT_EQ(read(fd, buf, sizeof buf - 1), 9);
          CY_ASSERT_STR(buf, "quarterly");
          CY_ASSERT((fcntl(fd, F_GETFD) & FD_CLOEXEC) != 0);
          close(fd);

          CY_ASSERT_EQ(open_report(link), -1);
          CY_ASSERT_EQ(open_report(sub), -1);
          CY_ASSERT_EQ(open_report(none), -1);

          unlink(link);
          unlink(file);
          rmdir(sub);
          rmdir(dir);
      }
      T
    expect: ok
  - name: the check-then-use call is gone from the source
    run: grep -c 'access *(' /home/learner/lab/secure-coding/report/report.c || true
    expect: "0"
solution: |
  cd /home/learner/lab/secure-coding/report
  cat > report.c <<'C'
  #define _GNU_SOURCE
  #include <fcntl.h>
  #include <sys/stat.h>
  #include <unistd.h>
  #include "report.h"

  int open_report(const char *path) {
      int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
      if (fd < 0) return -1;
      struct stat st;
      if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
          close(fd);
          return -1;
      }
      return fd;
  }
  C
  cy-build .
```

````mistakes
Forgetting that the POSIX names are hidden by default under `-std=c23`. The program
above begins with `#define _GNU_SOURCE`. Without that first line GCC does not know
`symlink`, `O_NOFOLLOW` or `O_CLOEXEC`, and says so. `sed 1d` copies the file without its
first line:

```console
$ sed 1d main.c > plain.c
$ gcc -std=c23 -Wall -Wextra plain.c -o prog 2>&1 | head -12
plain.c: In function 'attacker':
plain.c:10:5: error: implicit declaration of function 'symlink' [-Wimplicit-function-declaration]
   10 |     symlink("secret.txt", path);
      |     ^~~~~~~
plain.c: In function 'open_upload':
plain.c:15:36: error: 'O_NOFOLLOW' undeclared (first use in this function)
   15 |     int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
      |                                    ^~~~~~~~~~
plain.c:15:36: note: each undeclared identifier is reported only once for each function it appears in
plain.c:15:49: error: 'O_CLOEXEC' undeclared (first use in this function); did you mean 'FD_CLOEXEC'?
   15 |     int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
      |                                                 ^~~~~~~~~
```

The suggestion `FD_CLOEXEC` is a different constant, for `fcntl`, and is the wrong fix.
Put `#define _GNU_SOURCE` before the first `#include`.
````
