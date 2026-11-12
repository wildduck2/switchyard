---
id: reading-a-man-page
title: Reading a manual page
summary: "The manual pages are the system's reference: one for every command, file format and system call. Open one with man, read its parts in order, decode its synopsis, search it with less's keys, pick a section such as man 5 passwd, and find where the pages live and what man says when there is none."
minutes: 30
objectives:
  - Open a manual page with `man`, move around it and search it, and quit
  - Read a page's parts in order, from NAME and SYNOPSIS to SEE ALSO
  - "Read a synopsis: what is typed as it is, what you replace, and what `[ ]`, `...` and `|` mean"
  - Name the manual's sections, and open a page from a chosen one, such as `man 5 passwd`
  - Read a reference such as `crypt(3)`, and find the file a page lives in with `man -w`
  - Print a page without the pager with `man -P cat`, to keep it in a file
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "man(1)"
    url: https://man7.org/linux/man-pages/man1/man.1.html
  - title: "man-pages(7)"
    url: https://man7.org/linux/man-pages/man7/man-pages.7.html
  - title: "passwd(5)"
    url: https://man7.org/linux/man-pages/man5/passwd.5.html
  - title: "ls(1)"
    url: https://man7.org/linux/man-pages/man1/ls.1.html
resources:
  - title: "The Linux man-pages project"
    url: https://www.kernel.org/doc/man-pages/
    kind: reference
    note: "The project that writes sections 2, 3, 4, 5 and 7 for Linux, with every page online."
  - title: "The Linux Command Line, chapter 5: Working with Commands"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "man and its sections again, with a list of the sections and more examples of synopses."
---

## Opening a page: man

`man`, *manual*, opens a command's manual page. Make a directory for this lesson's files, then open the page for `ls`:

```console runnable
$ mkdir -p ~/lab/getting-started/reading-a-man-page

$ cd ~/lab/getting-started/reading-a-man-page

$ man ls
```

`man` shows the page in `less`, the pager from two lessons ago. In a terminal 80 columns wide and 20 lines tall:

```text
LS(1)                            User Commands                            LS(1)

NAME
       ls - list directory contents

SYNOPSIS
       ls [OPTION]... [FILE]...

DESCRIPTION
       List  information  about  the  FILEs (the current directory by default).
       Sort entries alphabetically if none of -cftuvSUX nor  --sort  is  speci‐
       fied.

       Mandatory arguments to long options are mandatory for short options too.

       -a, --all
              do not ignore entries starting with .

       -A, --almost-all
 Manual page ls(1) line 1 (press h for help or q to quit)
```

The first line is the page's **header**: **`LS(1)`**, the page's name and its **section** in brackets, on both sides, and **`User Commands`**, the name of section 1, in the middle. The last line is `less`'s prompt, which `man` fills in: **`Manual page ls(1) line 1`**, and the keys for help and for quitting. Every key from the lesson on `less` works here: Space and b for screens, `/` to search, g and G for the ends, **q** to quit.

In your terminal some words are **bold** and some **underlined**. In a synopsis and in the options, bold is typed as it is, and underlined is replaced with your own value: in `ls [OPTION]... [FILE]...`, `ls` is bold, and `OPTION` and `FILE` are underlined. The brackets and dots follow the convention from the last lesson's usage lines: **`[ ]`** optional, **`...`** may repeat, and **`|`** one or the other.

## Searching a page

Type **`/--sort`** and Enter:

```text
       Sort entries alphabetically if none of -cftuvSUX nor  --sort  is  speci‐
       fied.

       Mandatory arguments to long options are mandatory for short options too.

       -a, --all
              do not ignore entries starting with .

       -A, --almost-all
              do not list implied . and ..

       --author
              with -l, print the author of each file

       -b, --escape
              print C-style escapes for nongraphic characters

       --block-size=SIZE
              with   -l,   scale  sizes  by  SIZE  when  printing  them;  e.g.,
 Manual page ls(1) line 11 (press h for help or q to quit)
```

The first match is not the option: it is the mention of `--sort` in the description, on **line 11**, now at the top. **n** goes on to the next match:

```text
       --sort=WORD
              change  default  'name'  sort to WORD: none (-U), size (-S), time
              (-t), version (-v), extension (-X), name, width

       --time=WORD
              select which timestamp used to display or sort; access time (-u):
              atime, access, use; metadata change  time  (-c):  ctime,  status;
              modified  time (default): mtime, modification; birth time: birth,
              creation;

              with -l, WORD determines which time to  show;  with  --sort=time,
              sort by WORD (newest first)

       --time-style=TIME_STYLE
              time/date format with -l; see TIME_STYLE below

       -t     sort by time, newest first; see --time

       -T, --tabsize=COLS
 Manual page ls(1) line 151/247 67% (press h for help or q to quit)
```

**`--sort=WORD`** and the words it takes: `--sort=size` is `-S` and `--sort=time` is `-t`, the options from the file tree lesson. The prompt now says **`line 151/247 67%`**: the line at the top, the page's length, and how far through it you are. A word is often mentioned before the place that explains it, so when the first match is not the one you want, press n until it comes up. **N** goes back to the match before. Press **q** to quit.

## The parts of a page

`man` pages a page only when its output goes to the terminal. **`-P`**, *pager*, names the program to show it with, and `cat` just prints, so **`man -P cat`** prints a page without a pager. Keep one in a file, as the last lesson did with `--help`:

```console runnable
$ man -P cat ls > ls-man.txt

$ wc -l ls-man.txt
247 ls-man.txt

$ head -n 24 ls-man.txt
LS(1)                            User Commands                            LS(1)

NAME
       ls - list directory contents

SYNOPSIS
       ls [OPTION]... [FILE]...

DESCRIPTION
       List  information  about  the  FILEs (the current directory by default).
       Sort entries alphabetically if none of -cftuvSUX nor  --sort  is  speci‐
       fied.

       Mandatory arguments to long options are mandatory for short options too.

       -a, --all
              do not ignore entries starting with .

       -A, --almost-all
              do not list implied . and ..

       --author
              with -l, print the author of each file

$ tail -n 14 ls-man.txt
SEE ALSO
       dircolors(1)

       Full documentation <https://www.gnu.org/software/coreutils/ls>
       or available locally via: info '(coreutils) ls invocation'

       Packaged by Ubuntu (9.7-3ubuntu2.1)
       Copyright © 2025 Free Software Foundation, Inc.
       License   GPLv3+:  GNU  GPL  version  3  or  later  <https://gnu.org/li‐
       censes/gpl.html>.
       This is free software: you are free to change and redistribute it.
       There is NO WARRANTY, to the extent permitted by law.

GNU coreutils 9.7                 August 2026                             LS(1)
```

The page is **247** lines, against `ls --help`'s 137: the same options, set out as a manual page, with more sections around them. In a file the bold and underlining are gone, which is fine for reading and searching. A page has the same parts in the same order, and each starts with a heading at the left margin:

- **NAME**: the name and the one-line summary that `whatis` and `apropos` print.
- **SYNOPSIS**: how to call it, **`ls [OPTION]... [FILE]...`**, as the usage line did.
- **DESCRIPTION**: what it does. GNU's pages list their options here; other pages give them a heading of their own, **OPTIONS**.
- Then, when the page has them: **EXIT STATUS**, what each status means; **ENVIRONMENT**, the variables it reads; **FILES**, the files it uses; **EXAMPLES**; **BUGS**; **AUTHOR**.
- **SEE ALSO**: related pages, here **`dircolors(1)`**, the program that sets `ls`'s colours. GNU's pages end it with the same pointer to the Info manual as `--help`.
- The **footer**: the package and its version, **`GNU coreutils 9.7`**, the date of the page, and the header's name again.

Long words are broken at the margin with a **`‐`**, as in **`speci‐fied`** and **`gnu.org/li‐censes`**: `man` lays the page out to fit a line length, the width of your terminal, and breaks words to fill each line. Read **`dircolors(1)`** as "the page `dircolors` in section 1", and open it with `man 1 dircolors`.

```quiz
id: man-synopsis
question: "A page's synopsis reads: cp [OPTION]... SOURCE... DIRECTORY. Which command line fits it?"
options:
  - '`cp -r`'
  - text: '`cp -v a.txt b.txt backup`'
    correct: true
  - '`cp backup`'
  - '`cp a.txt [-v] backup`'
explain: OPTION is in brackets, so options are optional and may repeat. SOURCE... is required and may repeat, and DIRECTORY is required, so the line needs at least two arguments, the last a directory. cp -v a.txt b.txt backup has two sources and the directory backup. cp -r and cp backup have too few arguments, and the brackets are not typed.
```

## Sections

The manual is split into numbered sections, and the same name can have a page in more than one. `man-pages(7)`, the guide for writing Linux's pages, lists them:

```console runnable
$ man -P cat 7 man-pages > man-pages.txt

$ grep -A 29 'Sections of the manual pages' man-pages.txt
   Sections of the manual pages
       The manual Sections are traditionally defined as follows:

       1 User commands (Programs)
              Commands that can be executed by the user from within a shell.

       2 System calls
              Functions which wrap operations performed by the kernel.

       3 Library calls
              All library functions excluding the system call wrappers (Most of
              the libc functions).

       4 Special files (devices)
              Files found in /dev which allow to access to devices through  the
              kernel.

       5 File formats and configuration files
              Describes  various  human-readable file formats and configuration
              files.

       6 Games
              Games and funny little programs available on the system.

       7 Overview, conventions, and miscellaneous
              Overviews or descriptions of  various  topics,  conventions,  and
              protocols,  character set standards, the standard filesystem lay‐
              out, and miscellaneous other things.

       8 System management commands
```

`grep` prints the line with the heading, and **`-A 29`**, *after*, the 29 lines after it, which hold the list:

- **1**: commands anyone can run, such as `ls` and `passwd`.
- **2** and **3**: the functions programs call, the kernel's **system calls** and the C library's functions. They are for programmers, and [[inside-a-process]] reads a few.
- **4**: the devices in `/dev`, such as `null(4)` for `/dev/null`.
- **5**: file formats, such as `/etc/passwd`.
- **6**: games.
- **7**: overviews, such as `hier(7)`, the standard filesystem layout from the file tree lesson, and this `man-pages(7)`.
- **8**: commands for administering the machine, such as `useradd(8)`, many of which need `root`.

A number before the name picks the section. Without one, `man` searches them in order and opens the first page it finds, which is why `man passwd` is the command and not the file. **`man 5 passwd`** opens the file's page:

```console runnable
$ man -P cat 5 passwd
PASSWD(5)                File Formats and Configuration               PASSWD(5)

NAME
       passwd - the password file

DESCRIPTION
       /etc/passwd contains one line for each user account, with seven fields
       delimited by colons (“:”). These fields are:

       •   login name

       •   optional encrypted password

       •   numerical user ID

       •   numerical group ID

       •   user name or comment field

       •   user home directory

       •   optional user command interpreter

       If the password field is a lower-case “x”, then the encrypted password
       is actually stored in the shadow(5) file instead; there must be a
       corresponding line in the /etc/shadow file, or else the user account is
       invalid.

       The encrypted password field may be empty, in which case no password is
       required to authenticate as the specified login name. However, some
       applications which read the /etc/passwd file may decide not to permit
       any access at all if the password field is blank.

       A password field which starts with an exclamation mark means that the
       password is locked. The remaining characters on the line represent the
       password field before the password was locked.

       Refer to crypt(3) for details on how this string is interpreted.

       If the password field contains some string that is not a valid result of
       crypt(3), for instance ! or *, the user will not be able to use a unix
       password to log in (but the user may log in the system by other means).

       The comment field, also known as the gecos field, is used by various
       system utilities, such as finger(1). The use of an ampersand here will
       be replaced by the capitalised login name when the field is used or
       displayed by such system utilities.

       The home directory field provides the name of the initial working
       directory. The login program uses this information to set the value of
       the $HOME environmental variable.

       The command interpreter field provides the name of the user's command
       language interpreter, or the name of the initial program to execute. The
       login program uses this information to set the value of the $SHELL
       environmental variable. If this field is empty, it defaults to the value
       /bin/sh.

FILES
       /etc/passwd
           User account information.

       /etc/shadow
           optional encrypted password file

       /etc/passwd-
           Backup file for /etc/passwd.

           Note that this file is used by the tools of the shadow toolsuite,
           but not by all user and password management tools.

SEE ALSO
       crypt(3), getent(1), getpwnam(3), login(1), passwd(1), pwck(8),
       pwconv(8), pwunconv(8), shadow(5), su(1), sulogin(8).

shadow-utils 4.17.4                02/02/2026                         PASSWD(5)
```

This short page is complete, and it explains the line the shell lesson printed with `getent passwd learner`, `learner:x:1000:1000::/home/learner:/usr/bin/zsh`:

- The header says **`PASSWD(5)`** and **`File Formats and Configuration`**, section 5's name.
- **seven fields delimited by colons**, in order: the login name, `learner`; the password, **`x`**; the user ID and group ID, `1000` and `1000`; the comment field, empty here; the home directory; and the **command interpreter**, the login shell, `/usr/bin/zsh`.
- **If the password field is a lower-case “x”**, the password is kept in **`shadow(5)`**, the file `cat` could not read in the lesson on looking at files. A field starting with **`!`** marks a locked password, and **`crypt(3)`** describes how a password is stored. [[users-and-permissions]] reads `/etc/shadow`.
- The **comment field**, or **gecos** field, usually holds a person's full name. The **home directory** field is where a login starts, and **`$HOME`** is set from it; the **command interpreter** field sets **`$SHELL`**, the variable the shell lesson printed, and an empty one means **`/bin/sh`**.
- **FILES** lists the files the page is about: `/etc/passwd`, `/etc/shadow`, and **`/etc/passwd-`**, a backup copy the account tools keep.
- **SEE ALSO** points across sections: commands in **1**, such as `getent(1)` and `passwd(1)`; functions in **3**, such as `getpwnam(3)`, which a program calls to read this file; formats in **5**; and admin commands in **8**, such as `pwck(8)`, which checks the file.
- The footer: the package, **`shadow-utils 4.17.4`**, and the page's date.

```quiz
id: man-sections
question: You want the format of the /etc/hosts file, not a command. Which command opens the right page?
options:
  - '`man hosts`, since there is only one'
  - text: '`man 5 hosts`'
    correct: true
  - '`man 1 hosts`'
  - '`man 8 hosts`'
explain: File formats are section 5, so man 5 hosts opens the format of /etc/hosts. man hosts would open it too while no other section has a page called hosts, but naming the section is what makes sure. whatis hosts lists every section that has one.
```

## Where the pages live

```console runnable
$ man -w ls
/usr/share/man/man1/gnuls.1.gz

$ man -w 5 passwd
/usr/share/man/man5/passwd.5.gz

$ ls /usr/share/man
ar  de  fr  id  ko    man3  man6  nl  pt_BR  sl  tr     zh_TW
cs  es  hr  it  man1  man4  man7  pl  ro     sr  uk
da  fi  hu  ja  man2  man5  man8  pt  ru     sv  zh_CN

$ ls /usr/share/man/man5 | wc -l
326
```

**`-w`**, *where*, prints the file a page is in instead of showing it. Pages are kept in **`/usr/share/man`**, one directory per section, **`man1`** to **`man8`**, each page compressed in a **`.gz`** file named after the page and its section. The `ls` page is filed as **`gnuls.1.gz`**, because this Ubuntu installs GNU's `ls` as `gnuls`, and `ls.1.gz` is a link to it. The two-letter directories, **`de`**, **`fr`**, **`ja`** and the others, hold translations, which `man` uses when your language is set to one of them; [[time-locales-and-desktops]] sets it.

**`|`**, a **pipe**, sends what the command on its left prints to the command on its right instead of the terminal: `ls` prints the names in `man5`, one per line since its output is not the terminal, and `wc -l` counts them, **326** pages of file formats. [[text-processing]] builds on pipes.

When there is no page, `man` says so and exits with **16**:

```console runnable
$ man nosuch
No manual entry for nosuch

$ echo $?
16

$ man 8 passwd
No manual entry for passwd in section 8

$ echo $?
16
```

**`No manual entry for nosuch`**: no section has the page. **`in section 8`**: a page for `passwd` exists, but not in the section asked for. `man`'s own page, `man man`, lists its exit statuses under EXIT STATUS, and for **16** it says: "At least one of the pages/files/keywords didn't exist or wasn't matched." A program can also be on the machine with no page, when whoever packaged it wrote none. Try `--help`, then `info`.

```mistakes
- **Opening the command when you wanted the file.** `man passwd` is the command; `man 5 passwd` is the format of `/etc/passwd`. Check with `whatis`.
- **Typing a synopsis's brackets.** `[OPTION]` means an option is optional; you type `-l`, not `[-l]`.
- **Reading every page top to bottom.** Read NAME and SYNOPSIS, then search for the option or word you need with `/`.
- **Stopping at the first match.** A word is often mentioned before the place that explains it. Press `n`.
- **Expecting a page for a builtin.** `man cd` finds none; use `help cd`.
- **Forgetting `q`.** The page is in `less`; nothing reaches the shell until you quit.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/reading-a-man-page`. `man` with no options opens its pager, which you read and quit; to keep what a page says, `man -P cat` prints it.

```task
id: man-find-sections
title: Find a page's section
goal: |
  In `~/lab/getting-started/reading-a-man-page`, write the section number of the manual page for the `useradd` command into `useradd.txt`, and the section number of the page for the format of `/etc/hosts` into `hosts.txt`. Each file holds a number alone.
setup: mkdir -p /home/learner/lab/getting-started/reading-a-man-page
hints:
  - '`whatis useradd hosts` prints each page with its section in brackets.'
  - '`echo 1 > useradd.txt` writes a number into a file.'
checks:
  - name: useradd.txt holds the section of useradd's page
    run: cat /home/learner/lab/getting-started/reading-a-man-page/useradd.txt
    expect: "8"
  - name: hosts.txt holds the section of the hosts file's page
    run: cat /home/learner/lab/getting-started/reading-a-man-page/hosts.txt
    expect: "5"
solution: |
  cd ~/lab/getting-started/reading-a-man-page
  whatis useradd hosts
  echo 8 > useradd.txt
  echo 5 > hosts.txt
```

```task
id: man-shadow-fields
title: Read a file format from its page
goal: |
  `/etc/shadow` has a manual page of its own, which says how many fields each of its lines has. Write that number into `~/lab/getting-started/reading-a-man-page/shadow-fields.txt`, as digits.
setup: mkdir -p /home/learner/lab/getting-started/reading-a-man-page
hints:
  - '`passwd(5)` points to the page for the shadow file in its SEE ALSO. It is in the same section.'
  - 'The DESCRIPTION says, early on, how many fields each line contains.'
checks:
  - name: shadow-fields.txt holds the number of fields in a line of /etc/shadow
    run: cat /home/learner/lab/getting-started/reading-a-man-page/shadow-fields.txt
    expect: "9"
solution: |
  cd ~/lab/getting-started/reading-a-man-page
  man -P cat 5 shadow > shadow-man.txt
  grep fields shadow-man.txt
  echo 9 > shadow-fields.txt
```

```task
id: man-group-directories
title: Use an option you found in a page
goal: |
  The button below makes `~/lab/getting-started/reading-a-man-page/mixed`, with two files and two directories. `ls`'s manual page has a long option that lists directories before files. Find it, and save what `ls` prints with it for `mixed` in `~/lab/getting-started/reading-a-man-page/order.txt`.
setup: |
  d=/home/learner/lab/getting-started/reading-a-man-page/mixed
  rm -rf "$d" && mkdir -p "$d/beta" "$d/delta"
  touch "$d/alpha.txt" "$d/gamma.txt"
hints:
  - 'In `man ls`, search with `/directories` and press `n` until an option comes up.'
  - 'Run it from `~/lab/getting-started/reading-a-man-page` with `mixed` as the argument, and send the output into `order.txt` with `>`.'
checks:
  - name: order.txt lists the two directories, then the two files
    run: cat /home/learner/lab/getting-started/reading-a-man-page/order.txt
    expect: |
      beta
      delta
      alpha.txt
      gamma.txt
solution: |
  cd ~/lab/getting-started/reading-a-man-page
  man -P cat ls > ls-man.txt
  grep directories ls-man.txt
  ls --group-directories-first mixed > order.txt
  cat order.txt
```
