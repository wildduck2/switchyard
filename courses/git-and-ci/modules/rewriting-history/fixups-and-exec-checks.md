---
id: fixups-and-exec-checks
title: Corrections that fold themselves in
summary: "A correction committed with git commit --fixup carries a label saying which commit it belongs to, and --autosquash reads those labels and writes a todo list that folds each one into its target. The amend: and reword: forms do the same for messages. Add --exec to run a check after every commit the rebase produces, and the series that comes out is one you can prove works at every step."
minutes: 50
objectives:
  - "Run a command after every commit of a series with git rebase --exec and read the stop it leaves behind"
  - "File a correction for an earlier commit with git commit --fixup, without rewriting anything yet"
  - "Correct a commit message with git commit --fixup=reword and both message and change with --fixup=amend"
  - "Read the todo list --autosquash writes, including fixup -C and the empty marker"
  - "Fold the corrections in and check every resulting commit in one command"
  - "Set rebase.autoSquash, and know which rebases it applies to"
sources:
  - title: "git-commit, --fixup"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt---fixupamendrewordltcommitgt
  - title: "git-rebase, --autosquash"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---autosquash
resources:
  - title: "git-rebase, --exec"
    url: https://git-scm.com/docs/git-rebase#Documentation/git-rebase.txt---execltcmdgt
    kind: reference
    note: "How an exec command is placed after every pick, and what a failing one does."
---

## A series that has to work at every step

A branch is usually read as a whole: this is the work, here is the diff, merge it. But some things read it commit by commit. A bisect walks the commits one at a time and needs each of them to build. A revert of one commit needs that commit to be a sensible unit on its own. A reviewer following a long series wants each step to stand up. And a pipeline that builds every commit will tell everybody, loudly, about the one in the middle that does not.

So a series is worth finishing in a shape where every commit works, not just the last one. This lesson is about the two tools for that: a way to run a check after every commit, and a way to file corrections that know which commit they belong to.

Build a series with a mistake in the middle of it, and a checker that notices.

```console runnable
$ mkdir -p ~/lab/rewriting-history/series

$ cd ~/lab/rewriting-history/series

$ git init -q -b main

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ cat > check.sh <<"SH"
# Every line of a price list must read "Item: 123p".
if cat prices.md cakes.md 2>/dev/null | grep -vn "^[A-Za-z][A-Za-z ]*: [0-9][0-9]*p$"; then
  echo "check: that is not a price"
  exit 1
fi
echo "check: $(cat prices.md cakes.md 2>/dev/null | wc -l) prices look right"
SH

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md check.sh

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ git switch -c counter
Switched to a new branch 'counter'

$ printf 'Loaf: 450p\n' > prices.md

$ git add prices.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Ad the price list'

$ printf 'Pasty: 240\n' >> prices.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Add the pasties'

$ printf 'Cake: 300p\n' > cakes.md

$ git add cakes.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -m 'Add the cakes'

$ git log --oneline
901ea12 Add the cakes
db44de9 Add the pasties
3691b00 Ad the price list
a5d6335 Start the yard book

$ sh check.sh
2:Pasty: 240
check: that is not a price
```

`main` has the yard book and the checker. `counter` adds three commits: a price list, the pasties and the cakes. Two things are wrong. The pasty price is missing its p, so the checker fails — and it has been failing since the second commit, not just at the tip. And the first subject says Ad rather than Add, which no checker will ever catch.

## Running the check after every commit

`git rebase --exec <command>` puts the command after every pick in the todo list. The rebase replays a commit, runs the command, replays the next, runs it again. If the command exits non-zero the rebase stops right there.

```console runnable
$ git rebase --exec 'sh check.sh' main
Executing: sh check.sh
check: 1 prices look right
Executing: sh check.sh
2:Pasty: 240
check: that is not a price
warning: execution failed: sh check.sh
You can fix the problem, and then run

  git rebase --continue



$ git status
interactive rebase in progress; onto a5d6335
Last commands done (4 commands done):
   pick db44de9 # Add the pasties
   exec sh check.sh
  (see more in file .git/rebase-merge/done)
Next commands to do (2 remaining commands):
   pick 901ea12 # Add the cakes
   exec sh check.sh
  (use "git rebase --edit-todo" to view and edit)
You are currently editing a commit while rebasing branch 'counter' on 'a5d6335'.
  (use "git commit --amend" to amend the current commit)
  (use "git rebase --continue" once you are satisfied with your changes)

nothing to commit, working tree clean

$ git rebase --abort

$ git log --oneline -1
901ea12 Add the cakes
```

The first commit passed with one price. The second failed, and the rebase stopped.

Read what the stop leaves behind. The commit that was just replayed has been committed — the working tree is clean, and the status names the commands done and the ones still to come. That is the point of stopping here: the repository is sitting at the broken commit, so the fix can be made at the broken commit, with `git commit --amend`, and `git rebase --continue` carries on. The rest of the series is replayed on top of the mended version.

That is one way to do it, and it works. It is also awkward: the fixing happens inside a rebase, under time pressure, with the rest of the list waiting. The alternative is to prepare every correction first, as ordinary commits, and then fold them all in with one rebase. `git rebase --abort` puts the branch back so we can do it that way.

## A correction that belongs further back

Fix the price and commit it with `git commit --fixup <commit>`, naming the commit it belongs to.

```console runnable
$ sed -i 's/^Pasty: 240$/Pasty: 240p/' prices.md

$ git diff --stat
 prices.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git add prices.md

$ git commit --fixup db44de9
[counter 107c5d3] fixup! Add the pasties
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git show -s --format=%B HEAD
fixup! Add the pasties
```

Nothing has been rewritten. There is a new commit on the tip like any other, and its whole message is a label: `fixup!` followed by the subject of its target. That label is the entire mechanism. The commit can sit there for as long as it likes, be pushed, be reviewed, and the rebase that folds it in can happen later.

The hash given to `--fixup` is only used to look the subject up. The label that gets written and later matched is the subject line.

## Correcting a message

A wrong message is not a change, so there is nothing to stage. `git commit --fixup=reword:<commit>` makes a commit for it anyway: an empty one, whose message carries the replacement.

```console runnable
$ GIT_EDITOR="sed -i '3s/.*/Add the price list/'" git commit --fixup=reword:3691b00
[counter 432a4bf] amend! Ad the price list

$ git show -s --format=%B HEAD
amend! Ad the price list

Add the price list


$ git show --stat --oneline HEAD
432a4bf amend! Ad the price list
```

The message has two parts. The first line is the label, `amend!` followed by the target's subject, which is how the fold finds its target. Everything after the blank line is the message the target will end up with.

Git opens an editor on that buffer so the new message can be typed. Here the editor is a sed command that replaces line three — line one being the label and line two the blank — so the capture has no editor in it. In ordinary use you would just type.

The diffstat is empty, and that is not a mistake: the commit really does change nothing.

## Correcting the change and the message together

`--fixup=amend:` is the same thing with a change attached. Stage something first, and the correction carries both.

```console runnable
$ printf 'Tart: 275p\n' >> cakes.md

$ git add cakes.md

$ GIT_EDITOR="sed -i '3s/.*/Add the cakes and the tarts/'" git commit --fixup=amend:901ea12
[counter 82b0b16] amend! Add the cakes
 1 file changed, 1 insertion(+)

$ git show -s --format=%B HEAD
amend! Add the cakes

Add the cakes and the tarts


$ git log --oneline
82b0b16 amend! Add the cakes
432a4bf amend! Ad the price list
107c5d3 fixup! Add the pasties
901ea12 Add the cakes
db44de9 Add the pasties
3691b00 Ad the price list
a5d6335 Start the yard book
```

Three corrections are now filed on top of the series, and the series itself has not moved. The three original commits are exactly as they were. This is the state in which a correction can be filed by somebody else, or filed on a Friday and folded in on a Monday.

## Folding them in with the check still running

`--autosquash` reads those labels, finds each target by subject, and moves each correction to sit directly after it, turning its `pick` into a `fixup`. Combined with `--exec` it builds the intended series and checks every commit of it.

```console runnable
$ GIT_SEQUENCE_EDITOR="grep -v '^#'" git rebase -i --autosquash --exec 'sh check.sh' main
pick 3691b00 # Ad the price list
fixup -C 432a4bf # amend! Ad the price list # empty
exec sh check.sh
pick db44de9 # Add the pasties
fixup 107c5d3 # fixup! Add the pasties
exec sh check.sh
pick 901ea12 # Add the cakes
fixup -C 82b0b16 # amend! Add the cakes
exec sh check.sh

Executing: sh check.sh
check: 1 prices look right
Executing: sh check.sh
check: 2 prices look right
Executing: sh check.sh
check: 4 prices look right
Successfully rebased and updated refs/heads/counter.
```

The todo list is worth reading line by line, because every decision is in it.

Each correction has been moved up to sit directly under its target and its command changed from `pick` to `fixup`, which means apply the change but throw the message away. `fixup -C` means the opposite for the message: keep this commit's message instead of the target's — which is exactly what an `amend!` commit is for. The `# empty` at the end of the reword line is the sequencer noting that this one carries no change at all.

And the `exec` lines are after the folds, not between the correction and its target, so each check runs on a finished commit.

All three passed: one price, then two, then four. Nothing stopped, so the whole list ran and the branch moved.

If a check had failed, the rebase would have stopped at that commit exactly as it did earlier — mend it, `git add`, `git commit --amend`, `git rebase --continue`.

## The series that is left

```console runnable
$ git log --oneline
4a1ed30 Add the cakes and the tarts
c75293f Add the pasties
443a30d Add the price list
a5d6335 Start the yard book

$ git log --format=%s main..counter
Add the cakes and the tarts
Add the pasties
Add the price list

$ cat prices.md cakes.md
Loaf: 450p
Pasty: 240p
Cake: 300p
Tart: 275p

$ sh check.sh
check: 4 prices look right

$ git status --short
```

Three commits where there were six, every subject right, every price right, and the checker clean at the tip — and, because the execs ran, clean at each of the other two as well.

The hashes are all new. Folding commits together rewrites them, so everything from the first changed commit onwards is a new object. That is the usual rule and the usual cost.

## Making autosquash the default

Typing `--autosquash` every time is easy to forget, and forgetting it is not harmless: the corrections get replayed as ordinary commits and the `fixup!` labels land in the history for good.

```console runnable
$ git config set --local rebase.autoSquash true

$ git config get rebase.autoSquash
true

$ git log --oneline -1
4a1ed30 Add the cakes and the tarts
```

It applies to interactive rebases. A non-interactive one still wants `--autosquash` spelled out, which is why the fold above asked for it on the command line.

## Where that leaves things

```console runnable
$ git log --oneline --graph --all
* 4a1ed30 Add the cakes and the tarts
* c75293f Add the pasties
* 443a30d Add the price list
* a5d6335 Start the yard book

$ git branch -v
* counter 4a1ed30 Add the cakes and the tarts
  main    a5d6335 Start the yard book
```

A branch of three commits, each of which passes the project's check.

## What to remember

`git rebase --exec <command> <base>` runs the command after every replayed commit. A non-zero exit stops the rebase at that commit with a clean tree, so it can be amended and continued.

`git commit --fixup <commit>` commits a change as a correction labelled `fixup!` plus the target's subject. `--fixup=reword:<commit>` commits a message-only correction, and `--fixup=amend:<commit>` one that carries both a change and a message; both are labelled `amend!`. None of them rewrite anything by themselves.

`git rebase --autosquash <base>` reads the labels, moves each correction under its target and folds it in. `fixup` drops the correction's message, `fixup -C` keeps it, and `# empty` marks a correction that changes nothing.

`rebase.autoSquash = true` makes that the default for interactive rebases, and `--no-autosquash` opts out of it.

Running a project's checks over every commit of a branch, rather than only its tip, is [[testing-in-pipelines]]. The other thing that needs every commit to work is `git bisect`, in [[debugging-and-automation]].

```quiz
id: series-exec-stop
question: "A rebase run with --exec stops partway and reports that execution failed. What state is the repository in?"
options:
  - text: "The commit that was just replayed is committed and the working tree is clean; the rebase is paused there so the problem can be fixed and the rebase continued"
    correct: true
  - "The rebase has been rolled back and the branch is where it started"
  - "The failing commit was skipped and the rest of the series was replayed without it"
  - "The working tree holds a conflict that has to be resolved before anything else can happen"
explain: "The exec runs after the pick, so the commit exists. git status names the commands done and the ones remaining, and suggests git commit --amend and git rebase --continue, which is exactly the repair."
```

```quiz
id: series-fixup-forms
question: "Which form commits a correction that replaces both the change and the message of an earlier commit?"
options:
  - text: "git commit --fixup=amend:<commit>"
    correct: true
  - "git commit --fixup=reword:<commit>"
  - "git commit --fixup <commit>"
  - "git commit --amend --no-edit"
explain: "Plain --fixup takes the staged change and keeps the target's message. The reword form takes a message and no change. The amend form takes both, and like the other two it rewrites nothing until an autosquash rebase folds it in."
```

```quiz
id: series-fixup-dash-c
question: "An autosquash todo list contains a line reading fixup -C, a hash, and then the correction's subject. What does -C do?"
options:
  - text: "Uses the correction's message for the resulting commit instead of the target's"
    correct: true
  - "Copies the correction in without applying its change"
  - "Checks the target out before folding the correction into it"
  - "Continues past the fold if it conflicts"
explain: "A plain fixup throws the correction's message away, which is right for a fixup! commit. An amend! commit exists to carry a message, so autosquash writes -C to keep it."
```

```quiz
id: series-autosquash-config
question: "You set rebase.autoSquash to true in a repository. Which rebases does it change?"
options:
  - text: "Interactive ones; a non-interactive rebase still needs --autosquash on the command line"
    correct: true
  - "Every rebase run in that repository"
  - "Only rebases that are also given an --exec command"
  - "None of them; the setting only affects what git log shows"
explain: "A rebase run without -i in a repository with the setting on replays the fixup! and amend! commits as ordinary commits, labels and all. The setting is about the todo list an interactive rebase prepares."
```

```task
id: series-find-the-break
title: Find the commit that broke the check
goal: |
  `~/lab/rewriting-history/break/` holds the yard repository. `main` has `check.sh`, which insists every price reads like `Loaf: 450p`, and `counter` has three commits on top of it. The check fails at the tip.

  Find out which commit of `counter` first broke it, by running `check.sh` after every commit of the series rather than reading the diffs. Write that commit's subject line, on its own, into `broken.txt` in the repository.

  Leave the repository as you found it otherwise: back on `counter`, with its four commits and no rebase in progress.
hints:
  - 'git rebase --exec <command> <base> runs the command after every replayed commit.'
  - 'The rebase stops at the first failure; git status says which commands have been done.'
  - 'git rebase --abort puts the branch back exactly as it was.'
setup: |
  SERIES_DIR=/home/learner/lab/rewriting-history/break
  @include shared/series-start.sh
checks:
  - name: The answer names the commit that broke it
    run: cd /home/learner/lab/rewriting-history/break && cat broken.txt
    expect: |
      Add the pasties
  - name: The repository was left where it started
    run: cd /home/learner/lab/rewriting-history/break && git rev-parse --abbrev-ref HEAD && git rev-list --count counter && wc -l < broken.txt
    expect: |
      counter
      4
      1
solution: |
  cd /home/learner/lab/rewriting-history/break
  git log --oneline
  git rebase --exec 'sh check.sh' main
  git status
  git rebase --abort
  printf 'Add the pasties\n' > broken.txt
```

```task
id: series-file-the-corrections
title: File the three corrections
goal: |
  `~/lab/rewriting-history/corrections/` holds the same repository. Three things are wrong with `counter`, and all three should be filed as corrections on top of it, without rewriting anything yet:

  - the pasty price in `prices.md` reads `Pasty: 240` and should read `Pasty: 240p`; that correction belongs to the commit that added it;
  - the subject of the first commit reads `Ad the price list` and should read `Add the price list`, with nothing else about that commit changed;
  - the cakes commit should also have had `Tart: 275p` in `cakes.md`, and its subject should read `Add the cakes and the tarts`.

  Afterwards `counter` should have six commits: the three original ones, untouched, and the three corrections.
hints:
  - 'git commit --fixup <commit> for a change, --fixup=reword:<commit> for a message, --fixup=amend:<commit> for both.'
  - 'The reword and amend forms open an editor on a message that already has its label on the first line; the new message goes below the blank line.'
  - 'Setting GIT_EDITOR for a single command, to a sed command that rewrites line three of the message, is one way to supply a message without opening an editor.'
setup: |
  SERIES_DIR=/home/learner/lab/rewriting-history/corrections
  @include shared/series-start.sh
checks:
  - name: Three corrections sit on top of the three commits
    run: cd /home/learner/lab/rewriting-history/corrections && git rev-list --count main..counter && git log --format=%s main..counter | grep -cE '^(fixup|amend)'
    expect: |
      6
      3
  - name: Each correction is labelled with its target
    run: cd /home/learner/lab/rewriting-history/corrections && git log --format=%s main..counter | LC_ALL=C sort
    expect: |
      Ad the price list
      Add the cakes
      Add the pasties
      amend! Ad the price list
      amend! Add the cakes
      fixup! Add the pasties
  - name: The changes are committed and the new message is in there
    run: cd /home/learner/lab/rewriting-history/corrections && cat prices.md cakes.md && git log --format=%B main..counter | grep -c '^Add the price list$'
    expect: |
      Loaf: 450p
      Pasty: 240p
      Cake: 300p
      Tart: 275p
      1
solution: |
  cd /home/learner/lab/rewriting-history/corrections
  git log --oneline
  sed -i 's/^Pasty: 240$/Pasty: 240p/' prices.md
  git add prices.md
  git commit --fixup db44de9
  GIT_EDITOR="sed -i '3s/.*/Add the price list/'" git commit --fixup=reword:3691b00
  printf 'Tart: 275p\n' >> cakes.md
  git add cakes.md
  GIT_EDITOR="sed -i '3s/.*/Add the cakes and the tarts/'" git commit --fixup=amend:901ea12
  git log --oneline
```

```task
id: series-fold-them-in
title: Fold them in and check every commit
goal: |
  `~/lab/rewriting-history/fold/` holds the repository with the three corrections already filed on top of `counter`.

  Fold each correction into the commit it belongs to, and run `sh check.sh` after every commit the rebase produces, so that the series that comes out is known to pass at each of its three commits.
hints:
  - '--autosquash reads the fixup! and amend! labels and writes the todo list for you.'
  - '--exec puts a command after every pick; both options can be given to the same rebase.'
  - 'Neither option needs -i, so no editor has to open.'
setup: |
  SERIES_DIR=/home/learner/lab/rewriting-history/fold
  SERIES_SHAPE=corrected
  @include shared/series-start.sh
checks:
  - name: Three commits, with the corrected subjects
    run: cd /home/learner/lab/rewriting-history/fold && git log --format=%s main..counter && git rev-list --count main..counter
    expect: |
      Add the cakes and the tarts
      Add the pasties
      Add the price list
      3
  - name: The first commit kept its own change and gained the new subject
    run: cd /home/learner/lab/rewriting-history/fold && git show counter~2:prices.md && git log --format=%s -1 counter~2
    expect: |
      Loaf: 450p
      Add the price list
  - name: The tip passes the check and nothing is left over
    run: cd /home/learner/lab/rewriting-history/fold && sh check.sh && git log --format=%s main..counter | grep -cE '^(fixup|amend)'
    expect: |
      check: 4 prices look right
      0
solution: |
  cd /home/learner/lab/rewriting-history/fold
  git log --oneline
  git rebase --autosquash --exec 'sh check.sh' main
  git log --oneline
```

```task
id: series-make-it-automatic
title: Make autosquash the default
goal: |
  `~/lab/rewriting-history/automatic/` holds the same repository with its three corrections filed.

  Configure this repository so that an interactive rebase folds corrections in without being asked, then fold these ones in with an interactive rebase that is given no `--autosquash` option and no todo list to edit by hand.
hints:
  - 'The setting is rebase.autoSquash, and it should be set for this repository only.'
  - 'An interactive rebase opens the todo list in an editor; GIT_SEQUENCE_EDITOR=true is an editor that changes nothing and exits, so the list runs as written.'
  - 'git config get rebase.autoSquash reads the value back.'
setup: |
  SERIES_DIR=/home/learner/lab/rewriting-history/automatic
  SERIES_SHAPE=corrected
  @include shared/series-start.sh
checks:
  - name: The setting is on, in this repository
    run: cd /home/learner/lab/rewriting-history/automatic && git config get --local rebase.autoSquash
    expect: |
      true
  - name: The corrections were folded in
    run: cd /home/learner/lab/rewriting-history/automatic && git rev-list --count main..counter && git log --format=%s main..counter
    expect: |
      3
      Add the cakes and the tarts
      Add the pasties
      Add the price list
  - name: Every price is in the series and the first commit is right
    run: cd /home/learner/lab/rewriting-history/automatic && git log --format=%s -1 counter~2 && cat prices.md cakes.md
    expect: |
      Add the price list
      Loaf: 450p
      Pasty: 240p
      Cake: 300p
      Tart: 275p
solution: |
  cd /home/learner/lab/rewriting-history/automatic
  git config set --local rebase.autoSquash true
  GIT_SEQUENCE_EDITOR=true git rebase -i main counter
  git log --oneline
```
