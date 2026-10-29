---
id: dpkg
title: dpkg
summary: "Work with dpkg, the tool under apt. Download a package and read it with dpkg-deb, install it with dpkg -i, see what dpkg leaves to you when a dependency is missing and repair it, compare version numbers, build a small package with a conffile and a maintainer script, finish its install when the script fails, and change a package's answers with debconf and dpkg-reconfigure."
minutes: 50
objectives:
  - Download a `.deb` with `apt download`, and read its control data, files and scripts with `dpkg-deb` without installing it
  - Install and remove packages with `dpkg -i`, `-r` and `-P`, and repair a missing dependency with `apt --fix-broken install`
  - Say what the states `iU` and `iF` mean, and finish a failed configuration with `dpkg --configure -a` once its cause is fixed
  - Compare version numbers with `dpkg --compare-versions`, and say what dpkg does with a conffile that was changed on the machine
  - Read and change a package's debconf answers with `debconf-show`, `debconf-set-selections` and `dpkg-reconfigure`
sources:
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "dpkg-deb(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg-deb.1.en.html
  - title: "deb-control(5)"
    url: https://manpages.debian.org/unstable/dpkg-dev/deb-control.5.en.html
  - title: "deb-conffiles(5)"
    url: https://manpages.debian.org/unstable/dpkg-dev/deb-conffiles.5.en.html
  - title: "deb-version(7)"
    url: https://manpages.debian.org/unstable/dpkg-dev/deb-version.7.en.html
  - title: "dpkg-reconfigure(8)"
    url: https://manpages.debian.org/unstable/debconf/dpkg-reconfigure.8.en.html
  - title: "debconf-set-selections(1)"
    url: https://manpages.debian.org/unstable/debconf/debconf-set-selections.1.en.html
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian Policy: package maintainer scripts and installation procedure"
    url: https://www.debian.org/doc/debian-policy/ch-maintainerscripts.html
    kind: docs
    note: "When dpkg runs each of a package's scripts, with which arguments, and what it does when one fails."
  - title: "Debian wiki: maintainer scripts"
    url: https://wiki.debian.org/MaintainerScripts
    kind: docs
    note: "Flowcharts of the scripts dpkg runs on install, upgrade, remove and purge, and in which order."
---

## dpkg under apt

*apt* installed and removed packages, and each time its output had lines from another program: `Unpacking`, `Setting up`, `Removing`. That program is **dpkg**. apt chooses the packages and fetches them; dpkg puts one package file's files on the disk, runs its scripts and keeps the records *Querying packages* read. dpkg knows nothing of repositories or of fetching what a package needs.

You run dpkg yourself for a package file that is in no repository, to look inside a package, and to finish an install that stopped half way. This lesson does all three, in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/dpkg; cd ~/lab/software-and-packages/dpkg

$ sudo apt-get update -qq
```

## A package file

**`apt download`** fetches packages into the current directory and installs nothing, so it needs no `sudo`:

```console runnable
$ apt download hello sl
Get:1 file:/srv/ubuntu resolute/main arm64 hello arm64 2.10-5build1 [25.6 kB]
Get:2 file:/srv/ubuntu resolute/universe arm64 sl arm64 5.02-1build1 [12.8 kB]
```

```console runnable
$ ls -l
total 44
-rw-r--r-- 1 learner learner 25642 Oct 29 12:42 hello_2.10-5build1_arm64.deb
-rw-r--r-- 1 learner learner 12770 Oct 29 12:42 sl_5.02-1build1_arm64.deb
```

A package file's name is **`NAME_VERSION_ARCHITECTURE.deb`**. The commands below write `hello_*.deb`, which the shell expands to the one file, on any architecture.

## Read a package with dpkg-deb

**`dpkg-deb`** reads and builds package files. **`-I`**, for info, prints the control data:

```console runnable
$ dpkg-deb -I hello_*.deb
 new Debian package, version 2.0.
 size 25642 bytes: control archive=857 bytes.
     842 bytes,    21 lines      control
     375 bytes,     6 lines      md5sums
 Package: hello
 Version: 2.10-5build1
 Architecture: arm64
 Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
 Original-Maintainer: Santiago Vila <sanvila@debian.org>
 Installed-Size: 144
 Depends: libc6 (>= 2.38)
 Conflicts: hello-traditional
 Breaks: hello-debhelper (<< 2.9)
 Replaces: hello-debhelper (<< 2.9), hello-traditional
 Section: devel
 Priority: optional
 Homepage: https://www.gnu.org/software/hello/
 Description: example package based on GNU hello
  The GNU hello program produces a familiar, friendly greeting.  It
  allows non-programmers to use a classic computer science tool which
  would otherwise be unavailable to them.
  .
  Seriously, though: this is an example of how to do a Debian package.
  It is the Debian version of the GNU Project's `hello world' program
  (which is itself an example for the GNU Project).
```

The first lines describe the file: format `2.0` is the `debian-binary` member *Packages and repositories* read, then the size of the whole file and of `control.tar`, and each file in `control.tar` with its size and lines. Below is the `control` file. **`-f`** prints the fields you name, or all of them:

```console runnable
$ dpkg-deb -f hello_*.deb Version Depends
Version: 2.10-5build1
Depends: libc6 (>= 2.38)
```

**`-c`**, for contents, lists the files in `data.tar`, as `tar -tv` does:

```console runnable
$ dpkg-deb -c hello_*.deb
drwxr-xr-x root/root         0 2026-02-02 20:44 ./
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/bin/
-rwxr-xr-x root/root     67872 2026-02-02 20:44 ./usr/bin/hello
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/doc/
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/doc/hello/
-rw-r--r-- root/root      1868 2014-11-16 11:51 ./usr/share/doc/hello/NEWS.gz
-rw-r--r-- root/root       957 2026-02-02 20:44 ./usr/share/doc/hello/changelog.Debian.gz
-rw-r--r-- root/root      2264 2025-04-16 08:00 ./usr/share/doc/hello/copyright
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/info/
-rw-r--r-- root/root     11668 2026-02-02 20:44 ./usr/share/info/hello.info.gz
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/man/
drwxr-xr-x root/root         0 2026-02-02 20:44 ./usr/share/man/man1/
-rw-r--r-- root/root       790 2026-02-02 20:44 ./usr/share/man/man1/hello.1.gz
```

**`-x`**, for extract, puts them in a directory of your choice. It runs no scripts and records nothing, so dpkg does not know the files are there, and it needs no `sudo`:

```console runnable
$ dpkg-deb -x hello_*.deb files

$ find files -type f
files/usr/share/info/hello.info.gz
files/usr/share/doc/hello/copyright
files/usr/share/doc/hello/changelog.Debian.gz
files/usr/share/doc/hello/NEWS.gz
files/usr/share/man/man1/hello.1.gz
files/usr/bin/hello

$ files/usr/bin/hello
Hello, world!
```

**`-e`** extracts `control.tar` the same way:

```console runnable
$ dpkg-deb -e hello_*.deb control

$ ls control
control  md5sums
```

## Install with dpkg -i

**`dpkg -i`**, for install, installs package files you name:

```console runnable
$ sudo dpkg -i hello_*.deb
Selecting previously unselected package hello.
(Reading database ... 30827 files and directories currently installed.)
Preparing to unpack hello_2.10-5build1_arm64.deb ...
Unpacking hello (2.10-5build1) ...
Setting up hello (2.10-5build1) ...
Processing triggers for install-info (7.2-5ubuntu2) ...
Processing triggers for man-db (2.13.1-1build1) ...
```

Each line is a step dpkg takes for every package:

- **`Selecting previously unselected package hello.`** dpkg records that hello is wanted.
- **`Reading database`** loads the list of every file installed packages own, so that dpkg can refuse a file another package owns.
- **`Preparing to unpack`** runs the package's `preinst` script, if it has one.
- **`Unpacking`** puts the files on the disk. The package is now in state **unpacked**.
- **`Setting up`** runs `postinst` with the argument `configure`. The package is now **installed**.
- **`Processing triggers`** runs the work other packages asked for when files appear in their directories: here man-db and install-info index the new manual and info pages.

```console runnable
$ hello
Hello, world!
```

## Dependencies are your job

sl needs `libncurses6`, which is not installed. apt would fetch it first; dpkg only checks:

```console runnable
$ sudo dpkg -i sl_*.deb
Selecting previously unselected package sl.
(Reading database ... 30834 files and directories currently installed.)
Preparing to unpack sl_5.02-1build1_arm64.deb ...
Unpacking sl (5.02-1build1) ...
dpkg: dependency problems prevent configuration of sl:
 sl depends on libncurses6 (>= 6); however:
  Package libncurses6 is not installed.

dpkg: error processing package sl (--install):
 dependency problems - leaving unconfigured
Processing triggers for man-db (2.13.1-1build1) ...
Errors were encountered while processing:
 sl

$ echo $?
1
```

dpkg unpacked sl and refused to configure it. A package that is unpacked but not set up may not work: its `postinst` did not run, and what it needs is missing. `dpkg -l` shows the state in its second letter, **`U`** for unpacked:

```console runnable
$ dpkg -l sl
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version      Architecture Description
+++-==============-============-============-=======================================
iU  sl             5.02-1build1 arm64        Correct you if you type `sl' by mistake
```

**`dpkg --audit`**, or `-C`, lists every package that is not fully installed, and what to do about it. It takes dpkg's lock first, as every command that could change the records does, so it needs `sudo`:

```console runnable
$ sudo dpkg --audit
The following packages have been unpacked but not yet configured.
They must be configured using dpkg --configure or the configure
menu option in dselect for them to work:
 sl                   Correct you if you type `sl' by mistake
```

apt will not install anything else until that is repaired:

```console runnable
$ sudo apt install cowsay
You might want to run 'apt --fix-broken install' to correct these.
Unsatisfied dependencies:
 sl : Depends: libncurses6 (>= 6) but it is not going to be installed
Error: Unmet dependencies. Try 'apt --fix-broken install' with no packages (or specify a solution).

$ echo $?
100
```

**`apt --fix-broken install`**, with no package names, works out what would make every package's dependencies true, and does it. `-y` answers its question, and the `debconf` lines are the ones *apt* explained:

```console runnable
$ sudo apt --fix-broken install -y
Correcting dependencies... Done
Installing dependencies:
  libncurses6

Summary:
  Upgrading: 0, Installing: 1, Removing: 0, Not Upgrading: 0
  1 not fully installed or removed.
  Download size: 0 B / 110 kB
  Space needed: 513 kB / 1027 MB available

Get:1 file:/srv/ubuntu resolute/main arm64 libncurses6 arm64 6.6+20251231-1 [110 kB]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline
Selecting previously unselected package libncurses6:arm64.
(Reading database ... 30857 files and directories currently installed.)
Preparing to unpack .../libncurses6_6.6+20251231-1_arm64.deb ...
Unpacking libncurses6:arm64 (6.6+20251231-1) ...
Setting up libncurses6:arm64 (6.6+20251231-1) ...
Setting up sl (5.02-1build1) ...
Processing triggers for libc-bin (2.43-2ubuntu2.4) ...
```

```console runnable
$ dpkg -l sl libncurses6 | tail -n 2
ii  libncurses6:arm64 6.6+20251231-1 arm64        shared libraries for terminal handling
ii  sl                5.02-1build1   arm64        Correct you if you type `sl' by mistake

$ apt-mark showauto libncurses6 sl
libncurses6
```

apt installed libncurses6 as a dependency, so it carries the automatic mark; sl, which dpkg installed, does not. **`sudo apt install ./FILE.deb`** does both steps at once: it reads the file's dependencies and fetches them from the repositories first. The `./`, or any path with a `/`, tells apt that it is a file and not a package name.

## Version numbers

`1.28.3-2ubuntu1.11` and `5.02-1build1` are Debian version numbers, in three parts, from deb-version(7):

- **an epoch**, a number and a colon, missing in most versions and read as `0`. A package whose upstream numbering went backwards adds one, and it wins over everything after it.
- **the upstream version**, the one the program's authors released: `1.28.3`.
- **a revision**, after the last `-`: the packaging's own version. `2ubuntu1.11` is Debian's second packaging, changed by Ubuntu, and Ubuntu's eleventh update of that.

**`dpkg --compare-versions A OP B`** compares two by these rules, with `lt`, `le`, `eq`, `ge` and `gt`, and answers in its exit status:

```console runnable
$ dpkg --compare-versions 1.28.3-2ubuntu1 lt 1.28.3-2ubuntu1.11 && echo older
older

$ dpkg --compare-versions 1.0~rc1 lt 1.0 && echo older
older

$ dpkg --compare-versions 1:0.9 gt 2.0 && echo newer
newer
```

A **`~`** sorts before anything, even the end of the version, so `1.0~rc1`, a release candidate, comes before `1.0`. This is the comparison apt makes when it picks the newest version.

## A package of your own

A package is a directory with the files to install and a **`DEBIAN`** directory with the control files, made into a `.deb`. This one installs a program `greet` and its configuration in `/etc`, and needs hello:

```console runnable
$ mkdir -p greet/DEBIAN greet/usr/bin greet/etc

$ printf '%s\n' 'Package: greet' 'Version: 1.0' 'Architecture: all' 'Maintainer: Learner <learner@example.com>' 'Depends: hello' 'Description: greets whoever /etc/greet.conf names' > greet/DEBIAN/control

$ printf '%s\n' '#!/bin/sh' 'set -e' '. /etc/greet.conf' 'hello -g "Hello, $name"' > greet/usr/bin/greet

$ echo 'name=world' > greet/etc/greet.conf
```

- **`control`** has the fields deb-control(5) requires: the name, the version, the architecture, the maintainer and a description. `all` is for packages that run on every architecture, as a shell script does.
- **`greet`** reads `/etc/greet.conf` with the shell's `.`, and has hello print the greeting.

A file in `/etc` is configuration, which the person who runs the machine may change. A package lists such files in **`DEBIAN/conffiles`**, and dpkg then treats them with care: it keeps them when the package is removed, and does not overwrite a changed one on an upgrade. The package's **`postinst`** runs `greet` once, so that a broken configuration fails the install:

```console runnable
$ echo /etc/greet.conf > greet/DEBIAN/conffiles

$ printf '%s\n' '#!/bin/sh' 'set -e' 'if [ "$1" = configure ]; then' '  greet > /dev/null' 'fi' > greet/DEBIAN/postinst

$ chmod 755 greet/usr/bin/greet greet/DEBIAN/postinst

$ find greet -type f | sort
greet/DEBIAN/conffiles
greet/DEBIAN/control
greet/DEBIAN/postinst
greet/etc/greet.conf
greet/usr/bin/greet
```

dpkg runs `postinst` with the step as its first argument: `configure` after an install or an upgrade, and others after a failure. **`set -e`** ends a script at the first command that fails, and a script's failure is the package's.

**`dpkg-deb --build`** makes the `.deb`. The files are yours, and a package installs its files with the owner they have in it, so **`--root-owner-group`** records them as root's:

```console runnable
$ dpkg-deb --build --root-owner-group greet
dpkg-deb: building package 'greet' in 'greet.deb'.

$ dpkg-deb -I greet.deb
 new Debian package, version 2.0.
 size 752 bytes: control archive=337 bytes.
      16 bytes,     1 lines      conffiles
     153 bytes,     6 lines      control
      70 bytes,     5 lines   *  postinst             #!/bin/sh
 Package: greet
 Version: 1.0
 Architecture: all
 Maintainer: Learner <learner@example.com>
 Depends: hello
 Description: greets whoever /etc/greet.conf names

$ dpkg-deb -c greet.deb
drwxrwxr-x root/root         0 2026-10-29 12:42 ./
drwxrwxr-x root/root         0 2026-10-29 12:42 ./etc/
-rw-rw-r-- root/root        11 2026-10-29 12:42 ./etc/greet.conf
drwxrwxr-x root/root         0 2026-10-29 12:42 ./usr/
drwxrwxr-x root/root         0 2026-10-29 12:42 ./usr/bin/
-rwxr-xr-x root/root        59 2026-10-29 12:42 ./usr/bin/greet
```

The `*` in the `-I` list marks a script dpkg will run, and its first line follows it.

## Install a file with apt

```console runnable
$ sudo apt install ./greet.deb
Note, selecting 'greet' instead of './greet.deb'
Installing:
  greet

Summary:
  Upgrading: 0, Installing: 1, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 752 B
  Space needed: 0 B / 1026 MB available

Get:1 /home/learner/lab/software-and-packages/dpkg/greet.deb greet all 1.0 [752 B]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline
Selecting previously unselected package greet.
(Reading database ... 30866 files and directories currently installed.)
Preparing to unpack .../dpkg/greet.deb ...
Unpacking greet (1.0) ...
Setting up greet (1.0) ...
Notice: Download is performed unsandboxed as root as file '/home/learner/lab/software-and-packages/dpkg/greet.deb' couldn't be accessed by user '_apt'. - pkgAcquire::Run (13: Permission denied)
```

**`Note, selecting 'greet' instead of './greet.deb'`** is apt reading the package's name from the file. apt reads files as a user of its own, `_apt`, which cannot enter your home directory, so it read this one as root, and its **`Notice`** says so. It is harmless; a file in `/tmp` would not need it.

```console runnable
$ greet
Hello, world
```

dpkg recorded the conffile with the MD5 sum of the file as the package shipped it. Comparing that sum with the file on the disk tells dpkg whether you changed it:

```console runnable
$ dpkg-query -W -f '${Conffiles}\n' greet
 /etc/greet.conf 090f529b600ea595bb25fa7233a8c0b6
```

## When a script fails

The shell reads `name = Ada` as a command `name` with two arguments, so a typo in the configuration breaks greet:

```console runnable
$ echo 'name = Ada' | sudo tee /etc/greet.conf
name = Ada

$ greet; echo $?
/usr/bin/greet: 1: /etc/greet.conf: name: not found
127
```

A new version of the package arrives, with the same `greet.conf`:

```console runnable
$ sed -i 's/^Version: 1.0$/Version: 1.1/' greet/DEBIAN/control

$ dpkg-deb --build --root-owner-group greet greet_1.1_all.deb
dpkg-deb: building package 'greet' in 'greet_1.1_all.deb'.

$ sudo dpkg -i greet_1.1_all.deb
(Reading database ... 30868 files and directories currently installed.)
Preparing to unpack greet_1.1_all.deb ...
Unpacking greet (1.1) over (1.0) ...
Setting up greet (1.1) ...
/usr/bin/greet: 1: /etc/greet.conf: name: not found
dpkg: error processing package greet (--install):
 old greet package postinst maintainer script subprocess failed with exit status 127
Errors were encountered while processing:
 greet
```

The files of 1.1 are on the disk, and its `postinst` failed: dpkg names the script and its exit status, `127`, the status of `name: not found`. The package is **half-configured**, **`F`** in the second letter:

```console runnable
$ dpkg -l greet
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version      Architecture Description
+++-==============-============-============-====================================
iF  greet          1.1          all          greets whoever /etc/greet.conf names

$ sudo dpkg --audit
The following packages are only half configured, probably due to problems
configuring them the first time.  The configuration should be retried using
dpkg --configure <package> or the configure menu option in dselect:
 greet                greets whoever /etc/greet.conf names
```

A failed maintainer script is repaired by fixing what made it fail, then running the configuration again. **`dpkg --configure -a`** configures every package that is unpacked or half-configured:

```console runnable
$ echo 'name=Ada' | sudo tee /etc/greet.conf
name=Ada

$ sudo dpkg --configure -a
Setting up greet (1.1) ...

$ greet
Hello, Ada
```

## Conffiles on an upgrade

dpkg kept your `greet.conf` when 1.1 arrived, because 1.1 shipped the same file as 1.0: there was nothing new to choose. When both you and the package changed it, dpkg cannot know which you want. Version 1.2 ships a new one:

```console runnable
$ echo 'name=everyone' > greet/etc/greet.conf

$ sed -i 's/^Version: 1.1$/Version: 1.2/' greet/DEBIAN/control

$ dpkg-deb --build --root-owner-group greet greet_1.2_all.deb
dpkg-deb: building package 'greet' in 'greet_1.2_all.deb'.
```

At a terminal, dpkg stops and asks, with a prompt that ends in `(Y/I/N/O/D/Z) [default=N] ?`: **`Y`** or **`I`** installs the package's version, **`N`** or **`O`**, the default, keeps yours, **`D`** shows the differences, and **`Z`** starts a shell to look. Options answer in advance: **`--force-confold`** keeps yours, **`--force-confnew`** takes the package's, and **`--force-confdef`** takes the default wherever there is one. Scripts pass `--force-confdef --force-confold`, and apt passes them on with `-o Dpkg::Options::=--force-confold`.

```console runnable
$ sudo dpkg -i --force-confold greet_1.2_all.deb
(Reading database ... 30868 files and directories currently installed.)
Preparing to unpack greet_1.2_all.deb ...
Unpacking greet (1.2) over (1.1) ...
Setting up greet (1.2) ...

Configuration file '/etc/greet.conf'
 ==> Modified (by you or by a script) since installation.
 ==> Package distributor has shipped an updated version.
 ==> Using current old file as you requested.

$ ls /etc/greet.conf*
/etc/greet.conf  /etc/greet.conf.dpkg-dist

$ cat /etc/greet.conf.dpkg-dist
name=everyone
```

dpkg kept yours and left the package's beside it as **`.dpkg-dist`**, to compare and merge by hand. With `--force-confnew` it would have installed the package's and kept yours as **`.dpkg-old`**.

## Remove and purge with dpkg

dpkg checks dependencies when it removes, too:

```console runnable
$ sudo dpkg -r hello
dpkg: dependency problems prevent removal of hello:
 greet depends on hello.

dpkg: error processing package hello (--remove):
 dependency problems - not removing
Errors were encountered while processing:
 hello
```

**`-r`**, for remove, removes a package's files and keeps its conffiles. **`-P`**, for purge, removes those too:

```console runnable
$ sudo dpkg -r greet
(Reading database ... 30866 files and directories currently installed.)
Removing greet (1.2) ...

$ dpkg -l greet
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version      Architecture Description
+++-==============-============-============-====================================
rc  greet          1.2          all          greets whoever /etc/greet.conf names

$ ls /etc/greet.conf*
/etc/greet.conf  /etc/greet.conf.dpkg-dist

$ sudo dpkg -P greet
(Reading database ... 30865 files and directories currently installed.)
Purging configuration files for greet (1.2) ...

$ ls /etc/greet.conf*
ls: cannot access '/etc/greet.conf*': No such file or directory
```

Purging took the `.dpkg-dist` too. A package with no conffiles leaves nothing to purge, so `-r` takes all of it, and dpkg forgets it:

```console runnable
$ sudo dpkg -r hello
(Reading database ... 30864 files and directories currently installed.)
Removing hello (2.10-5build1) ...
Processing triggers for man-db (2.13.1-1build1) ...
Processing triggers for install-info (7.2-5ubuntu2) ...

$ dpkg -l hello
dpkg-query: no packages found matching hello
```

## debconf and dpkg-reconfigure

Some packages ask questions when they are installed, through **debconf**, whose frontends *apt* met. The answers are kept in debconf's database, and the package's scripts read them from there. tzdata asks for the time zone. **`debconf-show`** prints a package's questions and their answers, with `*` on the ones that were asked; `sort` puts them in order:

```console runnable
$ sudo debconf-show tzdata | sort -t/ -k2
  tzdata/Areas: Etc
  tzdata/Zones/Africa:
  tzdata/Zones/America:
  tzdata/Zones/Antarctica:
  tzdata/Zones/Arctic:
  tzdata/Zones/Asia:
  tzdata/Zones/Atlantic:
  tzdata/Zones/Australia:
  tzdata/Zones/Etc: UTC
  tzdata/Zones/Europe:
  tzdata/Zones/Indian:
  tzdata/Zones/Pacific:
```

**`dpkg-reconfigure NAME`** runs a package's questions and its `postinst` again. At a terminal it asks; **`-f noninteractive`** takes the answers as they are. **`debconf-set-selections`** writes answers, one per line: the package, the question, its type and the answer:

```console runnable
$ echo 'tzdata tzdata/Areas select Europe' | sudo debconf-set-selections

$ echo 'tzdata tzdata/Zones/Europe select Paris' | sudo debconf-set-selections

$ sudo dpkg-reconfigure -f noninteractive tzdata

Current default time zone: 'Etc/UTC'
Local time is now:      Thu Oct 29 12:42:55 UTC 2026.
Universal Time is now:  Thu Oct 29 12:42:55 UTC 2026.
```

The time zone did not change. tzdata's questions start from the machine's own configuration, the link `/etc/localtime`, and set the answers from it before using them:

```console runnable
$ ls -l /etc/localtime
lrwxrwxrwx 1 root root 27 Oct 29 09:44 /etc/localtime -> /usr/share/zoneinfo/Etc/UTC
```

So for tzdata you change the link, and `dpkg-reconfigure` brings the answers in line:

```console runnable
$ sudo ln -sf /usr/share/zoneinfo/Europe/Paris /etc/localtime

$ sudo dpkg-reconfigure -f noninteractive tzdata

Current default time zone: 'Europe/Paris'
Local time is now:      Thu Oct 29 13:42:56 CET 2026.
Universal Time is now:  Thu Oct 29 12:42:56 UTC 2026.

$ sudo debconf-show tzdata | grep -E 'Areas|Zones/Europe'
* tzdata/Areas: Europe
* tzdata/Zones/Europe: Paris
```

Many packages do the same, which is why answers written with `debconf-set-selections` work best before a package is installed, the way scripts install machines. `timedatectl set-timezone`, from *systemd*, changes the link and leaves the answers.

```console runnable
$ exit
logout
```

```mistakes
- **`dpkg -i` with a dependency missing.** dpkg does not fetch anything, and leaves the package unpacked. `sudo apt --fix-broken install` repairs it, and `sudo apt install ./FILE.deb` avoids it.
- **`apt install greet.deb`.** Without a `/`, apt takes it for a package name and finds none. Write `./greet.deb`.
- **Leaving a package in state `iU` or `iF`.** It may not work, and apt refuses other work until it is repaired. `sudo dpkg --audit` lists such packages.
- **Running `dpkg --configure -a` again without fixing the cause.** The script fails the same way. Read its error, fix what it names, then configure.
- **Building a package without `--root-owner-group`.** The files are installed with your user and group as their owner.
- **`dpkg -r` to get rid of a package entirely.** It keeps the conffiles, and the package stays in state `rc`. Use `-P`.
- **`debconf-set-selections` to change an installed package.** Many packages set their answers from the files on the machine when they are reconfigured, as tzdata does from `/etc/localtime`. Change the file, then `dpkg-reconfigure`.
```

```quiz
id: dp-iu
question: "`sudo dpkg -i sl_*.deb` prints `dependency problems - leaving unconfigured`. What state is sl in, and how do you finish?"
options:
  - text: "Unpacked: its files are on the disk and it is not configured. `sudo apt --fix-broken install` installs what it needs and configures it"
    correct: true
  - "Not installed: dpkg removed it again. Install the dependency, then run `dpkg -i` again"
  - "Installed: only the warning is left. Nothing more is needed"
  - "Half-configured: its `postinst` failed. Run `dpkg --configure -a`"
explanation: "`dpkg -l` shows `iU`. dpkg checks dependencies and fetches nothing; apt can, and with no package names `--fix-broken install` installs what the unpacked package needs, then has dpkg configure it."
```

```quiz
id: dp-if
question: "`dpkg -l greet` shows `iF`. What happened, and what do you do?"
options:
  - text: "The `postinst` failed while configuring it. Fix what made it fail, then run `sudo dpkg --configure -a`"
    correct: true
  - "A file in the package was damaged. Download the package again"
  - "A dependency is missing. Run `sudo apt --fix-broken install`"
  - "The package is held. Run `apt-mark unhold`"
explanation: "`F` is half-configured: the files are unpacked and configuring them failed. Running the configuration again without fixing its cause fails the same way."
```

```quiz
id: dp-conffile
question: "You changed `/etc/greet.conf`, and the new version of the package ships a different one. What does `dpkg -i --force-confold` do?"
options:
  - text: "Keeps your file, and puts the package's beside it as `greet.conf.dpkg-dist`"
    correct: true
  - "Installs the package's file, and keeps yours as `greet.conf.dpkg-old`"
  - "Merges the two files"
  - "Refuses to install the new version"
explanation: "`--force-confold` keeps the old, which is yours. `--force-confnew` takes the package's and keeps yours as `.dpkg-old`. Without either, dpkg asks at a terminal."
```

```quiz
id: dp-version
question: "Which version does dpkg sort first?"
options:
  - text: "`2.0~beta1`"
    correct: true
  - "`2.0`"
  - "`2.0-1`"
  - "`1:1.0`"
explanation: "A `~` sorts before anything, even the end, so `2.0~beta1` comes before `2.0`. `2.0-1` adds a revision to `2.0`, and the epoch `1:` puts `1:1.0` after every version without one."
```

```quiz
id: dp-remove
question: "`greet` has a conffile and `hello` has none. After `sudo dpkg -r greet hello`, what does `dpkg -l` show?"
options:
  - text: "`rc` for greet, and nothing for hello"
    correct: true
  - "`rc` for both"
  - "Nothing for either"
  - "`ii` for both, until `dpkg -P`"
explanation: "`-r` keeps conffiles, so greet stays in state `rc` until it is purged. hello leaves nothing behind, so dpkg forgets it."
```

```quiz
id: dp-debconf
question: "After `debconf-set-selections` sets tzdata's answers to `Europe/Paris`, `dpkg-reconfigure -f noninteractive tzdata` still says `Etc/UTC`. Why?"
options:
  - text: "tzdata sets its answers from `/etc/localtime` before using them, and that link still points at `Etc/UTC`"
    correct: true
  - "`debconf-set-selections` needs a reboot to take effect"
  - "`-f noninteractive` ignores the answers"
  - "Only `apt` reads debconf's answers"
explanation: "debconf holds the answers, and each package's scripts decide how to use them. tzdata trusts the machine's own configuration first; change the link, then reconfigure."
```

```task
id: dp-repair
title: Two broken packages
goal: |
  In the lab machine, two packages are broken: `dpkg --audit` lists them. Repair both, so that both are installed and configured, `greet` runs, and `dpkg --audit` prints nothing. Remove neither.
setup: |
  d=/home/learner/lab/software-and-packages/dpkg/repair
  rm -rf $d
  mkdir -p $d/greet/DEBIAN $d/greet/usr/bin $d/greet/etc
  printf '%s\n' 'Package: greet' 'Version: 1.0' 'Architecture: all' 'Maintainer: Learner <learner@example.com>' 'Depends: hello' 'Description: greets whoever /etc/greet.conf names' > $d/greet/DEBIAN/control
  printf '%s\n' '#!/bin/sh' 'set -e' '. /etc/greet.conf' 'hello -g "Hello, $name"' > $d/greet/usr/bin/greet
  echo 'name=world' > $d/greet/etc/greet.conf
  echo /etc/greet.conf > $d/greet/DEBIAN/conffiles
  printf '%s\n' '#!/bin/sh' 'set -e' 'if [ "$1" = configure ]; then' '  greet > /dev/null' 'fi' > $d/greet/DEBIAN/postinst
  chmod 755 $d/greet/usr/bin/greet $d/greet/DEBIAN/postinst
  lab stop
  lab run "rm -rf /tmp/repair && cp -r $d /tmp/repair && cd /tmp/repair && apt-get update -qq && apt-get download -qq sl && dpkg-deb --build --root-owner-group greet && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq hello ./greet.deb && echo 'name = Ada' > /etc/greet.conf && sed -i 's/^Version: 1.0\$/Version: 1.1/' greet/DEBIAN/control && dpkg-deb --build --root-owner-group greet greet_1.1_all.deb" > /dev/null 2>&1
  lab run 'cd /tmp/repair && dpkg -i greet_1.1_all.deb sl_*.deb' > /dev/null 2>&1 || true
  rm -rf $d
hints:
  - '`sudo dpkg --audit` says what state each is in. `dpkg -l` shows it too: `U` is unpacked, `F` half-configured.'
  - 'One needs a package that is not installed: `apt --fix-broken install` fetches it.'
  - 'The other failed in its `postinst`, which dpkg keeps in `/var/lib/dpkg/info/greet.postinst`, and which runs `greet`. Run `greet` to see why, and fix the file it names.'
checks:
  - name: greet and sl are installed and configured
    run: |
      lab run "dpkg-query -W -f '\${Package} \${Status}\n' greet sl 2>&1" | sort
    expect: |
      greet install ok installed
      sl install ok installed
  - name: dpkg --audit finds nothing
    run: |
      a=$(lab run 'dpkg --audit' 2>&1)
      if [ -z "$a" ]; then echo "nothing to audit"; else echo "$a"; fi
    expect: nothing to audit
  - name: greet runs
    run: |
      lab run 'greet > /dev/null && echo "greet runs"'
    expect: greet runs
solution: |
  lab run 'dpkg --audit'
  lab run "echo 'name=Ada' > /etc/greet.conf"
  lab run 'apt-get --fix-broken install -y -q'
  lab run "dpkg-query -W -f '\${Package} \${Status}\n' greet sl"
```

```task
id: dp-timezone
title: Berlin time
goal: |
  Set the lab machine's time zone to `Europe/Berlin` the way tzdata configures it, so that `/etc/localtime` and tzdata's debconf answers both say `Europe/Berlin`.
setup: |
  lab stop
hints:
  - '`sudo debconf-show tzdata` shows the answers, and `readlink -f /etc/localtime` the zone in use.'
  - 'tzdata sets its answers from the link `/etc/localtime` when it is reconfigured.'
  - '`sudo ln -sf /usr/share/zoneinfo/Europe/Berlin /etc/localtime` changes the link, and `sudo dpkg-reconfigure -f noninteractive tzdata` the answers.'
checks:
  - name: /etc/localtime is Europe/Berlin
    run: |
      lab run 'readlink -f /etc/localtime'
    expect: /usr/share/zoneinfo/Europe/Berlin
  - name: tzdata's answers say Europe/Berlin
    run: |
      lab run 'debconf-show tzdata' | grep -E 'tzdata/(Areas|Zones/Europe):' | sed 's/^[* ] //' | sort
    expect: |
      tzdata/Areas: Europe
      tzdata/Zones/Europe: Berlin
solution: |
  lab run 'ln -sf /usr/share/zoneinfo/Europe/Berlin /etc/localtime'
  lab run 'dpkg-reconfigure -f noninteractive tzdata'
  lab run 'debconf-show tzdata' | grep Europe
```
