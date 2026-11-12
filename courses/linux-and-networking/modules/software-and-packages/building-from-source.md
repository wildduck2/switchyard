---
id: building-from-source
title: Building from source
summary: "Build a program the way its authors release it. Check a source release's signature with gpg, unpack it with tar and the compressors, apply a patch, build it with ./configure and make, install it under /usr/local, stage it with DESTDIR, and remove it again."
minutes: 45
objectives:
  - Check a source release against its detached signature with `gpg --verify`, and say what a good signature from a key you have not certified proves
  - Unpack a release compressed with gzip, bzip2 or xz, and convert between them with `gunzip`, `bzip2` and `xz`
  - Make a patch with `diff -ru`, and test, apply and reverse it with `patch -p1`, `--dry-run`, `-N` and `-R`
  - Configure a build with `./configure` and its `--prefix`, build it with `make` and `-j`, and read `config.log` when configure fails
  - Install with `make install` under `/usr/local`, stage with `DESTDIR`, remove with `make uninstall`, and say what dpkg and apt know of the result
sources:
  - title: "make(1)"
    url: https://man7.org/linux/man-pages/man1/make.1.html
  - title: "patch(1)"
    url: https://man7.org/linux/man-pages/man1/patch.1.html
  - title: "diff(1)"
    url: https://man7.org/linux/man-pages/man1/diff.1.html
  - title: "gpg(1)"
    url: https://manpages.debian.org/unstable/gpg/gpg.1.en.html
  - title: "tar(1)"
    url: https://man7.org/linux/man-pages/man1/tar.1.html
  - title: "xz(1)"
    url: https://manpages.debian.org/unstable/xz-utils/xz.1.en.html
  - title: "install(1)"
    url: https://man7.org/linux/man-pages/man1/install.1.html
  - title: "LPIC-2 objective 206.1: Make and install programs from source"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "GNU Hello releases"
    url: https://ftp.gnu.org/gnu/hello/
    kind: docs
    note: "Every release of the program this lesson builds, each tarball beside its .sig, as GNU publishes all its programs; the maintainers' keys are in gnu-keyring.gpg, one folder up."
  - title: "Filesystem Hierarchy Standard: /usr/local"
    url: https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch04s09.html
    kind: docs
    note: "Why the system's packages never write to /usr/local, and what each folder under it is for."
---

## Why build it yourself

Packages are the way to install software: someone built the program, signed it, and dpkg keeps track of every file. Now and then a program is not packaged, the package is a version too old, or you need a change the package does not have. Then you build it from its **source release**, the program's code as its authors publish it, in a **tarball**, a tar archive compressed with gzip, bzip2 or xz.

What you build that way is yours to look after: dpkg does not know its files, and apt never updates it, security fixes included. This lesson builds GNU Hello, a small program the GNU project keeps as an example of how a release is laid out, in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/building-from-source; cd ~/lab/software-and-packages/building-from-source

$ ls /srv/downloads
RPM-GPG-KEY-Rocky-10  hello-2.12.3.tar.gz  hello-2.12.3.tar.gz.sig  hello-signer.asc  tree-2.1.0-8.el10.aarch64.rpm

$ gcc --version | head -n 1
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0

$ make --version | head -n 1
GNU Make 4.4.1
```

`hello-2.12.3.tar.gz` is the release, as `ftp.gnu.org` serves it, and `hello-2.12.3.tar.gz.sig` its signature. A build needs a compiler, `gcc`, and `make`, which runs the build's steps; on Ubuntu the **`build-essential`** package installs both, with the C library's headers. The lab has them already.

## Check what you downloaded

A **detached signature**, the `.sig` file, is a signature over the tarball, made with the secret key of whoever released it. gpg checks it against the tarball with the public key:

```console runnable
$ cp /srv/downloads/hello-2.12.3.tar.gz /srv/downloads/hello-2.12.3.tar.gz.sig .

$ gpg --verify hello-2.12.3.tar.gz.sig hello-2.12.3.tar.gz
gpg: Warning: using insecure memory!
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
gpg: Signature made Wed Mar 18 03:31:24 2026 UTC
gpg:                using RSA key 2371185508D1317BD578E5CC8CE6491AE30D7D75
gpg: Can't check signature: No public key

$ echo $?
2
```

**`Warning: using insecure memory!`** means gpg could not lock the memory it keeps secrets in, which stops the kernel writing them to swap: systemd-nspawn, which runs the lab machine, filters the system calls its programs may make, and refuses that one, `mlock`. On an ordinary machine the line is not there, and it matters only for secret keys; checking a signature uses public ones. This first run also made gpg's folder, `~/.gnupg`, and in it the **keybox**, `pubring.kbx`, which holds the public keys you add.

`Signature made` is when the release was signed. `using RSA key 2371...` is the key the signature names, and gpg does not have it: status 2, nothing checked. GNU lists the keys of its maintainers in its keyring, `https://ftp.gnu.org/gnu/gnu-keyring.gpg`; the lab has this one in a file of its own. **`gpg --import`** adds a key to your keyring, `~/.gnupg`:

```console runnable
$ gpg --import /srv/downloads/hello-signer.asc
gpg: Warning: using insecure memory!
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
gpg: key 8CE6491AE30D7D75: public key "Collin Funk <collin.funk1@gmail.com>" imported
gpg: Total number processed: 1
gpg:               imported: 1

$ gpg --verify hello-2.12.3.tar.gz.sig hello-2.12.3.tar.gz
gpg: Warning: using insecure memory!
gpg: Signature made Wed Mar 18 03:31:24 2026 UTC
gpg:                using RSA key 2371185508D1317BD578E5CC8CE6491AE30D7D75
gpg: Good signature from "Collin Funk <collin.funk1@gmail.com>" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: 2371 1855 08D1 317B D578  E5CC 8CE6 491A E30D 7D75

$ echo $?
0
```

The import made `trustdb.gpg`, where gpg keeps how far you trust each key, and added the key: `8CE6491AE30D7D75` is the end of its fingerprint, and the name is the one in the key. **`Good signature`** means the tarball is exactly the file that key signed, and the status is 0. The **`WARNING`** says something else: nothing ties the key to the person it names. Anyone can make a key that says `Collin Funk`. The **`Primary key fingerprint`** is what you compare, with the one the project publishes on its site or in its keyring, read from somewhere other than where the tarball came from. `[unknown]` is the trust gpg has in the key, and stays so until you sign it yourself with `gpg --lsign-key`. A changed tarball fails:

```console runnable
$ cp hello-2.12.3.tar.gz changed.tar.gz; printf x >> changed.tar.gz

$ gpg --verify hello-2.12.3.tar.gz.sig changed.tar.gz
gpg: Warning: using insecure memory!
gpg: Signature made Wed Mar 18 03:31:24 2026 UTC
gpg:                using RSA key 2371185508D1317BD578E5CC8CE6491AE30D7D75
gpg: BAD signature from "Collin Funk <collin.funk1@gmail.com>" [unknown]

$ echo $?
1

$ rm changed.tar.gz
```

**`BAD signature`**, status 1. Many projects also publish a **checksum**, a SHA-256 of the tarball, which `sha256sum` prints:

```console runnable
$ sha256sum hello-2.12.3.tar.gz
0d5f60154382fee10b114a1c34e785d8b1f492073ae2d3a6f7b147687b366aa0  hello-2.12.3.tar.gz
```

A checksum only says the download is complete and unchanged since the checksum was made. If both came from the same server, whoever changed one could change the other. A signature also says who made the release.

## Unpack it

```console runnable
$ tar -tzf hello-2.12.3.tar.gz > files.txt; wc -l files.txt
551 files.txt

$ head -n 5 files.txt
hello-2.12.3/
hello-2.12.3/ABOUT-NLS
hello-2.12.3/AUTHORS
hello-2.12.3/COPYING
hello-2.12.3/ChangeLog
```

**`-t`** lists, **`-z`** reads gzip, and **`-f`** names the archive: 551 names, folders included, each on a line. Every file is under one folder, named after the release, as releases are, so unpacking it makes that folder and nothing else beside it. The list goes to a file first: piped straight into `head`, tar would go on writing after head had stopped reading, and report `tar: stdout: write error`. Releases come in three compressions, and each has its program, which replaces a file by its compressed or uncompressed version; **`-k`** keeps the original:

```console runnable
$ gunzip -k hello-2.12.3.tar.gz

$ xz -k hello-2.12.3.tar

$ bzip2 -k hello-2.12.3.tar

$ ls -l hello-2.12.3.tar*
-rw-r--r-- 1 learner learner 6666240 Oct 29 14:03 hello-2.12.3.tar
-rw-r--r-- 1 learner learner  944541 Oct 29 14:03 hello-2.12.3.tar.bz2
-rw-r--r-- 1 learner learner 1189208 Oct 29 14:03 hello-2.12.3.tar.gz
-rw-r--r-- 1 learner learner     833 Oct 29 14:03 hello-2.12.3.tar.gz.sig
-rw-r--r-- 1 learner learner  793176 Oct 29 14:03 hello-2.12.3.tar.xz
```

- **`gzip`**, `.gz`, the oldest and fastest. **`gunzip`** is `gzip -d`, and `zcat` prints to standard output.
- **`bzip2`**, `.bz2`, smaller and slower. `bunzip2` and `bzcat` undo it.
- **`xz`**, `.xz`, the smallest here, and slowest to make. `unxz` and `xzcat` undo it.

The uncompressed tar is 6,666,240 bytes: gzip makes it 1,189,208, bzip2 944,541 and xz 793,176.

tar takes **`-z`** for gzip, **`-j`** for bzip2 and **`-J`** for xz, and GNU tar reads the compression from the file itself when it extracts, so `-xf` alone opens all three:

```console runnable
$ tar -xf hello-2.12.3.tar.xz

$ rm hello-2.12.3.tar hello-2.12.3.tar.xz hello-2.12.3.tar.bz2 files.txt

$ ls hello-2.12.3
ABOUT-NLS  COPYING    ChangeLog.O  INSTALL      Makefile.in  README      THANKS  aclocal.m4  config.in  configure.ac  hello.1  m4        man  src
AUTHORS    ChangeLog  GNUmakefile  Makefile.am  NEWS         README-dev  TODO    build-aux   configure  doc           lib      maint.mk  po   tests

$ ls /usr/src
```

**`README`** and **`INSTALL`** say how to build the release; read them first. **`configure`** is the script that prepares the build, and `Makefile.in` the template it makes the `Makefile` from. **`/usr/src`** is where system sources traditionally live, the kernel's above all; on Ubuntu the kernel headers packages put their folders there, and it is empty in the lab. A program of your own can be built anywhere you can write; only installing it needs root.

## Patch it

A **patch** is a file of differences, which `diff` makes and `patch` applies. Projects publish fixes as patches, and distributions keep their changes to a program as patches. Make one: a copy of the source tree, a change in the copy, and **`diff -ru`**, recursive and unified, between the two:

```console runnable
$ cp -r hello-2.12.3 hello-new

$ sed -i 's/"Hello, world!"/"Hello from source!"/' hello-new/src/hello.c

$ diff -ru hello-2.12.3 hello-new > greeting.patch; echo $?
1

$ cat greeting.patch
diff -ru hello-2.12.3/src/hello.c hello-new/src/hello.c
--- hello-2.12.3/src/hello.c	2026-01-17 19:24:39.000000000 +0000
+++ hello-new/src/hello.c	2026-10-29 14:03:09.761373010 +0000
@@ -145,7 +145,7 @@
 #endif

   /* Having initialized gettext, get the default message. */
-  greeting_msg = _("Hello, world!");
+  greeting_msg = _("Hello from source!");

   /* Even exiting has subtleties.  On exit, if any writes failed, change
      the exit status.  The /dev/full device on GNU/Linux can be used for

$ rm -r hello-new
```

diff exits with 1 when the files differ. Its first line is the command it ran for this pair of files; a patch of several files has one such section each. The **unified** format has a header with the two files, `---` the old and `+++` the new, each with its time of last change: the release's, from when it was made, and the copy's, from the `sed` just now. patch ignores the times, unless `-Z` asks it to give each file it patches the new one's. Then come **hunks**: `@@ -145,7 +145,7 @@` says the hunk starts at line 145 and covers 7 lines in each. Lines starting with `-` go, those with `+` come, and those with a space are **context**, which patch uses to find the place even when the line numbers have moved.

patch reads the patch on its standard input, from inside the tree it changes. **`-p1`** strips the first folder from each name, `hello-2.12.3/` or `hello-new/`, which leaves `src/hello.c`. **`--dry-run`** checks that every hunk applies, and changes nothing:

```console runnable
$ cd hello-2.12.3

$ patch -p1 --dry-run < ../greeting.patch
checking file src/hello.c

$ patch -p1 < ../greeting.patch
patching file src/hello.c

$ grep -n 'Hello from source' src/hello.c
148:  greeting_msg = _("Hello from source!");
```

`checking file` is the dry run, `patching file` the real one. A patch applied twice would undo itself, as each `+` line is now there. patch notices, and asks whether to reverse it. **`-N`**, `--forward`, answers no without asking, which is what a script wants, and **`-R`** applies a patch in reverse, to take it out:

```console runnable
$ patch -p1 -N --dry-run < ../greeting.patch
checking file src/hello.c
Reversed (or previously applied) patch detected!  Skipping patch.
1 out of 1 hunk ignored

$ patch -p1 -R --dry-run < ../greeting.patch
checking file src/hello.c
```

With `-N`, patch says the patch looks applied already, and skips its one hunk. The `-R` check passes, so the patch could come out cleanly; it stays in.

## Configure it

**`./configure`** finds out what this machine has, and writes the files the build needs. Its options say where the program will live:

```console runnable
$ ./configure --help | sed -n '/^Installation directories:/,/^For better control/p'
Installation directories:
  --prefix=PREFIX         install architecture-independent files in PREFIX
                          [/usr/local]
  --exec-prefix=EPREFIX   install architecture-dependent files in EPREFIX
                          [PREFIX]

By default, 'make install' will install all the files in
'/usr/local/bin', '/usr/local/lib' etc.  You can specify
an installation prefix other than '/usr/local' using '--prefix',
for instance '--prefix=$HOME'.

For better control, use the options below.
```

**`--prefix`**, `/usr/local` unless you say otherwise, is the top of every folder the program installs into, and **`--exec-prefix`**, the prefix again unless you say otherwise, the top of those for files that depend on the processor, programs and libraries: `PREFIX/bin` for programs, `PREFIX/share/man` for manuals. The **Filesystem Hierarchy Standard** leaves `/usr/local` to the administrator, and no package writes there. Run it, and keep what it prints:

```console runnable
$ ./configure > ../configure.log 2>&1; echo $?
0

$ wc -l ../configure.log
276 ../configure.log

$ head -n 6 ../configure.log
checking for a BSD-compatible install... /usr/bin/install -c
checking whether sleep supports fractional seconds... yes
checking filesystem timestamp resolution... 0.01
checking whether build environment is sane... yes
checking for a race-free mkdir -p... /usr/bin/mkdir -p
checking for gawk... gawk

$ tail -n 8 ../configure.log
configure: creating ./config.status
config.status: creating Makefile
config.status: creating po/Makefile.in
config.status: creating config.h
config.status: executing depfiles commands
config.status: executing po-directories commands
config.status: creating po/POTFILES
config.status: creating po/Makefile
```

276 lines. Each **`checking`** line is a test: configure compiles and runs small programs to see what the compiler and the C library can do, and finds the programs the build uses, the first of them `install`, which `make install` will run. Then **`config.status`** writes what it found: the **`Makefile`** from `Makefile.in`, and **`config.h`**, the C definitions the code reads. **`config.log`** records every test, with the commands it ran and their errors. The `Makefile` holds the answers as variables:

```console runnable
$ grep -E '^(prefix|bindir|CC|CFLAGS) =' Makefile
CC = gcc
CFLAGS = -g -O2
bindir = ${exec_prefix}/bin
prefix = /usr/local

$ uname -m
aarch64
```

`bindir`, where `make install` puts the program, is `${exec_prefix}/bin`, and `exec_prefix` is the prefix again. `CC` is the compiler, and `CFLAGS` its options: `-g` keeps debugging information, and `-O2` optimises. Variables given to configure, `./configure CFLAGS=-O3`, take their place. **`uname -m`** names the machine's processor, which configure finds for itself; `uname -r` names the running kernel, whose headers a kernel module is built against.

## Build it

**`make`** reads the `Makefile`, and runs each step whose result is missing or older than its sources. **`-j N`** runs N steps at once, and **`nproc`** says how many processors there are:

```console runnable
$ nproc
4

$ make -j"$(nproc)" > ../make.log 2>&1; echo $?
0

$ wc -l ../make.log
1562 ../make.log

$ grep -- '-o hello ' ../make.log
gcc  -g -O2 -Wl,--as-needed  -o hello src/hello.o lib/libhello.a

$ ls -l hello
-rwxrwxr-x 1 learner learner 240096 Oct 29 14:03 hello

$ ./hello
Hello from source!

$ ./hello -t
hello, world

$ ./hello --version | head -n 1
hello (GNU Hello) 2.12.3
```

Most of the 1,562 lines of `make.log` are commands make ran: gcc compiling each `.c` file to an object file, `.o`, then one linking them, `-o hello`, into the program. `lib/libhello.a` is a library of helper code the release carries, which make built first, and `-Wl,--as-needed` asks the linker to record only the shared libraries the program uses. `./hello` runs the program in this folder: the patch's greeting. **`-t`** prints the traditional greeting, which the patch left as it was. Run `make` again and it does almost nothing, since everything is newer than its sources; **`make clean`** deletes what the build made, and **`make distclean`** what configure made too.

## Install it

**`make install`** copies the program and its files under the prefix. `/usr/local` belongs to root, so this step needs `sudo`, and only this one:

```console runnable
$ sudo make install > ../install.log 2>&1; echo $?
0

$ grep "'/usr/local/" ../install.log
 /usr/bin/mkdir -p '/usr/local/bin'
  /usr/bin/install -c hello '/usr/local/bin'
 /usr/bin/mkdir -p '/usr/local/share/info'
 /usr/bin/install -c -m 644 ./doc/hello.info '/usr/local/share/info'
 install-info --info-dir='/usr/local/share/info' '/usr/local/share/info/hello.info'
 /usr/bin/mkdir -p '/usr/local/share/man/man1'
 /usr/bin/install -c -m 644 hello.1 '/usr/local/share/man/man1'
```

make prints each command before it runs it, and these are the ones with a path in quotes: the program's own. **`install`** copies a file and sets its mode in one step, `-m 644` for data and 755, its default, for programs, and it is what Makefiles use; `-c` is there for old systems' install, and GNU's ignores it. `mkdir -p` makes each folder first, and **`install-info`** adds the info manual to the index of info manuals, `info/dir`. Above them, the log has a line per translation, `installing de.gmo as /usr/local/share/locale/de/LC_MESSAGES/hello.mo`, one per language. **`find -newer FILE`** matches what changed after that file did, and `greeting.patch` was written before the build, so this is what the install wrote:

```console runnable
$ find /usr/local -type f -newer ../greeting.patch | grep -c '/locale/'
46

$ find /usr/local -type f -newer ../greeting.patch | grep -v '/locale/'
/usr/local/share/man/man1/hello.1
/usr/local/share/info/dir
/usr/local/share/info/hello.info
/usr/local/bin/hello

$ ls -l /usr/local/bin/hello
-rwxr-xr-x 1 root root 240096 Oct 29 14:03 /usr/local/bin/hello

$ hello
Hello from source!

$ echo "$PATH"
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin

$ dpkg -S /usr/local/bin/hello
dpkg-query: no path found matching pattern /usr/local/bin/hello
```

46 translations, and four files more. install gave the program the mode 755 and root as its owner; the one in the build tree is yours, 775 from your umask. `/usr/local/bin` comes before `/usr/bin` in the `PATH`, so a program you built wins over a packaged one of the same name. dpkg has no record of any of it: apt will not update it, `dpkg -S` cannot name it, and nothing removes it but you.

## Stage it with DESTDIR

**`DESTDIR`** puts a folder in front of every path `make install` writes, and leaves the prefix as it was. Run as you, into a folder of your own, it needs no root, and shows what an install would do:

```console runnable
$ make DESTDIR="$PWD/../stage" install > /dev/null 2>&1; echo $?
0

$ find ../stage -type f | grep -v '/locale/'
../stage/usr/local/share/info/hello.info
../stage/usr/local/share/info/dir
../stage/usr/local/share/man/man1/hello.1
../stage/usr/local/bin/hello
```

The same four files and the translations, under `../stage/usr/local`. The program still expects to live in `/usr/local`, where it looks for its translations. This is how packages are built: `dpkg-buildpackage` and `rpmbuild` install into a staging folder, and pack what lands there.

## Remove it

**`make uninstall`** deletes what `make install` copied, from the same configured tree:

```console runnable
$ sudo make uninstall > ../uninstall.log 2>&1; echo $?
0

$ hello
bash: /usr/local/bin/hello: No such file or directory

$ hash -r

$ hello
bash: hello: command not found

$ find /usr/local -newer ../greeting.patch | grep -v '/locale/'
/usr/local/share
/usr/local/share/man
/usr/local/share/man/man1
/usr/local/share/info
/usr/local/share/info/dir
/usr/local/share/locale
/usr/local/bin
```

Bash remembers where it found each command, and **`hash -r`** makes it forget: until then it ran the path it knew, which was gone. The files are gone. What find still lists changed after the patch was written, and stays: `/usr/local/bin`, `share` and `share/man`, which were there before and gained and lost entries, and what `make install` made and `make uninstall` leaves, the folders `man1`, `info` and `locale`, with a folder per language under it, and the info index. `make uninstall` works only from a tree configured the same way, so keep the build tree as long as the program is installed. A program in a prefix of its own is easier to remove:

```console runnable
$ make distclean > /dev/null

$ ./configure --prefix=/opt/hello > /dev/null; echo $?
0

$ make -j"$(nproc)" > /dev/null 2>&1; echo $?
0

$ sudo make install > /dev/null 2>&1; echo $?
0

$ find /opt/hello -type f | grep -v '/locale/'
/opt/hello/bin/hello
/opt/hello/share/man/man1/hello.1
/opt/hello/share/info/dir
/opt/hello/share/info/hello.info

$ /opt/hello/bin/hello
Hello from source!
```

`/opt/hello` is not in the `PATH`, so you call it by its path, or add `/opt/hello/bin` to the `PATH`; `sudo rm -r /opt/hello` removes all of it. **`--prefix="$HOME/.local"`** installs for you alone, with no root, into the `~/.local/bin` that Ubuntu's `.profile` adds to the `PATH`.

## When configure fails

configure stops at the first thing the build cannot do without. Here, a compiler that does not exist:

```console runnable
$ CC=no-such-cc ./configure > /dev/null; echo $?
configure: error: in '/home/learner/lab/software-and-packages/building-from-source/hello-2.12.3':
configure: error: C compiler cannot create executables
See 'config.log' for more details
77

$ grep -n -m 2 'no-such-cc' config.log
95:configure:5412: result: no-such-cc
97:configure:5780: no-such-cc --version >&5

$ exit
logout
```

Status 77, which configure keeps for a compiler that does not work. The error says what failed, and **`config.log`** why: line 95 is configure's answer to `checking for gcc`, the compiler you named, and line 97 the first command it ran with it, `no-such-cc --version`; the lines after it in the log say `command not found`. On a real machine the usual failure is a library that is missing, `configure: error: ... not found`: the library is installed, but not its headers, which on Debian and Ubuntu come in its **`-dev`** package, `libssl-dev` for `libssl3`. For a program Ubuntu packages, `sudo apt build-dep NAME` installs everything its package is built with, from the `deb-src` sources.

```mistakes
- **`gpg --verify` with only the tarball, or only the signature.** Give the signature first and the file second. With the `.sig` alone gpg looks for the file without `.sig`, and with the tarball alone it reads it as a signature.
- **Taking `Good signature` as enough.** The key may be anyone's. Compare the fingerprint with one the project publishes, from somewhere other than the download.
- **Building as root.** Only `make install` needs `sudo`. A build run as root can write anywhere, and leaves root's files in your tree.
- **Applying a patch with the wrong `-p`.** `-p0` keeps `hello-2.12.3/src/hello.c`, which is not there from inside the tree, and patch asks which file you meant. Check with `--dry-run`.
- **Deleting the build tree after `make install`.** `make uninstall` needs it, configured the same way. Keep it, or install into a prefix of its own.
- **`hello: No such file or directory` after an uninstall or a move.** Bash ran the path it remembered. `hash -r`, or open a new shell.
- **`./configure --prefix=~/apps`.** The shell does not expand `~` after `=`, and configure refuses a prefix that is not absolute. Write `--prefix="$HOME/apps"`.
- **Forgetting a program you built.** apt does not update it, and its security fixes are yours to apply. Note where it came from, or package it.
```

```quiz
id: bs-warning
question: "`gpg --verify` prints `Good signature from \"Collin Funk <collin.funk1@gmail.com>\" [unknown]`, then `WARNING: This key is not certified with a trusted signature!`. What do you know?"
options:
  - text: "The tarball is the file that key signed. Whether the key is Collin Funk's, you know only once its fingerprint matches one the project publishes"
    correct: true
  - "The signature failed, since the key is not trusted"
  - "Collin Funk signed it, and the warning is about the tarball's age"
  - "gpg checked only the tarball's size"
explain: "`Good signature` is about the file and the key: not a byte changed since that key signed it. The warning is about the key: nothing you trust vouches for whose it is. The fingerprint, compared with one published elsewhere, settles that."
```

```quiz
id: bs-checksum
question: "A project's download page lists a SHA-256 for its tarball, served from the same site. What does a matching `sha256sum` prove?"
options:
  - text: "That the download is complete and unchanged since the page was written; not who wrote either"
    correct: true
  - "That the project's maintainers released it"
  - "That the tarball has no known security holes"
  - "Nothing at all, since SHA-256 is broken"
explain: "Whoever can change the tarball on that site can change the page too. A checksum catches a broken download; a signature, checked with a key you got elsewhere, also says who made it."
```

```quiz
id: bs-strip
question: "A patch's header says `--- hello-2.12.3/src/hello.c` and `+++ hello-new/src/hello.c`. From inside `hello-2.12.3`, which command applies it?"
options:
  - text: "`patch -p1 < ../greeting.patch`"
    correct: true
  - "`patch -p0 < ../greeting.patch`"
  - "`patch -p2 < ../greeting.patch`"
  - "`patch src/hello.c`"
explain: "`-p1` strips one folder from each name, which leaves `src/hello.c`, the path from inside the tree. `-p0` keeps the whole name, and `-p2` strips `src/` too."
```

```quiz
id: bs-prefix
question: "You ran `./configure` with no options, then `make` and `sudo make install`. Where is the program?"
options:
  - text: "`/usr/local/bin`, from configure's default prefix, `/usr/local`"
    correct: true
  - "`/usr/bin`, beside the packaged programs"
  - "In the build tree, since `make install` only checks the build"
  - "`/opt/PROGRAM/bin`"
explain: "Every path `make install` writes is under the prefix. `/usr/local` is the default, left by the Filesystem Hierarchy Standard to the administrator, so packages never write there."
```

```quiz
id: bs-destdir
question: "What does `make DESTDIR=/tmp/stage install` do in a tree configured with the default prefix?"
options:
  - text: "Installs into `/tmp/stage/usr/local/...`, and the program still expects to live in `/usr/local`"
    correct: true
  - "Installs into `/tmp/stage/bin`, as if the prefix were `/tmp/stage`"
  - "Installs into `/usr/local`, and writes a list of the files into `/tmp/stage`"
  - "Refuses, since the prefix was set by configure"
explain: "`DESTDIR` goes in front of every path, and changes nothing the program was built with. Packagers install into a staging folder that way, and pack it. A prefix is chosen when you run configure."
```

```quiz
id: bs-dpkg
question: "You installed `hello` from source into `/usr/local/bin`, and later run `sudo apt install hello`. What runs when you type `hello`?"
options:
  - text: "Yours, `/usr/local/bin/hello`: `/usr/local/bin` comes before `/usr/bin` in the `PATH`"
    correct: true
  - "The package's: apt replaces programs it does not know"
  - "The package's, since apt refuses to install over a file in `/usr/local`"
  - "Neither: two programs with one name make the shell refuse"
explain: "apt installs to `/usr/bin` and knows nothing of `/usr/local`. Both are there, and the shell takes the first in the `PATH`. `type -a hello` lists both."
```

```task
id: bs-mirror
title: The good copy
goal: |
  Three mirrors served GNU Hello 2.12.3, each with the signature that came with it: `mirror-a`, `mirror-b` and `mirror-c` in `~/lab/software-and-packages/building-from-source/mirrors`. Only one tarball is the one its maintainer signed, `2371185508D1317BD578E5CC8CE6491AE30D7D75`. Write the name of its folder, alone on a line, into `~/lab/software-and-packages/building-from-source/mirrors/good.txt`.
setup: |
  D=/home/learner/lab/software-and-packages/building-from-source/mirrors
  rm -rf "$D"; mkdir -p "$D/mirror-a" "$D/mirror-b" "$D/mirror-c"
  for m in a b c; do cp /srv/downloads/hello-2.12.3.tar.gz /srv/downloads/hello-2.12.3.tar.gz.sig "$D/mirror-$m/"; done
  printf x >> "$D/mirror-a/hello-2.12.3.tar.gz"
  gzip -dc /srv/downloads/hello-2.12.3.tar.gz | gzip -1n > "$D/mirror-c/hello-2.12.3.tar.gz"
hints:
  - '`gpg --verify FILE.sig FILE` checks a tarball against its signature, once the key is in your keyring.'
  - '`/srv/downloads/hello-signer.asc` holds the key; `gpg --import` adds it.'
  - 'A tarball whose files are all the same can still fail: the signature is over the compressed file, byte for byte.'
checks:
  - name: good.txt names the good copy
    run: |
      cat /home/learner/lab/software-and-packages/building-from-source/mirrors/good.txt 2>/dev/null
    expect: mirror-b
solution: |
  cd ~/lab/software-and-packages/building-from-source/mirrors
  gpg --import /srv/downloads/hello-signer.asc
  for m in mirror-a mirror-b mirror-c; do gpg --verify $m/hello-2.12.3.tar.gz.sig $m/hello-2.12.3.tar.gz 2>&1 | grep -q '^gpg: Good signature' && echo $m; done > good.txt
  cat good.txt
```

```task
id: bs-build
title: A patched build of your own
goal: |
  In `~/lab/software-and-packages/building-from-source/build`, build GNU Hello 2.12.3 from `/srv/downloads/hello-2.12.3.tar.gz`, with the patch `lab-greeting.patch` there applied, and install it under the prefix `/home/learner/lab/software-and-packages/building-from-source/build/hello`, so that its `bin/hello` greets with the patch's greeting and its manual page is in `share/man/man1`. Build it in the node, as you: no root is needed.
setup: |
  D=/home/learner/lab/software-and-packages/building-from-source/build
  rm -rf "$D"; mkdir -p "$D"
  printf '%s\n' '--- hello-2.12.3/src/hello.c' '+++ hello-lab/src/hello.c' '@@ -145,7 +145,7 @@' ' #endif' ' ' '   /* Having initialized gettext, get the default message. */' '-  greeting_msg = _("Hello, world!");' '+  greeting_msg = _("Hello from the lab!");' ' ' '   /* Even exiting has subtleties.  On exit, if any writes failed, change' '      the exit status.  The /dev/full device on GNU/Linux can be used for' > "$D/lab-greeting.patch"
hints:
  - 'Unpack the release in `build` with `tar -xf`, and apply the patch from inside its folder with `patch -p1 < ../lab-greeting.patch`.'
  - '`./configure --prefix=/home/learner/lab/software-and-packages/building-from-source/build/hello` sets where `make install` writes. It takes only an absolute path.'
  - 'Then `make` and `make install`, with no `sudo`: the prefix is yours.'
checks:
  - name: bin/hello greets with the patch's greeting
    run: |
      /home/learner/lab/software-and-packages/building-from-source/build/hello/bin/hello 2>&1
    expect: Hello from the lab!
  - name: it is GNU Hello 2.12.3
    run: |
      /home/learner/lab/software-and-packages/building-from-source/build/hello/bin/hello --version 2>&1 | head -n 1
    expect: hello (GNU Hello) 2.12.3
  - name: its manual page is under the prefix
    run: |
      cd /home/learner/lab/software-and-packages/building-from-source/build
      ls hello/share/man/man1 2>&1
    expect: hello.1
solution: |
  cd ~/lab/software-and-packages/building-from-source/build
  tar -xf /srv/downloads/hello-2.12.3.tar.gz
  cd hello-2.12.3
  patch -p1 < ../lab-greeting.patch
  ./configure --prefix=/home/learner/lab/software-and-packages/building-from-source/build/hello > /dev/null
  make -j"$(nproc)" > /dev/null 2>&1
  make install > /dev/null 2>&1
  ../hello/bin/hello
```

```task
id: bs-uninstall
title: Take it out again
goal: |
  In the lab machine, GNU Hello was installed under `/usr/local` from the build tree `~/lab/software-and-packages/building-from-source/uninstall/hello-2.12.3`. Remove every file it installed there, its translations too, keep the build tree, and leave the rest of `/usr/local` as it is.
setup: |
  lab stop
  D=/home/learner/lab/software-and-packages/building-from-source/uninstall
  lab run "rm -rf $D" > /dev/null 2>&1
  mkdir -p "$D" && cd "$D" && tar -xf /srv/downloads/hello-2.12.3.tar.gz && cd hello-2.12.3 && ./configure > /dev/null 2>&1 && make -j"$(nproc)" > /dev/null 2>&1
  # config.log has the time configure ran, and two setups must leave the same files
  rm -f "$D/hello-2.12.3/config.log"
  lab run "cd $D/hello-2.12.3 && make install" > /dev/null 2>&1
hints:
  - 'The `Makefile` in the build tree knows every file `make install` copied.'
  - '`/usr/local` in the lab machine belongs to root: run the command there with `lab run`, or with `sudo` after `lab`.'
  - 'The lab bind-mounts `~/lab`, so `lab run "cd $PWD && make uninstall"` works from the build tree.'
checks:
  - name: no file of hello's is left under /usr/local
    run: |
      n=$(lab run 'find /usr/local -type f -name "hello*"' | wc -l)
      echo "$n files named hello under /usr/local"
    expect: 0 files named hello under /usr/local
  - name: the rest of /usr/local is still there
    run: |
      lab run 'ls -d /usr/local/bin /usr/local/lib /usr/local/share/man /usr/local/src' 2>&1
    expect: |
      /usr/local/bin
      /usr/local/lib
      /usr/local/share/man
      /usr/local/src
  - name: the build tree is kept
    run: |
      cd /home/learner/lab/software-and-packages/building-from-source/uninstall
      ls hello-2.12.3/Makefile hello-2.12.3/hello 2>&1
    expect: |
      hello-2.12.3/Makefile
      hello-2.12.3/hello
solution: |
  cd ~/lab/software-and-packages/building-from-source/uninstall/hello-2.12.3
  lab run 'find /usr/local -type f -name "hello*"' | wc -l
  lab run "cd $PWD && make uninstall" > /dev/null
  lab run 'find /usr/local -type f -name "hello*"' | wc -l
```
