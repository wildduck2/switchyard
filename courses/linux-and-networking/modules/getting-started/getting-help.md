---
id: getting-help
title: Getting help
summary: "Every command carries its own help. Read a program's --help and --version, a builtin's help, find the right page by description with whatis and apropos, read the long GNU manuals with info, and look in /usr/share/doc. Learn to read a usage line, and to keep a long help text in a file you can search."
minutes: 30
objectives:
  - Read a program's `--help` and `--version`, and what its usage line says
  - Get help on a builtin, such as `cd`, with `help`
  - Keep a long help text in a file and search it with `grep`
  - Find a command from what it does with `apropos`, or `man -k`, and see a page's one-line summary with `whatis`
  - Read a GNU manual with `info`, and move between its nodes
  - Find a package's own documentation in `/usr/share/doc`
sources:
  - title: "LPIC-1 objective 103.1: Work on the command line"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "GNU Coding Standards: --help and --version"
    url: https://www.gnu.org/prep/standards/html_node/Command_002dLine-Interfaces.html
  - title: "GNU Bash manual: Bash Builtins (help)"
    url: https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html
  - title: "apropos(1)"
    url: https://man7.org/linux/man-pages/man1/apropos.1.html
  - title: "whatis(1)"
    url: https://man7.org/linux/man-pages/man1/whatis.1.html
  - title: "GNU Texinfo: Stand-alone Info"
    url: https://www.gnu.org/software/texinfo/manual/info-stnd/info-stnd.html
resources:
  - title: "GNU coreutils manual"
    url: https://www.gnu.org/software/coreutils/manual/
    kind: reference
    note: "The manual `info coreutils` opens, on the web, with a page for every program in this module."
  - title: "The Linux Command Line, chapter 5: Working with Commands"
    url: https://linuxcommand.org/tlcl.php
    kind: book
    note: "type, help, --help, man, apropos, whatis and info, with more examples."
---

## Ask the command: --help

Almost every program prints a summary of how to use it when given **`--help`**:

```console runnable
$ mkdir -p ~/lab/getting-started/getting-help

$ cd ~/lab/getting-started/getting-help

$ mkdir --help
Usage: mkdir [OPTION]... DIRECTORY...
Create the DIRECTORY(ies), if they do not already exist.

Mandatory arguments to long options are mandatory for short options too.
  -m, --mode=MODE   set file mode (as in chmod), not a=rwx - umask
  -p, --parents     no error if existing, make parent directories as needed,
                    with their file modes unaffected by any -m option
  -v, --verbose     print a message for each created directory
  -Z                   set SELinux security context of each created directory
                         to the default type
      --context[=CTX]  like -Z, or if CTX is specified then set the SELinux
                         or SMACK security context to CTX
      --help        display this help and exit
      --version     output version information and exit

GNU coreutils online help: <https://www.gnu.org/software/coreutils/>
Report any translation bugs to <https://translationproject.org/team/>
Full documentation <https://www.gnu.org/software/coreutils/mkdir>
or available locally via: info '(coreutils) mkdir invocation'
```

The first line is the **usage line**, the shape of a command line `mkdir` accepts. Words in capitals are what you fill in, and the marks around them follow one convention:

- **`[OPTION]`**: square brackets mean optional. You may give options or none.
- **`...`** after a word: it may be repeated. **`DIRECTORY...`** has no brackets, so at least one directory is required, and more are allowed, as `mkdir x y` did in the last lesson but one.

Then each option, short form and long form on one line, with what it does:

- **`Mandatory arguments to long options are mandatory for short options too`**: `--mode=MODE` takes a value, so `-m` does too, written `-m 755` or `-m755`.
- **`-m, --mode=MODE`** sets the new directory's permissions, which [[users-and-permissions]] covers. **`-p`** and **`-v`** are the two from the last lesson but one.
- **`-Z`** and **`--context[=CTX]`** set an SELinux label, used on distributions such as Fedora, which [[system-security]] meets. The brackets in **`[=CTX]`** mean the value is optional.
- **`--help`** and **`--version`**: every GNU program has both.

The last four lines say where the full manual is: on the web, and on this machine with `info`, below. `--help` is for remembering an option; the manual is for learning the program. **`--version`** says which version you have, which matters when a guide was written for another:

```console runnable
$ mkdir --version
mkdir (GNU coreutils) 9.7
Packaged by Ubuntu (9.7-3ubuntu2.1)
Copyright (C) 2025 Free Software Foundation, Inc.
License GPLv3+: GNU GPL version 3 or later <https://gnu.org/licenses/gpl.html>.
This is free software: you are free to change and redistribute it.
There is NO WARRANTY, to the extent permitted by law.

Written by David MacKenzie.
```

**`mkdir (GNU coreutils) 9.7`**: the program, the package it comes from, and its version, the one the first lesson read from `uname --version`. Then who packaged it, its copyright, the licence from the last lesson, and its author.

Not every program follows GNU's habits. Some print their help for `-h` instead, some only for `help` as a word, and a few print nothing useful; the manual page in the next lesson covers those.

## Help for builtins: help

`cd` is part of Bash, not a program, so it has no file of its own and no manual page of its own. Bash's **`help`** builtin documents it, and `type` says which kind of command you have:

```console runnable
$ type mkdir cd
mkdir is hashed (/usr/bin/mkdir)
cd is a shell builtin

$ help cd
cd: cd [-L|[-P [-e]]] [-@] [dir]
    Change the shell working directory.
    
    Change the current directory to DIR.  The default DIR is the value of the
    HOME shell variable. If DIR is "-", it is converted to $OLDPWD.
    
    The variable CDPATH defines the search path for the directory containing
    DIR.  Alternative directory names in CDPATH are separated by a colon (:).
    A null directory name is the same as the current directory.  If DIR begins
    with a slash (/), then CDPATH is not used.
    
    If the directory is not found, and the shell option `cdable_vars' is set,
    the word is assumed to be  a variable name.  If that variable has a value,
    its value is used for DIR.
    
    Options:
      -L	force symbolic links to be followed: resolve symbolic
    		links in DIR after processing instances of `..'
      -P	use the physical directory structure without following
    		symbolic links: resolve symbolic links in DIR before
    		processing instances of `..'
      -e	if the -P option is supplied, and the current working
    		directory cannot be determined successfully, exit with
    		a non-zero status
      -@	on systems that support it, present a file with extended
    		attributes as a directory containing the file attributes
    
    The default is to follow symbolic links, as if `-L' were specified.
    `..' is processed by removing the immediately previous pathname component
    back to a slash or the beginning of DIR.
    
    Exit Status:
    Returns 0 if the directory is changed, and if $PWD is set successfully when
    -P is used; non-zero otherwise.
```

`type` finds **`mkdir`** in `/usr/bin` and calls **`cd`** a builtin, as in the last lesson. `help cd` starts with its usage line, **`cd [-L|[-P [-e]]] [-@] [dir]`**: **`|`** means one or the other, so `-L` or `-P`, and `-e` is allowed only inside the brackets that hold `-P`. Then what it does, and what you have met already, in the manual's words:

- **The default DIR is the value of the HOME shell variable**: a bare `cd` goes home. **If DIR is "-", it is converted to $OLDPWD**: `cd -` goes to the directory Bash keeps in that variable, the one you were in before.
- **`CDPATH`**: a list of directories `cd` also looks in for a relative name. It is empty unless you set it.
- **`-L`** and **`-P`**: `-L`, the default, keeps the path you took through a link, as `pwd` showed in the file tree lesson; `-P` goes to where the link really leads.
- **Exit Status**: `cd` returns 0 when it worked, and non-zero otherwise, as every command does.

`cd --help` prints the same text:

```console runnable
$ cd --help
cd: cd [-L|[-P [-e]]] [-@] [dir]
    Change the shell working directory.
…
```

`help -d`, *description*, gives one line per builtin:

```console runnable
$ help -d cd pwd type echo
cd - Change the shell working directory.
pwd - Print the name of the current working directory.
type - Display information about command type.
echo - Write arguments to the standard output.
```

`help` with no argument lists every builtin. The *standard output* in `echo`'s line is where a command prints, the terminal unless you send it elsewhere with `>`; [[text-processing]] starts there.

```quiz
id: help-builtin
question: Which command shows the documentation for Bash's cd?
options:
  - '`cd -h`'
  - text: '`help cd`'
    correct: true
  - '`info coreutils cd`'
  - '`/usr/bin/cd --help`'
explain: cd is a builtin, part of Bash, so Bash's help builtin documents it, and cd --help prints the same. There is no cd program in /usr/bin and none in coreutils, and -h is not one of its options.
```

## A long help text: keep it and search it

Some `--help` texts run past the screen. Keep the text in a file, count it and search it:

```console runnable
$ ls --help > ls-help.txt

$ wc -l ls-help.txt
137 ls-help.txt

$ head -n 8 ls-help.txt
Usage: ls [OPTION]... [FILE]...
List information about the FILEs (the current directory by default).
Sort entries alphabetically if none of -cftuvSUX nor --sort is specified.

Mandatory arguments to long options are mandatory for short options too.
  -a, --all                  do not ignore entries starting with .
  -A, --almost-all           do not list implied . and ..
      --author               with -l, print the author of each file
```

**137** lines is too many to read on one screen; `less ls-help.txt` pages through it as the last lesson did. The usage line is **`ls [OPTION]... [FILE]...`**: files are optional this time, and **(the current directory by default)** says what `ls` lists without one. **`-a`** and **`-A`** are the two from the file tree lesson, in their own words.

`grep` prints the lines of a file that contain a word, which finds an option when you know roughly what it does:

```console runnable
$ grep sort ls-help.txt
Sort entries alphabetically if none of -cftuvSUX nor --sort is specified.
  -c                         with -lt: sort by, and show, ctime (time of last
                             with -l: show ctime and sort by name;
                             otherwise: sort by ctime, newest first
  -r, --reverse              reverse order while sorting
  -S                         sort by file size, largest first
      --sort=WORD            change default 'name' sort to WORD:
      --time=WORD            select which timestamp used to display or sort;
                             with --sort=time, sort by WORD (newest first)
  -t                         sort by time, newest first; see --time
  -u                         with -lt: sort by, and show, access time;
                             with -l: show access time and sort by name;
                             otherwise: sort by access time, newest first
  -U                         do not sort directory entries
  -v                         natural sort of (version) numbers within text
  -X                         sort alphabetically by entry extension
```

Every line holding **`sort`**, and only those, so some descriptions are cut where the next line did not have the word. **`-r`**, **`-S`** and **`-t`** are the ones the file tree lesson used. **`-U`** does not sort at all, **`-v`** sorts `file2` before `file10`, and **`-X`** sorts by the name's ending. **`-c`** and **`-u`** sort by a file's other two times, which [[files-and-directories]] reads. [[patterns-and-structured-text]] covers `grep` properly.

A command that does not exist cannot help, and the shell says so as in the earlier lesson on running commands:

```console runnable
$ nosuch --help
bash: nosuch: command not found
```

## Finding the right page: whatis and apropos

The manual pages, which the next lesson reads, each start with a one-line summary. **`whatis`** prints the summaries for the names you give it:

```console runnable
$ whatis ls mkdir passwd
ls (1)               - list directory contents
mkdir (1)            - make directories
passwd (1)           - change user password
passwd (1ssl)        - OpenSSL application commands
passwd (5)           - the password file

$ whatis nosuchthing
nosuchthing: nothing appropriate.
```

Each line is a page: its name, its **section** in brackets, and the summary. Section **1** holds commands, so **`passwd (1)`** is the program that changes a password. **`passwd (5)`** is a different page in section 5, file formats: the account list `/etc/passwd` that the shell lesson read. **`1ssl`** is section 1 again, with a suffix for pages from OpenSSL, whose `openssl passwd` command has the same name. The next lesson opens a chosen section. **`nothing appropriate`** means no page has that name.

**`apropos`** searches the summaries for a word, which finds a command when you know what it should do but not its name. **`man -k`**, *keyword*, is the same search:

```console runnable
$ apropos tabs
expand (1)           - convert tabs to spaces
gnuexpand (1)        - convert tabs to spaces
gnuunexpand (1)      - convert spaces to tabs
tabs (1)             - set terminal tab stops
unexpand (1)         - convert spaces to tabs

$ man -k 'copy files'
cp (1)               - copy files and directories
cpio (1)             - copy files to and from archives
git-checkout-index (1) - Copy files from the index to the working tree
gnucp (1)            - copy files and directories
gnuinstall (1)       - copy files and set attributes
install (1)          - copy files and set attributes
```

`apropos tabs` finds **`expand`**, which turns tabs into spaces, its opposite **`unexpand`**, and **`tabs`**, which sets where the terminal's tab stops are. **`gnuexpand`** and **`gnuunexpand`** are the same programs under a second name: this Ubuntu installs the GNU tools as `gnu`-something and points the usual names at them, as the first lesson found with `uname` and `gnuuname`.

`man -k 'copy files'` searches for the phrase, quoted to keep it one argument, and ignores case, so it finds **`Copy files`** in `git-checkout-index` too. **`cp`** is the one from the last lesson but one; **`cpio`** and **`install`** copy files for archives and for installing programs. Both commands search only the summaries, not the pages, so try a few words if the first finds nothing.

## The GNU manuals: info

The GNU project writes its long manuals in Info, a format split into **nodes**, sections linked to one another. `mkdir --help` ended by naming one, `info '(coreutils) mkdir invocation'`: the node `mkdir invocation` in the manual `coreutils`. Open it:

```console runnable
$ info coreutils 'mkdir invocation'
```

`info` takes over the terminal as `less` does. In a terminal 80 columns wide and 18 lines tall:

```text
Next: mkfifo invocation,  Prev: ln invocation,  Up: Special file types

12.3 ‘mkdir’: Make directories
==============================

‘mkdir’ creates directories with the specified names.  Synopsis:

     mkdir [OPTION]... NAME...

   ‘mkdir’ creates each directory NAME in the order given.  It reports
an error if NAME already exists, unless the ‘-p’ option is given and
NAME is a directory.

   The program accepts the following options.  Also see *note Common
options::.

-----Info: (coreutils)mkdir invocation, 68 lines --Top--------------------------
Welcome to Info version 7.2.  Type H for help, h for tutorial.
```

- The top line links this node to its neighbours: **`Next: mkfifo invocation`**, **`Prev: ln invocation`**, and **`Up: Special file types`**, the chapter that holds it.
- **`12.3`** is its place in the manual, chapter 12, and the text explains `mkdir` at more length than `--help`.
- **`*note Common options::`** is a link to another node; move the cursor onto it with Tab and press Enter to follow it.
- The **status line** names the node, **`(coreutils)mkdir invocation`**, its length, **68 lines**, and where you are in it, **`Top`**. Under it, `info` says **Type H for help, h for tutorial**.

**n** goes to the next node:

```text
Next: mknod invocation,  Prev: mkdir invocation,  Up: Special file types

12.4 ‘mkfifo’: Make FIFOs (named pipes)
=======================================

‘mkfifo’ creates FIFOs (also called “named pipes”) with the specified
names.  Synopsis:

     mkfifo [OPTION] NAME...

   A “FIFO” is a special file type that permits independent processes to
communicate.  One process opens the FIFO file for writing, and another
for reading, after which data can flow as with the usual anonymous pipe
in shells or elsewhere.

   The program accepts the following options.  Also see *note Common
-----Info: (coreutils)mkfifo invocation, 37 lines --Top-------------------------

```

**12.4**, `mkfifo`, and its `Prev:` is now `mkdir invocation`. **u** goes up, to the chapter:

```text
(FIFOs), symbolic links, sockets, and so-called “special files”.

* Menu:

* link invocation::             Make a hard link via the link syscall
* ln invocation::               Make links between files.
* mkdir invocation::            Make directories.
* mkfifo invocation::           Make FIFOs (named pipes).
* mknod invocation::            Make block or character special files.
* readlink invocation::         Print value of a symlink or canonical file name\
.
* rmdir invocation::            Remove empty directories.
* unlink invocation::           Remove files via the unlink syscall



-----Info: (coreutils)Special file types, 32 lines --Bot------------------------

```

`Special file types` ends in a **`* Menu:`**, one line per node in the chapter, the `mkdir` and `mkfifo` nodes among them. **`Bot`** in the status line means you see the bottom of the node. Move to a menu line and press Enter to open it. **q** quits.

| Key | What it does |
| --- | --- |
| Space, Backspace | Next screen, previous screen, going on into the next node at the end of one |
| n, p, u | Next node, previous node, up to the node that holds this one |
| Tab, Enter | Move to the next link, follow it |
| l | Back to the node you were in before |
| `/text` then Enter | Search the manual |
| H | Every key `info` knows |
| q | Quit |

The Info manuals on this machine are in `/usr/share/info`:

```console runnable
$ ls /usr/share/info
bc.info.gz         dir                 find.info.gz  info-stnd.info.gz  screen.info-1.gz  screen.info-4.gz  screen.info.gz
coreutils.info.gz  dir.old             grep.info.gz  nano.info.gz       screen.info-2.gz  screen.info-5.gz  sed.info.gz
diffutils.info.gz  find-maint.info.gz  gzip.info.gz  rluserman.info.gz  screen.info-3.gz  screen.info-6.gz  wget.info.gz
```

One manual per program or package, compressed, **`.gz`**: `coreutils`, `grep`, `sed`, `find`, `gzip`, `nano` and the others, with **`screen`** split into seven files because it is long. **`info-stnd`** is the manual of `info` itself. **`dir`** is the directory of manuals that `info` shows when you run it with no argument, and **`dir.old`** is the copy kept when that list was last rebuilt. Bash's own manual is not here as Info on Ubuntu, but on the web, in the Bash manual this course links to.

## Documentation in /usr/share/doc

Each package may leave notes in **`/usr/share/doc/`** and its own name:

```console runnable
$ ls /usr/share/doc/bash
COMPAT.gz  NEWS.gz   RBASH             README.abs-guide    README.gz                     changelog.Debian.gz  inputrc.arrows
INTRO.gz   POSIX.gz  README.Debian.gz  README.commands.gz  README.md.bash_completion.gz  copyright
```

**`copyright`** is in every package's directory, with its licence. **`changelog.Debian.gz`** lists the changes Debian and Ubuntu made in each version, and **`NEWS.gz`** what each version of Bash added. **`README.Debian.gz`** holds notes on how this distribution set Bash up. **`RBASH`** explains the restricted shell from the shell lesson. The **`.gz`** files are compressed: `zcat` prints one uncompressed.

```console runnable
$ wc -l /usr/share/doc/bash/RBASH
54 /usr/share/doc/bash/RBASH

$ zcat /usr/share/doc/bash/INTRO.gz > intro.txt

$ head -n 7 intro.txt
		       BASH - The Bourne-Again Shell

Bash is the shell, or command language interpreter, that will appear
in the GNU operating system.  Bash is an sh-compatible shell that
incorporates useful features from the Korn shell (ksh) and C shell
(csh).  It is intended to conform to the IEEE POSIX P1003.2/ISO 9945.2
Shell and Tools standard.  It offers functional improvements over sh
```

**`RBASH`** is plain text, 54 lines, readable with `less`. `zcat` uncompresses **`INTRO.gz`** into `intro.txt`, and its first lines say what Bash is: a shell that runs `sh`'s scripts, takes features from two other shells, `ksh` and `csh`, and follows the POSIX standard. `zless` pages through a compressed file directly.

Where to look, in order:

| Source | For | How |
| --- | --- | --- |
| `--help` | A program's options | `ls --help` |
| `help` | Bash's builtins | `help cd` |
| The manual pages | The full reference for a command or a file | `man ls`, the next lesson |
| `whatis`, `apropos` | Which page, or which command | `apropos tabs` |
| Info | GNU's long manuals, with examples | `info coreutils` |
| `/usr/share/doc` | Notes from the package and the distribution | `ls /usr/share/doc/bash` |

The web comes after these: a page on this machine describes the version you have, which a guide written for another system may not.

```mistakes
- **Running `man` on a builtin.** Builtins have no page of their own; `man cd` says `No manual entry for cd`, and `man bash` is very long. Use `help cd`.
- **Reading past the usage line.** It says what is optional, `[ ]`, what repeats, `...`, and what is required. Read it first.
- **Expecting `-h` to mean help.** For GNU programs `-h` is often something else: `ls -h` prints sizes for people, `du -h` and `df -h` too. `--help` is the safe one.
- **Giving up when `apropos` finds nothing.** It searches only the one-line summaries. Try another word: `apropos copy` instead of `apropos duplicate`.
- **Trusting a guide over the machine.** Options change between versions. `--version` says which one you have.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/getting-started/getting-help`.

```task
id: help-wc-longest
title: Find an option in --help
goal: |
  The button below makes `~/lab/getting-started/getting-help/poem.txt`. `wc` has an option that prints the length of the longest line. Find it in `wc --help`, and save what it prints for `poem.txt` in `longest.txt`, in the same directory.
setup: |
  d=/home/learner/lab/getting-started/getting-help
  mkdir -p "$d"
  printf '%s\n' 'roses in the garden' 'rain on the window glass' 'tea' > "$d/poem.txt"
hints:
  - '`wc --help` lists every option; the one you want prints the maximum line length, which it calls the display width.'
  - '`grep line` on a saved copy of the help narrows it down.'
checks:
  - name: longest.txt holds the length of poem.txt's longest line
    run: cat /home/learner/lab/getting-started/getting-help/longest.txt
    match: '24( .*poem\.txt)?'
solution: |
  cd ~/lab/getting-started/getting-help
  wc --help > wc-help.txt
  grep line wc-help.txt
  wc -L poem.txt > longest.txt
  cat longest.txt
```

```task
id: help-head-bytes
title: Count bytes instead of lines
goal: |
  The button below makes `~/lab/getting-started/getting-help/code.txt`. `head --help` lists an option that counts bytes instead of lines. Use it to write the first 5 bytes of `code.txt` into `prefix.txt`, in the same directory.
setup: |
  d=/home/learner/lab/getting-started/getting-help
  mkdir -p "$d"
  printf 'ABCDE-12345-XYZ\n' > "$d/code.txt"
hints:
  - '`head --help` names the option that prints the first NUM bytes.'
  - '`-n 5` counts lines; the byte option takes its number the same way.'
checks:
  - name: prefix.txt holds the first five bytes of code.txt
    run: cat /home/learner/lab/getting-started/getting-help/prefix.txt
    expect: ABCDE
solution: |
  cd ~/lab/getting-started/getting-help
  head --help
  head -c 5 code.txt > prefix.txt
  cat prefix.txt
```

```task
id: help-apropos-tabs
title: Find a command by what it does
goal: |
  The button below makes `~/lab/getting-started/getting-help/table.txt`, with tabs between its columns. One command converts tabs to spaces. Find it with `apropos`, and use it, with no options, to write `spaces.txt` from `table.txt`, in the same directory.
setup: |
  d=/home/learner/lab/getting-started/getting-help
  mkdir -p "$d"
  printf 'name\tcity\tage\nAda\tLeeds\t36\nBen\tYork\t41\n' > "$d/table.txt"
hints:
  - '`apropos tabs` lists the pages whose summaries mention tabs.'
  - 'The command takes the file as its argument, and `>` sends its output into `spaces.txt`.'
checks:
  - name: spaces.txt has no tabs left
    run: grep -c "$(printf '\t')" /home/learner/lab/getting-started/getting-help/spaces.txt
    expect: "0"
  - name: spaces.txt is table.txt with each tab turned into spaces
    run: cd /home/learner/lab/getting-started/getting-help && expand table.txt | cmp -s - spaces.txt && echo same
    expect: same
solution: |
  cd ~/lab/getting-started/getting-help
  apropos tabs
  expand table.txt > spaces.txt
  cat -A spaces.txt
```
