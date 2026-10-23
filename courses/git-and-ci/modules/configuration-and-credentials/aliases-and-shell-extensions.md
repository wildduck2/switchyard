---
id: aliases-and-shell-extensions
title: "Aliases and shell extensions"
summary: "An alias is a name for a command you type too often, and Git has two kinds: one that expands into another Git command, and one beginning with an exclamation mark that runs a shell command instead. Beside them sits a third way to add a command — a program called git-something on your PATH. This lesson builds all three, watches the expansion happen, meets the trap that catches every shell alias once, and lists what Git thinks it can run."
minutes: 65
objectives:
  - "Define a plain alias with git config set alias.<name> and see extra arguments appended to it"
  - "Choose the scope an alias lives in, and read it back with its origin"
  - "Explain why an alias cannot shadow a built-in command"
  - "Watch an alias expand with GIT_TRACE=1"
  - "Write a shell alias with ! and use GIT_PREFIX to find where the learner was standing"
  - "Avoid the positional-argument trap with the shell function idiom"
  - "Add a command by putting a git-<name> program on PATH, and locate git --exec-path"
  - "List what Git can run with git --list-cmds and git help -a"
sources:
  - title: "git-config(1), alias.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-aliasexpr
  - title: "git(1), command discovery and --exec-path"
    url: https://git-scm.com/docs/git
  - title: "Pro Git, Git Aliases"
    url: https://git-scm.com/book/en/v2/Git-Basics-Git-Aliases
resources:
  - title: "githooks(5)"
    url: https://git-scm.com/docs/githooks
    kind: reference
    note: "The other place Git runs code you wrote; unlike an alias it runs without being asked."
  - title: "git-help(1)"
    url: https://git-scm.com/docs/git-help
    kind: reference
    note: "What -a, -g and --config list, and where the man pages come from."
  - title: "Pro Git, An Example Git-Enforced Policy"
    url: https://git-scm.com/book/en/v2/Customizing-Git-An-Example-Git-Enforced-Policy
    kind: book
    note: "A longer worked example of scripting around Git, for when an alias grows past one line."
---

## A name for a command

An alias is a configuration setting like any other. The key is `alias.<name>`, the value is what `git <name>` should mean, and the only thing that makes it special is where Git looks for it: before it gives up on a word it does not recognise.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/aliases/book

$ ls -1 ..
book
tools

$ git log --oneline --no-decorate
754d823 Write down the oven time
dbdc0bf Add the stall list
37873ef Start the yard book

$ git --list-cmds=alias

$ git config get --all --show-names --regexp "^alias\."
```

A repository, a directory of tools beside it, and no aliases yet. `git --list-cmds=alias` is the command that answers "what aliases does Git see from here"; it prints nothing, and `git config get` on the `alias.` section finds nothing to print.

## The plain kind

```console runnable
$ git config set --local alias.lg "log --oneline --no-decorate"

$ git lg
754d823 Write down the oven time
dbdc0bf Add the stall list
37873ef Start the yard book

$ git lg -1
754d823 Write down the oven time

$ git lg --author="Day Baker" -1 -- stalls.md
754d823 Write down the oven time

$ git config get --show-origin alias.lg
file:.git/config	log --oneline --no-decorate

$ git --list-cmds=alias
lg
```

`git lg` is now `git log --oneline --no-decorate`, and anything typed after the alias is appended to the expansion. That is the whole rule for a plain alias: textual substitution at the front, your arguments at the back. It means an alias can set the options and leave the subject to you, which is what makes `lg` worth having — `git lg -1`, `git lg --author=... -- stalls.md` and `git lg --graph` all work without being written down anywhere.

The value is stored as plain text, so `git config get` reads it back as it was written, and `--show-origin` says which file it came from.

## Where an alias lives

```console runnable
$ git config set --global alias.unstage "restore --staged"

$ git config get --show-scope --show-origin alias.unstage
global	file:/home/learner/.gitconfig	restore --staged

$ touch spare.md

$ git add spare.md

$ git status --short
A  spare.md

$ git unstage spare.md

$ git status --short
?? spare.md

$ rm spare.md
```

An alias obeys the scopes from this module's first lesson exactly like any other setting. A local one belongs to the repository and travels nowhere; a global one follows the account into every repository, which is where the small habitual ones belong.

`unstage` is the classic global alias. `git restore --staged` is the modern spelling and it is three words longer than the thing it does.

## What an alias cannot do

```console runnable
$ git config set --local alias.log "log --oneline"

$ git log -1
commit 754d823554666fb22a0a268a07b175285de234ce
Author: Day Baker <day@yard.example>
Date:   Tue Sep 22 07:00:00 2026 +0000

    Write down the oven time

$ git config unset --local alias.log

$ git config set --local alias.co switch

$ git co -q -c autumn

$ git branch --show-current
autumn

$ git co -q main
```

Setting `alias.log` does nothing at all. Git looks for a built-in command first, finds `log`, and never consults the alias — no warning, no error, just a setting that sits in the file doing nothing. If an alias seems to be ignored, the first question is whether its name is already a command.

Shortening a command is fine, because the short name is not taken: `co` for `switch` works, and so would `co` for `checkout`. What you cannot do is change what an existing name means.

## Watching it happen

```console runnable
$ GIT_TRACE=1 git lg -1 2>&1 | head -6
09:40:52.038605 git.c:808               trace: exec: git-lg -1
09:40:52.038616 run-command.c:673       trace: run_command: git-lg -1
09:40:52.038646 git.c:447               trace: alias expansion: lg => log --oneline --no-decorate
09:40:52.038651 git.c:882               trace: exec: git log --oneline --no-decorate -1
09:40:52.038652 run-command.c:673       trace: run_command: git log --oneline --no-decorate -1
09:40:52.038654 run-command.c:765       trace: start_command: /usr/lib/git-core/git log --oneline --no-decorate -1
```

`GIT_TRACE=1` prints what Git does to run your command. The interesting line is the third: Git first tries to run `git-lg`, fails to find it, expands the alias, and then runs the real command with your arguments on the end. The order is the explanation for everything above — the expansion happens after the built-in lookup, which is why an alias cannot shadow one.

## The shell kind

An alias whose value begins with `!` is handed to the shell instead of to Git.

```console runnable
$ git config set --local alias.where '!pwd; echo prefix=$GIT_PREFIX'

$ git config get alias.where
!pwd; echo prefix=$GIT_PREFIX

$ git where
/home/learner/lab/configuration-and-credentials/aliases/book
prefix=

$ cd notes

$ git where
/home/learner/lab/configuration-and-credentials/aliases/book
prefix=notes/

$ cd ..
```

Two things to notice.

The `!` is not part of the command; it is the marker that says "shell, not Git". Everything after it is a shell command line, so pipes, `&&`, semicolons and variables all work.

The shell command runs from the top of the working tree, not from where you were standing. That is deliberate — it makes an alias behave the same wherever it is run from — but it means a relative path typed on the command line will not point where the learner meant. `GIT_PREFIX` is the way back: Git sets it to the path from the top of the tree down to the directory you ran the command in, with a trailing slash, and empty when you were already at the top.

## The trap

```console runnable
$ git config set --local alias.first '!echo first=$1; echo all:'

$ git first stalls.md yard.md
first=stalls.md
all: stalls.md yard.md

$ git config set --local alias.lastof '!f() { git log --oneline --no-decorate -1 -- "$1"; }; f'

$ git lastof stalls.md
754d823 Write down the oven time

$ git lastof yard.md
37873ef Start the yard book

$ git config get alias.lastof
!f() { git log --oneline --no-decorate -1 -- "$1"; }; f
```

Every shell alias meets this once. Arguments are available as `$1`, `$2` and so on — and they are *also* appended to the end of the command line, exactly as they are for a plain alias. So `$1` is read once in the middle and the same word arrives again at the end.

The fix is the idiom in the second alias: define a shell function, then call it. The function consumes the appended arguments as its own parameters, nothing is left over to land at the end, and `$1` means what it looks like it means.

```
!f() { <commands using "$1">; }; f
```

It is worth writing even for an alias that does not use `$1` yet, because the day it does, the trap is already closed.

## An alias that uses another

```console runnable
$ git config set --local alias.recent "lg -2"

$ git recent
754d823 Write down the oven time
dbdc0bf Add the stall list

$ git config set --local alias.both "!git lg -1 && git status --short --branch"

$ git both
754d823 Write down the oven time
## main
```

A plain alias may expand into another alias: `recent` becomes `lg -2`, which becomes `log --oneline --no-decorate -2`. Git repeats the expansion until it reaches a real command, and refuses to loop forever if two aliases point at each other.

A shell alias can call `git` as often as it likes, because by then it is just a shell command. That is the form to reach for when one name should do two things.

## A command that is a program

Aliases are not the only way to add a command. If Git does not recognise a word, and the built-in lookup and the alias lookup have both failed, it looks on `PATH` for a program called `git-<word>`.

```console runnable
$ ls -l ../tools
total 4
-rwxr-xr-x 1 learner learner 370 Oct 20 09:40 git-stalls

$ cat ../tools/git-stalls
#!/bin/sh
# Prints the stall list out of a commit. Git runs this for `git stalls` because the name starts
# with git- and the directory is on PATH. Unlike an alias beginning with !, an external command
# is not moved to the top of the working tree first: it starts where you were standing.
set -eu
printf 'from %s\n' "$(basename "$PWD")"
git show "${1:-HEAD}:stalls.md"

$ git stalls
git: 'stalls' is not a git command. See 'git --help'.

The most similar command is
	status

$ export PATH=~/lab/configuration-and-credentials/aliases/tools:$PATH

$ git stalls
from book
Stall 1: bread
Stall 2: jam
Stall 3: cheese

$ git stalls HEAD~1
from book
Stall 1: bread
Stall 2: jam

$ cd notes

$ git stalls
from notes
Stall 1: bread
Stall 2: jam
Stall 3: cheese

$ cd ..

$ git --exec-path
/usr/lib/git-core

$ ls /usr/lib/git-core | head -5
git
git-add
git-am
git-annotate
git-apply
```

Before the directory is on `PATH`, `git stalls` is an unknown command — with a suggestion, because Git guesses at what was meant. After, it is a Git command like any other, and the script itself is three lines of shell.

Note where it runs. A shell alias is moved to the top of the working tree; an external command is not, and `git stalls` run from `notes` reports `from notes`. An external command is an ordinary program that Git happened to start, with the repository's environment set up around it, so it behaves like an ordinary program.

`git --exec-path` prints the directory holding Git's own subcommand programs. It is where `git-receive-pack` and the rest live, and it is on the path Git searches, but it belongs to the package manager: a command of your own goes in a directory of your own on `PATH`, not in there.

## What Git thinks it can run

```console runnable
$ git --list-cmds=others
filter-repo
lfs
stalls

$ git help -a | tail -8

External commands
   filter-repo
   lfs
   stalls

Command aliases
   unstage                 restore --staged

$ git help -a | grep -c lastof
0

$ git --list-cmds=alias
unstage
lg
co
where
first
lastof
recent
both

$ git --list-cmds=main | wc -l
170
```

`git --list-cmds=<kinds>` is the machine-readable list, and the kinds can be combined with commas: `main` for the built-ins, `others` for the `git-<name>` programs found on `PATH`, `alias` for aliases, and several more including `nohelpers` and `list-guide`.

`git help -a` is the human-readable one, grouped and described, and it ends with the external commands and the aliases. Its alias section has a limit worth knowing: it lists the aliases from the account's own configuration, and the repository's local aliases are not there. `git --list-cmds=alias` lists every alias Git can see, which is why it is the one to trust when an alias is not behaving.

## Where things ended up

```console runnable
$ git config get --all --show-names --regexp "^alias\." | wc -l
8

$ git config unset --global alias.unstage

$ git config unset --local alias.first

$ git config get --show-scope --all --show-names --regexp "^alias\."
local	alias.lg log --oneline --no-decorate
local	alias.co switch
local	alias.where !pwd; echo prefix=$GIT_PREFIX
local	alias.lastof !f() { git log --oneline --no-decorate -1 -- "$1"; }; f
local	alias.recent lg -2
local	alias.both !git lg -1 && git status --short --branch

$ git status --short --branch
## main
```

Seven aliases, one external command and a repository that is exactly as it started. The aliases are in `.git/config` and travel nowhere; the one global alias has been taken out again.

A closing thought on how many of these to keep. An alias is a private vocabulary: it makes your own typing shorter and makes your commands unreadable to anybody looking over your shoulder, and it hides what you are actually running from yourself. The ones that earn their place are the ones that spell out options you would otherwise forget — `lg` with its format, `unstage` with its `--staged` — rather than the ones that save three letters. [[debugging-and-automation]] goes further into scripting Git, where a shell function in a file beats an alias in a config.

```quiz
id: alias-argument-append
question: "`alias.lg` is `log --oneline`. What does `git lg -2 -- yard.md` run?"
options:
  - text: "git log --oneline -2 -- yard.md, because arguments are appended to the expansion"
    correct: true
  - "git log --oneline, with the extra arguments discarded"
  - "An error: an alias takes no arguments"
  - "git log -2 -- yard.md --oneline, with the alias appended instead"
explain: "A plain alias is textual substitution at the front; whatever you type follows it."
```

```quiz
id: alias-shadow-builtin
question: "You set `alias.status` to `status --short`. What happens when you run `git status`?"
options:
  - text: "The built-in runs in its usual long form; the alias is never consulted"
    correct: true
  - "The alias runs, so you get the short form"
  - "Git refuses to start until the alias is removed"
  - "Git warns and then runs the alias"
explain: "Built-in lookup happens before alias expansion, silently. Give the alias a name that is not already a command."
```

```quiz
id: alias-shell-prefix
question: "A shell alias is run from a subdirectory of the working tree. Where does its command start, and how does it find out where you were?"
options:
  - text: "At the top of the working tree; GIT_PREFIX holds the path from there to where you were"
    correct: true
  - "In the subdirectory; GIT_PREFIX holds the top of the working tree"
  - "At the top of the working tree; there is no way to recover the subdirectory"
  - "In the subdirectory, exactly like an external git- program"
explain: "Shell aliases are moved to the top so they behave the same everywhere; GIT_PREFIX is the way back."
```

```quiz
id: alias-positional-trap
question: "`alias.p` is `!echo got $1`. What does `git p one` print?"
options:
  - text: "got one one, because the argument is substituted and then appended as well"
    correct: true
  - "got one"
  - "got, because $1 is empty for aliases"
  - "An error about an unbound variable"
explain: "This is the trap the shell function idiom exists to close: wrap the body in f() { ...; }; f."
```

```quiz
id: alias-external-lookup
question: "In what order does Git decide what `git frobnicate` means?"
options:
  - text: "Built-in command, then alias, then a git-frobnicate program on PATH"
    correct: true
  - "Alias, then built-in command, then PATH"
  - "PATH, then built-in command, then alias"
  - "Built-in command, then PATH, then alias"
explain: "That order is why an alias cannot shadow a built-in but can shadow an external program."
```

```task
id: alias-two-shortcuts
title: One alias for the repository, one for the account
goal: |
  In the lab's `book`, define two aliases.

  `lg`, belonging to this repository only, must mean `log --oneline --no-decorate`.

  `unstage`, belonging to the account rather than to any repository, must mean `restore --staged`.

  Then show both of them working: write the output of `git lg -1` into `../one.txt`, and use `unstage` to take the file `spare.md` — which you should create and stage first — back out of the index, leaving it in the working tree.
hints:
  - 'Two scopes, two flags: one of them writes `.git/config` and the other writes `~/.gitconfig`.'
  - 'An alias is a configuration setting, so the command that makes one is `git config set`.'
  - 'After unstaging, `git status --short` should call the file untracked rather than added.'
setup: |
  ALIAS_DIR=/home/learner/lab/configuration-and-credentials/two-shortcuts
  @include shared/alias-start.sh
checks:
  - name: Each alias is in its own scope
    run: "git -C /home/learner/lab/configuration-and-credentials/two-shortcuts/book config get --local alias.lg && git config get --global alias.unstage"
    expect: |
      log --oneline --no-decorate
      restore --staged
  - name: The repository alias runs
    run: "cat /home/learner/lab/configuration-and-credentials/two-shortcuts/one.txt"
    expect: |
      754d823 Write down the oven time
  - name: And the file came out of the index
    run: "git -C /home/learner/lab/configuration-and-credentials/two-shortcuts/book status --short"
    expect: |
      ?? spare.md
solution: |
  cd ~/lab/configuration-and-credentials/two-shortcuts/book
  git config set --local alias.lg "log --oneline --no-decorate"
  git config set --global alias.unstage "restore --staged"
  git lg -1 > ../one.txt
  touch spare.md
  git add spare.md
  git unstage spare.md
  git status --short
```

```task
id: alias-argument-safely
title: A shell alias that reads its argument
goal: |
  In the lab's `book`, define a local shell alias called `lastof` that takes one path and prints two lines: first the newest commit that touched that path, as `git log --oneline --no-decorate -1` would print it, and then a line reading `path: ` followed by the path it was given and nothing else.

  `git lastof yard.md` and `git lastof stalls.md` must each print exactly two lines.
hints:
  - 'A value beginning with `!` is a shell command line, and `$1` is its first argument.'
  - 'Arguments are also appended to the end of the command line, which is what spoils the second line.'
  - 'Wrap the body in a shell function and call it: `!f() { ...; }; f`.'
setup: |
  ALIAS_DIR=/home/learner/lab/configuration-and-credentials/safe-argument
  @include shared/alias-start.sh
checks:
  - name: It is a shell alias in this repository
    run: "git -C /home/learner/lab/configuration-and-credentials/safe-argument/book config get --local alias.lastof | cut -c1"
    expect: |
      !
  - name: The oldest file reports its own commit
    run: "git -C /home/learner/lab/configuration-and-credentials/safe-argument/book lastof yard.md"
    expect: |
      37873ef Start the yard book
      path: yard.md
  - name: And so does the newest
    run: "git -C /home/learner/lab/configuration-and-credentials/safe-argument/book lastof stalls.md"
    expect: |
      754d823 Write down the oven time
      path: stalls.md
solution: |
  cd ~/lab/configuration-and-credentials/safe-argument/book
  git config set --local alias.lastof '!f() { git log --oneline --no-decorate -1 -- "$1"; echo "path: $1"; }; f'
  git lastof yard.md
  git lastof stalls.md
```

```task
id: alias-external-command
title: Make the supplied program a Git command
goal: |
  The lab holds `tools/git-stalls`, an ordinary shell script. Without copying it anywhere and without writing an alias, make `git stalls` run it in this shell, and record what it says.

  Write the output of `git stalls` into `../now.txt` and the output of `git stalls HEAD~1` into `../before.txt`, both run from inside `book`. Then write the list of the external commands Git can now find into `../others.txt`, using the option that prints just the names.
hints:
  - 'Git looks for a program called `git-<name>` on PATH.'
  - 'Exporting PATH in the shell is enough; nothing needs to be installed.'
  - '`git --list-cmds=` takes a kind, and the kind for programs found on PATH is `others`.'
setup: |
  ALIAS_DIR=/home/learner/lab/configuration-and-credentials/external
  @include shared/alias-start.sh
checks:
  - name: The command ran against the current commit
    run: "cat /home/learner/lab/configuration-and-credentials/external/now.txt"
    expect: |
      from book
      Stall 1: bread
      Stall 2: jam
      Stall 3: cheese
  - name: And against the one before
    run: "cat /home/learner/lab/configuration-and-credentials/external/before.txt"
    expect: |
      from book
      Stall 1: bread
      Stall 2: jam
  - name: Git lists it among the external commands
    run: "grep -c -x stalls /home/learner/lab/configuration-and-credentials/external/others.txt"
    expect: |
      1
  - name: Nothing was copied and no alias was written
    run: "cat /home/learner/lab/configuration-and-credentials/external/now.txt > /dev/null && ls /home/learner/lab/configuration-and-credentials/external/book | tr '\\n' ' ' && git -C /home/learner/lab/configuration-and-credentials/external/book config get --default none alias.stalls"
    expect: |
      notes stalls.md yard.md none
solution: |
  cd ~/lab/configuration-and-credentials/external/book
  export PATH="$HOME/lab/configuration-and-credentials/external/tools:$PATH"
  git stalls > ../now.txt
  git stalls HEAD~1 > ../before.txt
  git --list-cmds=others > ../others.txt
  cat ../now.txt ../before.txt ../others.txt
```

```task
id: alias-chain-and-shadow
title: Chain one alias, and fail to shadow a command
goal: |
  In the lab's `book`, set three local aliases: `lg` meaning `log --oneline --no-decorate`, `recent` meaning `lg -2` — an alias written in terms of the first one — and `log` meaning `log --format=nonsense`.

  Then write three files beside the repository:

  `../names.txt` — every alias name Git can see from there, from the one command that lists them.

  `../recent.txt` — what `git recent` prints.

  `../shadow.txt` — what `git log -1 --oneline --no-decorate` prints, which is the evidence for what the third alias did.
hints:
  - 'One alias may expand into another; Git keeps expanding until it reaches a real command.'
  - '`git --list-cmds=alias` is the list, and it prints names in the order the configuration file holds them.'
  - 'The third alias is a deliberate mistake. Record what Git does, not what the alias says.'
setup: |
  ALIAS_DIR=/home/learner/lab/configuration-and-credentials/chain
  @include shared/alias-start.sh
checks:
  - name: All three names are listed
    run: "grep -x -e lg -e recent -e log /home/learner/lab/configuration-and-credentials/chain/names.txt"
    expect: |
      lg
      recent
      log
  - name: The chained alias expanded twice
    run: "cat /home/learner/lab/configuration-and-credentials/chain/recent.txt"
    expect: |
      754d823 Write down the oven time
      dbdc0bf Add the stall list
  - name: The shadowing alias did nothing
    run: "cat /home/learner/lab/configuration-and-credentials/chain/shadow.txt"
    expect: |
      754d823 Write down the oven time
  - name: Although it really is set
    run: "git -C /home/learner/lab/configuration-and-credentials/chain/book config get --local alias.log"
    expect: |
      log --format=nonsense
solution: |
  cd ~/lab/configuration-and-credentials/chain/book
  git config set --local alias.lg "log --oneline --no-decorate"
  git config set --local alias.recent "lg -2"
  git config set --local alias.log "log --format=nonsense"
  git --list-cmds=alias > ../names.txt
  git recent > ../recent.txt
  git log -1 --oneline --no-decorate > ../shadow.txt
  cat ../names.txt ../recent.txt ../shadow.txt
```
