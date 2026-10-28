---
id: locating-files
title: Locating files
summary: "find searches the disk every time; locate searches a list of every file, made earlier, and answers at once. Find a program and its manual with type, which and whereis, search the whole system with locate and its options, see why it misses a file you made a minute ago and how updatedb fixes that, set what updatedb leaves out in /etc/updatedb.conf, and build a database of your own."
minutes: 35
objectives:
  - Find a program's file and its manual pages with `type`, `which` and `whereis`, and say what each one searches
  - Search every file on the system at once with `locate`, by part of a name, a whole name, a glob or a regular expression
  - Explain why `locate` misses new files and lists deleted ones, and rebuild its database with `sudo updatedb`
  - Read and change what `updatedb` leaves out with `PRUNEPATHS`, `PRUNENAMES`, `PRUNEFS` and `PRUNE_BIND_MOUNTS` in `/etc/updatedb.conf`
  - Say why `locate` shows you only files you could reach, and build a database of your own with `updatedb -U` and `plocate-build`
  - Choose between `type`, `which`, `whereis`, `locate` and `find` for a question
sources:
  - title: "plocate(1)"
    url: https://manpages.debian.org/unstable/plocate/plocate.1.en.html
  - title: "updatedb(8)"
    url: https://manpages.debian.org/unstable/plocate/updatedb.8.en.html
  - title: "updatedb.conf(5)"
    url: https://manpages.debian.org/unstable/plocate/updatedb.conf.5.en.html
  - title: "whereis(1)"
    url: https://man7.org/linux/man-pages/man1/whereis.1.html
  - title: "which(1), from debianutils"
    url: https://manpages.debian.org/unstable/debianutils/which.1.en.html
resources:
  - title: "plocate"
    url: https://plocate.sesse.net/
    kind: docs
    note: "The project's page: how its index finds a name without reading the whole list, and how much faster that is than mlocate on a large system."
---

## Where is a program?

The lesson How a command is found, in [[the-command-line]], showed how Bash decides what a name means. A short reminder, then what else there is:

```console runnable
$ mkdir -p ~/lab/files-and-directories/locating-files

$ cd ~/lab/files-and-directories/locating-files

$ type -a ls
ls is aliased to `ls --color=auto'
ls is /usr/bin/ls
ls is /bin/ls

$ which -a ls
/usr/bin/ls
/bin/ls

$ which nope; echo $?
1
```

- **`type`** is part of Bash, and answers what Bash would run: an alias first, then the program.
- **`which`** is a program, and searches only the directories in `PATH`. **`-a`** prints every match, not just the first; `/bin/ls` is the same file, through the `/bin -> usr/bin` link. A name it cannot find prints nothing, and exit status **`1`**.

`which` is itself a link:

```console runnable
$ ls -l /usr/bin/which /etc/alternatives/which
lrwxrwxrwx 1 root root 26 Oct 18 14:35 /etc/alternatives/which -> /usr/bin/which.debianutils
lrwxrwxrwx 1 root root 23 Feb  2  2026 /usr/bin/which -> /etc/alternatives/which

$ head -3 /usr/bin/which.debianutils
#! /bin/sh
set -ef

```

**`which.debianutils`** is a short shell script from the `debianutils` package. The link through `/etc/alternatives`, as with `editor` in this module's lesson Links and inodes, lets another package provide `which` instead.

### whereis: the program, its manual and its source

**`whereis`**, from util-linux, looks in a fixed list of directories for a name's program, its manual pages and its source code:

```console runnable
$ whereis ls
ls: /usr/bin/ls /usr/share/man/man1/ls.1.gz

$ whereis passwd
passwd: /usr/bin/passwd /etc/passwd /usr/share/man/man1/passwd.1.gz /usr/share/man/man1/passwd.1ssl.gz /usr/share/man/man5/passwd.5.gz

$ whereis -b ls
ls: /usr/bin/ls

$ whereis -m passwd
passwd: /usr/share/man/man1/passwd.1.gz /usr/share/man/man1/passwd.1ssl.gz /usr/share/man/man5/passwd.5.gz
```

- After the name and a colon come every file it found: for `ls`, the program and its manual page, `ls.1.gz`, in section 1.
- `whereis` matches files by name, not by what they are, so **`passwd`** also turns up **`/etc/passwd`**, and three manual pages: the command in section 1, OpenSSL's `passwd` command as **`1ssl`**, and the file's format in section 5. The lesson Help and the manual in [[getting-started]] covered sections.
- **`-b`** asks only for binaries, programs, and **`-m`** only for manuals. **`-s`** asks for source code, which a system installed from packages does not keep.

```console runnable
$ whereis -l | head -4
bin: /usr/bin
bin: /usr/sbin
bin: /usr/lib/aarch64-linux-gnu
bin: /usr/lib

$ whereis -b -B /usr/bin -f passwd
passwd: /usr/bin/passwd
```

- **`-l`** lists where it looks: a list built in, not `PATH`. A program somewhere else, such as in `/opt`, is not found.
- **`-B DIR … -f`** searches only the directories given for binaries, and **`-f`** marks where the directories end and the names begin. `-M` and `-S` do the same for manuals and sources.

## Finding any file at once: locate

`find` walks the disk on every search. **`locate`** searches a database, a list of every path on the system made earlier, so it answers at once:

```console runnable
$ locate hostname
/etc/hostname
/usr/bin/hostname
/usr/share/bash-completion/completions/hostname
/usr/share/doc/hostname
/usr/share/doc/hostname/changelog.gz
/usr/share/doc/hostname/copyright
/usr/share/man/man1/hostname.1.gz
/usr/share/man/man7/hostname.7.gz
/usr/share/zsh/functions/Completion/Unix/_hostname
/var/lib/dpkg/info/hostname.list
/var/lib/dpkg/info/hostname.md5sums

$ locate -c hostname
11
```

- With no wildcards, the pattern matches **anywhere in the whole path**: every path with `hostname` in it, `hostname.list` and the directory `doc/hostname` included.
- **`-c`**, *count*, prints how many there are instead.

Which program `locate` is:

```console runnable
$ ls -l /usr/bin/locate /etc/alternatives/locate
lrwxrwxrwx 1 root root 16 Jan 16  2026 /etc/alternatives/locate -> /usr/bin/plocate
lrwxrwxrwx 1 root root 24 Jan 16  2026 /usr/bin/locate -> /etc/alternatives/locate

$ ls -l /usr/bin/plocate /var/lib/plocate/plocate.db
-rwxr-sr-x 1 root plocate 133736 Jan 16  2026 /usr/bin/plocate
-rw-r----- 1 root plocate 752318 Oct 28 01:17 /var/lib/plocate/plocate.db
```

- `locate` is **`plocate`**, the current implementation; older systems had `mlocate`, and the commands are the same. The database is **`/var/lib/plocate/plocate.db`**.
- The database is readable only by root and the group **`plocate`**, since it names every file on the system, including those in directories you may not open. The program's mode has **`s`** where the group's `x` would be: it is *setgid*, so it runs with the group `plocate`, whoever starts it, and can read the database. [[users-and-permissions]] covers setgid.

### Patterns and options

```console runnable
$ locate -b '\hostname' | head -3
/etc/hostname
/usr/bin/hostname
/usr/share/bash-completion/completions/hostname

$ locate -c -b '\hostname'
9

$ locate '*.conf' | head -3
/etc/adduser.conf
/etc/ca-certificates.conf
/etc/debconf.conf

$ locate -r '/hostname$'
/etc/hostname
/usr/bin/hostname
/usr/share/bash-completion/completions/hostname
/usr/share/doc/hostname

$ locate -i -l 2 readme.md
/home/learner/.oh-my-zsh/README.md
/home/learner/.oh-my-zsh/plugins/1password/README.md
```

- **`-b`**, *basename*, matches only the last part of each path. The **`\`** in front means "no implicit wildcards": `\hostname` must be the whole name, not part of it, so `hostname.1.gz` and `hostname.list` are out: **`9`** instead of 11.
- A pattern with a wildcard, **`'*.conf'`**, must match the **whole path**, like `find -path`. Quote it, so the shell leaves it alone.
- **`-r`** takes a regular expression, which can match anywhere: **`/hostname$`** is paths that end in `/hostname`. [[text-processing]] covers regular expressions.
- **`-i`** ignores case, and **`-l 2`**, *limit*, stops after 2 matches.

Give two patterns, and `plocate` prints only paths that match **both**:

```console runnable
$ locate passwd shadow; echo $?
1

$ locate pam passwd
/etc/pam.d/chpasswd
/etc/pam.d/passwd
```

No path has both `passwd` and `shadow` in it, so nothing, and exit status 1, which also means nothing was found. The older `mlocate` printed paths that matched *either*. Run `locate` once per pattern for that.

### What it lets you see

`locate` prints only files you could reach yourself:

```console runnable
$ sudo mkdir -p /srv/private

$ sudo chmod 700 /srv/private

$ sudo touch /srv/private/payroll-2026.ods

$ sudo updatedb

$ locate payroll-2026; echo $?
1

$ sudo locate payroll-2026
/srv/private/payroll-2026.ods

$ sudo rm -r /srv/private
```

`/srv/private` has mode 700, so only root may open it. The database has the file, since `updatedb` runs as root, but before printing a path `locate` checks that you could open every directory on the way to it. As `learner` you could not, so nothing; as root, through `sudo`, it is there.

## Keeping the database current: updatedb

The database is a snapshot. Make a file, and `locate` does not know about it:

```console runnable
$ echo 'milk, bread' > shopping-list.txt

$ locate shopping-list

$ updatedb
/var/lib/plocate/: Permission denied

$ sudo updatedb

$ locate shopping-list
/home/learner/lab/files-and-directories/locating-files/shopping-list.txt
```

- **`updatedb`** walks the whole filesystem, like a `find /`, and writes the database again. Only root may write the database, so as `learner` it fails: **`Permission denied`**. **`sudo updatedb`** works, and the new file is found.
- `updatedb` reuses what it knew about directories that have not changed, so a second run is quicker than the first.

Delete the file, and `locate` still lists it, until the next `updatedb`:

```console runnable
$ rm shopping-list.txt

$ locate shopping-list
/home/learner/lab/files-and-directories/locating-files/shopping-list.txt

$ locate -e shopping-list; echo $?
1
```

**`-e`**, *existing*, checks each path against the disk before printing it, and leaves out what is gone. It cannot add what the database does not have, so a file made since the last `updatedb` is still missing: for files from the last few minutes, use `find`, or run `sudo updatedb` first.

On a normal system a timer runs `updatedb` every day:

```console runnable
$ cat /usr/lib/systemd/system/plocate-updatedb.timer
[Unit]
Description=Update the plocate database daily

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
AccuracySec=6h
Persistent=true

[Install]
WantedBy=timers.target

$ ls -l /usr/bin/updatedb /etc/alternatives/updatedb
lrwxrwxrwx 1 root root 26 Jan 16  2026 /etc/alternatives/updatedb -> /usr/sbin/updatedb.plocate
lrwxrwxrwx 1 root root 26 Jan 16  2026 /usr/bin/updatedb -> /etc/alternatives/updatedb
```

- **`OnCalendar=daily`** runs it once a day, and the module [[systemd]] reads timer files. On a system without systemd, `/etc/cron.daily/plocate` does the same, through cron, from [[automation]].
- This sandbox runs neither, so here the database is only as new as your last `sudo updatedb`. The add-on that installed `plocate` built the first one.
- **`updatedb`** is a link to **`updatedb.plocate`**, the program itself, through the same alternatives.

## What updatedb leaves out: /etc/updatedb.conf

```console runnable
$ cat /etc/updatedb.conf
PRUNE_BIND_MOUNTS="yes"
# PRUNENAMES=".git .bzr .hg .svn"
PRUNEPATHS="/tmp /var/spool /media /var/lib/os-prober /var/lib/ceph /home/.ecryptfs /var/lib/schroot"
PRUNEFS="NFS afs autofs binfmt_misc ceph cgroup cgroup2 cifs coda configfs curlftpfs debugfs devfs devpts devtmpfs ecryptfs ftpfs fuse.ceph fuse.cryfs fuse.encfs fuse.glusterfs fuse.gocryptfs fuse.gvfsd-fuse fuse.mfs fuse.rclone fuse.rozofs fuse.sshfs fusectl fusesmb hugetlbfs iso9660 lustre lustre_lite mfs mqueue ncpfs nfs nfs4 ocfs ocfs2 proc pstore redfs rpc_pipefs securityfs shfs smbfs sysfs tmpfs tracefs udev udf usbfs"
```

Four settings, each a list separated by spaces, in double quotes:

| Setting | Skips | Here |
|---|---|---|
| `PRUNEPATHS` | Directories, by their whole path | `/tmp`, `/media` and others |
| `PRUNENAMES` | Directories with this name, wherever they are | Nothing: the line starts with `#`, so it is a comment |
| `PRUNEFS` | Whole filesystems of these types | `proc`, `sysfs`, `tmpfs`, network filesystems such as `nfs` and `cifs` |
| `PRUNE_BIND_MOUNTS` | Bind mounts, a directory mounted in a second place, when `yes` | Yes |

- **`PRUNEPATHS`** keeps out what changes too fast to list, `/tmp`, and what is not always there, `/media`, where USB disks appear.
- **`PRUNEFS`** keeps out the kernel's own filesystems, which hold no files on a disk, and network filesystems, which would make `updatedb` walk another machine's disks every night.
- A skipped directory is still listed; what is in it is not.

See `PRUNEPATHS` and `PRUNENAMES` at work:

```console runnable
$ echo test > /tmp/in-tmp.txt

$ mkdir -p repo/.git

$ echo test > repo/.git/config

$ sudo updatedb

$ locate in-tmp.txt; echo $?
1

$ locate repo/.git
/home/learner/lab/files-and-directories/locating-files/repo/.git
/home/learner/lab/files-and-directories/locating-files/repo/.git/config

$ rm -r /tmp/in-tmp.txt repo
```

`/tmp` is in `PRUNEPATHS`, so nothing in it is listed. `.git` would be skipped if the `PRUNENAMES` line were not a comment, so `.git/config` is listed.

To change a setting, edit the file as root, with `sudo nano /etc/updatedb.conf`, and run `sudo updatedb`. A path in `PRUNEPATHS` must be written exactly as `locate` would print it: absolute, and with no `/` at the end. Without an editor, `sed` can add one; [[text-processing]] covers it:

```console runnable
$ sudo sed -i 's|^PRUNEPATHS="|&/srv/scratch |' /etc/updatedb.conf

$ grep '^PRUNEPATHS' /etc/updatedb.conf
PRUNEPATHS="/srv/scratch /tmp /var/spool /media /var/lib/os-prober /var/lib/ceph /home/.ecryptfs /var/lib/schroot"

$ sudo sed -i 's|/srv/scratch ||' /etc/updatedb.conf
```

**`s|A|B|`** replaces `A` with `B`, and **`&`** in `B` stands for the text that matched, so `PRUNEPATHS="` becomes `PRUNEPATHS="/srv/scratch `. **`-i`** writes the change into the file. The last line takes it out again.

## A database of your own

`updatedb` can list just one tree, into a database file of your own, which needs no `sudo`:

```console runnable
$ mkdir -p projects/web/src projects/web/node_modules/left-pad projects/api/src

$ touch projects/web/src/app.js projects/web/node_modules/left-pad/index.js projects/api/src/server.js

$ updatedb -U projects -o projects.db
fchown: Operation not permitted

$ updatedb -l 0 -U projects -n node_modules -o projects.db

$ locate -d projects.db .js
/home/learner/lab/files-and-directories/locating-files/projects/api/src/server.js
/home/learner/lab/files-and-directories/locating-files/projects/web/src/app.js

$ locate -d projects.db node_modules
/home/learner/lab/files-and-directories/locating-files/projects/web/node_modules
```

- **`-U DIR`**, *database root*, lists only `DIR`, and **`-o FILE`**, *output*, writes the database there. The paths in it are absolute.
- The first try fails with **`fchown: Operation not permitted`**: by default, `updatedb` makes the database belong to the group `plocate`, so that `locate` checks what each user may see, and only root may give a file to that group. **`-l 0`**, *require visibility: no*, skips that. It is your own files anyway.
- **`-n node_modules`** adds a name to `PRUNENAMES` for this run, and **`-e PATH`** does the same for `PRUNEPATHS`. The `node_modules` directory is listed, and nothing in it, so `index.js` is not found.
- **`locate -d FILE`** searches that database instead of the system's.

**`plocate-build`** makes a database from a plain list of paths, or from an old `mlocate` database:

```console runnable
$ printf '/backup/2025/photos.tar\n/backup/2026/photos.tar\n' > backup-list.txt

$ plocate-build -p backup-list.txt backup.db

$ locate -d backup.db 2026; echo $?
1

$ plocate-build -p -l no backup-list.txt backup.db

$ locate -d backup.db 2026
/backup/2026/photos.tar
```

- **`-p`**, *plaintext*, reads one path per line: here, a list of what is on a backup disk, so it can be searched while the disk is in a drawer.
- The first database finds nothing. By default it tells `locate` to check that you could reach each path, and `/backup/2026` does not exist on this machine, so you cannot. **`-l no`** turns the check off, as `-l 0` does for `updatedb`, and the path is found.

## Which tool

| Question | Tool |
|---|---|
| What does Bash run when I type this name? | `type` |
| Which program in `PATH` has this name? | `which` |
| Where are this command's program and its manual pages? | `whereis` |
| Where is any file with this name, now? | `locate`, after `sudo updatedb` if the file is new |
| Which files match a size, a time, an owner or permissions? | `find` |
| Which package installed this file, and what else did it install? | `dpkg -S FILE` and `dpkg -L PACKAGE`, from [[software-and-packages]] |

```quiz
id: loc-new-file
question: "You save report.txt in your home directory, then run  locate report.txt  a minute later. It prints nothing. Why?"
options:
  - text: "The database was made before the file, and locate searches only the database"
    correct: true
  - "locate does not search home directories"
  - "locate needs -e to find a file"
  - "The name needs a wildcard: locate '*report.txt'"
explanation: "locate searches the list updatedb last wrote. Run sudo updatedb, or search the disk itself with find, for files newer than the last run. -e only removes entries that are gone."
```

```quiz
id: loc-two-patterns
question: "What does  locate nginx conf  print with plocate?"
options:
  - text: "Paths that contain both nginx and conf"
    correct: true
  - "Paths that contain nginx or conf"
  - "Paths that end in conf inside a directory called nginx"
  - "An error: locate takes one pattern"
explanation: "plocate prints only paths that match every pattern. The older mlocate printed paths that matched any of them, unless -A was given."
```

```quiz
id: loc-prunepaths
question: "You add /srv/archive/ , with a slash at the end, to PRUNEPATHS and run sudo updatedb. locate still lists files in /srv/archive. Why?"
options:
  - text: "A path in PRUNEPATHS must be written exactly as locate prints it, with no slash at the end"
    correct: true
  - "PRUNEPATHS only takes effect at the next boot"
  - "updatedb reads PRUNENAMES, not PRUNEPATHS"
  - "locate must be run with -e to apply PRUNEPATHS"
explanation: "updatedb compares each directory's path with the list exactly, and /srv/archive is printed without a slash. Write /srv/archive."
```

```mistakes
- **Trusting `locate` with a new file.** The database is from the last `updatedb`. Run `sudo updatedb`, or use `find`.
- **Running `updatedb` without `sudo`.** Only root may write the system's database.
- **A wildcard pattern meant as part of a name.** `locate '*.conf'` matches whole paths; with no wildcard, `locate conf` matches anywhere in the path.
- **Expecting two patterns to mean "either".** `plocate` needs all of them to match.
- **A slash at the end of a `PRUNEPATHS` entry.** It must be the path exactly as `locate` prints it.
- **Asking `which` about an alias or a builtin.** `which` knows only `PATH`; `type` knows what Bash runs.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/files-and-directories/locating-files`.

```task
id: loc-own-db
title: A database for your projects
goal: |
  Make a `locate` database of `~/lab/files-and-directories/locating-files/code` only, and save it as `~/lab/files-and-directories/locating-files/code.db`. Leave out what is in every directory called `node_modules`. Use `locate -d` to search it when you are done.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/locating-files
  cd /home/learner/lab/files-and-directories/locating-files && rm -rf code code.db todo.js && printf 'todo\n' > todo.js && mkdir -p code/shop/src code/shop/node_modules/left-pad code/blog/src code/blog/node_modules/marked && printf 'shop\n' > code/shop/src/cart.js && printf 'pad\n' > code/shop/node_modules/left-pad/index.js && printf 'blog\n' > code/blog/src/post.js && printf 'md\n' > code/blog/node_modules/marked/index.js
hints:
  - '`updatedb -U DIR -o FILE` lists only DIR into FILE.'
  - 'As `learner`, add `-l 0`, or `updatedb` stops at `fchown: Operation not permitted`.'
  - '`-n NAME` leaves out what is in every directory called NAME.'
checks:
  - name: code.db finds the two files in src
    run: cd /home/learner/lab/files-and-directories/locating-files && locate -d code.db .js | LC_ALL=C sort
    expect: |
      /home/learner/lab/files-and-directories/locating-files/code/blog/src/post.js
      /home/learner/lab/files-and-directories/locating-files/code/shop/src/cart.js
  - name: nothing inside node_modules is in it, and nothing outside code
    run: |
      cd /home/learner/lab/files-and-directories/locating-files && test -f code.db && all=$(locate -d code.db -c -r .) && in=$(locate -d code.db -c -r "^$PWD/code\(/.*\)\{0,1\}\$") && if [ "$all" = "$in" ]; then echo "only code"; else echo "$all entries, $in in code"; fi && locate -d code.db -c index.js
    expect: |
      only code
      0
solution: |
  cd ~/lab/files-and-directories/locating-files
  updatedb -l 0 -U code -n node_modules -o code.db
  locate -d code.db .js
```

```task
id: loc-prune
title: Keep the archive out of locate
goal: |
  `/srv/archive` holds old files nobody should find by accident, and `/srv/current` the ones in use. Change `/etc/updatedb.conf` so that `updatedb` leaves out what is in `/srv/archive`, keeping every path that is in `PRUNEPATHS` now, and rebuild the system's database, so that `locate` finds the files in `/srv/current` and not those in `/srv/archive`.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/locating-files
  sudo sed -i -E -e '/^PRUNEPATHS=/{s#(="|[[:space:]])/srv/archive(/[^[:space:]"]*)?([[:space:]]|")#\1\3#g;s#(="|[[:space:]])/srv/archive(/[^[:space:]"]*)?([[:space:]]|")#\1\3#g;s#[[:space:]]+# #g;s#=" #="#;s# "$#"#}' /etc/updatedb.conf && cp /etc/updatedb.conf /home/learner/lab/files-and-directories/locating-files/updatedb.conf.before
  sudo rm -rf /srv/archive /srv/current && sudo mkdir -p /srv/archive/2019 /srv/current && sudo sh -c 'echo old > /srv/archive/2019/sales-report-2019.txt && echo new > /srv/current/sales-report-2026.txt' && sudo updatedb
hints:
  - '`sudo nano /etc/updatedb.conf` opens the file as root. Add the path inside the quotes of the `PRUNEPATHS` line, with a space between it and the next.'
  - 'Write the path exactly as `locate` prints it: `/srv/archive`, with no slash at the end.'
  - 'The change does nothing to the database until `sudo updatedb` runs.'
checks:
  - name: PRUNEPATHS has /srv/archive, and every path it had before
    run: cd /home/learner/lab/files-and-directories/locating-files && before=$(. ./updatedb.conf.before; echo "$PRUNEPATHS") && . /etc/updatedb.conf && for p in $before /srv/archive; do case " $PRUNEPATHS " in *" $p "*) ;; *) echo "$p is not in PRUNEPATHS";; esac; done; echo checked
    expect: checked
  - name: locate finds the current report and not the archived one
    run: locate sales-report-2019; locate sales-report-2026
    expect: /srv/current/sales-report-2026.txt
solution: |
  sudo sed -i 's|^PRUNEPATHS="|&/srv/archive |' /etc/updatedb.conf
  grep '^PRUNEPATHS' /etc/updatedb.conf
  sudo updatedb
  locate sales-report
```

```task
id: loc-stale
title: Trust the disk, not an old list
goal: |
  `~/lab/files-and-directories/locating-files/reports` has changed since the system's database was last built: a file is gone, and a new one is there. Write the full path of every file under `reports` whose name contains `q3`, as the directory is now, into `~/lab/files-and-directories/locating-files/q3.txt`, one per line.
setup: |
  mkdir -p /home/learner/lab/files-and-directories/locating-files
  cd /home/learner/lab/files-and-directories/locating-files && rm -rf reports q3.txt && mkdir -p reports/old && printf 'x\n' > reports/2025-q3-sales.txt && printf 'x\n' > reports/2025-q3-costs.txt && printf 'x\n' > reports/2025-q4-sales.txt && printf 'x\n' > reports/old/2024-q3-sales.txt && sudo updatedb
  cd /home/learner/lab/files-and-directories/locating-files && rm reports/2025-q3-costs.txt && printf 'x\n' > reports/2026-q3-plan.txt
hints:
  - '`locate q3` answers from the database, which still has the deleted file and not the new one.'
  - '`sudo updatedb` first brings it up to date; or search the disk itself with `find`.'
  - 'The full path starts with `/home/learner`; `locate` prints paths that way, and so does `find` started from `"$PWD/reports"`.'
checks:
  - name: q3.txt lists the three files there now
    run: cd /home/learner/lab/files-and-directories/locating-files && test -f q3.txt && sed -e 's|^\./||' -e "s|^\([^/]\)|$PWD/\1|" q3.txt | LC_ALL=C sort
    expect: |
      /home/learner/lab/files-and-directories/locating-files/reports/2025-q3-sales.txt
      /home/learner/lab/files-and-directories/locating-files/reports/2026-q3-plan.txt
      /home/learner/lab/files-and-directories/locating-files/reports/old/2024-q3-sales.txt
solution: |
  cd ~/lab/files-and-directories/locating-files
  sudo updatedb
  locate "$PWD/reports/" q3
  locate "$PWD/reports/" q3 > q3.txt
```
