---
id: the-file-tree
title: The file tree
summary: "Every file on a Linux machine sits in one tree that starts at /. Find where you are with pwd, list what is there with ls and tree, move with cd, and name any file by an absolute path from / or a relative one from where you stand, with ., .., ~ and cd -."
minutes: 35
objectives:
  - Print the working directory with `pwd`, and follow a link back to the real directory with `pwd -P`
  - List a directory with `ls`, including its hidden names, a long listing, the directory itself, and everything under it
  - Sort a listing by size or by time, and print sizes a person can read
  - Draw a directory and everything in it with `tree`, and read its count
  - Move around with `cd`, using `/`, `.`, `..`, `~` and `cd -`
  - Tell an absolute path from a relative one, and name the same file both ways
  - Read the three errors `cd` gives, and why a quoted `~` is not your home
sources:
  - title: "LPIC-1 objective 103.3: Perform basic file management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU coreutils: ls invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/ls-invocation.html
  - title: "ls(1)"
    url: https://man7.org/linux/man-pages/man1/ls.1.html
  - title: "GNU Bash manual: Bourne Shell Builtins (cd, pwd)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "GNU Bash manual: Tilde Expansion"
    url: https://www.gnu.org/software/bash/manual/html_node/Tilde-Expansion.html
  - title: "tree(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/tree.1.html
  - title: "hier(7)"
    url: https://man7.org/linux/man-pages/man7/hier.7.html
resources:
  - title: "Filesystem Hierarchy Standard 3.0"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html
    kind: reference
    note: "The standard that says what each directory under / is for. The module on files and directories walks through it."
  - title: "The Case for the /usr Merge"
    url: https://www.freedesktop.org/wiki/Software/systemd/TheCaseForTheUsrMerge/
    kind: article
    note: "Why /bin, /sbin and /lib are links into /usr on Ubuntu and most other distributions today."
  - title: "The Linux Command Line, chapters 2 and 3: Navigation, Exploring the System"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "pwd, cd and ls again, with a longer tour of the directories under /."
---

## Where you are

The shell always has a **working directory**, the directory it is in. A name you type without a `/` in front, such as `notes.txt`, is looked up there. `pwd`, *print working directory*, prints it, and `ls`, *list*, prints what is in it:

```console runnable
$ pwd
/home/learner

$ ls
lab
```

A terminal starts in your **home directory**, **`/home/learner`**, your own space on the machine. It holds one directory you can see, **`lab`**, which this course works in. It holds more than that: `ls` leaves out every name that starts with a dot. **`-a`**, *all*, shows them:

```console runnable
$ ls -a
.   .bash_history  .bashrc  .hushlogin  .oh-my-zsh          .profile                   .zcompdump-node1-5.9      .zprofile     .zshenv  lab
..  .bash_logout   .cache   .local      .openvscode-server  .sudo_as_admin_successful  .zcompdump-node1-5.9.zwc  .zsh_history  .zshrc

$ ls -A
.bash_history  .bashrc  .hushlogin  .oh-my-zsh          .profile                   .zcompdump-node1-5.9      .zprofile     .zshenv  lab
.bash_logout   .cache   .local      .openvscode-server  .sudo_as_admin_successful  .zcompdump-node1-5.9.zwc  .zsh_history  .zshrc
```

A name that starts with a dot is **hidden**: nothing protects it, but listings skip it unless asked, so settings files stay out of the way. `ls` prints the names in columns, sorted down each column and then across, as many as fit the terminal's width. Your home holds:

- **`.`** and **`..`**: in every directory, `.` is the directory itself and `..` is the one above it. They are how relative paths below move around.
- **`.bashrc`**, **`.profile`** and **`.bash_logout`**: Bash reads them when it starts and when a login shell exits. They are copies of the files in `/etc/skel`, which every new account gets, unchanged. **`.bash_history`** is the list of commands you have typed, which the next module uses.
- **`.zshrc`**, **`.zprofile`**, **`.zshenv`**, **`.zsh_history`**, **`.oh-my-zsh`** and the two **`.zcompdump`** files: the same for zsh, the account's login shell from the last lesson. `.oh-my-zsh` is the framework that draws its prompt, and `.zcompdump` caches what zsh can complete.
- **`.cache`** and **`.local`**: where programs keep a user's caches and data.
- **`.openvscode-server`**: the course's editor, VS Code, keeps your editor settings there.
- **`.hushlogin`**: when it exists, `login` skips its usual messages at a login, such as the message of the day.
- **`.sudo_as_admin_successful`**: Ubuntu's `sudo` writes it the first time you use it. Older Ubuntu releases printed a hint about `sudo` in every new terminal until it existed.

**`-A`**, *almost all*, lists the same names without `.` and `..`, which every directory has anyway.

## The root of the tree

Every file on a Linux machine sits in one tree. Its top is the **root directory**, written **`/`**. Other disks do not get letters of their own, as on Windows: each is attached somewhere in this tree, which [[disks-and-filesystems]] does by hand. `cd`, *change directory*, moves the shell, and `pwd` confirms it:

```console runnable
$ cd /

$ pwd
/

$ ls
bin  boot  dev  etc  home  lib  media  mnt  opt  proc  root  run  sbin  srv  sys  tmp  usr  var

$ ls -F
bin@  boot/  dev/  etc/  home/  lib@  media/  mnt/  opt/  proc/  root/  run/  sbin@  srv/  sys/  tmp/  usr/  var/
```

The prompt now ends in **`/$`**: the part between `:` and `$` is the working directory, as the last lesson read it. **`-F`**, *classify*, adds a mark after each name for what it is: **`/`** for a directory and **`@`** for a **symbolic link**, a name that points to another path. `bin`, `lib` and `sbin` are links; the rest are directories. A long listing shows where the links go:

```console runnable
$ ls -l /
total 68
lrwxrwxrwx   1 root root    7 Apr 20  2026 bin -> usr/bin
drwxr-xr-x   2 root root 4096 Apr 20  2026 boot
drwxr-xr-x   9 root root 3380 Oct 27 21:58 dev
drwxr-xr-x   1 root root 4096 Oct 27 21:58 etc
drwxr-xr-x   1 root root 4096 Oct 18 14:35 home
lrwxrwxrwx   1 root root    7 Apr 20  2026 lib -> usr/lib
drwxr-xr-x   2 root root 4096 Sep 27 10:27 media
drwxr-xr-x   2 root root 4096 Sep 27 10:27 mnt
drwxr-xr-x   1 root root 4096 Oct 18 14:35 opt
dr-xr-xr-x 258 root root    0 Oct 27 21:58 proc
drwx------   1 root root 4096 Oct 27 22:13 root
drwxr-xr-x   1 root root 4096 Oct 27 21:58 run
lrwxrwxrwx   1 root root    8 Apr 20  2026 sbin -> usr/sbin
drwxr-xr-x   2 root root 4096 Sep 27 10:27 srv
dr-xr-xr-x  11 root root    0 Oct 27 17:02 sys
drwxrwxrwt   1 root root 4096 Oct 27 22:26 tmp
drwxr-xr-x   1 root root 4096 Sep 27 10:26 usr
drwxr-xr-x   1 root root 4096 Sep 27 10:29 var
```

The columns are the ones the last lesson read. What is new here:

- **`l`** at the start of a line marks a link, and **`bin -> usr/bin`** names its target. A link's size is the length of that target: **7** characters for `usr/bin`, **8** for `usr/sbin`. Ubuntu keeps its programs and libraries under `/usr` and leaves these three links so the old paths still work, which is why `/bin/uname` in the first lesson ran the same program as `/usr/bin/uname`.
- **`root root`**: every one of these belongs to the administrator account, `root`.
- **`dr-xr-xr-x`** with size **`0`**, on `proc` and `sys`: the kernel makes these as you read them, so nothing is stored and nothing may be written. **`258`** is the link count `proc` reports, which follows the number of processes running.
- **`dev`** has a size of **3380**, not 4096, because it lives in memory rather than on a disk.
- The link counts **1** and **2**: an empty directory has 2, its own `.` and its name in `/`. Many here show 1 because the node's files are layers merged together, and that filesystem does not count links for a merged directory.
- **`drwx------`** on `root`: only its owner may go in. **`drwxrwxrwt`** on `tmp`: anyone may make files in it. [[users-and-permissions]] reads both.
- The dates: **`Apr 20  2026`** shows a year instead of a time because it is more than six months ago. The others say when each directory last changed: the image was built on Sep 27, the course's tools went in on Oct 18, and `dev`, `etc`, `proc` and `run` changed at **21:58**, when the node started.

Each directory under `/` has a job, written down in the Filesystem Hierarchy Standard:

| Directory | What it holds |
| --- | --- |
| `/usr` | The installed programs, `/usr/bin` and `/usr/sbin`, their libraries in `/usr/lib`, and shared data such as documentation in `/usr/share` |
| `/bin`, `/sbin`, `/lib` | Links into `/usr`, kept for old paths |
| `/etc` | Settings for the whole machine, in text files |
| `/home` | Each user's home directory |
| `/root` | The `root` account's home |
| `/var` | Data that changes as the machine runs: logs, caches, queues, databases |
| `/tmp` | Temporary files any user may make |
| `/run` | Files about the running system, emptied at every boot |
| `/dev` | Devices, such as the terminal `/dev/pts/0` from the first lesson |
| `/proc`, `/sys` | Views of the kernel's own state, made as they are read |
| `/boot` | The kernel and what starts it; empty in the sandbox, which uses its host's kernel |
| `/opt` | Software that keeps all its files in one directory of its own |
| `/media`, `/mnt` | Where removable and temporary disks are attached |
| `/srv` | Data this machine serves to others, such as a website's files |

```console runnable
$ ls /usr
bin  games  include  lib  libexec  local  sbin  share  src

$ ls /var
backups  cache  lib  local  lock  log  mail  opt  run  spool  tmp

$ ls /home
learner
```

`/usr` holds **`bin`** and **`sbin`** for programs, **`lib`** and **`libexec`** for libraries and helper programs, **`include`** for the headers programs are compiled against, **`share`** for data that does not depend on the processor, **`src`** for source code, **`games`**, and **`local`**, a second tree of the same shape for software installed by hand. `/var` holds **`log`** for the machine's logs, **`cache`** for data programs can make again, **`lib`** for the data they keep, such as the list of installed packages, **`spool`** and **`mail`** for work waiting its turn, **`backups`** for copies the package tools keep of their own records, **`tmp`** for temporary files that should survive a restart, and **`local`** and **`opt`** for the changing data of software in `/usr/local` and `/opt`. **`lock`** and **`run`** are links into `/run`, from before `/run` existed:

```console runnable
$ ls -ld /var/lock /var/run
lrwxrwxrwx 1 root root 9 Sep 27 10:27 /var/lock -> /run/lock
lrwxrwxrwx 1 root root 4 Sep 27 10:27 /var/run -> /run
```

Here `ls` was given two paths and lists both. **`-d`** asks for the links themselves rather than what is in the directories they point to; this lesson comes back to it below. `/home` holds one directory, **`learner`**, because this machine has one person on it. [[files-and-directories]] goes through the whole hierarchy.

## Moving around with cd

`cd` takes the directory to go to. A path that starts with `/` is **absolute**: it is read from the root. Any other path is **relative**: it is read from the working directory.

```console runnable
$ cd etc

$ pwd
/etc

$ cd ..

$ pwd
/

$ cd /usr/share/doc

$ pwd
/usr/share/doc

$ cd ../..

$ pwd
/usr

$ cd bin

$ pwd
/usr/bin

$ cd -
/usr

$ cd -
/usr/bin

$ cd

$ pwd
/home/learner
```

- **`cd etc`** from `/` is relative: `etc` inside the working directory, which is **`/etc`**.
- **`cd ..`** goes up one, from `/etc` back to **`/`**.
- **`cd /usr/share/doc`** is absolute and works from anywhere. The `/` between the names separates one directory from the next.
- **`cd ../..`** goes up twice, from `/usr/share/doc` to `/usr/share` to **`/usr`**.
- **`cd bin`** then means `/usr/bin`: the same word names a different place from a different working directory.
- **`cd -`** goes back to the directory you were in before, and prints it: **`/usr`**. A second `cd -` swaps back to **`/usr/bin`**.
- **`cd`** with nothing after it goes home, to **`/home/learner`**.

`cd` changes the shell itself, so it cannot be a program in `/usr/bin`: a program can change only its own working directory, and it ends when it is done. It is a **builtin**, part of Bash:

```console runnable
$ type cd
cd is a shell builtin

$ type pwd
pwd is a shell builtin
```

`type` from the first lesson says **`cd is a shell builtin`**, and so is `pwd`.

When a path goes through a link, the shell remembers the way you came:

```console runnable
$ cd /bin

$ pwd
/bin

$ pwd -P
/usr/bin
```

**`pwd`** prints **`/bin`**, the path you typed. **`-P`**, *physical*, resolves every link and prints the directory you are really in, **`/usr/bin`**.

`cd` refuses in three ways, and each message names the problem:

```console runnable
$ cd /nosuch
bash: cd: /nosuch: No such file or directory

$ cd /etc/hostname
bash: cd: /etc/hostname: Not a directory

$ cd /root
bash: cd: /root: Permission denied
```

- **`No such file or directory`**: nothing has that name. Check the spelling, and whether you meant an absolute or a relative path.
- **`Not a directory`**: `/etc/hostname` exists, but it is a file, and only a directory can be a working directory.
- **`Permission denied`**: `/root` exists and is a directory, but its `drwx------` lets only `root` in.

Each starts with **`bash: cd:`**, the shell and the builtin that complained. The shell stays where it was after each.

### Your home: ~

A word that starts with **`~`** is your home directory, and **`~name`** is that user's home. The shell replaces it before the command runs:

```console runnable
$ echo ~
/home/learner

$ echo ~root
/root
```

`echo` prints its arguments, so it shows what the shell made of the word: **`/home/learner`** and **`/root`**. A bare `~` is your home as the variable `$HOME` holds it, and `~root` is looked up in the account list the last lesson printed with `getent passwd`. Quotes stop it:

```console runnable
$ cd '~/lab'
bash: cd: ~/lab: No such file or directory

$ echo "$HOME"
/home/learner

$ cd "$HOME/lab"

$ pwd
/home/learner/lab

$ cd
```

Inside quotes `~` is a plain character, so `cd` looks for `lab` in a directory named **`~`** in the working directory, and there is none. **`$HOME`** is a variable holding your home's path, and the shell expands variables inside double quotes, so **`"$HOME/lab"`** works where a quoted `~` does not. You need the quotes when the rest of the path has a space in it.

## Absolute and relative paths

Make a small tree to work in. `mkdir -p` makes a directory and any missing ones above it, and `printf` writes the files, as in the last lesson:

```console runnable
$ mkdir -p ~/lab/getting-started/the-file-tree/garden/plans

$ mkdir -p ~/lab/getting-started/the-file-tree/garden/photos/.thumbs

$ cd ~/lab/getting-started/the-file-tree/garden

$ printf 'tomatoes\nbeans\n' > notes.txt

$ printf 'sow peas\n' > plans/spring.txt

$ printf 'water daily\n' > plans/summer.txt

$ printf 'rose\n' > photos/rose.txt

$ pwd
/home/learner/lab/getting-started/the-file-tree/garden

$ ls
notes.txt  photos  plans

$ ls -F
notes.txt  photos/  plans/

$ ls plans
spring.txt  summer.txt
```

`ls` with a directory as its argument lists that directory: **`ls plans`** shows the two files in `plans` without going there. `-F` marks **`photos/`** and **`plans/`** as directories and leaves the file `notes.txt` bare. The hidden `.thumbs` does not show.

One file has many names, depending on where you start:

```console runnable
$ ls -l plans/spring.txt
-rw-r--r-- 1 learner learner 9 Oct 27 22:23 plans/spring.txt

$ ls -l ./plans/spring.txt
-rw-r--r-- 1 learner learner 9 Oct 27 22:23 ./plans/spring.txt

$ ls -l /home/learner/lab/getting-started/the-file-tree/garden/plans/spring.txt
-rw-r--r-- 1 learner learner 9 Oct 27 22:23 /home/learner/lab/getting-started/the-file-tree/garden/plans/spring.txt
```

All three name the same 9-byte file, and `ls` prints each name the way it was given:

- **`plans/spring.txt`** is relative: `plans` in the working directory, then `spring.txt` in that.
- **`./plans/spring.txt`** is relative too. `.` is the working directory, so the `./` adds nothing here; it matters for a name that starts with a dash, as in the last lesson, and for running a program from the working directory, which [[scripting-basics]] does.
- **`/home/learner/.../spring.txt`** is absolute: it works from any working directory, and only from the root.

Going up uses `..`:

```console runnable
$ cd plans

$ ls -l ../notes.txt
-rw-r--r-- 1 learner learner 15 Oct 27 22:23 ../notes.txt

$ ls -l ../../garden/notes.txt
-rw-r--r-- 1 learner learner 15 Oct 27 22:23 ../../garden/notes.txt

$ ls -l ~/lab/getting-started/the-file-tree/garden/notes.txt
-rw-r--r-- 1 learner learner 15 Oct 27 22:23 /home/learner/lab/getting-started/the-file-tree/garden/notes.txt

$ cd ..
```

From `garden/plans`, **`../notes.txt`** goes up to `garden` and finds the 15-byte `notes.txt`. **`../../garden/notes.txt`** goes up twice, to `the-file-tree`, and back down into `garden`: a longer way to the same file. The third line starts with **`~`**, and `ls` prints **`/home/learner/...`** because the shell expanded it before `ls` ran; `ls` never saw the `~`.

Typing long paths is slow and easy to get wrong. Press **Tab** partway through a name and the shell completes it; [[the-command-line]] covers completion.

```quiz
id: tree-relative-path
question: The working directory is /home/learner/lab. Which path names the file /home/learner/lab/notes.txt?
options:
  - '`/notes.txt`'
  - text: '`notes.txt`'
    correct: true
  - '`lab/notes.txt`'
  - '`../notes.txt`'
explain: A path without a leading / is read from the working directory, so notes.txt is /home/learner/lab/notes.txt. /notes.txt is in the root, lab/notes.txt would be /home/learner/lab/lab/notes.txt, and ../notes.txt is /home/learner/notes.txt.
```

## Looking inside directories

```console runnable
$ ls -d plans
plans

$ ls -ld plans
drwxr-xr-x 2 learner learner 4096 Oct 27 22:23 plans

$ ls -a photos
.  ..  .thumbs  rose.txt

$ ls -R
.:
notes.txt  photos  plans

./photos:
rose.txt

./plans:
spring.txt  summer.txt
```

- **`-d`**, *directory*, lists a directory itself instead of what is in it, so `ls -d plans` prints just **`plans`**. With **`-l`** it shows the directory's own line, **`drwxr-xr-x`** and **4096** bytes, which is what you want when you ask about a directory; `ls -l plans` would list the two files inside.
- **`ls -a photos`** shows the hidden **`.thumbs`** beside **`rose.txt`**, and the `.` and `..` that every directory has.
- **`-R`**, *recursive*, lists the working directory and then every directory under it. Each part starts with the directory's path and a colon, **`.:`** for the working directory, **`./photos:`** and **`./plans:`**, and a blank line separates the parts. The hidden `.thumbs` is skipped here too.

`tree` draws the same thing as one picture:

```console runnable
$ tree
.
├── notes.txt
├── photos
│   └── rose.txt
└── plans
    ├── spring.txt
    └── summer.txt

3 directories, 4 files

$ tree -a
.
├── notes.txt
├── photos
│   ├── .thumbs
│   └── rose.txt
└── plans
    ├── spring.txt
    └── summer.txt

4 directories, 4 files
```

The first line, **`.`**, is the directory `tree` started from. Each name below hangs from the directory that holds it: **`├──`** for an entry with more after it, **`└──`** for the last one, and **`│`** carrying a line down past a directory's contents. `rose.txt` is in `photos`, and `spring.txt` and `summer.txt` are in `plans`.

The last line counts what was drawn. **3 directories** are `photos`, `plans` and the starting directory `.` itself; **4 files** are `notes.txt`, `rose.txt`, `spring.txt` and `summer.txt`. **`-a`** adds hidden names, so the second drawing shows **`.thumbs`** and counts **4 directories**.

```console runnable
$ tree -d
.
├── photos
└── plans

3 directories

$ tree -L 1
.
├── notes.txt
├── photos
└── plans

3 directories, 1 file
```

**`-d`** draws directories only. **`-L 1`**, *level*, stops one level down: it draws `photos` and `plans` but not what is in them, and counts only what it drew, **1 file**. On a big tree, such as `/usr`, `-L` keeps the drawing to a screen.

```quiz
id: tree-dot-dot
question: The working directory is /usr/share/doc. Where does cd ../../bin take the shell?
options:
  - /usr/share/bin
  - text: /usr/bin
    correct: true
  - /bin
  - /usr/share/doc/bin
explain: Each .. goes up one directory, from /usr/share/doc to /usr/share and then to /usr. bin is then read from /usr, so the shell lands in /usr/bin.
```

## Sorting a listing

`ls` sorts by name unless asked otherwise:

```console runnable
$ ls -lS plans
total 8
-rw-r--r-- 1 learner learner 12 Oct 27 22:23 summer.txt
-rw-r--r-- 1 learner learner  9 Oct 27 22:23 spring.txt

$ ls -lSr plans
total 8
-rw-r--r-- 1 learner learner  9 Oct 27 22:23 spring.txt
-rw-r--r-- 1 learner learner 12 Oct 27 22:23 summer.txt
```

**`-S`**, *size*, puts the largest first: the **12**-byte `summer.txt` before the **9**-byte `spring.txt`. **`-r`**, *reverse*, turns any order around, smallest first here. Add a line to `spring.txt` and sort by time:

```console runnable
$ printf 'stake tomatoes\n' >> plans/spring.txt

$ ls -lt plans
total 8
-rw-r--r-- 1 learner learner 24 Oct 27 22:23 spring.txt
-rw-r--r-- 1 learner learner 12 Oct 27 22:23 summer.txt
```

`>>` adds to the end of the file, so `spring.txt` grows from 9 bytes to **24**. **`-t`**, *time*, puts the most recently changed first, and `spring.txt` was just changed. Both still show **22:23**, because `ls -l` prints the time to the minute; `-t` sorts by the full time, which is kept to a fraction of a second.

```console runnable
$ ls -lh /usr/bin/bash
-rwxr-xr-x 1 root root 1.6M Feb 13  2026 /usr/bin/bash

$ ls -1 plans
spring.txt
summer.txt

$ ls -F /usr/bin/bash /etc/hostname
/etc/hostname  /usr/bin/bash*

$ ls -ld ~
drwxr-x--- 1 learner learner 4096 Oct 27 22:19 /home/learner
```

- **`-h`**, *human-readable*, prints sizes as **`1.6M`** instead of a count of bytes: K, M and G are powers of 1024. Bash itself is about 1.6 MiB.
- **`-1`** prints one name per line. `ls` does that on its own when its output goes into a file instead of the terminal.
- **`-F`** marks **`bash*`** with a **`*`**: it is a file you may run, as the **`x`** in its `-rwxr-xr-x` says. `/etc/hostname` is an ordinary file and gets no mark.
- **`ls -ld ~`** shows your home's own line: **`drwxr-x---`**, so other users may not look inside.

`ls -l --sort=size`, `--reverse` and `--human-readable` are the long names of the same options. `ls --help` lists them all, and the last two lessons of this module read it and the manual page.

```mistakes
- **Putting a `/` in front of a relative path.** `cd /lab` looks in the root, not in your home. Without the `/`, the path is read from where you are.
- **Expecting `ls` to show every name.** Names that start with a dot are hidden; `ls -a` or `ls -A` shows them, and so does `tree -a`.
- **Running `ls -l` on a directory to see the directory.** It lists the directory's contents. `ls -ld` shows the directory itself.
- **Quoting `~`.** `cd '~/lab'` looks for a directory called `~`. Leave `~` unquoted, or write `"$HOME/lab"`.
- **Treating `cd` errors as the same thing.** "No such file or directory", "Not a directory" and "Permission denied" have three different fixes.
- **Trusting `pwd` after following a link.** It prints the path you took. `pwd -P` prints where you are.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/the-file-tree`.

```task
id: tree-hidden-path
title: Find the hidden directory's absolute path
goal: |
  The button below makes `~/lab/getting-started/the-file-tree/garden`, the tree from this lesson. `garden/photos` holds a hidden directory. Go into it, and from there write `pwd`'s output into `~/lab/getting-started/the-file-tree/where.txt`.
setup: |
  d=/home/learner/lab/getting-started/the-file-tree/garden
  mkdir -p "$d/plans" "$d/photos/.thumbs"
  [ -e "$d/notes.txt" ] || printf 'tomatoes\nbeans\n' > "$d/notes.txt"
  [ -e "$d/plans/spring.txt" ] || printf 'sow peas\n' > "$d/plans/spring.txt"
  [ -e "$d/plans/summer.txt" ] || printf 'water daily\n' > "$d/plans/summer.txt"
  [ -e "$d/photos/rose.txt" ] || printf 'rose\n' > "$d/photos/rose.txt"
hints:
  - '`ls photos` does not show hidden names; `ls -a photos` does.'
  - '`pwd > ~/lab/getting-started/the-file-tree/where.txt` writes the working directory into the file wherever you are.'
checks:
  - name: where.txt holds the hidden directory's absolute path
    run: cat /home/learner/lab/getting-started/the-file-tree/where.txt
    expect: /home/learner/lab/getting-started/the-file-tree/garden/photos/.thumbs
solution: |
  cd ~/lab/getting-started/the-file-tree/garden
  ls -a photos
  cd photos/.thumbs
  pwd > ~/lab/getting-started/the-file-tree/where.txt
  cat ~/lab/getting-started/the-file-tree/where.txt
```

```task
id: tree-largest-newest
title: Find the largest and the newest file
goal: |
  The button below makes `~/lab/getting-started/the-file-tree/shed`, with four files of different sizes, changed on different days. In `~/lab/getting-started/the-file-tree`, write `largest.txt` with the name of the largest file in `shed`, and `newest.txt` with the name of the most recently changed one. Each holds the name alone, such as `rake.txt`.
setup: |
  d=/home/learner/lab/getting-started/the-file-tree/shed
  rm -rf "$d" && mkdir -p "$d" && cd "$d"
  yes spade | head -n 20 > spade.txt
  yes hoe | head -n 15 > hoe.txt
  yes rake | head -n 6 > rake.txt
  yes shears | head -n 1 > shears.txt
  touch -d '2026-01-15 09:00' spade.txt
  touch -d '2026-05-20 09:00' hoe.txt
  touch -d '2026-03-01 09:00' rake.txt
  touch -d '2026-02-10 09:00' shears.txt
hints:
  - '`ls -lS shed` lists the largest first, and `ls -lt shed` the newest first.'
  - "`echo name > largest.txt` writes a name into the file. Write the name only, not the whole line from `ls -l`."
checks:
  - name: largest.txt names the largest file
    run: cat /home/learner/lab/getting-started/the-file-tree/largest.txt
    expect: spade.txt
  - name: newest.txt names the most recently changed file
    run: cat /home/learner/lab/getting-started/the-file-tree/newest.txt
    expect: hoe.txt
solution: |
  cd ~/lab/getting-started/the-file-tree
  ls -lS shed
  echo spade.txt > largest.txt
  ls -lt shed
  echo hoe.txt > newest.txt
  cat largest.txt newest.txt
```

```task
id: tree-count-hidden
title: Count everything in a directory, hidden names too
goal: |
  The button below makes `~/lab/getting-started/the-file-tree/attic`, with hidden files and directories among the others. Save what `tree` draws for `attic`, hidden names included, in `~/lab/getting-started/the-file-tree/attic.txt`. Its last line is the count.
setup: |
  d=/home/learner/lab/getting-started/the-file-tree/attic
  rm -rf "$d" && mkdir -p "$d/boxes/old" "$d/.cobwebs" && cd "$d"
  printf 'brass\n' > lamp.txt
  printf 'grey\n' > .dust
  printf 'dear Ann\n' > boxes/letters.txt
  printf 'X marks the spot\n' > boxes/old/map.txt
  printf 'eight legs\n' > .cobwebs/spider.txt
hints:
  - '`tree attic` draws it without the hidden names; `-a` adds them.'
  - '`>` sends what a command prints into a file instead of the terminal.'
  - 'Run it from `~/lab/getting-started/the-file-tree`, so `attic.txt` lands beside `attic`, not inside it.'
checks:
  - name: attic.txt ends with the count of everything in attic, hidden names included
    run: tail -n 1 /home/learner/lab/getting-started/the-file-tree/attic.txt
    expect: 4 directories, 5 files
solution: |
  cd ~/lab/getting-started/the-file-tree
  tree -a attic > attic.txt
  cat attic.txt
```
