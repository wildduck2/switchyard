---
id: mmap
title: mmap
summary: "mmap maps a file into your address space so you read and write it as an array of bytes, with no read or write calls and no offset to track. It shines for random access over a large file."
minutes: 16
objectives:
  - Map a file into memory with mmap and read it as a byte array
  - Explain MAP_PRIVATE against MAP_SHARED, and write a file through a shared mapping
  - Size the mapping from fstat, and release it with munmap
sources:
  - title: "mmap(2) manual page"
    url: https://man7.org/linux/man-pages/man2/mmap.2.html
  - title: "The Linux Programming Interface: memory mappings"
    url: https://man7.org/tlpi/
  - title: "Modern C, 3rd edition: a model of address and memory"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "msync(2): flushing a shared mapping to disk"
    url: https://man7.org/linux/man-pages/man2/msync.2.html
    kind: reference
    note: When changes to a MAP_SHARED mapping reach the file, and how to force them.
---

`read` copies bytes from a file into a buffer you own. `mmap` does something stranger and
often faster. It makes the file appear in your address space, so that a region of memory and
the file become the same bytes. After the call you have a pointer, and indexing it reads the
file. There is no buffer to fill, no offset to advance and no `read` loop, because the kernel
brings pages in as you touch them. For scanning a large file, or jumping around inside one,
this is both less code and less copying. This lesson maps a file for reading, then for
writing, and shows where the bytes live.

## Mapping a file for reading

`mmap(addr, len, prot, flags, fd, offset)` has six arguments, but most take their usual value.
You pass `nullptr` for `addr` to let the kernel choose where. `len` is how many bytes to map,
which you get from `fstat` on the descriptor. `prot` is the access you want, `PROT_READ` here,
and `flags` is `MAP_PRIVATE` for a mapping only you see. `fd` is the open file, and `offset`
is 0 to start at the beginning. It returns a pointer, or the sentinel `MAP_FAILED` on error.
`fstat(fd, &st)` is `stat` on an already-open descriptor, the way to learn the file's size
here. This `main.c` maps `access.log`:

```c
#include <fcntl.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void) {
    int fd = open("access.log", O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }

    struct stat st;
    fstat(fd, &st);
    size_t len = (size_t)st.st_size;

    char *p = mmap(nullptr, len, PROT_READ, MAP_PRIVATE, fd, 0);
    if (p == MAP_FAILED) { perror("mmap"); return 1; }
    close(fd);                    /* the mapping keeps the file's data alive */

    long lines = 0;
    for (size_t i = 0; i < len; i++)
        if (p[i] == '\n') lines++;

    size_t first = 0;
    while (first < len && p[first] != '\n') first++;
    printf("%zu bytes, %ld lines\n", len, lines);
    printf("first line: %.*s\n", (int)first, p);

    munmap(p, len);
    return 0;
}
```

```console
$ printf 'GET /a\nGET /b\nGET /c\n' > access.log
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
21 bytes, 3 lines
first line: GET /a
```

`p[i]` reads byte `i` of the file. The loop counts newlines by walking the array, never calling
`read`, and `%.*s` prints the first line straight out of the mapping. Two details are worth
marking. After `mmap`, you can `close(fd)`, because the mapping holds its own reference to the
file, so the descriptor is no longer needed. And when you are done, `munmap(p, len)` releases
the region. The mapping does not grow the file or copy it. It is a window onto the bytes
already there.

## MAP_PRIVATE against MAP_SHARED

The `flags` argument decides what your writes mean. `MAP_PRIVATE` gives you a private,
copy-on-write view. You may write to it if `prot` includes `PROT_WRITE`, but your changes stay
in your process and never reach the file. `MAP_SHARED` does the opposite. Writes to the mapping
are writes to the file, visible to every other process mapping or reading it. To change a file
through memory, you open it `O_RDWR`, map it `PROT_READ | PROT_WRITE` and `MAP_SHARED`, and
assign to the bytes, as this `main.c` does:

```c
#include <fcntl.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void) {
    int fd = open("header.bin", O_RDWR);
    if (fd < 0) { perror("open"); return 1; }
    struct stat st;
    fstat(fd, &st);
    size_t len = (size_t)st.st_size;

    unsigned char *p = mmap(nullptr, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (p == MAP_FAILED) { perror("mmap"); return 1; }
    close(fd);

    p[0] = 0xFF;                  /* writing memory writes the file */
    msync(p, len, MS_SYNC);       /* force the change out to disk now */
    munmap(p, len);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ printf 'ABCD' > header.bin
$ od -An -tx1 header.bin
 41 42 43 44
$ ./prog
$ od -An -tx1 header.bin
 ff 42 43 44
```

The first byte changed from `41`, an `A`, to `ff`, with no `write` call anywhere. The
assignment `p[0] = 0xFF` was the write. Another process reading the file sees the change at
once, because a shared mapping and `read` go through the same page cache. `msync` with
`MS_SYNC` forces the page out to the disk itself before it returns. Without it the kernel
would still write the page back eventually, but `msync` is how you know it has reached the
disk, which matters if the machine might crash. Had this used `MAP_PRIVATE`, the `od`
afterward would still show `41`, because a private write is yours alone.

## When mmap earns its place

`mmap` is not always the right tool. For a small file read once front to back, a `read` loop
is simpler and just as fast. `mmap` wins when you access a large file randomly, jumping to any
offset by indexing with no `lseek`, when several processes share one file's data without each
copying it, or when you want the file to look like an array so that your code can treat it as
one. It also has sharp edges the `read` calls do not. A mapping is made of whole pages,
touching a page that lies wholly past the end of the file kills the process with `SIGBUS`, a
bus error, and a zero-length file cannot be mapped at all. The Mistakes box meets that last
one.

```quiz
id: mmap-shared-write
question: "A file is mapped with `PROT_READ | PROT_WRITE` and `MAP_SHARED`, and the program does `p[0] = 0xFF;`. What happens to the file on disk?"
options:
  - text: Its first byte becomes 0xFF, because a write to a shared mapping is a write to the file.
    correct: true
    why: MAP_SHARED ties the mapping to the file, so assigning to the mapped memory changes the file's bytes.
  - text: Nothing, because mappings never change the file, only a copy.
    why: That describes MAP_PRIVATE. A MAP_SHARED mapping writes through to the file.
  - text: The file grows by one byte.
    why: Writing within the mapped length changes a byte in place and does not extend the file.
  - text: It changes only after an explicit `write` call.
    why: The assignment is the write, and no write call is involved. msync only controls when the page reaches the disk.
explain: With MAP_SHARED and PROT_WRITE, assigning to the mapped memory writes through to the file. MAP_PRIVATE would keep the change private to the process.
```

```quiz
id: mmap-private-trace
question: "A file holding `ABCD` is mapped with `MAP_PRIVATE` and `PROT_READ | PROT_WRITE`. The program does `p[0] = 'Z';`, unmaps, and another program reads the file. What does it see?"
options:
  - text: "`ABCD`, because a MAP_PRIVATE write is copy-on-write and never reaches the file."
    correct: true
    why: MAP_PRIVATE gives a private copy on the first write, and the file itself is untouched, so a later reader sees the original bytes.
  - text: "`ZBCD`, because the write went to the file."
    why: That would happen with MAP_SHARED. MAP_PRIVATE keeps the change in the writing process only.
  - text: Undefined bytes, because the mapping was unmapped.
    why: Unmapping does not corrupt the file, which kept its original contents the whole time.
  - text: "`Z` followed by three zero bytes."
    why: The file is unchanged at four bytes ABCD. Only the private in-memory copy held Z, and it is gone after unmap.
explain: MAP_PRIVATE is copy-on-write, so the first write makes a private page and the file is never modified, and another reader still sees ABCD.
```

## Build it yourself

```task
id: mmap-count-lines
title: Count lines with mmap
goal: |
  In `~/lab/files-and-descriptors/mmap`, write `main.c` that maps the file named by its
  first argument with `mmap` and prints the number of newline bytes, `\n`, in it, on its own
  line. Size the mapping with `fstat`, scan it as a byte array, and `munmap` it. For a file
  holding `alpha\nbeta\ngamma\n` it prints `3`, and an empty file prints `0`, without calling
  `mmap` on zero bytes.
hints:
  - "`fstat(fd, &st)` gives `st.st_size`, so map that many bytes with `PROT_READ` and `MAP_PRIVATE`."
  - "Guard the empty case, and if the size is 0, print 0 without calling `mmap`."
  - "Count by walking `p[i]` for `i` from 0 to the length, testing `p[i] == '\\n'`."
folder: /home/learner/lab/files-and-descriptors/mmap
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/mmap
  cd /home/learner/lab/files-and-descriptors/mmap
  [ -f input.txt ] || printf 'alpha\nbeta\ngamma\n' > input.txt
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(int argc, char **argv) {
      (void)argc; (void)argv;
      /* TODO: mmap argv[1], count '\n' bytes, print the count */
      return 0;
  }
  C
checks:
  - name: it counts three lines
    run: cy-run /home/learner/lab/files-and-descriptors/mmap input.txt
    expect: "3"
  - name: an empty file counts zero
    run: |
      cd /home/learner/lab/files-and-descriptors/mmap
      printf '' > empty.txt
      cy-run /home/learner/lab/files-and-descriptors/mmap empty.txt
    expect: "0"
solution: |
  cd /home/learner/lab/files-and-descriptors/mmap
  cat > main.c <<'C'
  #include <fcntl.h>
  #include <stdio.h>
  #include <sys/mman.h>
  #include <sys/stat.h>
  #include <unistd.h>

  int main(int argc, char **argv) {
      const char *path = argc > 1 ? argv[1] : "input.txt";
      int fd = open(path, O_RDONLY);
      if (fd < 0) { perror("open"); return 1; }
      struct stat st;
      fstat(fd, &st);
      size_t len = (size_t)st.st_size;
      long lines = 0;
      if (len > 0) {
          char *p = mmap(nullptr, len, PROT_READ, MAP_PRIVATE, fd, 0);
          if (p == MAP_FAILED) { perror("mmap"); return 1; }
          for (size_t i = 0; i < len; i++)
              if (p[i] == '\n') lines++;
          munmap(p, len);
      }
      close(fd);
      printf("%ld\n", lines);
      return 0;
  }
  C
  cy-build .
```

````mistakes
A zero-length file cannot be mapped. `mmap` needs a length greater than 0, and an empty file
gives a size of 0, so the call fails with `EINVAL`. `emptymap.c` maps whatever size `fstat`
reports:

```c
#include <fcntl.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void) {
    int fd = open("empty.txt", O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }
    struct stat st;
    fstat(fd, &st);
    char *p = mmap(nullptr, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (p == MAP_FAILED) { perror("mmap"); return 1; }
    munmap(p, (size_t)st.st_size);
    close(fd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra emptymap.c -o emptymap
$ printf '' > empty.txt
$ ./emptymap
mmap: Invalid argument
```

`Invalid argument` is the text for `EINVAL`, here because the length was 0. This is why real
code checks the size before mapping and treats the empty file as the trivial case, as the task
does. The deeper habit is to check `mmap`'s return against `MAP_FAILED` every time. Unlike a
null pointer, the sentinel is `(void *)-1`, so a mapping that failed is not null and will not
trip an `if (!p)` check. Test it with `== MAP_FAILED`.
````
