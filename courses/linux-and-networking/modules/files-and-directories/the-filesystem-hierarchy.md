---
id: the-filesystem-hierarchy
title: The filesystem hierarchy
summary: "Every directory under / has a job, written down in the Filesystem Hierarchy Standard and in hier(7). Sort them by the standard's two questions, whether a file is the same on every machine and whether it changes while the system runs, look inside /usr, /opt, /etc, /var and /run, see which directories are made by the kernel and never stored on a disk, and decide where a file of your own belongs."
minutes: 35
objectives:
  - Read what a directory is for in `hier(7)`, and know the Filesystem Hierarchy Standard it follows
  - Sort the directories by the standard's two distinctions, shareable or not and static or variable, and say why `/usr` can be read-only
  - Tell the package manager's files in `/usr` from the administrator's in `/usr/local` and a vendor's in `/opt`, with `dpkg -S`
  - Say what `/var/log`, `/var/lib`, `/var/cache`, `/var/spool`, `/var/tmp`, `/run` and `/tmp` each keep, and how long
  - Find the directories made by the kernel, `/proc`, `/sys` and `/dev`, with `stat -f`
  - Decide where a program, its settings, its state, its logs and your own files belong, for the whole machine and for one user
sources:
  - title: "Filesystem Hierarchy Standard 3.0"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html
  - title: "hier(7)"
    url: https://man7.org/linux/man-pages/man7/hier.7.html
  - title: "XDG Base Directory Specification"
    url: https://specifications.freedesktop.org/basedir-spec/latest/
  - title: "LPIC-1 objective 104.7: Find system files and place files in the correct location"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian Policy Manual: File system hierarchy"
    url: https://www.debian.org/doc/debian-policy/ch-opersys.html#file-system-hierarchy
    kind: docs
    note: "The rules Debian and Ubuntu packages follow, which take FHS 3.0 and add to it, such as /run and the multiarch library directories."
  - title: "file-hierarchy(7)"
    url: https://www.freedesktop.org/software/systemd/man/latest/file-hierarchy.html
    kind: docs
    note: "systemd's own description of the layout, stricter than the FHS and with the per-user directories; [[systemd]] reads it with systemd-path."
---

## Where the rules are written

[[getting-started]] gave each directory under `/` a job in one line. Those jobs are not habits: they are written down in the **Filesystem Hierarchy Standard**, the FHS, which the Linux Foundation publishes and every major distribution follows, and summed up in the manual page `hier(7)`:

```console runnable
$ mkdir -p ~/lab/files-and-directories/the-filesystem-hierarchy

$ cd ~/lab/files-and-directories/the-filesystem-hierarchy

$ whatis hier file-hierarchy
hier (7)             - description of the filesystem hierarchy
file-hierarchy: nothing appropriate.

$ dpkg -S /usr/share/man/man7/hier.7.gz
manpages: /usr/share/man/man7/hier.7.gz
```

- **`hier (7)`** is in section 7 of the manual, the one for conventions and overviews rather than commands. The **`manpages`** package installed it, with the rest of the Linux manual pages.
- **`file-hierarchy`** is systemd's own description of the layout, a little stricter than the FHS. It comes with systemd, which this machine does not run, so `whatis` has **`nothing appropriate`**. [[systemd]] reads it.

`hier(7)` has one entry for each directory. `grep -A1` prints each line that matches and the line after it, with `--` between the groups:

```console runnable
$ man 7 hier | grep -E -A1 '^ {7}/(opt|srv|var/cache|var/tmp)( |$)'
       /opt   This directory should contain add-on packages that contain static files.

--
       /srv   This directory contains site-specific data that is served by this system.

--
       /var/cache
              Data cached for programs.
--
       /var/tmp
              Like /tmp, this directory holds temporary files stored for an unspecified duration.
```

The pattern matched seven spaces at the start of the line, which is where the manual puts each directory's name, then one of the four names, then a space or the end of the line. A short name such as **`/opt`** has its description on the same line; a long one such as **`/var/cache`** has it on the next. `man 7 hier` on its own reads the whole page, about 60 directories.

## Two questions about every file

The FHS sorts files by asking two questions of each:

- **Shareable or unshareable?** A *shareable* file can be stored on one machine and used by others, for instance over the network: the same programs, the same manual pages. An *unshareable* one belongs to this machine alone, such as its name or the lock file a running program holds.
- **Static or variable?** A *static* file changes only when the administrator installs or updates something: programs, libraries, documentation. A *variable* file changes while the system runs: logs, mailboxes, a database.

Files that answer differently go in different directories, so each kind can be stored the way that suits it: static files on a disk mounted read-only, and backed up only after an update; variable ones backed up every night; shareable ones on one server for many machines. The FHS draws the grid with an example in each corner, and the rest of the tree fits around it:

```figure fhs-tree
The FHS's grid: /usr and /opt static and shareable; /etc and /boot static and this machine's own; /home and /var/mail variable and shareable; /var/log, /var/lock and /run variable and this machine's own. Under it, the rest of /var, /tmp and /srv, also variable; the kernel's /proc, /sys and /dev; the mount points /media and /mnt; and the links /bin, /sbin and /lib.
```

The split is why `/var` exists at all. Old Unix systems kept logs and spool files under `/usr`, so `/usr` was always being written to. The FHS moved everything that changes out to `/var`, and its rule for `/usr` is now that it is *shareable, read-only data*, which must not be written to: anything particular to one machine, or that changes with time, is stored somewhere else.

The dates show the split on this machine. `/usr/bin/tar` dates from when its package was built, and nothing on this machine has changed it since. `/etc/hostname` was written when the node started, and `dpkg.log` a minute later, when the course's tools were installed:

```console runnable
$ ls -l /usr/bin/tar /var/log/dpkg.log /etc/hostname
-rw-r--r-- 1 root root      6 Oct 28 01:16 /etc/hostname
-rwxr-xr-x 1 root root 472872 Jul 20 13:45 /usr/bin/tar
-rw-r--r-- 1 root root 264668 Oct 28 01:17 /var/log/dpkg.log
```

## /usr: the system's programs and data

[[getting-started]] listed `/usr`. Three of its directories say more than their names:

```console runnable
$ ls -d /usr/lib/*-linux-gnu
/usr/lib/aarch64-linux-gnu

$ ls /usr/lib/aarch64-linux-gnu | head -5
engines-3
gawk
gconv
krb5
ld-linux-aarch64.so.1

$ ls /usr/libexec
awk  coreutils  dpkg  e2fsprogs  libselinux  man-db  neovim  sudo

$ ls /usr/share/man
ar  cs  da  de  es  fi  fr  hr  hu  id  it  ja  ko  man1  man2  man3  man4  man5  man6  man7  man8  nl  pl  pt  pt_BR  ro  ru  sl  sr  sv  tr  uk  zh_CN  zh_TW
```

- **`/usr/lib/aarch64-linux-gnu`** holds the libraries built for this processor, 64-bit ARM; on an Intel or AMD machine it is `/usr/lib/x86_64-linux-gnu`. Debian and Ubuntu name it after the processor so that libraries for two processors can be installed side by side, which they call *multiarch*. **`ld-linux-aarch64.so.1`** is the loader that starts every dynamically linked program: the *interpreter* `/lib/ld-linux-aarch64.so.1` that `file` named in [[getting-started]] is a link to it.
- **`/usr/libexec`** holds programs that other programs run, not people: `man-db`'s helpers, `sudo`'s plugins. They are not in `PATH`.
- **`/usr/share`** holds data that is the same whatever the processor, so one copy could serve machines of every kind. The manual pages are in `man1` to `man8`, one directory a section, and translations in a directory for each language, **`de`**, **`fr`**, **`ja`** and the rest.

A package spreads its files over these directories by kind, and `dpkg -S` names the package that put each one there. `tar` put its program in `/usr/bin` and its documents in `/usr/share/doc/tar`, where every package keeps at least its `copyright` file:

```console runnable
$ ls /usr/share/doc/tar
AUTHORS  NEWS.gz  README.Debian  THANKS.gz  changelog.Debian.gz  copyright

$ dpkg -S /usr/bin/tar /usr/share/doc/tar
tar: /usr/bin/tar
tar: /usr/share/doc/tar
```

### /usr/local: the administrator's own

The package manager owns `/usr`, and may replace any file there on the next update, with one exception. **`/usr/local`** is a second tree of the same shape, where no package puts a file, for software the administrator installs by hand:

```console runnable
$ ls /usr/local
bin  etc  games  include  lib  libexec  man  sbin  share  src

$ ls /usr/local/bin
sandbox-dockerd  sandbox-editor  sandbox-ready  sandbox-reset

$ dpkg -S /usr/local/bin/sandbox-ready
dpkg-query: no path found matching pattern /usr/local/bin/sandbox-ready
```

The four `sandbox-` programs are this sandbox's own tools, which set the node up as it starts, open its editor, say when it is ready and reset it between lessons. No package installed them, so `dpkg -S` finds no owner. `/usr/local/bin` comes before `/usr/bin` in `PATH`, as [[the-command-line]] showed, so a program you put there is found before a packaged program of the same name, and since no update writes there, nothing you put there is overwritten.

### /opt: a vendor's package in one directory

**`/opt`** is for *add-on* software that is not part of the distribution and keeps all its files in one directory of its own, `/opt/<package>`. Its settings go in `/etc/opt/<package>` and the data it changes in `/var/opt/<package>`:

```console runnable
$ ls /opt
openvscode-server  vscode-extensions

$ ls /opt/openvscode-server
bin  extensions  node  node_modules  out  package.json  product.json  resources

$ dpkg -S /opt/openvscode-server
dpkg-query: no path found matching pattern /opt/openvscode-server

$ ls -A /etc/opt /var/opt
/etc/opt:

/var/opt:
```

**`openvscode-server`** is the code editor this course opens beside the terminal, unpacked into `/opt` from its own download, with its own copy of Node.js, the program **`node`**. Removing it would be one `rm -r`. It keeps no settings in `/etc/opt` and no data in `/var/opt`, so both are empty.

## /etc: this machine's settings

`/etc` holds the settings of the whole machine, as text files, and the FHS forbids programs in it: *No binaries may be located under /etc*. Its files are static, changed only when the administrator changes them, but unshareable: they are what makes this machine different from another with the same programs. Three of them are not even part of the image the node was made from. Docker writes them for each container it starts, and `stat -f`, which reports on the filesystem a file is on, shows them on another one:

```console runnable
$ stat -f -c '%n %T' /etc /etc/hostname /etc/hosts /etc/resolv.conf
/etc overlayfs
/etc/hostname ext2/ext3
/etc/hosts ext2/ext3
/etc/resolv.conf ext2/ext3

$ cat /etc/hostname
node1
```

- **`-c '%n %T'`** prints each file's name and the type of the filesystem it is on, in the format given. [[disks-and-filesystems]] reads these types properly.
- **`overlayfs`** is the layered filesystem every file of the node's image is on. **`ext2/ext3`** is how `stat` names an `ext4` disk, here the Docker machine's own, where Docker keeps each container's **`hostname`**, **`hosts`** and **`resolv.conf`**: its name, the names it knows, and where it asks for others. [[dns]] reads the last two.

## /var: what changes as the machine runs

Every directory in `/var` keeps a different kind of changing data, for a different length of time.

**`/var/log`** keeps the logs. Most are text, one line an event; a few are binary records that need their own program:

```console runnable
$ ls -l /var/log
total 380
-rw-r--r-- 1 root root  18155 Oct 28 01:17 alternatives.log
drwxr-xr-x 1 root root   4096 Oct 28 01:17 apt
-rw-r--r-- 1 root root  94082 Sep 27 10:28 bootstrap.log
-rw-rw---- 1 root utmp      0 Sep 27 10:27 btmp
-rw-r--r-- 1 root root 264668 Oct 28 01:17 dpkg.log
-rw-rw-r-- 1 root utmp      0 Sep 27 10:27 lastlog
-rw-rw-r-- 1 root utmp      0 Sep 27 10:27 wtmp

$ file /var/log/dpkg.log /var/log/wtmp
/var/log/dpkg.log: ASCII text
/var/log/wtmp:     empty

$ grep ' install ' /var/log/dpkg.log | tail -3
2026-10-28 01:17:02 install plocate:arm64 <none> 1.1.23-1ubuntu3
2026-10-28 01:17:02 install tmux:arm64 <none> 3.6a-2ubuntu0.1
2026-10-28 01:17:02 install shellcheck:arm64 <none> 0.11.0-2
```

- **`dpkg.log`** is text: every package installed, upgraded or removed, with the time. The last three installs are some of the course's tools, put in just after the node started: the package, **`arm64`** for its processor, the version before, **`<none>`**, and the version installed. **`alternatives.log`** and **`apt/`** are the logs of two other package tools; **`bootstrap.log`** is from when the image's first packages were laid down.
- **`wtmp`**, **`btmp`** and **`lastlog`** are binary records of logins, failed logins and each user's last login, which need a program such as `last` to read them. Nobody has logged in to this machine through a login program, so all three are **`empty`**. [[logs]] reads login records.

**`/var/lib`** keeps a program's *state*: the data it needs to work and keeps between runs, which is not a setting and not a log. The package database is there:

```console runnable
$ ls /var/lib/dpkg
alternatives  available  diversions      info  lock-frontend  statoverride  status-old  updates
arch-native   cmethopt   diversions-old  lock  parts          status        triggers

$ grep -c '^Package:' /var/lib/dpkg/status
221

$ head -3 /var/lib/dpkg/info/tar.list
/.
/etc
/usr
```

**`status`** has a paragraph for each package dpkg knows, and `grep -c` counts the paragraphs' first lines: **221** packages. **`info`** has a list of every path each package installed, `tar.list` for `tar`, which is what `dpkg -S` searches. Deleting `/var/lib/dpkg` would leave every program in place, and the system with no idea what it has installed.

**`/var/cache`** keeps what a program could make again, but would rather not, such as downloaded packages or the index `man -k` searches. In the FHS's words, its files *can be deleted without data loss*, and every program must cope when they are:

```console runnable
$ ls /var/cache
adduser  apt  debconf  ldconfig  man  switchyard

$ ls /var/cache/apt/archives
lock  partial
```

**`apt/archives`** is where `apt` keeps the packages it downloads, and `apt clean` empties it. Here it is empty: this sandbox keeps its downloads in **`switchyard`**, its own cache, on a disk every node shares.

**`/var/spool`** keeps work queued for a program to do: mail to send, jobs to print, commands to run later. **`/var/mail`** keeps users' mailboxes, and the old path to it in the spool is a link:

```console runnable
$ ls -ld /var/mail /var/spool/mail
drwxrwsr-x 2 root mail 4096 Sep 27 10:27 /var/mail
lrwxrwxrwx 1 root root    7 Sep 27 10:27 /var/spool/mail -> ../mail
```

**`/var/tmp`** is temporary, like `/tmp`, but kept across a reboot:

```console runnable
$ ls -ld /tmp /var/tmp
drwxrwxrwt 1 root root 4096 Oct 28 01:22 /tmp
drwxrwxrwt 2 root root 4096 Apr 20  2026 /var/tmp
```

Both are **`drwxrwxrwt`**: anyone may make files there, and the **`t`** lets each user delete only their own. The difference is how long a file lives. On many systems `/tmp` is in memory, and empty after every boot. On a machine that runs systemd, its cleaner also deletes the files in `/tmp` that nobody has used for 10 days, and in `/var/tmp` for 30, as Ubuntu's `/usr/lib/tmpfiles.d/tmp.conf` sets. A program that needs a temporary file to outlive a reboot, such as an editor's recovery file, puts it in `/var/tmp`.

## /run: the running system

**`/run`** keeps data about the system since it started: which programs are running, their sockets, their locks. It replaced `/var/run`, which [[getting-started]] found is now a link to it, and it is emptied at every boot. A program that runs in the background often writes its process ID there, in a *PID file*, so other programs can find it:

```console runnable
$ ls /run
adduser  lock  mount  sandbox-dockerd.pid  screen  systemd

$ cat /run/sandbox-dockerd.pid
7

$ ps -o pid,comm -p "$(cat /run/sandbox-dockerd.pid)"
    PID COMMAND
      7 sandbox-dockerd
```

**`sandbox-dockerd.pid`** holds one number, **7**. `ps -p` shows the process with that number, `-o pid,comm` its number and command name, and `$(…)` puts the file's contents in the command line: process 7 is **`sandbox-dockerd`**, the program that set this machine up when it started and keeps its code editor running; it would run Docker too, in a course that has it. [[processes]] reads `ps`. **`lock`** holds lock files, which `/var/lock` links to.

## Directories that are not on a disk

Three directories hold no files at all. The kernel makes their contents as they are read: **`/proc`**, a directory for each process and the kernel's settings, **`/sys`**, the devices and drivers, and **`/dev`**, the device files. `stat -f` names their filesystems:

```console runnable
$ stat -f -c '%n %T' / /usr /var /tmp /run /proc /sys /dev
/ overlayfs
/usr overlayfs
/var overlayfs
/tmp overlayfs
/run overlayfs
/proc proc
/sys sysfs
/dev tmpfs
```

- **`proc`** and **`sysfs`** are views of the kernel, filled in when a file is read.
- **`tmpfs`** keeps its files in memory, and loses them when it is unmounted. Docker made `/dev` one, and put in the device files the node may use; a booted machine has `devtmpfs` there, which the kernel fills with every device it finds.
- Everything else is on the node's own **`overlayfs`**. On a machine started with systemd, `/run`, and on many `/tmp`, would say `tmpfs` too.

What is in them is the kernel answering:

```console runnable
$ cat /proc/sys/kernel/hostname
node1

$ ls -l /proc/self
lrwxrwxrwx 1 root root 0 Oct 28 01:16 /proc/self -> 3556

$ ls /sys
block  bus  class  dev  devices  firmware  fs  kernel  module

$ ls -l /dev/null /dev/zero /dev/urandom
crw-rw-rw- 1 root root 1, 3 Oct 28 01:16 /dev/null
crw-rw-rw- 1 root root 1, 9 Oct 28 01:16 /dev/urandom
crw-rw-rw- 1 root root 1, 5 Oct 28 01:16 /dev/zero
```

- **`/proc/sys/kernel/hostname`** is the machine's name as the kernel holds it, **`node1`**. A booted machine sets it from `/etc/hostname` as it starts; here Docker set both.
- **`/proc/self`** is a link to the directory of whatever process reads it, here **`3556`**, the `ls` itself; it has a new number every time.
- **`/sys`** sorts the kernel's view of the hardware by bus, by class of device and by driver. [[kernel-and-hardware]] goes in.
- The **`c`** at the start of each `/dev` line marks a *character device*, a file that reads and writes through a driver. Where the size would be, **`1, 3`** are its *major* and *minor* numbers: the driver, 1 for the kernel's memory devices, and which of its devices, 3 for `null`. **`/dev/null`** throws away what is written to it, **`/dev/zero`** reads as zero bytes for ever, and **`/dev/urandom`** as random bytes.

Disks, by contrast, are not mounted where they please: **`/media`** is where a desktop mounts a USB stick or a disc, in `/media/<user>/<name>`, and **`/mnt`** is free for the administrator to mount a filesystem for a while. Both are empty here.

## Where your own files go

The same questions decide where a file of yours belongs. For the whole machine:

| What it is | Where it goes |
| --- | --- |
| A program or script for every user, installed by hand | `/usr/local/bin`, or `/usr/local/sbin` for one only the administrator runs |
| A vendor's program that comes as one directory | `/opt/<package>`, its settings in `/etc/opt/<package>`, its data in `/var/opt/<package>` |
| The settings of a service you run | `/etc/<name>` |
| The data it keeps between runs | `/var/lib/<name>` |
| Its logs | `/var/log/<name>` |
| What it could make again | `/var/cache/<name>` |
| The files it serves, such as a website | `/srv/<name>` |
| A temporary file that must outlive a reboot | `/var/tmp` |

Never `/usr/bin`, `/usr/lib` or anything else under `/usr` outside `/usr/local`: the package manager owns them, and the next update may delete what you put there.

For yourself, the same split applies inside your home, as the XDG Base Directory Specification lays it out:

| What it is | Where it goes | Variable that moves it |
| --- | --- | --- |
| Your own programs | `~/.local/bin` | |
| Settings | `~/.config/<name>` | `XDG_CONFIG_HOME` |
| Data a program keeps | `~/.local/share/<name>` | `XDG_DATA_HOME` |
| What it could make again | `~/.cache/<name>` | `XDG_CACHE_HOME` |

```console runnable
$ grep -n -A2 'local/bin' ~/.profile
25:if [ -d "$HOME/.local/bin" ] ; then
26:    PATH="$HOME/.local/bin:$PATH"
27-fi

$ echo "${XDG_CONFIG_HOME:-not set}"
not set

$ ls -A ~/.local ~/.local/share
/home/learner/.local:
share

/home/learner/.local/share:

$ ls -A ~/.config ~/.cache
ls: cannot access '/home/learner/.config': No such file or directory
/home/learner/.cache:
```

- **`~/.profile`** adds `~/.local/bin` to the front of `PATH` at login, if it exists, as [[the-command-line]] read. It does not exist yet, so a program you put there runs by name from your next login.
- **`XDG_CONFIG_HOME`** is **`not set`**, so programs that follow the specification use the default, `~/.config`. `${name:-word}` gives the word when the variable is unset or empty.
- **`~/.local/share`** and **`~/.cache`** exist and are empty; **`~/.config`** does not exist yet. A program makes its own directory the first time it saves something.

```quiz
id: hier-cache-lib
question: "A disk is full. Which directory's contents can be deleted with no harm except speed, according to the FHS?"
options:
  - text: "/var/cache"
    correct: true
  - "/var/lib"
  - "/var/log"
  - "/var/spool"
explanation: "/var/cache holds what a program could make again, so the FHS requires the system to work without it. /var/lib is programs' state, such as the package database; /var/log is the record of what happened; /var/spool is work still waiting to be done."
```

```quiz
id: hier-usr-readonly
question: "Why can /usr be mounted read-only on a system that follows the FHS?"
options:
  - text: "Everything written while the system runs goes under /var, /run, /tmp or /home instead"
    correct: true
  - "Its programs are run but never read"
  - "The kernel keeps a copy of it in memory"
  - "Only root can write to it"
explanation: "The FHS moved every file that changes while the system runs out of /usr into /var, so /usr changes only when software is installed or updated. Being owned by root does not make a directory read-only for root."
```

```quiz
id: hier-local-bin
question: "You wrote a script that every user on the machine should be able to run by name. Where does it go?"
options:
  - text: "/usr/local/bin"
    correct: true
  - "/usr/bin"
  - "~/.local/bin"
  - "/etc"
explanation: "/usr/local/bin is in every user's PATH, ahead of /usr/bin, and no package writes there. /usr/bin belongs to the package manager, ~/.local/bin is in your own PATH only, and the FHS forbids programs in /etc."
```

```mistakes
- **Putting your own program in `/usr/bin`.** It works until an update replaces or deletes it, and `dpkg -S` cannot tell anyone where it came from. Use `/usr/local/bin`.
- **Keeping data that must survive in `/tmp`.** It may be in memory, and is cleaned at boot or after 10 days. Use `/var/tmp` for a temporary file that must outlive a reboot, and `/var/lib/<name>` for anything that is not temporary.
- **Deleting `/var/lib` to make space, as if it were `/var/cache`.** It holds programs' state, such as the package database, which cannot be made again.
- **Writing a service's log into its directory under `/opt` or `/etc`.** Logs are variable and go in `/var/log/<name>`, so `/opt` and `/etc` can stay unchanged and be backed up only when they change.
- **Looking for `/proc` or `/sys` files on a disk, or backing them up.** The kernel makes them as they are read, and nothing in them is stored anywhere.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/the-filesystem-hierarchy`.

```task
id: hier-where
title: Where each file goes
goal: |
  Write into `~/lab/files-and-directories/the-filesystem-hierarchy/where.txt` the directory the FHS gives each of these six files, one a line, in this order:

  1. the settings file of a service, for the whole machine
  2. the log a service writes
  3. a script you wrote, which every user should be able to run by name
  4. the files a web server on this machine serves
  5. a vendor's program that comes as one self-contained directory
  6. a temporary file that must survive a reboot

  Each answer is one of `/etc`, `/opt`, `/srv`, `/tmp`, `/usr/bin`, `/usr/local/bin`, `/var/cache`, `/var/lib`, `/var/log` and `/var/tmp`.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/the-filesystem-hierarchy
  rm -f /home/learner/lab/files-and-directories/the-filesystem-hierarchy/where.txt
hints:
  - 'The settings of the whole machine are in one directory, its logs in another under `/var`.'
  - 'The package manager owns `/usr/bin`; the administrator has a tree of their own under `/usr`.'
  - '`/tmp` may be emptied at every boot; its twin under `/var` is not.'
checks:
  - name: where.txt names the six directories in order
    run: sed -e 's/[[:space:]]*$//' -e 's:\(.\)/*$:\1:' /home/learner/lab/files-and-directories/the-filesystem-hierarchy/where.txt
    expect: |
      /etc
      /var/log
      /usr/local/bin
      /srv
      /opt
      /var/tmp
solution: |
  cd ~/lab/files-and-directories/the-filesystem-hierarchy
  printf '%s\n' /etc /var/log /usr/local/bin /srv /opt /var/tmp > where.txt
  cat where.txt
```

```task
id: hier-memory
title: Not on a disk
goal: |
  Of the directories `/`, `/dev`, `/etc`, `/proc`, `/run`, `/sys`, `/tmp`, `/usr` and `/var`, find the ones on this machine whose filesystem is not stored on a disk: `proc`, `sysfs` or `tmpfs`. Write their names into `~/lab/files-and-directories/the-filesystem-hierarchy/memory.txt`, one a line, in any order.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/the-filesystem-hierarchy
  rm -f /home/learner/lab/files-and-directories/the-filesystem-hierarchy/memory.txt
hints:
  - '`stat -f -c ''%n %T''` followed by the nine directories prints each one with its filesystem type.'
  - 'Write the names whose type is `proc`, `sysfs` or `tmpfs`, and leave out `overlayfs`.'
checks:
  - name: memory.txt names exactly the directories that are not on a disk
    run: |
      want=$(for d in / /dev /etc /proc /run /sys /tmp /usr /var; do case $(stat -f -c %T $d) in proc|sysfs|tmpfs) echo $d;; esac; done | sort)
      got=$(sed -e 's/[[:space:]]//g' -e 's:\(.\)/*$:\1:' -e '/^$/d' /home/learner/lab/files-and-directories/the-filesystem-hierarchy/memory.txt | sort)
      if [ "$got" = "$want" ]; then echo same; else printf 'expected:\n%s\nwritten:\n%s\n' "$want" "$got"; fi
    expect: same
solution: |
  cd ~/lab/files-and-directories/the-filesystem-hierarchy
  stat -f -c '%n %T' / /dev /etc /proc /run /sys /tmp /usr /var
  printf '%s\n' /dev /proc /sys > memory.txt
  cat memory.txt
```

```task
id: hier-package
title: Lay out a package
goal: |
  `~/lab/files-and-directories/the-filesystem-hierarchy/package` holds the four files of a program called `notes`: the program `notes`, its settings `notes.conf`, its manual page `notes.1` and its `README`. Build in `package/root` the tree a distribution's package would install, with `root` standing for `/`:

  - the program in the directory for every user's packaged programs
  - its settings in a directory named `notes` of its own, among the machine's settings
  - its manual page in section 1 of the manual pages
  - its `README` in its own documentation directory, `notes`
  - an empty directory `notes` for the state it keeps, and an empty directory `notes` for its logs

  The program must stay executable.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/the-filesystem-hierarchy/package
  cd /home/learner/lab/files-and-directories/the-filesystem-hierarchy/package && rm -rf root && printf '#!/bin/sh\necho "no notes yet"\n' > notes && chmod 755 notes && echo 'editor=nano' > notes.conf && echo '.TH NOTES 1' > notes.1 && echo 'notes keeps notes.' > README
hints:
  - '`mkdir -p` makes a path and every directory on the way, such as `mkdir -p root/usr/bin`.'
  - 'Manual pages and documents are shared data, under `/usr/share`: section 1 is `man/man1`, and documents are in `doc/<package>`.'
  - 'State is in `/var/lib`, logs in `/var/log`. `cp` keeps a program executable.'
checks:
  - name: root holds the four files in their places
    run: cd /home/learner/lab/files-and-directories/the-filesystem-hierarchy/package/root && find . -type f | sort
    expect: |
      ./etc/notes/notes.conf
      ./usr/bin/notes
      ./usr/share/doc/notes/README
      ./usr/share/man/man1/notes.1
  - name: root has empty directories for its state and its logs
    run: cd /home/learner/lab/files-and-directories/the-filesystem-hierarchy/package/root && find . -type d -empty | sort
    expect: |
      ./var/lib/notes
      ./var/log/notes
  - name: the program is executable and runs
    run: /home/learner/lab/files-and-directories/the-filesystem-hierarchy/package/root/usr/bin/notes 2>&1
    expect: no notes yet
solution: |
  cd ~/lab/files-and-directories/the-filesystem-hierarchy/package
  mkdir -p root/usr/bin root/etc/notes root/usr/share/man/man1 root/usr/share/doc/notes root/var/lib/notes root/var/log/notes
  cp notes root/usr/bin/
  cp notes.conf root/etc/notes/
  cp notes.1 root/usr/share/man/man1/
  cp README root/usr/share/doc/notes/
  ls -R root
```
