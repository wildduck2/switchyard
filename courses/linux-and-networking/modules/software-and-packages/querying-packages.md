---
id: querying-packages
title: Querying packages
summary: "Ask the package system questions. Find which package owns a file with dpkg -S, and why a file can belong to none, list a package's files with dpkg -L, list what is installed with dpkg -l and dpkg-query, and ask apt about versions, origins and dependencies with apt show, apt policy and apt-cache."
minutes: 40
objectives:
  - Find which package owns a file with `dpkg -S`, follow links and alternatives to the file a package installed, and say why some files belong to no package
  - List a package's files with `dpkg -L`, and read what dpkg keeps about it in `/var/lib/dpkg/info`
  - List installed packages and their states with `dpkg -l`, and print any field of them with `dpkg-query -W -f`
  - Show a package's versions, repositories and dependencies with `apt show`, `apt policy`, `apt-cache madison`, `apt-cache depends` and `apt-cache rdepends`, and search the lists with `apt-cache search`
sources:
  - title: "dpkg-query(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg-query.1.en.html
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "apt-cache(8)"
    url: https://manpages.debian.org/unstable/apt/apt-cache.8.en.html
  - title: "apt(8)"
    url: https://manpages.debian.org/unstable/apt/apt.8.en.html
  - title: "apt-patterns(7)"
    url: https://manpages.debian.org/unstable/apt/apt-patterns.7.en.html
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian wiki: the merged /usr"
    url: https://wiki.debian.org/UsrMerge
    kind: docs
    note: "Why /bin, /sbin and /lib are links into /usr, and what that changed for dpkg's records."
  - title: "Debian Reference: package management, basic queries"
    url: https://www.debian.org/doc/manuals/debian-reference/ch02.en.html#_basic_package_management_operations
    kind: docs
    note: "A table of the dpkg and apt commands that answer each kind of question about packages."
---

## Two databases

Two programs answer questions about packages, from two different records:

- **dpkg** knows what is installed on this machine: each package's state, its fields and every file it put on the disk. It keeps them in `/var/lib/dpkg`, and **`dpkg-query`** reads them; `dpkg -S`, `-L`, `-l` and `-s` are short for its commands.
- **apt** knows what the repositories offer, from the lists `apt update` fetched, and what is installed, from dpkg's record. **`apt-cache`** and `apt` read them.

So dpkg answers questions about this machine, and apt about what it could install. The lab machine first:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/querying-packages; cd ~/lab/software-and-packages/querying-packages
```

```console runnable
$ sudo apt-get update -qq; sudo apt-get install -y -qq hello
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline
Selecting previously unselected package hello.
(Reading database ... 30827 files and directories currently installed.)
Preparing to unpack .../hello_2.10-5build1_arm64.deb ...
Unpacking hello (2.10-5build1) ...
Setting up hello (2.10-5build1) ...
Processing triggers for man-db (2.13.1-1build1) ...
Processing triggers for install-info (7.2-5ubuntu2) ...
```

`-qq` leaves only dpkg's lines, and debconf's three, which *apt* explained. `hello` is installed, to have a small package to ask about.

## Which package owns a file

**`dpkg -S PATH`**, for search, prints the package that installed a file:

```console runnable
$ dpkg -S /usr/bin/hello
hello: /usr/bin/hello
```

```console runnable
$ dpkg -S /usr/bin/ss /usr/sbin/useradd
iproute2: /usr/bin/ss
passwd: /usr/sbin/useradd
```

`ss` came with `iproute2`, and `useradd` with `passwd`. A path that no package lists is an error:

```console runnable
$ dpkg -S /etc/passwd
dpkg-query: no path found matching pattern /etc/passwd
```

```console runnable
$ echo $?
1
```

`/etc/passwd` is on every machine, and no package installed it: `base-passwd`'s `postinst` script made it, from a master copy the package does ship:

```console runnable
$ dpkg -L base-passwd | grep master
/usr/share/base-passwd/group.master
/usr/share/base-passwd/passwd.master
```

dpkg knows the files in a package's `data.tar`, and nothing else. Files that scripts make, files people write, logs and caches belong to no package.

### Links

```console runnable
$ dpkg -S /bin/ls
dpkg-query: no path found matching pattern /bin/ls
```

```console runnable
$ ls -ld /bin
lrwxrwxrwx 1 root root 7 Apr 20  2026 /bin -> usr/bin
```

`/bin` is a link to `usr/bin`, as `/sbin` and `/lib` are to theirs: Debian and Ubuntu moved everything into `/usr`, the **merged `/usr`**. `/bin/ls` works, but packages ship their files under `/usr`, and dpkg searches its records for the path you give it, as text, so it finds only that one:

```console runnable
$ dpkg -S /usr/bin/ls
coreutils-from-gnu: /usr/bin/ls
```

```console runnable
$ ls -l /usr/bin/ls
lrwxrwxrwx 1 root root 5 Mar 30  2026 /usr/bin/ls -> gnuls
```

```console runnable
$ dpkg -S /usr/bin/gnuls
gnu-coreutils: /usr/bin/gnuls
```

`/usr/bin/ls` is itself a link, which `coreutils-from-gnu` installed, to `gnuls`, which `gnu-coreutils` did. Ubuntu 26.04 can take `ls`, `cp` and the rest from GNU's coreutils or from uutils', a rewrite in Rust; this machine uses GNU's, and `coreutils-from-gnu` points the usual names at them. Each link is a file of its own, with an owner of its own.

### Alternatives

```console runnable
$ dpkg -S /usr/bin/editor
dpkg-query: no path found matching pattern /usr/bin/editor
```

```console runnable
$ ls -l /usr/bin/editor /etc/alternatives/editor
lrwxrwxrwx 1 root root  9 Jun  3 22:46 /etc/alternatives/editor -> /bin/nano
lrwxrwxrwx 1 root root 24 Jun  3 22:46 /usr/bin/editor -> /etc/alternatives/editor
```

`editor` is an **alternative**: a name several packages can offer, here a link to a link in `/etc/alternatives`, which points at the editor chosen, `nano`. `update-alternatives` makes those links from the packages' scripts, so they are in no package's files; *Holds, pins and alternatives* changes them. **`readlink -f`** follows every link to the file at the end:

```console runnable
$ readlink -f /usr/bin/editor
/usr/bin/nano
```

```console runnable
$ dpkg -S "$(readlink -f /usr/bin/editor)"
nano: /usr/bin/nano
```

A path with `*` or `?` is a pattern, matched against every path dpkg has, anywhere in it:

```console runnable
$ dpkg -S 'bin/apt-*'
apt-utils: /usr/bin/apt-ftparchive
apt: /usr/bin/apt-cache
apt-utils: /usr/bin/apt-sortpkgs
apt: /usr/bin/apt-mark
apt-utils: /usr/bin/apt-extracttemplates
apt: /usr/bin/apt-cdrom
apt: /usr/bin/apt-get
apt: /usr/bin/apt-config
```

The order is dpkg's own. `apt-ftparchive`, which built the lab's repository, comes from `apt-utils`.

## A package's files

**`dpkg -L NAME`** lists what a package installed, folders included:

```console runnable
$ dpkg -L hello
/.
/usr
/usr/bin
/usr/bin/hello
/usr/share
/usr/share/doc
/usr/share/doc/hello
/usr/share/doc/hello/NEWS.gz
/usr/share/doc/hello/changelog.Debian.gz
/usr/share/doc/hello/copyright
/usr/share/info
/usr/share/info/hello.info.gz
/usr/share/man
/usr/share/man/man1
/usr/share/man/man1/hello.1.gz
```

`/.` is the root of the package's `data.tar`. Every package lists the folders it uses, `/usr/share/doc` too, and dpkg removes a folder with the package only when no other package lists it and it is empty. The list is a file in `/var/lib/dpkg/info`, one of several dpkg keeps per package:

```console runnable
$ ls /var/lib/dpkg/info/hello.*
/var/lib/dpkg/info/hello.list  /var/lib/dpkg/info/hello.md5sums
```

```console runnable
$ cat /var/lib/dpkg/info/hello.md5sums
3aa32416fef6563810e9013d785aaddd  usr/bin/hello
9dbc678a728a0936b503c0aef4507f5d  usr/share/doc/hello/NEWS.gz
dc449c753669eece697ea37a617f2c0e  usr/share/doc/hello/changelog.Debian.gz
bf4bad78d5cf6787c6512b69f29be7fa  usr/share/doc/hello/copyright
957220d1bec8cda9312bba43783e62cc  usr/share/info/hello.info.gz
29b51e7fcc9c18e989a69e7870af6ba2  usr/share/man/man1/hello.1.gz
```

**`.list`** is the list `dpkg -L` prints, and **`.md5sums`** the MD5 of every file as the package shipped it, which *Updates and security patches* checks files against. A package with scripts or conffiles has more: `.postinst`, `.prerm`, `.conffiles` and the rest are the files from its `control.tar`. A package that is not installed has none:

```console runnable
$ dpkg -L sl
dpkg-query: package 'sl' is not installed
Use dpkg --contents (= dpkg-deb --contents) to list archive files contents.
```

For a package that is not installed, `dpkg-deb -c` lists the files of its `.deb`, which *dpkg* shows, and `apt-file`, which is in Ubuntu's archive and not in the lab's copy, searches the file lists of a whole repository.

## What is installed

**`dpkg -l`** lists packages, with a pattern for some of them:

```console runnable
$ dpkg -l hello nano
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version          Architecture Description
+++-==============-================-============-============================================
ii  hello          2.10-5build1     arm64        example package based on GNU hello
ii  nano           8.7.1-1ubuntu0.1 arm64        small, friendly text editor inspired by Pico
```

The two letters are the wanted state and the state, as *apt* read them. A count of every package by state:

```console runnable
$ dpkg -l | awk 'NR > 5 { print $1 }' | sort | uniq -c
      5 hi
    530 ii
```

`NR > 5` skips the five lines of header. **`hi`** is wanted hold, installed: these packages are held at their versions, and `apt upgrade` leaves them as they are:

```console runnable
$ dpkg -l | grep '^hi'
hi  containerd.io                    2.3.5-1~ubuntu.26.04~resolute      arm64        An open and reliable container runtime
hi  docker-buildx-plugin             0.37.1-1~ubuntu.26.04~resolute     arm64        Docker Buildx plugin extends build capabilities with BuildKit.
hi  docker-ce                        5:29.8.1-1~ubuntu.26.04~resolute   arm64        Docker: the open-source application container engine
hi  docker-ce-cli                    5:29.8.1-1~ubuntu.26.04~resolute   arm64        Docker CLI: the open-source application container engine
hi  docker-compose-plugin            5.5.1-1~ubuntu.26.04~resolute      arm64        Docker Compose (V2) plugin for the Docker CLI.
```

The node's Docker add-on installs Docker at the versions this course was written with, and holds them there. *Holds, pins and alternatives* comes back to holding.

**`dpkg -s NAME`**, for status, prints the whole record dpkg keeps for one package, the fields of its control file with its state added:

```console runnable
$ dpkg -s nano
Package: nano
Status: install ok installed
Priority: important
Section: editors
Installed-Size: 912
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Architecture: arm64
Version: 8.7.1-1ubuntu0.1
Replaces: nano-tiny (<< 2.8.6-2), pico
Depends: libc6 (>= 2.38), libncursesw6 (>= 6), libtinfo6 (>= 6)
Suggests: hunspell
Breaks: nano-tiny (<< 2.8.6-2)
Conflicts: pico
Conffiles:
 /etc/nanorc e095a2608d583d03eded40d709b4f219
Description: small, friendly text editor inspired by Pico
 GNU nano is an easy-to-use text editor originally designed as a replacement
 for Pico, the ncurses-based editor from the non-free mailer package Pine
 (itself now available under the Apache License as Alpine).
 .
 However, GNU nano also implements many features missing in Pico, including:
  - undo/redo
  - line numbering
  - syntax coloring
  - soft-wrapping of overlong lines
  - selecting text by holding Shift
  - interactive search and replace (with regular expression support)
  - a go-to line (and column) command
  - support for multiple file buffers
  - auto-indentation
  - tab completion of filenames and search terms
  - toggling features while running
  - and full internationalization support
Homepage: https://www.nano-editor.org/
Original-Maintainer: Jordi Mallach <jordi@debian.org>
```

`Status: install ok installed` is the long form of `ii`, with the error flag, `ok`, between. `Installed-Size` is in KiB. `Conffiles` lists each conffile with the MD5 it had when it was installed.

**`dpkg-query -W`** prints chosen fields, by default the name and the version, and **`-f`** chooses them, each written `${Field}`:

```console runnable
$ dpkg-query -W hello nano
hello	2.10-5build1
nano	8.7.1-1ubuntu0.1
```

```console runnable
$ dpkg-query -W -f '${Package} ${Version} ${Installed-Size} ${Section}\n' hello nano
hello 2.10-5build1 144 devel
nano 8.7.1-1ubuntu0.1 912 editors
```

With no names, it prints every package dpkg knows, which makes it the tool for questions about all of them. The five sections with the most packages:

```console runnable
$ dpkg-query -W -f '${Section}\n' | sort | uniq -c | sort -rn | head -n 5
    312 libs
     50 utils
     50 admin
     24 net
     21 devel
```

Most of a system is libraries, in `libs`.

`${db:Status-Abbrev}` is the two letters `dpkg -l` shows, and `${db:Status-Status}` the state alone, `installed` for both `ii` and `hi`: dpkg also knows packages that are only removed or never were installed, and a question about installed packages leaves those out.

## What apt knows

**`apt show NAME`** prints the fields of the newest version apt can install, from the lists:

```console runnable
$ apt show nginx
Package: nginx
Version: 1.28.3-2ubuntu1.11
Priority: optional
Section: httpd
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Original-Maintainer: Debian Nginx Maintainers <pkg-nginx-maintainers@alioth-lists.debian.net>
Installed-Size: 1635 kB
Provides: httpd, httpd-cgi, nginx-abi-1.28.3-1
Depends: libc6 (>= 2.34), libcrypt1 (>= 1:4.1.0), libpcre2-8-0 (>= 10.22), libssl3t64 (>= 3.0.0), zlib1g (>= 1:1.1.4), nginx-common (= 1.28.3-2ubuntu1.11)
Breaks: nginx-core (<< 1.22.1-6~), nginx-extras (<< 1.22.1-6~), nginx-light (<< 1.22.1-6~)
Replaces: nginx-core (<< 1.22.1-6~), nginx-extras (<< 1.22.1-6~), nginx-light (<< 1.22.1-6~)
Homepage: https://nginx.org
Download-Size: 610 kB
APT-Sources: file:/srv/ubuntu resolute-updates/main arm64 Packages
Description: small, powerful, scalable web/proxy server
 Nginx ("engine X") is a high-performance web and reverse proxy server
 created by Igor Sysoev. It can be used both as a standalone web server
 and as a proxy to reduce the load on back-end HTTP or mail servers.

Notice: There is 1 additional record. Please use the '-a' switch to see it
```

nginx is not installed here, and apt still knows all about it. The `Notice` says the lists have another record, the older version; `apt show -a nginx` shows both. The fields are those of the control file and of the `Packages` index, with two of apt's own: **`APT-Sources`**, the index this version came from, and for an installed package **`APT-Manual-Installed`**, the mark *apt* read. **`Provides`** names virtual packages nginx stands for: a package that needs any web server depends on `httpd`. **`Breaks`** and **`Replaces`** say nginx takes over files from older packages, which dpkg needs to know to let it overwrite them.

**`apt policy NAME`** says which version apt would install, and why:

```console runnable
$ apt policy nginx libsqlite3-0
nginx:
  Installed: (none)
  Candidate: 1.28.3-2ubuntu1.11
  Version table:
     1.28.3-2ubuntu1.11 500
        500 file:/srv/ubuntu resolute-updates/main arm64 Packages
        500 file:/srv/ubuntu resolute-security/main arm64 Packages
     1.28.3-2ubuntu1 500
        500 file:/srv/ubuntu resolute/main arm64 Packages
libsqlite3-0:
  Installed: 3.46.1-9ubuntu0.3
  Candidate: 3.46.1-9ubuntu0.3
  Version table:
 *** 3.46.1-9ubuntu0.3 500
        500 file:/srv/ubuntu resolute-updates/main arm64 Packages
        500 file:/srv/ubuntu resolute-security/main arm64 Packages
        100 /var/lib/dpkg/status
     3.46.1-9 500
        500 file:/srv/ubuntu resolute/main arm64 Packages
```

**`Installed`** is the version on the machine, **`Candidate`** the one `apt install` would choose, and the version table every version apt knows, newest first, each with the repositories it is in. `***` marks the installed one, and `/var/lib/dpkg/status` is dpkg's record of it. The numbers are **priorities**: each repository's versions get 500, the installed version 100, and apt chooses the candidate from the highest priority, then the newest version. *Holds, pins and alternatives* changes them. **`apt-cache madison`** puts the same in a table, one line per version and repository:

```console runnable
$ apt-cache madison nginx
     nginx | 1.28.3-2ubuntu1.11 | file:/srv/ubuntu resolute-updates/main arm64 Packages
     nginx | 1.28.3-2ubuntu1.11 | file:/srv/ubuntu resolute-security/main arm64 Packages
     nginx | 1.28.3-2ubuntu1 | file:/srv/ubuntu resolute/main arm64 Packages
```

**`apt-cache policy`** with no names lists the indexes themselves, with what their `Release` files say:

```console runnable
$ apt-cache policy
Package files:
 100 /var/lib/dpkg/status
     release a=now
 500 file:/srv/ubuntu resolute-security/main arm64 Packages
     release v=26.04,o=Ubuntu,a=resolute-security,n=resolute,l=Ubuntu,c=main,b=arm64
 500 file:/srv/ubuntu resolute-updates/main arm64 Packages
     release v=26.04,o=Ubuntu,a=resolute-updates,n=resolute,l=Ubuntu,c=main,b=arm64
 500 file:/srv/ubuntu resolute/universe arm64 Packages
     release v=26.04,o=Ubuntu,a=resolute,n=resolute,l=Ubuntu,c=universe,b=arm64
 500 file:/srv/ubuntu resolute/main arm64 Packages
     release v=26.04,o=Ubuntu,a=resolute,n=resolute,l=Ubuntu,c=main,b=arm64
Pinned packages:
```

Each `release` line is the fields apt can choose a repository by: `v` the version, `o` the origin, `a` the archive, which is the suite, `n` the codename, `l` the label, `c` the component and `b` the architecture. The `a=now` line is dpkg's status file, the versions installed.

### Dependencies

**`apt-cache depends`** lists what a package needs, and **`rdepends`**, for reverse, what needs it:

```console runnable
$ apt-cache depends nginx
nginx
  Depends: libc6
  Depends: libcrypt1
  Depends: libpcre2-8-0
  Depends: libssl3t64
  Depends: zlib1g
  Depends: nginx-common
  Breaks: <nginx-core>
  Breaks: <nginx-extras>
  Breaks: <nginx-light>
  Replaces: <nginx-core>
  Replaces: <nginx-extras>
  Replaces: <nginx-light>
```

```console runnable
$ apt-cache rdepends nginx-common
nginx-common
Reverse Depends:
  nginx
  nginx
```

`nginx` is there twice, once for each version that depends on `nginx-common`. Names in `<>` are packages that are in none of the lists, here the old packages nginx breaks and replaces. **`--installed`** leaves out packages that are not installed, which answers "what on this machine uses this library":

```console runnable
$ apt-cache rdepends --installed libsqlite3-0
libsqlite3-0
Reverse Depends:
  librpm10
  libsoup-3.0-0
  libpython3.14-stdlib
  liblastlog2-2
  libnss3
  gpg
```

### Searching

**`apt-cache search`** matches a regular expression against names and descriptions in the lists, and `--names-only` against names alone:

```console runnable
$ apt-cache search --names-only sqlite
libsqlite3-0 - SQLite 3 shared library
sqlite3 - Command line interface for SQLite 3
```

```console runnable
$ apt-cache search 'web server'
nginx-common - small, powerful, scalable web/proxy server - common files
nginx - small, powerful, scalable web/proxy server
```

The lab's copy of the archive has a few dozen packages, so the lists are short; on a stock Ubuntu the same searches find many more. apt also takes **patterns**, from apt-patterns(7), which combine conditions: `~i` is installed, and `~nsqlite` a name that matches `sqlite`:

```console runnable
$ apt list '~i ~nsqlite'
libsqlite3-0/resolute-updates,resolute-security,now 3.46.1-9ubuntu0.3 arm64 [installed,automatic]
Notice: There is 1 additional version. Please use the '-a' switch to see it
```

`[installed,automatic]` says it is installed and carries the automatic mark: it came as a dependency. The `Notice` is about the older version, `3.46.1-9`, which `apt list -a` would list too.

```console runnable
$ exit
logout
```

```mistakes
- **`dpkg -S /bin/ls`.** The merged `/usr` puts packages' files under `/usr`, and dpkg matches the path as text. Search for `/usr/bin/ls`, or for `"$(readlink -f "$(which ls)")"`.
- **`command -v ls` in a terminal.** In an interactive Bash `ls` is an alias, and `command -v ls` prints `alias ls='ls --color=auto'`, which `readlink -f` takes for a file name. `which` searches only `PATH`, so it prints `/usr/bin/ls`; in a script, which has no aliases, `command -v` does too.
- **Taking "no path found" to mean the file is a stranger.** Files that maintainer scripts make, such as `/etc/passwd` or the links in `/etc/alternatives`, belong to no package.
- **`dpkg -L` on a package that is not installed.** dpkg knows only installed packages. `dpkg-deb -c FILE.deb` lists a package's files, and `apt-file` searches a repository's.
- **Counting `dpkg -l` lines as installed packages.** The header is five lines, and packages in state `rc` or `un` are listed too. Count `ii` and `hi`, or ask `dpkg-query` for `${db:Status-Status}`.
- **Reading `apt show` as what is installed.** It shows the candidate from the lists. `dpkg -s` shows the installed version.
- **`apt-cache search` on a machine whose lists are old.** It searches the lists, not the repository. Run `apt update` first.
```

```quiz
id: qp-passwd
question: "`dpkg -S /etc/passwd` says `no path found`. Why?"
options:
  - text: "No package ships the file: a maintainer script made it, and dpkg records only the files in packages"
    correct: true
  - "Only root can search for files in `/etc`"
  - "The file was changed after it was installed, so dpkg dropped it"
  - "`dpkg -S` searches only `/usr`"
explanation: "`base-passwd` ships `/usr/share/base-passwd/passwd.master`, and its `postinst` makes `/etc/passwd` from it. Changed conffiles stay in dpkg's records; this file was never one."
```

```quiz
id: qp-binls
question: "`dpkg -S /bin/ls` finds nothing, and `dpkg -S /usr/bin/ls` finds `coreutils-from-gnu`. Why?"
options:
  - text: "`/bin` is a link to `usr/bin`; the package ships the file as `/usr/bin/ls`, and dpkg matches the path you give as text"
    correct: true
  - "`/bin/ls` is a different program from `/usr/bin/ls`"
  - "dpkg does not search `/bin` without `-a`"
  - "`/bin/ls` was installed by a script"
explanation: "With the merged `/usr`, `/bin/ls` and `/usr/bin/ls` are one file, reached two ways. dpkg does not resolve links in what you give it."
```

```quiz
id: qp-notinstalled
question: "`sl` is in the repository and not installed. Which command lists the files it would install?"
options:
  - text: "`dpkg-deb -c` on its `.deb`"
    correct: true
  - "`dpkg -L sl`"
  - "`dpkg -S sl`"
  - "`apt policy sl`"
explanation: "`dpkg -L` knows only installed packages, and `dpkg -S` searches their files. The `.deb` itself lists its files, and `apt-file` can search a repository's file lists without downloading the package."
```

```quiz
id: qp-candidate
question: "`apt policy nginx` shows `Installed: (none)` and `Candidate: 1.28.3-2ubuntu1.11`. What is the candidate?"
options:
  - text: "The version `apt install nginx` would install: the highest priority, then the newest"
    correct: true
  - "The version Ubuntu released nginx with"
  - "A version still being tested"
  - "The version installed the last time nginx was on this machine"
explanation: "Every repository's versions get priority 500 by default, so the newest wins. Pinning changes the priorities, and with them the candidate."
```

```quiz
id: qp-rdepends
question: "What does `apt-cache rdepends --installed libsqlite3-0` list?"
options:
  - text: "The installed packages that depend on libsqlite3-0"
    correct: true
  - "The packages libsqlite3-0 depends on"
  - "Every package in the lists that mentions sqlite"
  - "The installed versions of libsqlite3-0"
explanation: "`rdepends` is reverse dependencies: what needs the package. `depends` lists what the package needs, and `--installed` limits either list to packages on the machine."
```

```quiz
id: qp-status
question: "Which command shows the version of nano that is installed, rather than the one apt would install?"
options:
  - text: "`dpkg -s nano`"
    correct: true
  - "`apt show nano`"
  - "`apt-cache search nano`"
  - "`apt-cache depends nano`"
explanation: "`dpkg -s` reads dpkg's status record of the installed package. `apt show` shows the candidate from the lists, which is the installed version only when nothing newer is in them."
```

```task
id: qp-owners
title: Who installed these commands
goal: |
  For each of the commands `ls`, `awk`, `editor`, `ss` and `useradd`, find the package that installed the program it finally runs, after every link and alternative. Write them to `~/lab/software-and-packages/querying-packages/owners.txt`, one line per command in that order, the command and the package separated by a space, as `hello hello` would be.
setup: |
  mkdir -p /home/learner/lab/software-and-packages/querying-packages
  rm -f /home/learner/lab/software-and-packages/querying-packages/owners.txt
hints:
  - '`which NAME` prints the path of the program a command runs, and `readlink -f PATH` follows every link to the file at the end. `command -v ls` would print the alias.'
  - '`dpkg -S PATH` prints `PACKAGE: PATH`. `cut -d: -f1` keeps the package.'
  - 'A loop writes all five: `for c in ls awk editor ss useradd; do ...; done > owners.txt`.'
checks:
  - name: owners.txt names the package of each command's program
    run: |
      cd /home/learner/lab/software-and-packages/querying-packages
      want=$(for c in ls awk editor ss useradd; do printf '%s %s\n' $c "$(dpkg -S "$(readlink -f "$(command -v $c)")" | cut -d: -f1)"; done)
      if [ ! -f owners.txt ]; then echo "no owners.txt"; elif [ "$(cat owners.txt)" = "$want" ]; then echo "owners.txt is right"; else echo "owners.txt says:"; cat owners.txt; fi
    expect: owners.txt is right
solution: |
  cd ~/lab/software-and-packages/querying-packages
  for c in ls awk editor ss useradd; do echo "$c $(dpkg -S "$(readlink -f "$(which $c)")" | cut -d: -f1)"; done > owners.txt
  cat owners.txt
```

```task
id: qp-largest
title: The largest packages
goal: |
  Write the names of the five installed packages that take the most disk space, by their `Installed-Size`, largest first, one per line, to `~/lab/software-and-packages/querying-packages/largest.txt`. Count only packages that are installed, held ones included.
setup: |
  mkdir -p /home/learner/lab/software-and-packages/querying-packages
  rm -f /home/learner/lab/software-and-packages/querying-packages/largest.txt
hints:
  - '`dpkg-query -W -f` prints any field of every package: `${Installed-Size}` and `${Package}` are two.'
  - '`${db:Status-Status}` is `installed` for installed and held packages, and something else for removed ones.'
  - '`sort -rn` sorts numbers, largest first, and `head -n 5` keeps five lines.'
checks:
  - name: largest.txt lists the five largest installed packages, largest first
    run: |
      cd /home/learner/lab/software-and-packages/querying-packages
      want=$(dpkg-query -W -f '${db:Status-Status} ${Installed-Size} ${Package}\n' | awk '$1 == "installed" { print $2, $3 }' | sort -rn | head -n 5 | awk '{ print $2 }')
      got=$(sed 's/:[a-z0-9]*$//' largest.txt 2>/dev/null)
      if [ ! -f largest.txt ]; then echo "no largest.txt"; elif [ "$got" = "$want" ]; then echo "largest.txt is right"; else echo "largest.txt says:"; cat largest.txt; fi
    expect: largest.txt is right
solution: |
  cd ~/lab/software-and-packages/querying-packages
  dpkg-query -W -f '${db:Status-Status} ${Installed-Size} ${Package}\n' | awk '$1 == "installed" { print $2, $3 }' | sort -rn | head -n 5 | awk '{ print $2 }' > largest.txt
  cat largest.txt
```
