---
id: what-linux-is
title: What Linux is
summary: "Ask the kernel what it is with uname and the distribution what it is with /etc/os-release, and see why the two answers come from different places. Then follow one command line, uname -r > kernel.txt, through the terminal, the shell, the program and the kernel, and find the package each program came from."
minutes: 30
objectives:
  - Tell the kernel from the distribution, and the terminal from the shell
  - Read each field of `uname -a` and print one with its own option
  - Read the distribution's name and version from `/etc/os-release`
  - Find the terminal device a shell runs on with `tty` and `ps`
  - Say which part handles each piece of a command line such as `uname -r > kernel.txt`
  - Run a program by its full path, such as `/bin/uname`, and find the package it came from
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "LPIC-2 objective 201.3: Kernel runtime management and troubleshooting"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
  - title: "uname(1)"
    url: https://man7.org/linux/man-pages/man1/uname.1.html
  - title: "GNU coreutils: uname invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/uname-invocation.html
  - title: "os-release(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/os-release.html
  - title: "The Linux kernel: What is Linux?"
    url: https://docs.kernel.org/admin-guide/README.html
  - title: "pts(4)"
    url: https://man7.org/linux/man-pages/man4/pts.4.html
resources:
  - title: "GNU: Linux and GNU"
    url: https://www.gnu.org/gnu/linux-and-gnu.html
    kind: article
    note: "Why the Free Software Foundation calls the whole system GNU/Linux, the name `uname -o` prints."
  - title: "The Linux Command Line, chapter 1: What Is the Shell?"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "William Shotts' first chapter: the terminal, the shell and the first commands, at a gentler pace."
  - title: "Ubuntu release cycle"
    url: https://ubuntu.com/about/release-cycle
    kind: reference
    note: "What a version such as 26.04 LTS means and how long each release is supported."
---

## Four parts, one machine

A Linux machine you type into is several programs working together, and the rest of this course is easier once you can tell them apart:

- **The terminal** draws text and sends your keystrokes. Here it is the panel in your browser. It knows nothing about commands: it shows characters and passes on keys.
- **The shell** reads the line you type, works out what it asks for and starts programs. This course's terminal opens **Bash**, the shell LPI's objectives assume.
- **Programs** do the work: `uname`, `ls`, `cat` and thousands more. Most of the everyday ones come from the GNU project.
- **The kernel**, Linux itself, runs every program. It owns the processors, the memory, the files, the devices and the network, and a program asks it for each of those through a *system call*.

The kernel's own documentation opens by saying that Linux "is a clone of the operating system Unix" and "aims towards POSIX and Single UNIX Specification compliance" ([What is Linux?](https://docs.kernel.org/admin-guide/README.html)), the standards that say how Unix programs and shells behave. On its own, though, a kernel has no prompt and no commands. A **distribution** such as Ubuntu, Debian or Fedora packages a kernel with a shell, the programs and the tools that install and update them, and decides how they fit together. Everything you type into is something a distribution put around the kernel.

```figure linux-layers
The terminal sends keys and draws text; the shell reads the line and starts programs; programs ask the kernel for everything else. The distribution packages all of it.
```

Each part answers questions about itself, and this lesson asks each of them in turn.

## Ask the kernel: uname

`uname` prints what the running kernel says about itself. Make a directory for this lesson and ask:

```console runnable
$ mkdir -p ~/lab/getting-started/what-linux-is

$ cd ~/lab/getting-started/what-linux-is

$ uname
Linux

$ uname -s
Linux

$ uname -n
node1

$ uname -r
6.12.76-linuxkit

$ uname -v
#1 SMP Sat Jul 11 11:18:11 UTC 2026

$ uname -m
aarch64

$ uname -o
GNU/Linux
```

`mkdir -p` makes the directory and any missing parents above it, and prints nothing when it succeeds. `cd` moves the shell into it, and the prompt changes to show where you are; this module's lesson on the file tree reads the prompt and paths in full. `~` is your home directory, `/home/learner`.

Each option asks for one field:

- **`uname`** with no option prints the kernel's name, **`Linux`**. It is the same as **`-s`**, `--kernel-name`.
- **`-n`**, `--nodename`, prints **`node1`**, the machine's network name: its hostname.
- **`-r`**, `--kernel-release`, prints **`6.12.76-linuxkit`**. Read it as version 6, series 12, update 76 of the stable kernel, then a suffix chosen by whoever built it: `-linuxkit` here. On an Ubuntu machine installed the ordinary way the suffix names Ubuntu's build instead, such as `-generic`.
- **`-v`**, `--kernel-version`, prints **`#1 SMP Sat Jul 11 11:18:11 UTC 2026`**. Despite the name it is a build stamp: the first build (`#1`) of a kernel made for machines with several processors (**SMP**, symmetric multiprocessing), and when it was compiled.
- **`-m`**, `--machine`, prints **`aarch64`**, the processor architecture: 64-bit ARM. On an Intel or AMD computer it prints `x86_64`.
- **`-o`**, `--operating-system`, prints **`GNU/Linux`**: the GNU programs on the Linux kernel. The end of this lesson comes back to that name.

Your sandbox runs on whatever computer hosts it, so your release, build stamp and architecture can differ from these. Nothing in this course's checks expects these particular values: they compare what you wrote with what your machine reports.

```console runnable
$ uname -p
aarch64

$ uname -i
aarch64

$ uname -a
Linux node1 6.12.76-linuxkit #1 SMP Sat Jul 11 11:18:11 UTC 2026 aarch64 aarch64 aarch64 GNU/Linux

$ uname -m -s
Linux aarch64
```

**`-p`**, the processor type, and **`-i`**, the hardware platform, both print **`aarch64`** here. The manual marks both *non-portable*: many systems print `unknown` for them, and the next option leaves them out when they do.

**`-a`**, `--all`, prints every field on one line, always in the same order: kernel name **`Linux`**, node name **`node1`**, release **`6.12.76-linuxkit`**, the build stamp from **`#1`** to **`2026`**, then machine, processor and platform, which is why **`aarch64`** appears three times, and the operating system **`GNU/Linux`** last. The build stamp contains spaces, so you cannot split this line into fields by counting words; ask for the field you want with its own option.

The order is uname's, not yours. **`uname -m -s`** asks for the machine first, but the output is **`Linux aarch64`**, the kernel name first, as in `-a`.

The help text lists the same options with their long names:

```console runnable
$ uname --help
Usage: uname [OPTION]...
Print certain system information.  With no OPTION, same as -s.

  -a, --all                print all information, in the following order,
                             except omit -p and -i if unknown:
  -s, --kernel-name        print the kernel name
  -n, --nodename           print the network node hostname
  -r, --kernel-release     print the kernel release
  -v, --kernel-version     print the kernel version
  -m, --machine            print the machine hardware name
  -p, --processor          print the processor type (non-portable)
  -i, --hardware-platform  print the hardware platform (non-portable)
  -o, --operating-system   print the operating system
      --help        display this help and exit
      --version     output version information and exit

GNU coreutils online help: <https://www.gnu.org/software/coreutils/>
Report any translation bugs to <https://translationproject.org/team/>
Full documentation <https://www.gnu.org/software/coreutils/uname>
or available locally via: info '(coreutils) uname invocation'
```

- **`Usage: uname [OPTION]...`** is the command's synopsis: square brackets mark something optional, and `...` means it may be repeated. So `uname` takes any number of options, or none.
- **`With no OPTION, same as -s`** is why plain `uname` printed `Linux`.
- Each option row gives the short form, the long form and what it prints. `-a`'s row says it prints *in the following order*, the fixed order you just saw, and omits `-p` and `-i` if unknown.
- **`--help`** and **`--version`** have only long forms. Almost every GNU program has both.
- The last four lines say where the full manual is: online, and in this machine's Info manuals as `(coreutils) uname invocation`. The help lessons at the end of this module open both kinds of manual.

```quiz
id: linux-uname-release
question: Which command prints only the release of the running kernel, such as 6.12.76-linuxkit?
options:
  - '`uname -v`'
  - text: '`uname -r`'
    correct: true
  - '`uname -s`'
  - '`uname -m`'
explain: -r is --kernel-release. -v prints the build stamp, despite its long name --kernel-version; -s prints the name Linux and -m the architecture.
```

## The kernel is not in this machine's files

The kernel keeps a longer description of itself in a file it makes up as you read it:

```console runnable
$ cat /proc/version
Linux version 6.12.76-linuxkit (root@buildkitsandbox) (gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1) #1 SMP Sat Jul 11 11:18:11 UTC 2026

$ ls /boot

$ ls /lib/modules
ls: cannot access '/lib/modules': No such file or directory
```

`cat` prints a file. Nothing on disk holds **`/proc/version`**: `/proc` is a window into the running kernel, and each file in it is written by the kernel when a program reads it. [[processes]] reads much more of it. The line has the same name, release and build stamp `uname` printed, and two things more:

- **`(root@buildkitsandbox)`** is the account and machine that compiled this kernel.
- **`(gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1)`** is the compiler and linker that built it: GCC as packaged by Alpine Linux, another distribution, not Ubuntu.

So this kernel was not built by Ubuntu, and the next two commands show it is not even stored here. On an ordinary installation, `/boot` holds the kernel file the machine starts from, and `/lib/modules` holds a directory of the kernel's loadable parts for each installed release. In this node `ls /boot` prints nothing, because the directory is empty, and `ls /lib/modules` fails with **`No such file or directory`**.

The reason is the sandbox itself. Your node is a container: it has a full Ubuntu's files and programs but no kernel of its own, and it runs on the kernel of the machine hosting it. On a Mac or a Windows computer, that is the kernel of the small virtual machine Docker runs, which is where *linuxkit* comes from; on a Linux host it is that host's own kernel. Every program in the node still talks to a Linux kernel through the same system calls, which is why the rest of this course works the same either way. [[boot-and-recovery]] boots a whole machine, kernel included, and [[isolation-from-scratch]] builds a container by hand.

## Ask the distribution: /etc/os-release

The distribution describes itself in a file:

```console runnable
$ cat /etc/os-release
PRETTY_NAME="Ubuntu 26.04.1 LTS"
NAME="Ubuntu"
VERSION_ID="26.04"
VERSION="26.04.1 LTS (Resolute Raccoon)"
VERSION_CODENAME=resolute
ID=ubuntu
ID_LIKE=debian
HOME_URL="https://www.ubuntu.com/"
SUPPORT_URL="https://help.ubuntu.com/"
BUG_REPORT_URL="https://bugs.launchpad.net/ubuntu/"
PRIVACY_POLICY_URL="https://www.ubuntu.com/legal/terms-and-policies/privacy-policy"
UBUNTU_CODENAME=resolute
LOGO=ubuntu-logo
```

Every line is a `NAME=value` pair, and values with spaces or special characters are in double quotes. The [os-release manual](https://www.freedesktop.org/software/systemd/man/latest/os-release.html) defines the fields, and every major distribution has the file:

- **`PRETTY_NAME`**, **`Ubuntu 26.04.1 LTS`**, is the name to show a person.
- **`NAME`**, **`Ubuntu`**, is the distribution's name without a version.
- **`VERSION_ID`**, **`26.04`**, is the version for programs to compare. Ubuntu numbers releases by year and month: 26.04 came out in April 2026.
- **`VERSION`**, **`26.04.1 LTS (Resolute Raccoon)`**, is the version for people: the first *point release* of 26.04, which bundles the updates since, **LTS** for a long-term support release, and the release's codename.
- **`VERSION_CODENAME`**, **`resolute`**, is the codename alone, in the form package sources use.
- **`ID`**, **`ubuntu`**, is a lowercase name a script can test.
- **`ID_LIKE`**, **`debian`**, names the distribution this one is built from. A script that knows how to handle Debian can usually handle Ubuntu the same way.
- **`HOME_URL`**, **`SUPPORT_URL`**, **`BUG_REPORT_URL`** and **`PRIVACY_POLICY_URL`** are the distribution's web pages.
- **`UBUNTU_CODENAME`** is Ubuntu's own addition; the manual allows distributions extra fields. **`LOGO`** names the distribution's icon for graphical programs.

None of this came from the kernel. Ubuntu's files say it is Ubuntu 26.04.1, while the kernel underneath says it is a LinuxKit build. A program that needs to know which distribution it is on reads this file, not `uname`.

```console runnable
$ ls -l /etc/os-release
lrwxrwxrwx 1 root root 21 Aug 24 10:33 /etc/os-release -> ../usr/lib/os-release

$ grep '^VERSION_ID=' /etc/os-release
VERSION_ID="26.04"

$ grep '^PRETTY_NAME=' /etc/os-release
PRETTY_NAME="Ubuntu 26.04.1 LTS"

$ cat /etc/issue
Ubuntu 26.04.1 LTS \n \l
```

`ls -l` describes a file instead of printing it. The first letter, **`l`**, marks a *symbolic link*, a file that points to another; **`-> ../usr/lib/os-release`** is where it points, and **`21`** is the length of that target's name. The manual explains the pair: the distribution ships the file as `/usr/lib/os-release`, and `/etc/os-release`, the name to read, links to it. **`root root`** is its owner and group, and **`Aug 24 10:33`** when the link was made. [[files-and-directories]] reads every column of `ls -l`.

`grep` prints the lines of a file that match a pattern. **`'^VERSION_ID='`** matches lines that begin (`^`) with `VERSION_ID=`, so the first `grep` prints the one line **`VERSION_ID="26.04"`** and the second **`PRETTY_NAME="Ubuntu 26.04.1 LTS"`**. The single quotes pass the pattern to `grep` exactly as written; [[the-command-line]] explains what the shell does without them, and [[patterns-and-structured-text]] teaches patterns.

`/etc/issue` is older than os-release: the greeting a text console shows above its `login:` prompt. Its **`\n`** and **`\l`** are not typing mistakes. The program that shows the prompt replaces them with the machine's name and the terminal's name, so the line reads like *Ubuntu 26.04.1 LTS node1 tty1*. You logged in through a browser, so you never saw it; [[boot-and-recovery]] logs in on a console.

## Follow one command line

Back to the four parts. This command line uses all of them:

```sh
uname -r > kernel.txt
```

The terminal sends what you type; the shell reads the line, finds `uname`, sends its output into `kernel.txt` and starts it; `uname` asks the kernel for the release. Look at each part on the way.

### The terminal and its device

```console runnable
$ tty
/dev/pts/0

$ ls -l /dev/pts/0
crw--w---- 1 learner tty 136, 0 Oct 27 22:18 /dev/pts/0

$ ps -o pid,tty,comm
    PID TT       COMMAND
   16891 pts/0    bash
   17163 pts/0    ps
```

The terminal in your browser is not inside the node. It sends your keys to the sandbox and draws what comes back. Inside the node, the shell reads and writes a **pseudo-terminal**, a device the kernel provides that behaves like the physical terminals the first Unix machines had. `tty` prints the one your shell is attached to: **`/dev/pts/0`**, the first pseudo-terminal. A second terminal would get `/dev/pts/1`.

`ls -l` shows it is not an ordinary file:

- **`c`** at the start marks a *character device*, a file that is a door into a driver in the kernel rather than data on a disk.
- **`rw--w----`** says its owner may read and write it, and its group may only write to it, which lets messaging tools print on your terminal without reading what you type.
- **`learner tty`**: the device belongs to you while you are logged in, and to the group `tty`.
- **`136, 0`** stands where a file's size would be: the device's *major* and *minor* numbers. 136 is the kernel's number for pseudo-terminals, and 0 is which one.
- **`Oct 27 22:18`** is when it was opened, the time your terminal connected. Yours will differ.

`ps` lists processes, the programs running at that moment. With no option it shows the ones on your terminal, and **`-o pid,tty,comm`** picks three columns: **`PID`**, the process's number; **`TT`**, its terminal; and **`COMMAND`**, the program's name. There are two. **`bash`** is your shell, process **`16891`**. **`ps`** is the program the shell started to answer you; it printed this list and ended. Your numbers will differ: the kernel hands them out as processes start. [[processes]] reads `ps` in full.

```quiz
id: linux-terminal-or-shell
question: In this sandbox, which part reads the line you type and starts uname?
options:
  - The terminal panel in your browser
  - text: Bash, the shell running on /dev/pts/0
    correct: true
  - The kernel
  - '`/etc/os-release`'
explain: The terminal only sends keys and draws text. The shell reads the line, finds the program and asks the kernel to run it.
```

### The shell finds the program

```console runnable
$ echo $PATH
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

$ type uname
uname is hashed (/usr/bin/uname)

$ ls -ld /bin
lrwxrwxrwx 1 root root 7 Apr 20  2026 /bin -> usr/bin

$ ls -l /usr/bin/uname
lrwxrwxrwx 1 root root 8 Mar 30  2026 /usr/bin/uname -> gnuuname

$ /bin/uname -r
6.12.76-linuxkit
```

`uname` is a word, not a place. To run it, the shell searches the directories in the variable **`PATH`**, which `echo $PATH` prints: six directories separated by colons, searched left to right. The first one holding a program called `uname` wins.

**`type uname`** asks Bash how it reads the word. **`uname is hashed (/usr/bin/uname)`** says the search found **`/usr/bin/uname`**, and that Bash *hashed* it: it remembered where it found the program the first time you ran `uname`, so it does not search again. [[the-command-line]] follows the search step by step.

`ls -ld /bin` describes `/bin` itself; `-d` stops `ls` listing what is inside it. **`/bin -> usr/bin`** shows that on current Ubuntu, `/bin` is a link to `/usr/bin`. The old split between programs in `/bin` and programs in `/usr/bin` survives only as names, so **`/bin/uname`**, the path LPI's kernel objective names, and `/usr/bin/uname` are one program. [[files-and-directories]] covers the layout of the whole tree.

`/usr/bin/uname` is itself a link, **`-> gnuuname`**, eight characters, to a program beside it. Ubuntu 26.04 has two sets of these core programs: the GNU ones and a rewrite in the Rust language, and its default is the rewrite. This sandbox uses the GNU set, which is what LPI's objectives and most documentation describe. Its programs carry a `gnu` prefix, and the usual names link to them.

A name with a slash in it is a path, so the shell does not search at all: **`/bin/uname -r`** runs that file directly and prints the same **`6.12.76-linuxkit`**.

### The shell sends the output to a file

```console runnable
$ uname -r > kernel.txt

$ ls -l kernel.txt
-rw-r--r-- 1 learner learner 17 Oct 27 22:18 kernel.txt

$ cat kernel.txt
6.12.76-linuxkit

$ uname -m >> kernel.txt

$ cat kernel.txt
6.12.76-linuxkit
aarch64
```

`uname -r > kernel.txt` prints nothing on the screen. **`>`** is not an argument to `uname`; the shell handles it. Before starting `uname`, the shell opens `kernel.txt` for writing, creating it or emptying it if it exists, and connects the program's output to the file instead of the terminal. `uname` writes the release as it always does and never learns where it went.

`ls -l kernel.txt` shows the result: **`-`** for an ordinary file, owned by **`learner`**, **`17`** bytes long. That is the 16 characters of `6.12.76-linuxkit` and the newline that ends the line; your size follows your release. `cat` prints the line back.

**`>>`** opens the file for appending instead, so `uname -m >> kernel.txt` adds **`aarch64`** as a second line and keeps the first. A second `>` would have replaced the file.

So in that one line, the terminal carried the keys, the shell split the line into the words `uname` and `-r` and the redirection `> kernel.txt`, searched `PATH`, opened the file and started the program, and `uname` asked the kernel, through the `uname` system call, for the release. The kernel ran every one of those steps, from opening the file to starting the program. [[text-processing]] covers redirections fully.

```quiz
id: linux-redirect-owner
question: In uname -r > kernel.txt, which program creates kernel.txt?
options:
  - uname, because > is its option for writing a file
  - text: The shell, which opens the file before it starts uname
    correct: true
  - The terminal, which saves what it would have shown
  - cat, which reads the file later
explain: Redirections belong to the shell. It opens the file and connects the program's output to it; the program writes as usual and never sees > or the file's name.
```

## GNU, Linux and the distribution's packages

```console runnable
$ uname --version
uname (GNU coreutils) 9.7
Packaged by Ubuntu (9.7-3ubuntu2.1)
Copyright (C) 2025 Free Software Foundation, Inc.
License GPLv3+: GNU GPL version 3 or later <https://gnu.org/licenses/gpl.html>.
This is free software: you are free to change and redistribute it.
There is NO WARRANTY, to the extent permitted by law.

Written by David MacKenzie.

$ bash --version
GNU bash, version 5.3.9(1)-release (aarch64-unknown-linux-gnu)
Copyright (C) 2025 Free Software Foundation, Inc.
License GPLv3+: GNU GPL version 3 or later <http://gnu.org/licenses/gpl.html>

This is free software; you are free to change and redistribute it.
There is NO WARRANTY, to the extent permitted by law.

$ dpkg -S /usr/bin/uname
coreutils-from-gnu: /usr/bin/uname

$ dpkg -S /usr/bin/bash
bash: /usr/bin/bash
```

`--version` makes a program say what it is:

- **`uname (GNU coreutils) 9.7`**: `uname` is one of the GNU core utilities, version 9.7, the same collection that gives you `ls`, `cp`, `cat` and about a hundred more.
- **`Packaged by Ubuntu (9.7-3ubuntu2.1)`** is the distribution's own version of that package: GNU's 9.7, Debian's third revision of its package, and Ubuntu's changes on top.
- The copyright and licence lines say the Free Software Foundation, GNU's home, holds the copyright, and the GNU General Public License version 3 or later lets you change and share the program. **`Written by David MacKenzie`** credits its first author.
- **`GNU bash, version 5.3.9(1)-release`** is Bash 5.3 at patch level 9, build 1, a released version rather than a test one. **`aarch64-unknown-linux-gnu`** is what it was compiled for: the processor, an unnamed vendor, and the system, Linux with GNU's C library.

`dpkg -S` names the package that installed a file. **`coreutils-from-gnu`** installed `/usr/bin/uname`, the link to the GNU program, and the **`bash`** package installed `/usr/bin/bash`. That is the distribution's work: thousands of packages, each holding programs, manuals and settings, installed and kept up to date together. [[software-and-packages]] covers packages.

The kernel is Linux; the shell and the core programs are GNU's. The Free Software Foundation therefore calls the whole system *GNU/Linux*, which is the name `uname -o` prints. Most people say *Linux* for both, and this course does too where the meaning is clear: *the Linux kernel* when it means the kernel alone.

```mistakes
- **Reading the distribution's version from `uname -r`.** That is the kernel's release, and a container shares its host's kernel. The distribution's version is in `/etc/os-release`.
- **Splitting `uname -a` by counting words.** The build stamp has spaces in it, and `-p` and `-i` can be missing. Ask for the field you want with its own option.
- **Expecting `uname -m -s` to print the machine first.** uname prints its fields in its own fixed order, whatever order you give the options.
- **Thinking the terminal runs your commands.** The terminal shows text and sends keys. The shell reads the line, and the kernel runs the program.
- **Thinking `>` is an option of the program.** The shell opens the file before the program starts. `>` replaces the file, and `>>` adds to it.
- **Expecting `/bin` and `/usr/bin` to hold different programs.** On current Ubuntu, `/bin` is a link to `/usr/bin`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one writes a file in `~/lab/getting-started/what-linux-is`, and the checks compare it with what your own machine reports, so your values may differ from the ones above.

```task
id: linux-kernel-report
title: Report the kernel
goal: |
  In `~/lab/getting-started/what-linux-is`, write `report.txt` with three lines: the kernel's release, the machine's hardware name, and the operating system, in that order. Make each line with its own `uname` option.
setup: mkdir -p /home/learner/lab/getting-started/what-linux-is
hints:
  - 'The options are `-r`, `-m` and `-o`.'
  - '`>` makes the file from the first command, and `>>` adds each line after it.'
  - '`uname -r -m -o` would print all three on one line, and the task asks for three lines.'
checks:
  - name: report.txt has the release, the machine and the operating system, one per line
    run: cd /home/learner/lab/getting-started/what-linux-is && test -s report.txt && test "$(cat report.txt)" = "$(uname -r; uname -m; uname -o)" && echo same
    expect: same
solution: |
  cd ~/lab/getting-started/what-linux-is
  uname -r > report.txt
  uname -m >> report.txt
  uname -o >> report.txt
  cat report.txt
```

```task
id: linux-distribution-lines
title: Name the distribution
goal: |
  In `~/lab/getting-started/what-linux-is`, write `distro.txt` with two lines copied from `/etc/os-release`: first its `PRETTY_NAME` line, then its `VERSION_CODENAME` line, each exactly as the file has it.
setup: mkdir -p /home/learner/lab/getting-started/what-linux-is
hints:
  - '`grep` prints the lines of a file that match a pattern, and `^` ties the pattern to the start of a line.'
  - "Quote each pattern, as in `grep '^PRETTY_NAME=' /etc/os-release`."
checks:
  - name: distro.txt has the PRETTY_NAME line, then the VERSION_CODENAME line
    run: cd /home/learner/lab/getting-started/what-linux-is && test -s distro.txt && test "$(cat distro.txt)" = "$(grep '^PRETTY_NAME=' /etc/os-release; grep '^VERSION_CODENAME=' /etc/os-release)" && echo same
    expect: same
solution: |
  cd ~/lab/getting-started/what-linux-is
  grep '^PRETTY_NAME=' /etc/os-release > distro.txt
  grep '^VERSION_CODENAME=' /etc/os-release >> distro.txt
  cat distro.txt
```

```task
id: linux-terminal-device
title: Name your terminal
goal: |
  In `~/lab/getting-started/what-linux-is`, write `terminal.txt` holding the name of the terminal device your shell is attached to, exactly as the command that prints it shows it.
setup: mkdir -p /home/learner/lab/getting-started/what-linux-is
hints:
  - 'The command is `tty`.'
  - 'Run it in the terminal you are typing in: its answer is a path under `/dev/pts`.'
checks:
  - name: terminal.txt holds one pseudo-terminal's path
    run: cat /home/learner/lab/getting-started/what-linux-is/terminal.txt
    match: '/dev/pts/[0-9]+'
solution: |
  cd ~/lab/getting-started/what-linux-is
  tty > terminal.txt
  cat terminal.txt
```
