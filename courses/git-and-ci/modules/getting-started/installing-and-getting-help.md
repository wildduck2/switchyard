---
id: installing-and-getting-help
title: Installation, versions and help
summary: "Git is not one program: it is a folder of 173 of them, from four Ubuntu packages, and git version --build-options says how yours was built, down to which SHA-1 it uses. Then the three ways to get help - git help -a for everything it ships, git help -g for the concept guides, git commit -h for a usage line and git help commit for the manual page - all of them files on this disk, none of them needing the network."
minutes: 30
objectives:
  - Find where Git is installed, which packages it came from, and what else was packaged away from it
  - Read every field of git version --build-options
  - List everything this Git ships with git help -a, and read the groups it prints them in
  - Find a command's options with -h and its manual page with git help, and move around the pager
  - Say which help is on this disk and which needs the internet
sources:
  - title: "Pro Git, 1.5 Installing Git"
    url: https://git-scm.com/book/en/v2/Getting-Started-Installing-Git
  - title: "Pro Git, 1.7 Getting Help"
    url: https://git-scm.com/book/en/v2/Getting-Started-Getting-Help
  - title: "git-help"
    url: https://git-scm.com/docs/git-help
  - title: "git-version"
    url: https://git-scm.com/docs/git-version
  - title: "git(1)"
    url: https://git-scm.com/docs/git
resources:
  - title: "Git downloads"
    url: https://git-scm.com/downloads
    kind: docs
    note: "The installers and package commands for every platform, kept current by the project itself."
  - title: "Git release notes"
    url: https://github.com/git/git/tree/master/Documentation/RelNotes
    kind: reference
    note: "What changed in each release, in Git's own words. The place to check whether a command you read about exists in your version."
  - title: "Ubuntu package: git"
    url: https://packages.ubuntu.com/search?keywords=git&searchon=names&exact=1
    kind: reference
    note: "Which Ubuntu release ships which Git, and which files each of the git-* packages installs."
  - title: "SHA-1 collision detection"
    url: https://github.com/cr-marcstevens/sha1collisiondetection
    kind: article
    note: "The SHA1_DC in your build options: a SHA-1 that refuses to hash the kind of input used in collision attacks."
---

## Git is already installed here

"If you want to install the basic Git tools on Linux via a binary installer, you can generally do so through the package management tool that comes with your distribution" (Pro Git, *Installing Git*). On this machine that has happened already, and the first question is always where:

```console runnable
$ command -v git
/usr/bin/git
```

`command -v` is the shell's own answer to "what would run if I typed this": the first `git` on your `PATH`. On a machine with two Gits — a distribution's and a newer one in `/usr/local/bin` — this is how you find out which one you have been using.

```console runnable
$ git --version
git version 2.53.0
```

That number matters more in Git than in most tools, because commands and options arrive in releases and the manual you read online is the newest one. [[maintenance-and-integrity]] and [[refs-and-storage]] both have lessons about features newer than many installed Gits, and they say so.

On Ubuntu, Git arrives as several packages, and which ones you have decides what your Git can do:

```console runnable
$ dpkg-query -W -f="\${Package} \${Version}\n" git git-man git-lfs git-filter-repo git-email
git 1:2.53.0-1ubuntu1
git-email 1:2.53.0-1ubuntu1
git-filter-repo 2.47.0-3
git-lfs 3.7.1-1
git-man 1:2.53.0-1ubuntu1
```

`dpkg-query -W` prints what is installed, with `-f` choosing the fields. Five packages:

- **`git`** is the program and its built-in commands.
- **`git-man`** is the manual pages, which the rest of this lesson reads. A machine without it has a Git whose `git help` fails.
- **`git-email`** is `git send-email` alone, in Perl, split out because it pulls in Perl's mail libraries ([[email-and-patches]] uses it).
- **`git-lfs`** and **`git-filter-repo`** are not part of Git at all. They are separate projects, with their own version numbers, that Git finds and runs as if they were its own ([[monorepo-operations]], [[migration-and-history-repair]]).

Your sandbox has these because the course asked for them. On your own machine, `sudo apt install git` gives you the first two, and the rest are installed when you need them. Pro Git lists the command for every platform — `sudo dnf install git-all` on Fedora, Homebrew or the Xcode command line tools on macOS, the installer from git-scm.com on Windows — and the *Installing from Source* section for when a distribution's Git is too old.

### Git is a folder of programs

```console runnable
$ git --exec-path
/usr/lib/git-core
```

```console runnable
$ ls /usr/lib/git-core | head -12
git
git-add
git-am
git-annotate
git-apply
git-archive
git-backfill
git-bisect
git-blame
git-branch
git-bugreport
git-bundle
```

```console runnable
$ ls /usr/lib/git-core | wc -l
173
```

`git --exec-path` prints the folder Git runs its subcommands from, and there are 173 files in it. Typing `git add` runs `git-add` from that folder; this is the whole of Git's subcommand mechanism, and it is why anything named `git-something` on your `PATH` becomes a Git subcommand.

Most of those files are not separate programs:

```console runnable
$ ls -l /usr/lib/git-core/git-add /usr/lib/git-core/git-send-email
lrwxrwxrwx 1 root root     3 Mar  2  2026 /usr/lib/git-core/git-add -> git
-rwxr-xr-x 1 root root 71397 Mar  2  2026 /usr/lib/git-core/git-send-email
```

`git-add` is a **symbolic link** to `git`: the `l` at the start of the mode, and the arrow. Most commands are built into the one binary, which looks at the name it was called by. `git-send-email` is a real file of 71397 bytes, a Perl script, because it was never built in. The distinction explains an error you will meet one day: a missing built-in means a broken installation, while a missing `git-send-email` just means a package is not installed.

### How your Git was built

```console runnable
$ git version --build-options
git version 2.53.0
cpu: aarch64
no commit associated with this build
sizeof-long: 8
sizeof-size_t: 8
shell-path: /bin/sh
rust: disabled
gettext: enabled
libcurl: 8.18.0
zlib: 1.3.1
SHA-1: SHA1_DC
SHA-256: SHA256_BLK
default-ref-format: files
default-hash: sha1
```

This is the output to paste into a bug report, and every line says something:

- **`cpu: aarch64`** — the processor it was built for. Your sandbox is a 64-bit Arm machine.
- **`no commit associated with this build`** — it was built from a release tarball, not from a clone, so there is no commit of Git's own history to name. A Git built from source says which commit it is.
- **`sizeof-long: 8`**, **`sizeof-size_t: 8`** — 64-bit, which is what lets Git handle files and packs over 2 GiB.
- **`shell-path: /bin/sh`** — the shell Git runs its own scripts and your hooks with ([[hooks-and-policy]]).
- **`rust: disabled`** — recent Git can be built with some parts in Rust; this one was not.
- **`gettext: enabled`** — messages can be translated. This is why `LANG` changes Git's output, and why scripts that read Git's words set `LC_ALL=C` ([[debugging-and-automation]]).
- **`libcurl: 8.18.0`** — the library used for HTTP and HTTPS. No libcurl, no HTTP remotes ([[protocols-and-negotiation]]).
- **`zlib: 1.3.1`** — the compression every object is stored with.
- **`SHA-1: SHA1_DC`** — not plain SHA-1: a version that detects the structure used in collision attacks and refuses the input, so a crafted pair of objects cannot be slipped into a repository unnoticed.
- **`SHA-256: SHA256_BLK`** — the implementation used by repositories created with SHA-256 names.
- **`default-ref-format: files`** — new repositories store their branches as files under `.git/refs`. The other format is `reftable`, and [[refs-and-storage]] converts a repository between them.
- **`default-hash: sha1`** — new repositories name objects with SHA-1, the default you saw in the previous lesson.

## What this Git can do

```console runnable
$ git help -a | head -14
See 'git help <command>' to read about a specific subcommand

Main Porcelain Commands
   add                     Add file contents to the index
   am                      Apply a series of patches from a mailbox
   archive                 Create an archive of files from a named tree
   backfill                Download missing objects in a partial clone
   bisect                  Use binary search to find the commit that introduced a bug
   branch                  List, create, or delete branches
   bundle                  Move objects and refs by archive
   checkout                Switch branches or restore working tree files
   cherry-pick             Apply the changes introduced by some existing commits
   citool                  Graphical alternative to git-commit
   clean                   Remove untracked files from the working tree
…
```

`git help -a` lists everything this Git ships, with one line of description each. It is long:

```console runnable
$ git help -a | grep -c "^   "
172
```

A hundred and seventy-two entries. This course has a lesson for all but eighteen of them, and says why for each of those. The listing is not a flat list, though — Git groups it, and the groups tell you what kind of thing each command is:

```console runnable
$ git help -a | grep "^[A-Z]"
See 'git help <command>' to read about a specific subcommand
Main Porcelain Commands
Ancillary Commands / Manipulators
Ancillary Commands / Interrogators
Interacting with Others
Low-level Commands / Manipulators
Low-level Commands / Interrogators
Low-level Commands / Syncing Repositories
Low-level Commands / Internal Helpers
User-facing repository, command and file interfaces
Developer-facing file formats, protocols and other interfaces
External commands
```

- **Main Porcelain** is the daily set: `add`, `commit`, `log`, `merge`, `rebase`.
- **Ancillary** commands are the rest of the user-facing ones, split into those that change something (**Manipulators**) and those that only look (**Interrogators**).
- **Interacting with Others** is everything that talks to another system: `send-email`, `request-pull`, and the bridges to CVS, Subversion and Perforce.
- **Low-level Commands**, which Git's own documentation calls **plumbing**, are the pieces the porcelain is built from: `cat-file` and `hash-object` from the previous lesson live here. [[index-and-tree-plumbing]] and [[git-internals]] are built on this group.
- **Internal Helpers** are not for you to run; they exist for Git's own scripts.
- The last two groups are not commands at all: they are **manual pages** about formats and interfaces, such as `gitattributes` or `gitprotocol-v2`.
- **External commands** is the group that proves the mechanism:

```console runnable
$ git help -a | sed -n "/^External commands/,$p"
External commands
   filter-repo
   lfs
```

`sed -n "/PATTERN/,$p"` prints from the first matching line to the end of the input. These two have no description, because Git knows nothing about them beyond their file names: they are `git-filter-repo` and `git-lfs`, found on your `PATH`. Write a script called `git-standup`, make it executable, put it on your `PATH`, and `git standup` works and appears in this list. [[debugging-and-automation]] writes one.

### The concept guides

```console runnable
$ git help -g
The Git concept guides are:
   core-tutorial    A Git core tutorial for developers
   credentials      Providing usernames and passwords to Git
   cvs-migration    Git for CVS users
   diffcore         Tweaking diff output
   everyday         A useful minimum set of commands for Everyday Git
   faq              Frequently asked questions about using Git
   glossary         A Git Glossary
   namespaces       Git namespaces
   remote-helpers   Helper programs to interact with remote repositories
   submodules       Mounting one repository inside another
   tutorial         A tutorial introduction to Git
   tutorial-2       A tutorial introduction to Git: part two
   workflows        An overview of recommended workflows with Git

'git help -a' and 'git help -g' list available subcommands and some
concept guides. See 'git help <command>' or 'git help <concept>'
to read about a specific subcommand or concept.
See 'git help git' for an overview of the system.
```

Thirteen guides, each a manual page about an idea rather than a command, and each already on your disk. Three of them are worth reading beside this course: **`git help everyday`** is the minimum set of commands, **`git help glossary`** defines every word Git's messages use, and `git help revisions`, which is not in this list but is a manual page all the same, is the complete grammar for naming commits — `HEAD^`, `HEAD~1`, `main@{yesterday}` and the rest. [[inspecting-history]] works through it.

## Reading one command's help

"If you ever need help while using Git, there are three equivalent ways to get the comprehensive manual page (manpage) help for any of the Git commands" (Pro Git, *Getting Help*): `git help <verb>`, `git <verb> --help`, and `man git-<verb>`. There is also a shorter one: "if you don't need the full-blown manpage help, but just need a quick refresher on the available options for a Git command, you can ask for the more concise help output with the `-h` option" (Pro Git).

Start with the short one, because it is the one you will use ten times a day:

```console runnable
$ git commit -h
usage: git commit [-a | --interactive | --patch] [-s] [-v] [-u[<mode>]] [--amend]
                  [--dry-run] [(-c | -C | --squash) <commit> | --fixup [(amend|reword):]<commit>]
                  [-F <file> | -m <msg>] [--reset-author] [--allow-empty]
                  [--allow-empty-message] [--no-verify] [-e] [--author=<author>]
                  [--date=<date>] [--cleanup=<mode>] [--[no-]status]
                  [-i | -o] [--pathspec-from-file=<file> [--pathspec-file-nul]]
                  [(--trailer <token>[(=|:)<value>])...] [-S[<keyid>]]
                  [--] [<pathspec>...]

    -q, --[no-]quiet      suppress summary after successful commit
    -v, --[no-]verbose    show diff in commit message template

Commit message options
    -F, --[no-]file <file>
                          read message from file
    --[no-]author <author>
                          override author for commit
…
    --[no-]amend          amend previous commit
…
```

`-h` prints a usage line and every option, to the terminal, with no pager. Three things to read in it: square brackets mean optional, `|` means "one of these", and `--[no-]quiet` means both `--quiet` and `--no-quiet` exist, which is how you turn off anything a configuration file switched on.

The long form is the manual page:

```console runnable
$ git help commit
GIT-COMMIT(1)                      Git Manual                     GIT-COMMIT(1)

NAME
       git-commit - Record changes to the repository

SYNOPSIS
       git commit [-a | --interactive | --patch] [-s] [-v] [-u[<mode>]] [--amend]
…

DESCRIPTION
       Create a new commit containing the current contents of the index and the
       given log message describing the changes. The new commit is a direct
       child of HEAD, usually the tip of the current branch, and the branch is
       updated to point to it (unless no branch is associated with the working
       tree, in which case HEAD is "detached" as described in git-checkout(1)).
…
```

This one opens in a **pager**, `less`, so it does not scroll past you. The keys worth knowing, because every manual page in this course uses them:

- **Space** and **b** move a screen forward and back; arrow keys move a line.
- **/word** searches forward, then **n** for the next hit and **N** for the previous. This is how you find an option in a page that is hundreds of lines long.
- **g** and **G** go to the start and the end.
- **q** quits.

To pipe a manual page instead of reading it, tell Git not to use a pager: `GIT_PAGER=cat git help commit | grep -- "--amend"`. [[environments-and-editors]] covers the pager, its configuration and `core.pager`.

Three things in a Git manual page are not obvious:

- **Every option is spelled out**, including defaults. `git help commit` is 700 lines because `commit` has sixty options.
- **`git-checkout(1)`** and friends are cross-references: the name of another page and its section. Read them with `git help checkout`.
- **The CONFIGURATION section** at the end of many pages lists the settings that change that command. The full list is a page of its own:

```console runnable
$ git help -c | wc -l
979
```

```console runnable
$ git help -c | grep -E "^(user\.name|user\.email|core\.editor|init\.defaultBranch)$"
core.editor
init.defaultBranch
user.email
user.name
```

`git help -c` prints the name of every configuration variable this Git understands, 979 of them, which is the list the shell's completion uses. Those four are the ones the next lesson sets.

### All of this is on the disk

```console runnable
$ man -w git-commit
/usr/share/man/man1/git-commit.1.gz
```

`man -w` prints the file a manual page comes from instead of showing it. It is a compressed file in `/usr/share/man`, installed by `git-man`, and nothing in this section needed the network: `-h`, `git help`, `git help -g`, `git help -c` and the guides all work on a machine that has never been online. That matters more than it sounds. Git's own documentation is complete, it matches the version you have — not the newest release — and it is always available.

The internet has two things it does not: Pro Git, which is this course's other source, and other people. Pro Git's *Getting Help* names the Libera.Chat IRC channels `#git` and `#git-devel`, and Stack Overflow's `git` tag. They are worth knowing about, and they are not where you look first.

```quiz
id: dash-h-vs-help
question: You want to remind yourself of the flag that amends the last commit, without leaving the terminal or reading 700 lines. Which do you run?
options:
  - "`git help commit`"
  - text: "`git commit -h`"
    correct: true
  - "`man git`"
  - "`git help -g`"
explain: "`-h` prints the usage line and every option straight to the terminal, with no pager. `git help commit` opens the full manual page, which is the right tool when you need the explanation rather than the spelling."
```

```quiz
id: external-commands
question: Why do `filter-repo` and `lfs` appear in `git help -a` under *External commands*, with no description?
options:
  - They are new built-in commands
  - text: They are programs named git-* on the PATH, which Git runs as subcommands though it knows nothing else about them
    correct: true
  - They are aliases in the configuration
  - They are manual pages, not commands
explain: "Git's subcommand mechanism is the file name: typing `git lfs` runs `git-lfs` from the PATH. Git prints no description because the descriptions come from its own command list, which these are not in."
```

```quiz
id: help-offline
question: Which of these needs the internet on a fresh Ubuntu machine with `git` and `git-man` installed?
options:
  - "`git help commit`"
  - "`git help -g`"
  - "`git log -h`"
  - text: None of them
    correct: true
explain: Git's manual pages and its help listings are files installed with the packages. They match your version exactly, and they work offline.
```

```mistakes
- **"Git is one program."** It is a folder of 173 files, most of them links to one binary, plus anything named `git-*` on your `PATH`. That is why a subcommand can be missing while Git works.
- **Assuming `git help <command>` reads the website.** It reads a manual page installed on the machine, for your version. The website documents the newest release, which is why a flag in the docs can be missing in your Git.
- **Reading the newest documentation for an older Git.** Check `git --version` first, and the release notes if a command you read about is missing.
- **Thinking the distribution's packages are all of Git.** `git send-email`, LFS and `filter-repo` are packaged separately on Ubuntu; a command "missing" is often a package not installed.
- **Being stuck in the pager.** `q` quits, `/` searches, `n` repeats the search. Or set `GIT_PAGER=cat` for one command and pipe the output.
- **Using `git help -a` as a reference.** It is a list of names, one line each. The names are a starting point for `-h` and `git help`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**.

```task
id: where-git-lives
title: Report the Git on this machine
goal: |
  Write three lines into `~/lab/getting-started/installing-and-getting-help/git-here.txt`, in this order and nothing else:

  1. the full path of the `git` program that runs when you type `git`
  2. the folder Git runs its subcommands from
  3. the version, exactly as Git prints it

  Create the folder first with `mkdir -p ~/lab/getting-started/installing-and-getting-help`.
hints:
  - "`command -v git` answers the first one."
  - "`git --exec-path` answers the second, and `git --version` the third, word for word."
checks:
  - name: The three lines are the path, the exec path and the version
    run: test "$(cat /home/learner/lab/getting-started/installing-and-getting-help/git-here.txt)" = "$(printf '%s\n%s\n%s' "$(command -v git)" "$(git --exec-path)" "$(git --version)")" && echo same
    expect: same
solution: |
  mkdir -p /home/learner/lab/getting-started/installing-and-getting-help
  cd /home/learner/lab/getting-started/installing-and-getting-help
  command -v git > git-here.txt
  git --exec-path >> git-here.txt
  git --version >> git-here.txt
  cat git-here.txt
```

```task
id: read-the-groups
title: Read one group out of the listing
goal: |
  Using `git help -a`, write the names Git lists under **Interacting with Others** into `~/lab/getting-started/installing-and-getting-help/others.txt`: one name per line, in the order Git prints them, with no descriptions and nothing else.
hints:
  - "The group's heading starts at the beginning of a line; every entry under it begins with three spaces."
  - "`sed -n '/^Interacting with Others/,/^[A-Z]/p'` prints that block, and `awk '{print $1}'` keeps the first word of each line."
checks:
  - name: The file holds that group's ten names, in order
    run: test "$(cat /home/learner/lab/getting-started/installing-and-getting-help/others.txt)" = "$(git help -a | awk '/^Interacting with Others/{f=1;next} /^[A-Z]/{f=0} f&&/^   /{print $1}')" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/installing-and-getting-help
  git help -a | awk '/^Interacting with Others/{f=1;next} /^[A-Z]/{f=0} f&&/^   /{print $1}' > others.txt
  cat others.txt
```

```task
id: find-the-option
title: Find an option in the manual
goal: |
  `git log` can show only the commits whose message matches a pattern. Find that option in the manual, and write its name — the long form, with its two dashes and without any value — into `~/lab/getting-started/installing-and-getting-help/option.txt`.
hints:
  - "`git help log` opens the manual page in a pager; `/message` searches for a word, and `n` moves to the next hit."
  - "To search without the pager: `GIT_PAGER=cat git help log | grep -n \"log message\"`."
checks:
  - name: The file names the option that filters by message
    run: cat /home/learner/lab/getting-started/installing-and-getting-help/option.txt
    expect: "--grep"
  - name: That option really is in the manual page
    run: test -s /home/learner/lab/getting-started/installing-and-getting-help/option.txt && GIT_PAGER=cat git help log | grep -c -- "$(cat /home/learner/lab/getting-started/installing-and-getting-help/option.txt)=<pattern>"
    match: '[1-9][0-9]*'
solution: |
  mkdir -p /home/learner/lab/getting-started/installing-and-getting-help
  cd /home/learner/lab/getting-started/installing-and-getting-help
  GIT_PAGER=cat git help log | grep -n "log message"
  echo "--grep" > option.txt
```
