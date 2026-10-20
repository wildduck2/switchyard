---
id: environment-and-discovery
title: "Environment and repository discovery"
summary: "Before Git runs a command it has to work out which repository it is in, where the working tree is, which index to use and whose configuration to read. All four answers can be overridden by an environment variable, which is how scripts, hooks and tools drive Git from outside a checkout. This lesson asks Git where it thinks it is with git rev-parse, moves each answer with GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE and the GIT_CONFIG variables, and reads the result back with git var."
minutes: 70
objectives:
  - "Ask Git where it is with git rev-parse --git-dir, --show-toplevel, --show-prefix and --show-cdup"
  - "Describe the upward search for a repository and stop it with GIT_CEILING_DIRECTORIES"
  - "Point Git at a repository with GIT_DIR, and give it a working tree with GIT_WORK_TREE"
  - "Recognise what a bare repository can and cannot do"
  - "Stage into a throwaway index with GIT_INDEX_FILE, leaving the real one untouched"
  - "Replace the global and system configuration with GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM and GIT_CONFIG_NOSYSTEM"
  - "Inject settings for one command with GIT_CONFIG_COUNT, GIT_CONFIG_KEY_n and GIT_CONFIG_VALUE_n"
  - "Read computed values with git var, and set the author and committer from the environment"
sources:
  - title: "git(1), environment variables"
    url: https://git-scm.com/docs/git#_environment_variables
  - title: "git-rev-parse(1)"
    url: https://git-scm.com/docs/git-rev-parse
  - title: "git-var(1)"
    url: https://git-scm.com/docs/git-var
resources:
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
    kind: reference
    note: "What is inside the directory GIT_DIR points at, file by file."
  - title: "git-init(1), --separate-git-dir"
    url: https://git-scm.com/docs/git-init#Documentation/git-init.txt---separate-git-dirltgitdirgt
    kind: reference
    note: "The supported way to keep the repository somewhere other than beside the working tree."
  - title: "githooks(5), hook environment"
    url: https://git-scm.com/docs/githooks
    kind: reference
    note: "Hooks run with GIT_DIR already set, which is why a hook that runs git in another repository has to clear it."
---

## Four questions before anything happens

Type `git status` and Git answers four questions before it looks at a single file. Which repository is this? Where is its working tree? Which index file records what is staged? And whose configuration applies? The answers normally come from the obvious places — the `.git` directory found by walking up from where you are standing, the directory holding it, the index inside it, and your home directory — and each of them can be replaced by an environment variable.

That is not a trick. It is how hooks, scripts, build systems and editors drive Git from somewhere other than a checkout.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/environment/book

$ ls -1 ..
book
elsewhere
store.git

$ git log --oneline --no-decorate
0b66f88 Write down the oven time
37873ef Start the yard book

$ git rev-parse --git-dir --show-toplevel --is-inside-work-tree --is-bare-repository
.git
/home/learner/lab/configuration-and-credentials/environment/book
true
false
```

`git rev-parse` is the command that answers the questions. `--git-dir` gives the repository, `--show-toplevel` the top of the working tree, and the two `--is-` options answer yes or no. Several options can be given at once and the answers come back in order.

## The upward search

```console runnable
$ cd notes

$ git rev-parse --git-dir
/home/learner/lab/configuration-and-credentials/environment/book/.git

$ git rev-parse --absolute-git-dir
/home/learner/lab/configuration-and-credentials/environment/book/.git

$ git rev-parse --show-toplevel --show-prefix --show-cdup
/home/learner/lab/configuration-and-credentials/environment/book
notes/
../

$ git rev-parse --is-inside-git-dir --is-inside-work-tree
false
true

$ cd ../.git

$ git rev-parse --is-inside-git-dir --is-inside-work-tree
true
false

$ cd ~/lab/configuration-and-credentials/environment/elsewhere

$ git rev-parse --git-dir
fatal: not a git repository (or any of the parent directories): .git

$ git status --short
fatal: not a git repository (or any of the parent directories): .git
```

From a subdirectory, `--git-dir` is still found, because Git walks up from the current directory looking for a `.git` until it finds one or runs out of parents. Two options turn the result into something a script can use: `--show-prefix` is the path from the top of the tree down to here, and `--show-cdup` is the path back up, both with a trailing slash and both empty at the top.

Note that `--git-dir` prints a relative path when you are at the top and an absolute one from a subdirectory. That inconsistency is old and is not going to change; `--absolute-git-dir` is the option to use when the answer goes into a variable.

Inside `.git` itself the answers swap: you are in the git directory and not in a working tree. And in a directory that is not under any repository, Git walks up to the root, finds nothing, and says so. That message — `not a git repository (or any of the parent directories)` — is the end of the search, not a broken repository.

## Stopping the search

```console runnable
$ cd ~/lab/configuration-and-credentials/environment/book/notes

$ git rev-parse --show-toplevel
/home/learner/lab/configuration-and-credentials/environment/book

$ GIT_CEILING_DIRECTORIES=~/lab/configuration-and-credentials/environment/book git rev-parse --show-toplevel
fatal: not a git repository (or any of the parent directories): .git

$ GIT_CEILING_DIRECTORIES=~/lab/configuration-and-credentials/environment git rev-parse --show-toplevel
/home/learner/lab/configuration-and-credentials/environment/book
```

`GIT_CEILING_DIRECTORIES` is a colon-separated list of directories the upward search will not climb past. Setting it to the repository's own path makes the search stop before it can look inside, and the same command that worked a moment ago now reports no repository.

Its real use is not to hide repositories: it is speed and safety on machines where the path home crosses a slow network mount, so that a stray command in the wrong directory does not stat its way up through it. Note that the ceiling only stops the *search*: it is compared against the directories above you, so a ceiling further up than the repository, as in the last command, changes nothing.

## Pointing Git at a repository

```console runnable
$ cd ~/lab/configuration-and-credentials/environment

$ git rev-parse --git-dir
fatal: not a git repository (or any of the parent directories): .git

$ GIT_DIR=~/lab/configuration-and-credentials/environment/book/.git git rev-parse --git-dir --show-toplevel
/home/learner/lab/configuration-and-credentials/environment/book/.git
/home/learner/lab/configuration-and-credentials/environment

$ GIT_DIR=~/lab/configuration-and-credentials/environment/book/.git git log --oneline --no-decorate -1
0b66f88 Write down the oven time

$ GIT_DIR=~/lab/configuration-and-credentials/environment/book/.git git status --short
 D notes/oven.md
 D yard.md
?? book/
?? elsewhere/
?? store.git/

$ GIT_DIR=~/lab/configuration-and-credentials/environment/book/.git GIT_WORK_TREE=~/lab/configuration-and-credentials/environment/book git status --short

$ git --git-dir ~/lab/configuration-and-credentials/environment/book/.git --work-tree ~/lab/configuration-and-credentials/environment/book status --short

$ git -C ~/lab/configuration-and-credentials/environment/book status --short
```

`GIT_DIR` names the repository directly, and the search is skipped entirely. It is the oldest of these variables and the one that catches people, because of what it does to the working tree: with `GIT_DIR` set and no `GIT_WORK_TREE`, the working tree is *the directory you are standing in*. Here that is the lab folder, so Git compares the committed files against a directory that does not contain them, and reports every one of them deleted and every real directory untracked.

Nothing is wrong. Git is doing exactly what it was told. Adding `GIT_WORK_TREE` points it at the right directory and the output goes quiet again.

The last two commands do the same job without environment variables. `--git-dir` and `--work-tree` are the command-line equivalents, and `-C <path>` simply runs as if Git had been started in that directory — which is almost always the one you want, and the one to reach for unless a repository really is separated from its working tree.

## A repository with no working tree

```console runnable
$ git --git-dir ~/lab/configuration-and-credentials/environment/store.git rev-parse --is-bare-repository --git-dir
true
/home/learner/lab/configuration-and-credentials/environment/store.git

$ git --git-dir ~/lab/configuration-and-credentials/environment/store.git log --oneline --no-decorate -1
0b66f88 Write down the oven time

$ git --git-dir ~/lab/configuration-and-credentials/environment/store.git status --short
fatal: this operation must be run in a work tree

$ git -C ~/lab/configuration-and-credentials/environment/store.git rev-parse --git-dir --is-bare-repository
.
true
```

A bare repository has no working tree at all: `core.bare` is true, there is no `.git` subdirectory because the repository *is* the directory, and `--git-dir` from inside it is `.`.

Everything that reads history works. Anything that needs files to look at does not, and says so: `this operation must be run in a work tree`. That is the error to recognise when a script is run against a server-side repository.

## A throwaway index

```console runnable
$ cd ~/lab/configuration-and-credentials/environment/book

$ printf "Stall 1: bread\n" > stalls.md

$ GIT_INDEX_FILE=../scratch.index git add stalls.md

$ GIT_INDEX_FILE=../scratch.index git ls-files --stage
100644 ed4dd2b5f776dfdf5334ffb325d034f8059763ee 0	stalls.md

$ git ls-files --stage
100644 f32fb977e7f10640898f6329ce7018048ef2cdec 0	notes/oven.md
100644 341920d72e9e1ea3d81eab8956ace8100e201cb9 0	yard.md

$ git status --short
?? stalls.md

$ GIT_INDEX_FILE=../scratch.index git write-tree
0b69e7e8145b11f5e4b936329f7bfb0579d920a5

$ git cat-file -p 0b69e7e8145b11f5e4b936329f7bfb0579d920a5
100644 blob ed4dd2b5f776dfdf5334ffb325d034f8059763ee	stalls.md

$ rm -f ../scratch.index stalls.md
```

`GIT_INDEX_FILE` replaces `.git/index` for one command. Staging into it builds a completely separate picture of what the next commit would hold: the scratch index knows about `stalls.md` and nothing else, the real index still holds the two committed files, and `git status` run normally still calls `stalls.md` untracked.

`git write-tree` turns whichever index is in force into a tree object, and the hash it prints is a real object in the repository, readable with `cat-file`. This pair is how scripts build a commit that does not match the working tree — `git stash` does it, and so does every tool that commits part of a file. [[index-and-tree-plumbing]] uses the pair properly; here it is only evidence that the index really has moved.

The scratch index is an ordinary file. Deleting it throws away everything staged into it, with no effect on the repository.

## Someone else's configuration

```console runnable
$ git config set --file ../fake-global.conf user.email ghost@yard.example

$ git config set --file ../fake-system.conf init.defaultBranch main

$ cat ../fake-global.conf ../fake-system.conf
[user]
	email = ghost@yard.example
[init]
	defaultBranch = main

$ GIT_CONFIG_GLOBAL=../fake-global.conf git config list --show-scope | grep user.email
global	user.email=ghost@yard.example
local	user.email=day@yard.example

$ GIT_CONFIG_GLOBAL=/dev/null git config list --show-scope | grep user.email
local	user.email=day@yard.example

$ GIT_CONFIG_SYSTEM=../fake-system.conf git config get --show-scope init.defaultBranch
system	main

$ GIT_CONFIG_SYSTEM=../fake-system.conf GIT_CONFIG_NOSYSTEM=1 git config get --default none init.defaultBranch
none

$ GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.email GIT_CONFIG_VALUE_0=env@yard.example GIT_CONFIG_KEY_1=core.pager GIT_CONFIG_VALUE_1=cat git config list --show-scope | grep -E "user.email|core.pager"
local	user.email=day@yard.example
command	user.email=env@yard.example
command	core.pager=cat
```

Three variables replace the files from this module's first lesson. `GIT_CONFIG_GLOBAL` stands in for `~/.gitconfig`, `GIT_CONFIG_SYSTEM` for `/etc/gitconfig`, and `GIT_CONFIG_NOSYSTEM` set to anything true drops the system file altogether. Pointing `GIT_CONFIG_GLOBAL` at `/dev/null` is the usual way to run a command as if the account had no configuration at all, which is exactly what a test suite wants.

The last one is different in kind. `GIT_CONFIG_COUNT` says how many settings follow, and each is given as a numbered pair of `GIT_CONFIG_KEY_n` and `GIT_CONFIG_VALUE_n`, starting at zero. They land in the `command` scope, above every file — the same place `git -c` puts them, which is what they are for: `git -c` only reaches the one command you type, while these reach every Git command a script or a hook runs underneath it.

## What Git computed

```console runnable
$ git var -l | head -10
core.repositoryformatversion=0
core.filemode=true
core.bare=false
core.logallrefupdates=true
user.name=Day Baker
user.email=day@yard.example
GIT_COMMITTER_IDENT=Day Baker <day@yard.example> 1792489143 +0000
GIT_AUTHOR_IDENT=Day Baker <day@yard.example> 1792489143 +0000
GIT_PAGER=pager
GIT_DEFAULT_BRANCH=master

$ git var GIT_COMMITTER_IDENT
Day Baker <day@yard.example> 1792489143 +0000

$ git var GIT_DEFAULT_BRANCH
master

$ GIT_CONFIG_SYSTEM=../fake-system.conf git var GIT_DEFAULT_BRANCH
main

$ git var GIT_EDITOR

$ EDITOR=nano git var GIT_EDITOR
nano

$ git -c core.editor="code --wait" var GIT_EDITOR
code --wait
```

`git config` reports what the files say. `git var` reports what Git decided, which is not the same thing: an identity assembled from several settings, a default branch name that is `master` only because nothing has said otherwise, a pager, an editor.

`git var -l` prints the lot, configuration and computed values together. The two identity lines carry the current time, so they change every time you ask.

`git var GIT_EDITOR` is the one that fails here, and the failure is the lesson: this machine has no editor configured, no `EDITOR` in the environment, and nothing for Git to fall back on, so it declines to invent one. Any command that needs an editor would stop the same way. Set `EDITOR` in the environment, or `core.editor` in the configuration, and the same question has an answer.

## Who made the commit

```console runnable
$ git var GIT_AUTHOR_IDENT
Day Baker <day@yard.example> 1792489143 +0000

$ GIT_AUTHOR_NAME="Night Baker" GIT_AUTHOR_EMAIL=night@yard.example git var GIT_AUTHOR_IDENT
Night Baker <night@yard.example> 1792489143 +0000

$ printf "Stall 1: bread\nStall 2: jam\n" > stalls.md

$ git add stalls.md

$ GIT_AUTHOR_NAME="Night Baker" GIT_AUTHOR_EMAIL=night@yard.example GIT_AUTHOR_DATE="2026-09-23T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-23T07:00:00+00:00" git commit -q -m "Add the stall list"

$ git log -1 --format='%h  author %an <%ae> %ad  committer %cn <%ce>' --date=short
d315a61  author Night Baker <night@yard.example> 2026-09-23  committer Day Baker <day@yard.example>

$ rm -f ../fake-global.conf ../fake-system.conf
```

The author and the committer come from the configuration unless the environment says otherwise. `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL` and `GIT_AUTHOR_DATE` set one; `GIT_COMMITTER_NAME`, `GIT_COMMITTER_EMAIL` and `GIT_COMMITTER_DATE` set the other.

The commit shows the split: the author is the person the environment named, the committer is still the configured identity, and the dates are the ones given rather than the moment of the commit. This is how importers and rebases preserve authorship, and how the fixtures in this course produce the same commit hashes on every machine.

## Where things ended up

```console runnable
$ git log --oneline --no-decorate
d315a61 Add the stall list
0b66f88 Write down the oven time
37873ef Start the yard book

$ git status --short

$ git rev-parse --git-dir --show-toplevel
.git
/home/learner/lab/configuration-and-credentials/environment/book

$ ls -1 ..
book
elsewhere
store.git
```

Three commits, a clean working tree, and a repository that no longer has any of these variables set — every one of them lasted exactly as long as the command it was given to.

That is the habit worth keeping. These variables are powerful enough to make Git operate on the wrong repository with the wrong index and the wrong identity, and a stray `export GIT_DIR=...` in a shell will do exactly that to every command afterwards. Set them in front of the command that needs them. When something behaves as though it is in the wrong repository, `git rev-parse --absolute-git-dir --show-toplevel` and a look at the environment answer it in one line. [[environments-and-editors]] returns to these variables from the other side, as the settings an editor or a tool gives Git.

```quiz
id: env-discovery-walk
question: "You run `git status` in a directory three levels below the top of a working tree. How does Git find the repository?"
options:
  - text: "It walks up from the current directory until it finds a .git, or runs out of parents"
    correct: true
  - "It reads ~/.gitconfig for a list of known repositories"
  - "It searches downward from the current directory"
  - "It requires GIT_DIR to be set"
explain: "The upward walk is the whole mechanism, and GIT_CEILING_DIRECTORIES is the way to stop it early."
```

```quiz
id: env-gitdir-worktree
question: "`GIT_DIR` is set to a repository and nothing else is. Where does Git think the working tree is?"
options:
  - text: "The directory the command was run in"
    correct: true
  - "The directory containing GIT_DIR"
  - "There is none; every command needing files fails"
  - "The one recorded in the repository when it was created"
explain: "That is why status shows every committed file as deleted: set GIT_WORK_TREE too, or use -C instead."
```

```quiz
id: env-index-file
question: "`GIT_INDEX_FILE=/tmp/i git add one.md` is run in a repository with a clean index. What does a plain `git status` show afterwards?"
options:
  - text: "one.md as untracked, because the real index was never touched"
    correct: true
  - "one.md as staged"
  - "Nothing; the file was committed"
  - "An error about a missing index file"
explain: "The variable replaces .git/index for that command only; the scratch index is an ordinary file you can delete."
```

```quiz
id: env-config-count
question: "What is the difference between `git -c user.email=a@b config get user.email` and setting GIT_CONFIG_COUNT with one key and value?"
options:
  - text: "Both land in the command scope, but the environment form is inherited by every Git command run underneath"
    correct: true
  - "The environment form writes the value to ~/.gitconfig"
  - "The environment form is read before the local file, so local wins"
  - "There is no difference at all"
explain: "That inheritance is the point: a script sets it once and every git it runs sees it."
```

```quiz
id: env-var-vs-config
question: "`git config get user.email` prints nothing, but `git var GIT_AUTHOR_IDENT` prints a name and an address. How?"
options:
  - text: "git var reports what Git computed, including values assembled from the environment and from fallbacks"
    correct: true
  - "git var reads a different configuration file"
  - "git var is showing the last commit's author"
  - "It cannot happen; the two always agree"
explain: "git config answers what the files say; git var answers what Git will actually use."
```

```task
id: env-where-am-i
title: Ask Git where it thinks it is
goal: |
  Standing in `book/notes` inside the lab folder, write `../../answers.txt` — that is, a file called `answers.txt` beside `book` — holding four lines, in this order, each from `git rev-parse` and nothing else:

  1. the absolute path of the repository directory,
  2. the top of the working tree,
  3. the path from the top of the tree down to where you are standing,
  4. the path back up from where you are standing to the top.
hints:
  - 'One option gives the git directory without the relative-or-absolute surprise.'
  - '`--show-prefix` and `--show-cdup` are the two halves of the path between you and the top.'
  - 'Several options may be given to one `git rev-parse`, and the answers come back in that order.'
setup: |
  ENV_DIR=/home/learner/lab/configuration-and-credentials/where-am-i
  @include shared/env-start.sh
checks:
  - name: All four answers, in order
    run: "cat /home/learner/lab/configuration-and-credentials/where-am-i/answers.txt"
    expect: |
      /home/learner/lab/configuration-and-credentials/where-am-i/book/.git
      /home/learner/lab/configuration-and-credentials/where-am-i/book
      notes/
      ../
solution: |
  cd ~/lab/configuration-and-credentials/where-am-i/book/notes
  git rev-parse --absolute-git-dir --show-toplevel --show-prefix --show-cdup > ../../answers.txt
  cat ../../answers.txt
```

```task
id: env-stop-the-search
title: Stop the search before it finds anything
goal: |
  Still from `book/notes`, record what the upward search does with and without a ceiling.

  Write `../../found.txt` with the top of the working tree as `git rev-parse` normally reports it.

  Then write `../../blocked.txt` with everything the same command says — ordinary output and complaints alike — when the search is forbidden to climb past the repository's own directory.
hints:
  - 'The variable takes a colon-separated list of directories and is read when Git starts.'
  - 'The ceiling is compared against the directories above you, so naming the repository itself is what stops it.'
  - 'A complaint goes to standard error, so redirect both streams into the file.'
setup: |
  ENV_DIR=/home/learner/lab/configuration-and-credentials/ceiling
  @include shared/env-start.sh
checks:
  - name: Without a ceiling it finds the top
    run: "cat /home/learner/lab/configuration-and-credentials/ceiling/found.txt"
    expect: |
      /home/learner/lab/configuration-and-credentials/ceiling/book
  - name: With one it finds nothing
    run: "cat /home/learner/lab/configuration-and-credentials/ceiling/blocked.txt"
    expect: |
      fatal: not a git repository (or any of the parent directories): .git
solution: |
  cd ~/lab/configuration-and-credentials/ceiling/book/notes
  git rev-parse --show-toplevel > ../../found.txt
  GIT_CEILING_DIRECTORIES=~/lab/configuration-and-credentials/ceiling/book \
    git rev-parse --show-toplevel > ../../blocked.txt 2>&1
  cat ../../found.txt ../../blocked.txt
```

```task
id: env-scratch-index
title: Stage into an index nobody will commit
goal: |
  In the lab's `book`, create a file `cart.md` holding the single line `Cart 1: apples`, and stage it into a throwaway index at `../scratch.index` — without the repository's own index learning anything about it.

  Then write `../staged.txt` with the file names that throwaway index holds, and `../tree.txt` with the hash of the tree built from it.
hints:
  - 'One variable replaces `.git/index` for the command it is given to.'
  - '`git ls-files` without options prints names only.'
  - '`git write-tree` turns whichever index is in force into a tree object and prints its hash.'
setup: |
  ENV_DIR=/home/learner/lab/configuration-and-credentials/scratch-index
  @include shared/env-start.sh
checks:
  - name: The throwaway index holds only the new file
    run: "cat /home/learner/lab/configuration-and-credentials/scratch-index/staged.txt"
    expect: |
      cart.md
  - name: And it produced a tree
    run: "cat /home/learner/lab/configuration-and-credentials/scratch-index/tree.txt"
    expect: |
      0281574bd72781bb7cf50263013911de7997e4a3
  - name: The tree is a real object in the repository
    run: "git -C /home/learner/lab/configuration-and-credentials/scratch-index/book cat-file -p 0281574bd72781bb7cf50263013911de7997e4a3 | cut -c1-20"
    expect: |
      100644 blob b2bb4df1
  - name: The repository's own index never saw it
    run: "git -C /home/learner/lab/configuration-and-credentials/scratch-index/book ls-files && git -C /home/learner/lab/configuration-and-credentials/scratch-index/book status --short"
    expect: |
      notes/oven.md
      yard.md
      ?? cart.md
solution: |
  cd ~/lab/configuration-and-credentials/scratch-index/book
  printf 'Cart 1: apples\n' > cart.md
  GIT_INDEX_FILE=../scratch.index git add cart.md
  GIT_INDEX_FILE=../scratch.index git ls-files > ../staged.txt
  GIT_INDEX_FILE=../scratch.index git write-tree > ../tree.txt
  cat ../staged.txt ../tree.txt
```

```task
id: env-borrowed-configuration
title: Lend Git a configuration for one command
goal: |
  In the lab folder, build a stand-in for an account's global configuration at `../pretend.conf`, holding `user.email` of `ghost@yard.example`, using Git rather than a text editor.

  Then, from inside `book`, write three files beside it, each the output of asking Git for every value of `user.email` it can see:

  `../with.txt` — while that file stands in for the account's global configuration.

  `../without.txt` — while the account has no global configuration at all.

  `../injected.txt` — with no global configuration, and `env@yard.example` supplied through the environment variables that act like a command-line override.
hints:
  - '`git config set --file <path>` writes a configuration file anywhere you like.'
  - 'Three variables stand in for the three files; `/dev/null` is a configuration file with nothing in it.'
  - 'The injected form needs a count and a numbered key and value, and the numbering starts at zero.'
setup: |
  ENV_DIR=/home/learner/lab/configuration-and-credentials/borrowed
  @include shared/env-start.sh
checks:
  - name: The stand-in file was written by Git
    run: "cat /home/learner/lab/configuration-and-credentials/borrowed/pretend.conf"
    expect: |
      [user]
      	email = ghost@yard.example
  - name: With it, there are two answers
    run: "cat /home/learner/lab/configuration-and-credentials/borrowed/with.txt"
    expect: |
      ghost@yard.example
      day@yard.example
  - name: Without it, one
    run: "cat /home/learner/lab/configuration-and-credentials/borrowed/without.txt"
    expect: |
      day@yard.example
  - name: And the injected one wins
    run: "cat /home/learner/lab/configuration-and-credentials/borrowed/injected.txt"
    expect: |
      day@yard.example
      env@yard.example
solution: |
  cd ~/lab/configuration-and-credentials/borrowed
  git config set --file pretend.conf user.email ghost@yard.example
  cd book
  GIT_CONFIG_GLOBAL=../pretend.conf git config get --all user.email > ../with.txt
  GIT_CONFIG_GLOBAL=/dev/null git config get --all user.email > ../without.txt
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.email \
    GIT_CONFIG_VALUE_0=env@yard.example git config get --all user.email > ../injected.txt
  cat ../with.txt ../without.txt ../injected.txt
```
