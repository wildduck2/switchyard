---
id: working-with-files
title: Working with files
summary: "Make files with touch and directories with mkdir, copy them with cp, move and rename them with mv, and delete them with rm and rmdir. Learn where each one overwrites without asking, how -i, -v and --update=none change that, why a second cp -r nests the copy, and how file tells what a file holds without looking at its name."
minutes: 40
objectives:
  - Make an empty file with `touch`, and set a file's time with `touch -d`
  - Make directories with `mkdir`, including missing parents with `-p`, and remove empty ones with `rmdir`
  - Copy files with `cp`, into a directory or under a new name, and copy a whole directory with `cp -r`
  - Move and rename files and directories with `mv`
  - Delete files with `rm` and directories with `rm -r`, knowing there is no undo
  - Stop `cp` and `mv` from overwriting with `-i` or `--update=none`, and see what they did with `-v`
  - Tell what a file holds with `file`
sources:
  - title: "LPIC-1 objective 103.3: Perform basic file management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU coreutils: touch invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/touch-invocation.html
  - title: "GNU coreutils: mkdir invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/mkdir-invocation.html
  - title: "GNU coreutils: rmdir invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/rmdir-invocation.html
  - title: "GNU coreutils: cp invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/cp-invocation.html
  - title: "GNU coreutils: mv invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/mv-invocation.html
  - title: "GNU coreutils: rm invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/rm-invocation.html
  - title: "file(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/file.1.html
resources:
  - title: "GNU coreutils: Target directory"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Target-directory.html
    kind: reference
    note: "How cp and mv decide whether their last argument is a new name or a directory to put things in, and the -t and -T options that settle it."
  - title: "GNU coreutils: Trailing slashes"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Trailing-slashes.html
    kind: reference
    note: "Why backup/ and backup are not always the same argument."
  - title: "The Linux Command Line, chapter 4: Manipulating Files and Directories"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "The same five commands, with a longer list of their options."
---

## Making files and directories

`touch` makes an empty file. Make a directory to work in and try it:

```console runnable
$ mkdir -p ~/lab/getting-started/working-with-files

$ cd ~/lab/getting-started/working-with-files

$ touch empty.txt

$ ls -l
total 0
-rw-r--r-- 1 learner learner 0 Oct 27 22:32 empty.txt
```

**`empty.txt`** has **0** bytes, and the directory takes **`total 0`** blocks for its files, since nothing is stored yet. `touch` is really for changing a file's time: it makes the file only when it is missing. Set the time with **`-d`**, *date*, then touch the file again:

```console runnable
$ touch -d '2026-01-01 12:00' empty.txt

$ ls -l empty.txt
-rw-r--r-- 1 learner learner 0 Jan  1  2026 empty.txt

$ touch empty.txt

$ ls -l empty.txt
-rw-r--r-- 1 learner learner 0 Oct 27 22:32 empty.txt
```

`-d` takes a date in quotes, since it has a space, and sets the time to **`Jan  1  2026`**: more than six months back, so `ls` shows the year. A plain `touch` sets it to now, **`Oct 27 22:32`**, and leaves the contents alone. Programs that rebuild only what changed, such as `make`, compare these times, and `touch` is how you tell them a file is new.

`mkdir`, *make directory*, makes directories:

```console runnable
$ mkdir reports

$ mkdir reports
mkdir: cannot create directory ‘reports’: File exists

$ mkdir -p reports

$ mkdir a/b/c
mkdir: cannot create directory ‘a/b/c’: No such file or directory

$ mkdir -p a/b/c

$ mkdir -v x y
mkdir: created directory 'x'
mkdir: created directory 'y'
```

- The first **`mkdir reports`** is silent: it worked. The second fails with **`File exists`**, because a directory already has that name. Messages from GNU programs start with the program's name, **`mkdir:`**, and quote the file name; the quotes, curly in some messages and straight in others, are not part of it.
- **`-p`**, *parents*, does not mind a directory that exists, so **`mkdir -p reports`** succeeds quietly. That makes it safe to run twice, which is why every task setup in this course uses it.
- **`mkdir a/b/c`** fails with **`No such file or directory`**: it makes only the last name, `c`, and `a/b` is missing. `-p` makes `a`, then `b`, then `c`.
- **`-v`**, *verbose*, prints a line for each directory made. Two arguments make two directories, **`x`** and **`y`**.

```console runnable
$ tree
.
├── a
│   └── b
│       └── c
├── empty.txt
├── reports
├── x
└── y

7 directories, 1 file
```

**7 directories** are `a`, `b`, `c`, `reports`, `x`, `y` and the working directory; the **1 file** is `empty.txt`.

## Removing empty directories: rmdir

`rmdir` removes a directory, but only an empty one:

```console runnable
$ rmdir x y

$ rmdir a
rmdir: failed to remove 'a': Directory not empty

$ rmdir -p a/b/c

$ ls
empty.txt  reports
```

**`rmdir x y`** removes both, silently. **`rmdir a`** refuses with **`Directory not empty`**, because `b` is inside it. That refusal is the point of `rmdir`: you cannot lose files with it. **`rmdir -p a/b/c`** removes `c`, then `b`, then `a`, each empty once the one inside it is gone, and **`ls`** shows only `empty.txt` and `reports` left.

## Copying: cp

`cp`, *copy*, takes what to copy and where to put it. Write a file to copy:

```console runnable
$ printf 'Q1 sales: 120\n' > reports/q1.txt

$ cp reports/q1.txt reports/q1-copy.txt

$ ls -l reports
total 8
-rw-r--r-- 1 learner learner 14 Oct 27 22:32 q1-copy.txt
-rw-r--r-- 1 learner learner 14 Oct 27 22:32 q1.txt

$ cp reports/q1.txt .

$ ls
empty.txt  q1.txt  reports
```

`cp` reads its last argument in one of two ways:

- **A name that is not a directory**: the copy gets that name. `cp reports/q1.txt reports/q1-copy.txt` makes **`q1-copy.txt`**, **14** bytes like the original: the 13 characters of `Q1 sales: 120` and a newline. The copy is a new file, with its own time.
- **A directory**: the copy goes inside it and keeps its name. **`.`** is the working directory, so `cp reports/q1.txt .` puts a **`q1.txt`** beside `reports`.

That choice is made by what exists, which makes one mistake easy:

```console runnable
$ cp reports/q1.txt backup/
cp: cannot create regular file 'backup/': Not a directory

$ cp reports/q1.txt typo

$ ls -l typo
-rw-r--r-- 1 learner learner 14 Oct 27 22:32 typo

$ file typo
typo: ASCII text

$ rm typo
```

There is no `backup` directory yet. **`backup/`**, with a slash, says the target must be a directory, so `cp` refuses with **`Not a directory`** rather than guess. Without the slash nothing says so: **`cp reports/q1.txt typo`** quietly makes a file called **`typo`**, 14 bytes, a copy of `q1.txt`, where you might have meant a directory you mistyped. `file` below reads what it holds, **`ASCII text`**, and `rm typo` deletes it. End a directory target with `/` when it matters.

With more than two arguments, the last one must be a directory, and everything before it goes inside:

```console runnable
$ mkdir backup

$ cp reports/q1.txt empty.txt backup

$ ls backup
empty.txt  q1.txt
```

### Copying a directory: cp -r

```console runnable
$ cp reports archive
cp: -r not specified; omitting directory 'reports'

$ cp -r reports archive

$ tree archive
archive
├── q1-copy.txt
└── q1.txt

1 directory, 2 files
```

`cp` copies files, and leaves a directory out with **`-r not specified; omitting directory 'reports'`**. **`-r`**, *recursive*, copies the directory and everything in it. `archive` did not exist, so the copy is named `archive`, holding **`q1-copy.txt`** and **`q1.txt`**. Run the same command again:

```console runnable
$ cp -r reports archive

$ tree archive
archive
├── q1-copy.txt
├── q1.txt
└── reports
    ├── q1-copy.txt
    └── q1.txt

2 directories, 4 files
```

This time `archive` exists and is a directory, so `cp` puts the copy **inside** it: **`archive/reports`**, with the same two files, **4 files** in all. The same command did two different things. When you mean "make `archive` a copy of `reports`", check that `archive` does not exist first, or use `cp -rT reports archive`: **`-T`** treats the last argument as the name of the copy even when it is a directory. [[files-and-directories]] copies whole trees in more depth, keeping owners and times.

```quiz
id: files-cp-r-twice
question: "There is no directory called site-backup. You run cp -r site site-backup twice. What is in site-backup afterwards?"
options:
  - Two copies of site's files, the second over the first
  - text: site's files, and a directory site holding a second copy of them
    correct: true
  - Only site's files; the second run fails with File exists
  - Nothing; cp needs site-backup to exist
explain: The first run finds no site-backup, so the copy gets that name. The second finds a directory called site-backup, and copies site into it as site-backup/site.
```

## Overwriting

`cp` overwrites a file that exists, without a word:

```console runnable
$ printf 'Q1 sales: 999\n' > new.txt

$ cp new.txt reports/q1.txt

$ cat reports/q1.txt
Q1 sales: 999
```

`cat` prints a file, and the next lesson covers it: the old **120** is gone, replaced by **999**. Nothing kept it. Three options change this:

```console runnable
$ cp -i reports/q1-copy.txt reports/q1.txt
cp: overwrite 'reports/q1.txt'? n

$ cat reports/q1.txt
Q1 sales: 999

$ cp -v reports/q1-copy.txt reports/q1.txt
'reports/q1-copy.txt' -> 'reports/q1.txt'

$ cat reports/q1.txt
Q1 sales: 120
```

- **`-i`**, *interactive*, asks **`cp: overwrite 'reports/q1.txt'?`** before replacing a file. Answer **`y`** and Enter to go ahead; **`n`**, or anything else, keeps the file, and **`999`** is still there.
- **`-v`**, *verbose*, does not ask. It reports each copy as **`'reports/q1-copy.txt' -> 'reports/q1.txt'`**, so you can see what happened, and the file says **120** again.

To skip files that exist without being asked:

```console runnable
$ cp -n new.txt reports/q1.txt
cp: warning: behavior of -n is non-portable and may change in future; use --update=none instead

$ echo $?
0

$ cat reports/q1.txt
Q1 sales: 120

$ cp --update=none new.txt reports/q1.txt

$ echo $?
0

$ cat reports/q1.txt
Q1 sales: 120
```

**`-n`**, *no clobber*, skipped the copy, and `q1.txt` still says 120, but this `cp` warns that **`-n`** is **non-portable**: versions of `cp` have disagreed on whether a skipped file is a failure, so a script cannot rely on its exit status. **`--update=none`**, the long form it suggests, does the same without the warning, and exits **0**. Older guides use `-n` everywhere; on this system, write `--update=none`.

## Moving and renaming: mv

`mv`, *move*, reads its arguments the way `cp` does, but it does not leave the original behind. Moving a file to a new name in the same directory is renaming it:

```console runnable
$ mv new.txt draft.txt

$ ls
archive  backup  draft.txt  empty.txt  q1.txt  reports

$ mv draft.txt reports/

$ ls reports
draft.txt  q1-copy.txt  q1.txt

$ mv reports/draft.txt reports/q2.txt

$ ls reports
q1-copy.txt  q1.txt  q2.txt
```

- **`mv new.txt draft.txt`** renames it: `new.txt` is gone and **`draft.txt`** is in its place. Linux has no separate rename command for this.
- **`mv draft.txt reports/`** moves it into `reports`, keeping its name.
- **`mv reports/draft.txt reports/q2.txt`** renames it inside `reports`, to **`q2.txt`**.

A move inside one filesystem changes only the names, so it is instant however big the file is; the data stays where it is on the disk. `mv` overwrites as `cp` does, and takes the same **`-i`**:

```console runnable
$ mv -i reports/q1-copy.txt reports/q2.txt
mv: overwrite 'reports/q2.txt'? n

$ mv archive old-reports

$ ls
backup  empty.txt  old-reports  q1.txt  reports

$ mv -v q1.txt backup/
renamed 'q1.txt' -> 'backup/q1.txt'

$ ls backup
empty.txt  q1.txt
```

**`n`** kept `q2.txt`. Unlike `cp`, `mv` moves a directory with no `-r`: **`mv archive old-reports`** renames the directory and everything in it comes along. **`-v`** reports **`renamed 'q1.txt' -> 'backup/q1.txt'`**, and `backup` now holds the `q1.txt` from the working directory, over the copy that was there: `mv` replaced it without asking.

## Deleting: rm

`rm`, *remove*, deletes files. There is no rubbish bin on the command line: a deleted file is gone, and only a backup brings it back.

```console runnable
$ rm empty.txt

$ ls
backup  old-reports  reports

$ rm old-reports
rm: cannot remove 'old-reports': Is a directory

$ rmdir old-reports
rmdir: failed to remove 'old-reports': Directory not empty

$ rm -r old-reports
```

- **`rm empty.txt`** deletes it, silently.
- **`rm old-reports`** refuses with **`Is a directory`**: plain `rm` deletes files only.
- **`rmdir`** refuses because `old-reports` still holds the copied reports.
- **`rm -r`**, *recursive*, deletes the directory and everything under it, without asking about each file.

`-r` is where `rm` does the most damage, so check the path before you press Enter. A stray space turns `rm -r old-reports/tmp` into `rm -r old-reports /tmp`, two arguments. **`-i`** asks before each file:

```console runnable
$ rm -i reports/q1-copy.txt
rm: remove regular file 'reports/q1-copy.txt'? y

$ ls reports
q1.txt  q2.txt
```

**`y`** went ahead: **`regular file`** is `rm`'s name for an ordinary file, and `q1-copy.txt` is gone.

```console runnable
$ rm nosuch.txt
rm: cannot remove 'nosuch.txt': No such file or directory

$ echo $?
1

$ rm -f nosuch.txt

$ echo $?
0

$ rm -rv backup
removed 'backup/q1.txt'
removed 'backup/empty.txt'
removed directory 'backup'
```

- A missing file is an error: **`No such file or directory`**, and exit status **1**.
- **`-f`**, *force*, ignores missing files and never asks, so it exits **0**. Scripts use `rm -f` to make sure a file is gone without failing when it already was.
- **`-v`** reports each removal. `rm -r` empties a directory before removing it, so the two files come first and **`removed directory 'backup'`** last.

`rm -rf` together deletes a whole tree without a single question, and it is the command people most regret. In your sandbox the worst case is a reset, which puts the machine back as it started; on a real machine, read the line twice.

```quiz
id: files-rm-undo
question: You ran rm -r drafts by mistake. How do you get the files back?
options:
  - Look in the rubbish bin in your home directory
  - Run rm with --undo
  - text: From a backup, if one exists; rm keeps no copy
    correct: true
  - Run mv drafts back
explain: rm removes the names and frees the space, and the command line has no bin. Only a copy made before, a backup, can bring them back. backup-and-recovery covers making them.
```

## What is in a file: file

Linux does not need a name ending such as `.txt` to know what a file is; `typo` above had none. `file` reads the start of each file and says what it finds:

```console runnable
$ file reports/q1.txt /usr/bin/bash /etc /bin /dev/null
reports/q1.txt: ASCII text
/usr/bin/bash:  ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=12ad423322d654d93fabd6e8d89110ebd3e17d76, for GNU/Linux 3.7.0, stripped
/etc:           directory
/bin:           symbolic link to usr/bin
/dev/null:      character special (1/3)
```

- **`ASCII text`**: plain text, in the characters of the ASCII set.
- **`/usr/bin/bash`** is a program. **`ELF`** is the format Linux programs are stored in. **`64-bit`** and **`ARM aarch64`** are the processor it is built for, the machine `uname -m` named in the first lesson; on an Intel or AMD machine it says `x86-64`. **`LSB`** is the order its bytes are stored in, least significant first. **`pie executable`** means it can be loaded anywhere in memory. **`dynamically linked`** with an **`interpreter`** means it uses shared libraries, which **`/lib/ld-linux-aarch64.so.1`** loads when it starts. **`BuildID`** is a fingerprint of this build, **`for GNU/Linux 3.7.0`** is the oldest kernel it runs on, and **`stripped`** means the names used for debugging were taken out. [[inside-a-process]] takes a program apart.
- **`directory`**, and **`symbolic link to usr/bin`** for the link from the last lesson.
- **`/dev/null`** is a **`character special`** file, a device: reading it gives nothing and writing to it throws the data away. `1/3` are the numbers the kernel knows the device by.

`file` goes by what is inside, so a picture renamed to `notes.txt` is still reported as a picture.

```console runnable
$ tree
.
└── reports
    ├── q1.txt
    └── q2.txt

2 directories, 2 files
```

What is left: `reports`, with `q1.txt` and `q2.txt`.

```mistakes
- **Copying onto a name you meant as a directory.** `cp file backup` makes a file called `backup` when there is no such directory. Write `backup/`, and `cp` refuses instead of guessing.
- **Running `cp -r src dest` twice.** The second run copies `src` into `dest/src`. Check whether `dest` exists, or use `cp -rT`.
- **Expecting `cp` and `mv` to ask before overwriting.** They replace files silently. Use `-i` to be asked, or `--update=none` to skip files that exist.
- **Using `cp -n` in new scripts.** This `cp` warns that `-n` is not portable; write `--update=none`.
- **Expecting a bin.** `rm` deletes for good. Keep backups of what matters.
- **Typing `rm -rf` without reading the line.** A space in the wrong place deletes the wrong tree. Read the path, or use `rm -ri` while you are learning.
- **Trusting a file's name ending.** `file` reports what is really inside.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/working-with-files`.

```task
id: files-make-project
title: Lay out a project
goal: |
  In `~/lab/getting-started/working-with-files`, make a directory `project` holding an empty file `README`, a directory `docs`, and a directory `src` with a directory `lib` inside it.
setup: mkdir -p /home/learner/lab/getting-started/working-with-files
hints:
  - '`mkdir -p project/src/lib` makes `project`, `src` and `lib` in one go.'
  - '`touch project/README` makes the empty file.'
checks:
  - name: project/docs and project/src/lib are directories
    run: cd /home/learner/lab/getting-started/working-with-files && test -d project/docs && test -d project/src/lib && echo ok
    expect: ok
  - name: project/README is an empty file
    run: cd /home/learner/lab/getting-started/working-with-files && test -f project/README && test ! -s project/README && echo ok
    expect: ok
solution: |
  cd ~/lab/getting-started/working-with-files
  mkdir -p project/docs project/src/lib
  touch project/README
  tree project
```

```task
id: files-tidy-downloads
title: Tidy a downloads directory
goal: |
  The button below makes `~/lab/getting-started/working-with-files/downloads`. In it, make a directory `pictures` and move `photo.jpg` into it, rename `notes.txt` to `todo.txt`, and delete the directory `old` with everything in it. Leave `report.txt` alone.
setup: |
  d=/home/learner/lab/getting-started/working-with-files/downloads
  rm -rf "$d" && mkdir -p "$d/old/drafts" && cd "$d"
  printf 'quarterly report\n' > report.txt
  printf 'not really a photo\n' > photo.jpg
  printf 'call the plumber\n' > notes.txt
  printf 'draft one\n' > old/drafts/one.txt
  printf 'old list\n' > old/list.txt
hints:
  - '`mkdir pictures`, then `mv photo.jpg pictures/`.'
  - '`mv` renames a file when the second name is not a directory.'
  - '`rmdir` refuses a directory with files in it; `rm -r old` removes it and everything under it.'
checks:
  - name: photo.jpg is in pictures, and no longer beside it
    run: cd /home/learner/lab/getting-started/working-with-files/downloads && test -f pictures/photo.jpg && test ! -e photo.jpg && echo ok
    expect: ok
  - name: notes.txt is now todo.txt, with the same text
    run: cd /home/learner/lab/getting-started/working-with-files/downloads && test ! -e notes.txt && cat todo.txt
    expect: call the plumber
  - name: old is gone
    run: test ! -e /home/learner/lab/getting-started/working-with-files/downloads/old && echo gone
    expect: gone
  - name: report.txt is untouched, and old is gone
    run: cd /home/learner/lab/getting-started/working-with-files/downloads && test ! -e old && cat report.txt
    expect: quarterly report
solution: |
  cd ~/lab/getting-started/working-with-files/downloads
  mkdir pictures
  mv photo.jpg pictures/
  mv notes.txt todo.txt
  rm -r old
  tree
```

```task
id: files-copy-config
title: Back up a directory
goal: |
  The button below makes `~/lab/getting-started/working-with-files/config`, with a file and a directory in it. Make `config-backup`, beside it, a copy of `config` and everything in it: `config-backup/app.conf`, not `config-backup/config/app.conf`. Keep `config` as it is.
setup: |
  d=/home/learner/lab/getting-started/working-with-files
  rm -rf "$d/config" "$d/config-backup" && mkdir -p "$d/config/themes" && cd "$d/config"
  printf 'port=8080\nlog=info\n' > app.conf
  printf 'background=black\n' > themes/dark.conf
hints:
  - '`cp` leaves directories out unless you give it `-r`.'
  - 'Run the copy once. If `config-backup` already exists, `cp -r` puts the copy inside it; delete it with `rm -r config-backup` and start again.'
checks:
  - name: config-backup holds copies of app.conf and themes/dark.conf
    run: cd /home/learner/lab/getting-started/working-with-files && cmp -s config/app.conf config-backup/app.conf && cmp -s config/themes/dark.conf config-backup/themes/dark.conf && echo same
    expect: same
  - name: config-backup has no second config inside it
    run: cd /home/learner/lab/getting-started/working-with-files && test -d config-backup && test ! -e config-backup/config && echo ok
    expect: ok
  - name: config is still there beside its copy
    run: cd /home/learner/lab/getting-started/working-with-files && test -d config-backup && cat config/app.conf
    expect: |
      port=8080
      log=info
solution: |
  cd ~/lab/getting-started/working-with-files
  cp -r config config-backup
  tree config-backup
```
