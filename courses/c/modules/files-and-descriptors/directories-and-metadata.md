---
id: directories-and-metadata
title: Directories and metadata
summary: "stat reads a file's metadata: its size, type and permissions. opendir and readdir list a directory's entries, and together they let you walk a tree."
minutes: 17
objectives:
  - Read a file's size and type from stat and test the type with the S_IS macros
  - List a directory's entries with opendir and readdir
  - Build a full path from a directory and an entry, and walk a tree with recursion
sources:
  - title: "stat(2) manual page"
    url: https://man7.org/linux/man-pages/man2/stat.2.html
  - title: "readdir(3) manual page"
    url: https://man7.org/linux/man-pages/man3/readdir.3.html
  - title: "The Linux Programming Interface: file attributes and directories"
    url: https://man7.org/tlpi/
resources:
  - title: "opendir(3): opening a directory stream"
    url: https://man7.org/linux/man-pages/man3/opendir.3.html
    kind: reference
    note: The DIR stream type, and the pairing of opendir, readdir and closedir.
---

So far a file has been a sequence of bytes. It also has *metadata*, a size, a type such as
regular file, directory, symbolic link or device, a set of permission bits, timestamps and the
IDs of its owner. The kernel keeps all of it, and `stat` reads it into a `struct stat`. A
directory, meanwhile, is itself a kind of file, one whose contents are a list of names. You do
not `read` it with the byte calls but with `opendir` and `readdir`. This lesson covers both,
and then joins them to walk a directory tree, the thing `ls -R` and `find` do.

## stat: a file's metadata

`stat(path, &st)` fills a `struct stat` and returns 0, or `-1` if the path cannot be reached.
Two fields matter most often, `st_size`, the size in bytes, and `st_mode`, which packs the type
and the permission bits together. You do not read the type bits by hand. `<sys/stat.h>` gives
macros that test them, `S_ISREG` for a regular file, `S_ISDIR` for a directory and `S_ISLNK`
for a symbolic link, and this `main.c` uses the first two:

```c
#include <stdio.h>
#include <sys/stat.h>

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        struct stat st;
        if (stat(argv[i], &st) < 0) { perror(argv[i]); continue; }
        const char *kind = S_ISDIR(st.st_mode) ? "dir " :
                           S_ISREG(st.st_mode) ? "file" : "other";
        printf("%s  %s  %lld bytes\n", kind, argv[i], (long long)st.st_size);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ printf 'hello world' > note.txt
$ mkdir logs
$ ./prog note.txt logs missing.txt
file  note.txt  11 bytes
dir   logs  4096 bytes
missing.txt: No such file or directory
```

`note.txt` is a regular file of 11 bytes, the length of `hello world`. `logs` is a directory,
and its size of 4096 is the space the filesystem gives the directory itself, not a count of
what is in it. A directory's size is not the sum of its files, so never read it that way. The
missing path made `stat` return `-1`, and `perror` printed the reason. The `st_size` field has
type `off_t`, the same signed file-size type `lseek` returned, so it prints through a
`long long` cast.

## Listing a directory

`opendir(path)` returns a `DIR *`, a directory stream, and each call to `readdir` returns the
next entry as a `struct dirent *`, or `nullptr` when the entries run out. The field you want is
`d_name`, the entry's name. Two things about the list are easy to get wrong, so meet them now.
It includes `.` and `..`, the directory itself and its parent, and it is in no particular
order, whatever order the filesystem returns names in. If you want them sorted, you sort them
yourself, as this `main.c` does:

```c
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int by_name(const void *a, const void *b) {
    return strcmp(*(const char *const *)a, *(const char *const *)b);
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : ".";
    DIR *d = opendir(path);
    if (!d) { perror("opendir"); return 1; }

    char *names[256];
    int n = 0;
    struct dirent *e;
    while ((e = readdir(d)) != nullptr) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        names[n++] = strdup(e->d_name);        /* copy: the dirent is reused next call */
    }
    closedir(d);

    qsort(names, (size_t)n, sizeof names[0], by_name);
    for (int i = 0; i < n; i++) {
        puts(names[i]);
        free(names[i]);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ mkdir proj
$ touch proj/Makefile proj/alpha.h proj/main.c proj/zeta.c
$ ./prog proj
Makefile
alpha.h
main.c
zeta.c
```

The entries came back sorted because `qsort` put them in order, and `readdir` gave no promise
about the order they arrived in. Note the `strdup`. The `struct dirent` that `readdir` returns
may be reused on the next call, so its `d_name` is only valid until then. To keep the names, as
sorting requires, you copy them. `Makefile` sorts before `alpha.h` because `strcmp` compares
byte values and uppercase letters come before lowercase ones in ASCII. The fixed `names[256]`
keeps the program short, and a real one would grow the array or check `n` before each
store.

## Walking a tree

A tree walk is `readdir` plus `stat` plus recursion. List a directory, and for each entry that
is itself a directory, list that too. The one piece of care is the path. `readdir` gives a bare
name like `app.c`, not a path you can `stat` from where you are standing. You have to join it
to the directory you are reading, `root/src/app.c`, before `stat` or a recursive `opendir` can
find it:

```c
#include <dirent.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

static void walk(const char *path, int depth) {
    DIR *d = opendir(path);
    if (!d) return;
    struct dirent *e;
    while ((e = readdir(d)) != nullptr) {
        if (e->d_name[0] == '.') continue;                 /* skip ., .. and dotfiles */
        char full[1024];
        snprintf(full, sizeof full, "%s/%s", path, e->d_name);
        struct stat st;
        if (stat(full, &st) < 0) continue;
        printf("%*s%s\n", depth * 2, "", e->d_name);       /* indent by depth */
        if (S_ISDIR(st.st_mode)) walk(full, depth + 1);
    }
    closedir(d);
}

int main(int argc, char **argv) {
    walk(argc > 1 ? argv[1] : ".", 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ mkdir -p root/src root/docs
$ touch root/src/app.c root/src/util.c root/README root/docs/guide.md
$ ./prog root
docs
  guide.md
src
  app.c
  util.c
README
```

`snprintf` builds `root/src` from the directory and the entry, and that joined path is what
`stat` and the recursive `walk` use. The indentation, `%*s` with a width of `depth * 2` and an
empty string, shows the depth. As with the flat listing, the order within each directory is
whatever `readdir` produced, and yours may differ, so a tool that needs stable output sorts
each level. Here the structure, not the order, is the point.

```quiz
id: dir-size
question: "`stat` reports a directory's `st_size` as 4096. What is that number?"
options:
  - text: The size of the directory file itself on disk, which says nothing about its contents.
    correct: true
    why: A directory is a file whose data is its list of names. st_size measures that file and says nothing about the sizes of the entries.
  - text: The combined size of all files in the directory.
    why: A directory's size is unrelated to the sizes of its entries, and to total those you must stat each one.
  - text: The number of entries in the directory.
    why: st_size is a byte count of the directory file. Use readdir to count entries.
  - text: Always 4096 for every directory on every system.
    why: It is commonly a block size like 4096, but it depends on the filesystem and the number of entries.
explain: A directory is a file, and its st_size is the size of that file. To measure the contents, stat each entry.
```

```quiz
id: readdir-order
question: "A program lists a directory with readdir and prints each `d_name` as it arrives, expecting alphabetical order. What does it print?"
options:
  - text: The entries in whatever order the filesystem stores them, which is not sorted, plus `.` and `..` unless skipped.
    correct: true
    why: readdir makes no ordering promise and includes . and .., so sorted output requires collecting the names and sorting them.
  - text: The entries in alphabetical order, because directories are kept sorted.
    why: Directories are not kept sorted for you, and readdir returns entries in an unspecified order.
  - text: The entries in the order they were created.
    why: Creation order is not guaranteed either. The order is unspecified and depends on the filesystem.
  - text: Only the regular files, with directories hidden.
    why: readdir returns every entry, including subdirectories and the . and .. entries.
explain: readdir returns entries in an unspecified order and includes the . and .. entries. To print them sorted, copy the names, skip those two, and qsort the rest.
```

## Build it yourself

```task
id: list-sorted
title: List a directory, sorted
goal: |
  In `~/lab/files-and-descriptors/listdir`, write `main.c` that lists the entries of the
  directory named by its first argument, one per line, in sorted byte order, skipping
  `.` and `..`. The setup makes a subdirectory `entries` holding `Makefile`, `alpha.h`,
  `main.c` and `zeta.c`, so `cy-run ... entries` must print:

  ```
  Makefile
  alpha.h
  main.c
  zeta.c
  ```
hints:
  - "Call `opendir(argv[1])`, then `readdir` in a loop, and skip names equal to `.` or `..`."
  - "Copy each `d_name` with `strdup`, since the dirent is reused on the next readdir."
  - "`qsort` the array of copies with a comparator that calls `strcmp`, then print them."
folder: /home/learner/lab/files-and-descriptors/listdir
setup: |
  mkdir -p /home/learner/lab/files-and-descriptors/listdir/entries
  cd /home/learner/lab/files-and-descriptors/listdir
  touch entries/Makefile entries/alpha.h entries/main.c entries/zeta.c
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(int argc, char **argv) {
      (void)argc; (void)argv;
      /* TODO: open argv[1], collect entries, sort, print one per line */
      return 0;
  }
  C
checks:
  - name: it lists the entries sorted
    run: cy-run /home/learner/lab/files-and-descriptors/listdir entries
    expect: |-
      Makefile
      alpha.h
      main.c
      zeta.c
solution: |
  cd /home/learner/lab/files-and-descriptors/listdir
  cat > main.c <<'C'
  #include <dirent.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  static int by_name(const void *a, const void *b) {
      return strcmp(*(const char *const *)a, *(const char *const *)b);
  }

  int main(int argc, char **argv) {
      const char *path = argc > 1 ? argv[1] : ".";
      DIR *d = opendir(path);
      if (!d) { perror("opendir"); return 1; }
      char *names[256];
      int n = 0;
      struct dirent *e;
      while ((e = readdir(d)) != nullptr) {
          if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
          names[n++] = strdup(e->d_name);
      }
      closedir(d);
      qsort(names, (size_t)n, sizeof names[0], by_name);
      for (int i = 0; i < n; i++) { puts(names[i]); free(names[i]); }
      return 0;
  }
  C
  cy-build .
```

````mistakes
The path trap in the tree walk is easy to miss, because it fails quietly. `readdir` returns a
bare name, and `stat` resolves a relative name against the current working directory, not
against the directory you opened. So statting `d_name` directly looks in the wrong place, as
`wrongstat.c` does:

```c
#include <dirent.h>
#include <stdio.h>
#include <sys/stat.h>

int main(void) {
    DIR *d = opendir("entries");
    if (!d) { perror("opendir"); return 1; }
    struct dirent *e;
    while ((e = readdir(d)) != nullptr) {
        if (e->d_name[0] == '.') continue;
        struct stat st;
        if (stat(e->d_name, &st) < 0)        /* wrong: name is relative to cwd, not entries/ */
            printf("stat %s: failed\n", e->d_name);
        else
            printf("stat %s: %lld bytes\n", e->d_name, (long long)st.st_size);
    }
    closedir(d);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra wrongstat.c -o wrongstat
$ mkdir entries
$ printf 'GET /\n' > entries/access.log
$ printf 'ok\n' > entries/report.txt
$ ./wrongstat | sort
stat access.log: failed
stat report.txt: failed
```

Every `stat` failed, because `access.log` and `report.txt` live in `entries`, not in the
directory the program was run from. The `sort` only makes the order stable. Worse than the
failures is the case where a name like `main.c` happens to exist in both places. The `stat`
then succeeds on the wrong file and reports its size, a bug that gives a plausible answer.
Always join the directory to the entry first, with
`snprintf(full, sizeof full, "%s/%s", dir, e->d_name)`, and `stat` the joined path.
````
