---
id: hook-discovery-and-execution
title: "Hook discovery and execution"
summary: "A hook is a program Git runs at a named moment, found by file name in one directory, and ignored without a word if it is not executable. This lesson finds that directory, reads the list of names Git knows, installs a hook and watches it fail to run, then runs hooks on demand with `git hook run` and moves the whole directory with `core.hooksPath`."
minutes: 70
objectives:
  - "Find the hooks directory with `git rev-parse --git-path hooks`, and list the names Git knows"
  - "Explain why a hook that is not executable is skipped, and what Git says about it"
  - "Run any hook on demand with `git hook run`, with arguments and with standard input"
  - "Say which directory a hook runs in, and which environment variables it can rely on"
  - "Predict what a non-zero exit does to the command that triggered the hook"
  - "Point a repository at a shared hooks folder with `core.hooksPath`, and turn hooks off entirely"
sources:
  - title: "githooks(5)"
    url: https://git-scm.com/docs/githooks
  - title: "git-hook(1)"
    url: https://git-scm.com/docs/git-hook
  - title: "git-config(1), core.hooksPath"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-corehooksPath
resources:
  - title: "git-rev-parse(1), --git-path"
    url: https://git-scm.com/docs/git-rev-parse#Documentation/git-rev-parse.txt---git-pathltpathgt
    kind: reference
    note: "The command that answers where a repository keeps a thing, rather than where it usually keeps it."
  - title: "git-commit(1), --no-verify"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt---no-verify
    kind: reference
    note: "The option that makes every client-side hook advisory, and the reason policy belongs on a server."
---

## A program with the right name in the right folder

A hook is not registered anywhere. Git looks in one directory for a file with the exact name of the event, and runs it if it finds one.

```console runnable
$ cd ~/lab/hooks-and-policy/discovery

$ ls -F
book/
policy/

$ ls -l policy
total 12
-rw-r--r-- 1 learner learner 219 Oct 20 11:19 post-checkout
-rw-r--r-- 1 learner learner 314 Oct 20 11:19 pre-commit
-rw-r--r-- 1 learner learner 174 Oct 20 11:19 refuse-commit

$ cd book

$ git log --oneline
836b890 Start the yard book

$ ls .git/hooks
applypatch-msg.sample
commit-msg.sample
fsmonitor-watchman.sample
post-update.sample
pre-applypatch.sample
pre-commit.sample
pre-merge-commit.sample
pre-push.sample
pre-rebase.sample
pre-receive.sample
prepare-commit-msg.sample
push-to-checkout.sample
sendemail-validate.sample
update.sample
```

Every new repository starts with that directory full of samples. The `.sample` suffix is what keeps them inert: Git looks for `pre-commit`, so `pre-commit.sample` is just a file.

## What a sample says

```console runnable
$ head -8 .git/hooks/pre-commit.sample
#!/bin/sh
#
# An example hook script to verify what is about to be committed.
# Called by "git commit" with no arguments.  The hook should
# exit with non-zero status after issuing an appropriate message if
# it wants to stop the commit.
#
# To enable this hook, rename this file to "pre-commit".
```

The last line is the installation instructions for every hook in Git: rename the file. There is no enable command and no list to add to.

## Where Git looks, and what it looks for

```console runnable
$ git rev-parse --git-path hooks
.git/hooks

$ git config get core.hooksPath

$ git help hooks | grep -E '^   [a-z][a-z0-9-]+$'
   applypatch-msg
   pre-applypatch
   post-applypatch
   pre-commit
   pre-merge-commit
   prepare-commit-msg
   commit-msg
   post-commit
   pre-rebase
   post-checkout
   post-merge
   pre-push
   pre-receive
   update
   proc-receive
   post-receive
   post-update
   reference-transaction
   push-to-checkout
   pre-auto-gc
   post-rewrite
   sendemail-validate
   fsmonitor-watchman
   p4-changelist
   p4-prepare-changelist
   p4-post-changelist
   p4-pre-submit
   post-index-change
```

`git rev-parse --git-path hooks` answers for *this* repository rather than in general, which matters as soon as the directory moves. `git config get core.hooksPath` prints nothing and exits 1, meaning the setting is unset and the default applies.

The third command pulls the hook names out of the manual, which is `githooks(5)` and also `git help hooks`. Twenty-eight names, and they are the complete set: Git will never run a file in that directory under any other name. Four of them are for Perforce, one is for a filesystem monitor, and the rest divide into the ones a commit triggers, the ones a merge or rebase triggers, the ones a patch by mail triggers, and the ones a push triggers on the receiving side.

## Running a hook that is not there

```console runnable
$ git hook run pre-commit
error: cannot find a hook named pre-commit

$ git hook run --ignore-missing pre-commit
```

`git hook run` is the command Git itself uses internally, and it is the only supported way to invoke a hook by hand. On a missing hook it is an error; `--ignore-missing` makes that the normal, silent case, which is what a script wants when the hook is optional.

## Installing one, nearly

```console runnable
$ cp ../policy/pre-commit .git/hooks/pre-commit

$ ls -l .git/hooks/pre-commit
-rw-r--r-- 1 learner learner 314 Oct 20 11:19 .git/hooks/pre-commit

$ git hook run pre-commit
hint: The '.git/hooks/pre-commit' hook was ignored because it's not set as executable.
hint: You can disable this warning with `git config set advice.ignoredHook false`.
error: cannot find a hook named pre-commit

$ printf "%s\n" "The compost goes out on Thursday." >> yard.md

$ git commit -q -a -m "A third line"
hint: The '.git/hooks/pre-commit' hook was ignored because it's not set as executable.
hint: You can disable this warning with `git config set advice.ignoredHook false`.

$ git log --oneline
cd7a321 A third line
836b890 Start the yard book
```

Nothing ran. Git found the file, decided it was not a program, and told us so — twice, because the advice is printed by `git hook run` and again by the commit. Then it made the commit anyway.

This is the most common hook bug there is, and it is worth seeing the shape of it: the hook is in the right directory, with the right name, with correct contents, and it does nothing at all. A checkout on a filesystem that does not keep the executable bit produces exactly this, which is the practical reason [[attributes-and-portability]] cares about mode `100755`.

```quiz
id: hooks-not-executable
question: "A correct `pre-commit` script sits in `.git/hooks` at mode 644. What does `git commit` do?"
options:
  - text: "Prints a hint that the hook was ignored, and makes the commit"
    correct: true
  - "Refuses the commit, because the hook could not be run"
  - "Runs it with `sh`, since it has a shebang"
  - "Nothing; hooks are only run by `git hook run`"
explain: "Git skips a hook without the executable bit. The advice can be silenced, and then the hook fails silently forever."
```

## One `chmod` later

```console runnable
$ chmod +x .git/hooks/pre-commit

$ git hook run pre-commit
pre-commit: cwd is /home/learner/lab/hooks-and-policy/discovery/book
pre-commit: GIT_DIR is not set
pre-commit: GIT_INDEX_FILE is not set
pre-commit: GIT_AUTHOR_NAME is not set
```

The hook runs, and it reports the directory it ran in: the top of the working tree, not the hooks directory and not where the command was typed.

```console runnable
$ cd notes

$ git hook run pre-commit
pre-commit: cwd is /home/learner/lab/hooks-and-policy/discovery/book
pre-commit: GIT_DIR is not set
pre-commit: GIT_INDEX_FILE is not set
pre-commit: GIT_AUTHOR_NAME is not set

$ cd ..
```

The same answer from a subdirectory. Git changes directory before running a hook — to the root of the working tree in an ordinary repository, and to the repository directory itself in a bare one, where there is no working tree to stand in. A hook can therefore use paths relative to the top of the project without working out where it was called from.

Three of the four environment lines say the same thing: not set. `git hook run` hands a hook almost nothing, because nothing is in progress.

## What a real event hands it

```console runnable
$ printf "%s\n" "The bins go out on Friday." >> yard.md

$ git commit -a -m "A fourth line"
pre-commit: cwd is /home/learner/lab/hooks-and-policy/discovery/book
pre-commit: GIT_DIR is not set
pre-commit: GIT_INDEX_FILE is /home/learner/lab/hooks-and-policy/discovery/book/.git/index.lock
pre-commit: GIT_AUTHOR_NAME is Day Baker
[main 3dc6835] A fourth line
 1 file changed, 1 insertion(+)
```

A commit is different. `GIT_INDEX_FILE` points at `index.lock` rather than `index`, because the commit is being built in the lock file and the hook is looking at the thing about to be written. `GIT_AUTHOR_NAME` is set, so a hook can see who is committing. And `GIT_DIR` is still unset here, because this Git found the repository the ordinary way — a hook that needs it should run `git rev-parse --git-dir` rather than trust the variable.

Notice where the hook's output went. The commit printed its own summary line to standard output, and everything the hook printed came out on standard error, including the lines it wrote to standard output. Git redirects a hook's output so that it cannot be mistaken for the command's own, which is why hook messages survive a pipe and why a hook should not try to produce machine-readable output.

## Arguments, and standard input

```console runnable
$ cp ../policy/post-checkout .git/hooks/post-checkout

$ chmod +x .git/hooks/post-checkout

$ git hook run post-checkout -- 0000000 836b890 1
post-checkout: 3 arguments: 0000000 836b890 1

$ printf "%s\n" "refs/heads/main 836b890 refs/heads/main 0000000" > ../refs.txt

$ git hook run --to-stdin=../refs.txt post-checkout -- origin ssh://yard.example/book
post-checkout: 2 arguments: origin ssh://yard.example/book
post-checkout: on stdin: refs/heads/main 836b890 refs/heads/main 0000000
```

Most hooks are given arguments, and a few are given a list on standard input instead. `git hook run` can supply both: everything after `--` becomes the argument list, and `--to-stdin` names a file to feed in. That is what makes a hook testable — the alternative is to perform a real push against a real server every time you change a line.

The arguments shown here are the shape `post-checkout` really receives: the commit moved from, the commit moved to, and a flag that says whether it was a branch switch. Each hook has its own list, documented in `githooks(5)` under its own name.

```quiz
id: hooks-run-by-hand
question: "What is `git hook run` for?"
options:
  - text: "Invoking a hook with chosen arguments and input, without performing the operation that normally triggers it"
    correct: true
  - "Registering a new hook with Git"
  - "Running every hook in the directory in order"
  - "Checking a hook's syntax without executing it"
explain: "It runs one named hook. `--` passes arguments, `--to-stdin` passes input, and `--ignore-missing` makes absence normal."
```

## Refusing, and being overruled

```console runnable
$ cp ../policy/refuse-commit .git/hooks/pre-commit

$ chmod +x .git/hooks/pre-commit

$ printf "%s\n" "The gate key lives in the office." >> yard.md

$ git commit -q -a -m "A fifth line"
refuse-commit: the yard is closed, nothing goes in today

$ git log --oneline
3dc6835 A fourth line
cd7a321 A third line
836b890 Start the yard book

$ git commit -q --no-verify -a -m "A fifth line"

$ git log --oneline
60af95a A fifth line
3dc6835 A fourth line
cd7a321 A third line
836b890 Start the yard book
```

A non-zero exit from `pre-commit` stops the commit: the message appears, the status is 1, and the log is unchanged. That is the contract for every hook whose name begins with `pre`, and for `commit-msg` and `update` as well.

Then the same commit succeeds. `--no-verify` skips the client-side hooks entirely, and it is not a loophole to be closed — a hook lives in `.git`, which is not cloned, so anybody can delete it, edit it, or never install it. Client hooks are a convenience for the person running them. Policy that has to hold belongs on the receiving end, which is why this module ends with a server, and why [[ci-fundamentals]] exists at all.

## Moving the whole directory

```console runnable
$ chmod +x ../policy/pre-commit

$ git config set --local core.hooksPath ../policy

$ git rev-parse --git-path hooks
../policy

$ printf "%s\n" "The sheds are locked at eight." >> yard.md

$ git commit -q -a -m "A sixth line"
pre-commit: cwd is /home/learner/lab/hooks-and-policy/discovery/book
pre-commit: GIT_DIR is not set
pre-commit: GIT_INDEX_FILE is /home/learner/lab/hooks-and-policy/discovery/book/.git/index.lock
pre-commit: GIT_AUTHOR_NAME is Day Baker

$ git log --oneline -1
88ad2dd A sixth line
```

`core.hooksPath` replaces the hooks directory wholesale. The repository's own `.git/hooks` is not consulted at all afterwards — not as a fallback, not for names the new directory lacks — and `git rev-parse --git-path hooks` reports the new location, exactly as configured rather than resolved.

A relative path is resolved from the top of the working tree, which is also where the hook will run, so `../policy` means the same thing from every subdirectory. That is what makes this the usual way to share hooks: keep them in the repository, point the setting at the directory, and a clone is one `git config` away from the team's checks. It also means a `.gitattributes` that preserves mode `100755` is part of making it work.

## Turning hooks off

```console runnable
$ git config set --local core.hooksPath /dev/null

$ printf "%s\n" "The oven is cold by ten." >> yard.md

$ git commit -q -a -m "A seventh line"

$ git log --oneline -1
fd67abb A seventh line
```

Setting `core.hooksPath` to a directory with nothing in it — `/dev/null` is the conventional choice — disables every hook without deleting anything, silently and completely. It is the right tool for a scripted rebase of a thousand commits whose `post-commit` hook would otherwise run a thousand times, and it is worth knowing because a repository that inherits it from a global config will quietly run no hooks at all.

```quiz
id: hooks-path-fallback
question: "With `core.hooksPath` set to `../policy`, a repository has `pre-commit` in `.git/hooks` but not in `../policy`. What runs on commit?"
options:
  - text: "Nothing; `.git/hooks` is not consulted once the setting exists"
    correct: true
  - "The hook in `.git/hooks`, as a fallback"
  - "Both, in that order"
  - "Git reports an error, because the hook is missing"
explain: "The setting replaces the directory rather than adding to it, which is also what makes `/dev/null` a complete off switch."
```

## Where that leaves the lab

```console runnable
$ git config unset --local core.hooksPath

$ rm -f .git/hooks/pre-commit .git/hooks/post-checkout

$ git hook run --ignore-missing pre-commit

$ git status --short

$ git log --oneline
fd67abb A seventh line
88ad2dd A sixth line
60af95a A fifth line
3dc6835 A fourth line
cd7a321 A third line
836b890 Start the yard book
```

The setting is gone, the two installed hooks are deleted, and the seven commits made along the way are still there — four of them made by a hook that allowed them, one over a hook's objection, and one with no hook at all.

What to take away. A hook is a file in the hooks directory, named for the event, executable or ignored. `git rev-parse --git-path hooks` finds the directory and `git help hooks` lists the names. Hooks run from the top of the working tree, with their output on standard error, and a non-zero exit from a `pre` hook stops the operation. `git hook run` exercises one by hand with any arguments and input you like, and `core.hooksPath` moves or disables the lot.

## Practice

```task
id: hooks-install-one
title: Install a hook so that it actually runs
goal: |
  In the lab's `book`, install the shared `pre-commit` hook from the `policy` folder so that Git runs it, then add a line to `yard.md` and commit it with the message `A second line`.

  Capture everything the hook printed during that commit into `../hookout.txt`.
hints:
  - 'Git looks for a file named exactly `pre-commit` in the repository hooks directory.'
  - 'The copy arrives without the executable bit, and Git skips a hook that has not got it.'
  - 'A hook writes to standard error, so redirect that: `git commit -q -a -m "A second line" 2> ../hookout.txt`.'
setup: |
  HOOKS_DIR=/home/learner/lab/hooks-and-policy/installing
  @include shared/hooks-start.sh
checks:
  - name: The hook ran, and said where
    run: "cat /home/learner/lab/hooks-and-policy/installing/hookout.txt"
    expect: |
      pre-commit: cwd is /home/learner/lab/hooks-and-policy/installing/book
      pre-commit: GIT_DIR is not set
      pre-commit: GIT_INDEX_FILE is /home/learner/lab/hooks-and-policy/installing/book/.git/index.lock
      pre-commit: GIT_AUTHOR_NAME is Day Baker
  - name: The hook is in place and executable
    run: "ls -l /home/learner/lab/hooks-and-policy/installing/book/.git/hooks/pre-commit | cut -c1-10"
    expect: "-rwxr-xr-x"
  - name: And the commit was made
    run: "cd /home/learner/lab/hooks-and-policy/installing/book && git log --oneline | wc -l"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/installing/book
  cp ../policy/pre-commit .git/hooks/pre-commit
  chmod +x .git/hooks/pre-commit
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'A second line' 2> ../hookout.txt
  cat ../hookout.txt
```

```task
id: hooks-run-it-by-hand
title: Exercise a hook without the event
goal: |
  In the lab's `book`, first record what Git says when you ask it to run a `pre-commit` hook that is not installed: put that message in `../missing.txt`.

  Then install the shared `post-checkout` hook so it runs, and exercise it twice without checking anything out. Put the output of a run with the three arguments `0000000`, `836b890` and `1` into `../argv.txt`, and the output of a run given the single line `refs/heads/main 836b890 refs/heads/main 0000000` on standard input, with the two arguments `origin` and `ssh://yard.example/book`, into `../stdin.txt`.
hints:
  - '`git hook run <name>` is the command; the hook writes to standard error, so capture both streams with `2>&1`.'
  - 'Arguments go after a mandatory `--`.'
  - 'Write the line to a file first, then pass it with `--to-stdin=<file>`.'
setup: |
  HOOKS_DIR=/home/learner/lab/hooks-and-policy/probing
  @include shared/hooks-start.sh
checks:
  - name: A missing hook is an error
    run: "cat /home/learner/lab/hooks-and-policy/probing/missing.txt"
    expect: "error: cannot find a hook named pre-commit"
  - name: The arguments arrived
    run: "cat /home/learner/lab/hooks-and-policy/probing/argv.txt"
    expect: "post-checkout: 3 arguments: 0000000 836b890 1"
  - name: And so did the line on standard input
    run: "cat /home/learner/lab/hooks-and-policy/probing/stdin.txt"
    expect: |
      post-checkout: 2 arguments: origin ssh://yard.example/book
      post-checkout: on stdin: refs/heads/main 836b890 refs/heads/main 0000000
solution: |
  cd ~/lab/hooks-and-policy/probing/book
  git hook run pre-commit > ../missing.txt 2>&1
  cp ../policy/post-checkout .git/hooks/post-checkout
  chmod +x .git/hooks/post-checkout
  git hook run post-checkout -- 0000000 836b890 1 > ../argv.txt 2>&1
  printf '%s\n' 'refs/heads/main 836b890 refs/heads/main 0000000' > ../refs.txt
  git hook run --to-stdin=../refs.txt post-checkout -- origin ssh://yard.example/book > ../stdin.txt 2>&1
  cat ../missing.txt ../argv.txt ../stdin.txt
```

```task
id: hooks-share-a-folder
title: Point a repository at a shared hooks folder
goal: |
  In the lab's `book`, install the shared `refuse-commit` hook as the repository's own `pre-commit`, executable, so that `.git/hooks` holds a hook that rejects everything.

  Then make the repository use the `policy` folder as its hooks directory instead, using a path that works from any subdirectory, and commit a new line to `yard.md` with the message `A second line`.

  Write `../path.txt` with what Git reports as this repository's hooks directory, and `../ran.txt` with everything the hook printed during the commit.
hints:
  - 'The setting is `core.hooksPath`, set locally so it belongs to this repository only.'
  - 'A relative path is resolved from the top of the working tree, so `../policy` works everywhere.'
  - 'The shared `pre-commit` needs the executable bit too, and `git rev-parse --git-path hooks` answers the first question.'
setup: |
  HOOKS_DIR=/home/learner/lab/hooks-and-policy/teamhooks
  @include shared/hooks-start.sh
checks:
  - name: Git reports the shared folder
    run: "cat /home/learner/lab/hooks-and-policy/teamhooks/path.txt"
    expect: "../policy"
  - name: The shared hook is the one that ran
    run: "head -1 /home/learner/lab/hooks-and-policy/teamhooks/ran.txt"
    expect: "pre-commit: cwd is /home/learner/lab/hooks-and-policy/teamhooks/book"
  - name: And the rejecting hook in .git/hooks was never consulted
    run: "cd /home/learner/lab/hooks-and-policy/teamhooks/book && git log --oneline | wc -l; ls -l .git/hooks/pre-commit | cut -c1-10"
    expect: |
      2
      -rwxr-xr-x
solution: |
  cd ~/lab/hooks-and-policy/teamhooks/book
  cp ../policy/refuse-commit .git/hooks/pre-commit
  chmod +x .git/hooks/pre-commit
  chmod +x ../policy/pre-commit
  git config set --local core.hooksPath ../policy
  git rev-parse --git-path hooks > ../path.txt
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'A second line' 2> ../ran.txt
  cat ../path.txt ../ran.txt
```

```task
id: hooks-refuse-and-bypass
title: Refuse a commit, then get past it
goal: |
  In the lab's `book`, install the shared `refuse-commit` hook as `pre-commit`, executable. Add a line to `yard.md` and try to commit it with the message `A second line`.

  Write `../refused.txt` with what the hook printed, and `../status.txt` with the exit status that `git commit` returned. Then make the same commit anyway, without removing or editing the hook.
hints:
  - 'The hook writes to standard error; `$?` holds the exit status of the command that just ran.'
  - 'Capture the status immediately, before running anything else.'
  - 'The option that skips client-side hooks is `--no-verify`.'
setup: |
  HOOKS_DIR=/home/learner/lab/hooks-and-policy/refusing
  @include shared/hooks-start.sh
checks:
  - name: The hook had its say
    run: "cat /home/learner/lab/hooks-and-policy/refusing/refused.txt"
    expect: "refuse-commit: the yard is closed, nothing goes in today"
  - name: And the commit failed
    run: "cat /home/learner/lab/hooks-and-policy/refusing/status.txt"
    expect: "1"
  - name: But the commit exists, and the hook is still installed
    run: "cd /home/learner/lab/hooks-and-policy/refusing/book && git log --oneline | wc -l; ls -l .git/hooks/pre-commit | cut -c1-10"
    expect: |
      2
      -rwxr-xr-x
solution: |
  cd ~/lab/hooks-and-policy/refusing/book
  cp ../policy/refuse-commit .git/hooks/pre-commit
  chmod +x .git/hooks/pre-commit
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'A second line' 2> ../refused.txt
  echo $? > ../status.txt
  git commit -q --no-verify -a -m 'A second line'
  cat ../refused.txt ../status.txt
```
