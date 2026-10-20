---
id: commit-message-and-commit-hooks
title: "Commit and message hooks"
summary: "Four hooks fire around every commit, in a fixed order, each with a different job and a different set of arguments. This lesson watches all four run, reads what each one is given, has one of them rewrite the message and another refuse it, finds out exactly what `--no-verify` skips, and uses `git interpret-trailers` to add and read the structured lines at the end of a message."
minutes: 80
objectives:
  - "Name the four hooks a commit runs, and the order they run in"
  - "Read the arguments `prepare-commit-msg` is given, and what each `source` value means"
  - "Rewrite a message from a hook with `git interpret-trailers --in-place`"
  - "Refuse a commit from `commit-msg`, and say why `post-commit` cannot"
  - "Say exactly which hooks `--no-verify` skips, and which still run"
  - "Add, trim and read trailers with `git interpret-trailers` and `%(trailers)`"
sources:
  - title: "githooks(5), commit hooks"
    url: https://git-scm.com/docs/githooks#_pre_commit
  - title: "git-interpret-trailers(1)"
    url: https://git-scm.com/docs/git-interpret-trailers
  - title: "git-commit(1)"
    url: https://git-scm.com/docs/git-commit
resources:
  - title: "git-log(1), %(trailers)"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt-emtrailersoptionsem
    kind: reference
    note: "How to read trailers back out of history, with the options that unfold and filter them."
  - title: "git-config(1), trailer.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-trailerltkeyword
    kind: reference
    note: "Shorthands, placement and duplicate handling for trailers, configured once per repository."
---

## Four hooks, one commit

A commit is not a single event. Git stops four times on the way, and each stop has a name, a job, and arguments of its own.

```console runnable
$ cd ~/lab/hooks-and-policy/messages

$ ls -F policy
add-trailer*
angry-post-commit*
subject-rule*
trace-commit-msg*
trace-post-commit*
trace-pre-commit*
trace-prepare-commit-msg*

$ cd book

$ git log --oneline
04e96c9 yard: start the book
```

Seven scripts, none of them installed. The four whose names begin with `trace` do nothing but report; the other three have opinions. Installing one means copying it to the hooks directory under the name of the event.

## The order they run in

```console runnable
$ cp ../policy/trace-pre-commit .git/hooks/pre-commit

$ cp ../policy/trace-prepare-commit-msg .git/hooks/prepare-commit-msg

$ cp ../policy/trace-commit-msg .git/hooks/commit-msg

$ cp ../policy/trace-post-commit .git/hooks/post-commit

$ printf "%s\n" "The compost goes out on Thursday." >> yard.md

$ git commit -a -m "yard: a third line"
pre-commit: no arguments; nothing has been written yet
prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is message, object is none
prepare-commit-msg: the message so far is
    | yard: a third line
commit-msg: file is .git/COMMIT_EDITMSG, and its first line is
    | yard: a third line
post-commit: HEAD is now 9c24576
[main 9c24576] yard: a third line
 1 file changed, 1 insertion(+)
```

That is the whole sequence, and it never varies:

- `pre-commit` runs first, with no arguments, before a message exists. It is the place for checks on *content*: formatting, linting, forgotten debug statements.
- `prepare-commit-msg` runs next, with the path to the message file. It runs *before* the editor opens, so it is the place to write a default message, insert a template, or add a trailer.
- `commit-msg` runs last before the commit, with the same file after the editor has closed. It is the place to validate or normalize the finished message.
- `post-commit` runs after the commit object exists.

Note that both message hooks are given a *path*, not the message itself. They read and rewrite a file, which is how a hook changes what gets committed.

## Where the message came from

```console runnable
$ git commit --amend --no-edit
pre-commit: no arguments; nothing has been written yet
prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is commit, object is HEAD
prepare-commit-msg: the message so far is
    | yard: a third line
commit-msg: file is .git/COMMIT_EDITMSG, and its first line is
    | yard: a third line
post-commit: HEAD is now 9c24576
[main 9c24576] yard: a third line
 Date: Tue Oct 20 11:25:26 2026 +0000
 1 file changed, 1 insertion(+)
```

The second argument to `prepare-commit-msg` is the source of the message, and it has changed from `message` to `commit`, with a third argument naming the object the message came from. The full set of sources is `message` for `-m` or `-F`, `template` for a file supplied by `--template` or `commit.template`, `merge` for a merge in progress, `squash` for a squashed merge, `commit` for `--amend` or `-c`, and nothing at all when the editor is opening on an empty message.

A hook that adds a trailer wants to run in every case. A hook that writes a default subject wants to run only when there is no message yet, which is what the second argument is for.

```console runnable
$ git switch -q -c side

$ printf "%s\n" "Stall 1: bread" > stalls.md

$ git add stalls.md

$ git commit -q -m "yard: add the stall list"
pre-commit: no arguments; nothing has been written yet
prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is message, object is none
prepare-commit-msg: the message so far is
    | yard: add the stall list
commit-msg: file is .git/COMMIT_EDITMSG, and its first line is
    | yard: add the stall list
post-commit: HEAD is now d6ffbba

$ git switch -q main

$ printf "%s\n" "The bins go out on Friday." >> yard.md

$ git commit -q -a -m "yard: a fourth line"
pre-commit: no arguments; nothing has been written yet
prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is message, object is none
prepare-commit-msg: the message so far is
    | yard: a fourth line
commit-msg: file is .git/COMMIT_EDITMSG, and its first line is
    | yard: a fourth line
post-commit: HEAD is now 64ca300

$ git merge --no-ff -m "yard: merge the stall list" side
prepare-commit-msg: file is .git/MERGE_MSG, source is merge, object is none
prepare-commit-msg: the message so far is
    | yard: merge the stall list
commit-msg: file is .git/MERGE_MSG, and its first line is
    | yard: merge the stall list
Merge made by the 'ort' strategy.
 stalls.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 stalls.md
```

A merge is the one case where the file is not `COMMIT_EDITMSG`. Git prepares the merge message in `MERGE_MSG` and tells the hook so, which is why a hook must use `$1` rather than assume a path. Notice also that a merge runs no `pre-commit` hook: `pre-merge-commit` is the hook for that, and it is the next lesson's business.

```quiz
id: cmsg-order
question: "Which hook can change the text that ends up in the commit?"
options:
  - text: "Both `prepare-commit-msg` and `commit-msg`, by rewriting the file they are given"
    correct: true
  - "Only `commit-msg`, because it runs last"
  - "Only `prepare-commit-msg`, because it runs before the editor"
  - "Neither; the message is fixed once `git commit` starts"
explain: "Both receive the path to the message file. Whatever the file holds when `commit-msg` exits is what gets committed."
```

## What `--no-verify` actually skips

```console runnable
$ printf "%s\n" "The sheds are locked at eight." >> yard.md

$ git commit --no-verify -a -m "yard: a fifth line"
prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is message, object is none
prepare-commit-msg: the message so far is
    | yard: a fifth line
post-commit: HEAD is now a6653c0
[main a6653c0] yard: a fifth line
 1 file changed, 1 insertion(+)
```

Two hooks ran and two did not. `--no-verify` skips `pre-commit` and `commit-msg` — the two that can refuse — and leaves `prepare-commit-msg` and `post-commit` alone. That is the documented contract and it is easy to get backwards: the option turns off *verification*, not every hook, so a message-rewriting hook still rewrites and a notification hook still notifies.

## A hook that rewrites the message

```console runnable
$ cp ../policy/add-trailer .git/hooks/prepare-commit-msg

$ printf "%s\n" "The oven is cold by ten." >> yard.md

$ git commit -q -a -m "yard: a sixth line"
pre-commit: no arguments; nothing has been written yet
commit-msg: file is .git/COMMIT_EDITMSG, and its first line is
    | yard: a sixth line
post-commit: HEAD is now 2bc9729

$ git log -1 --format=%B
yard: a sixth line

Yard: night shift
```

The installed `prepare-commit-msg` is three lines long and the interesting one is `git interpret-trailers --in-place`. It adds `Yard: night shift` to the message file before anybody sees it, and the committed message carries it.

`--if-exists doNothing` is what makes the hook safe to run twice: amend the commit and the trailer is not added a second time. A rewriting hook that is not idempotent produces a message with eleven sign-offs after a rebase.

## A hook that refuses

```console runnable
$ cp ../policy/subject-rule .git/hooks/commit-msg

$ printf "%s\n" "The gate key lives in the office." >> yard.md

$ git commit -q -a -m "a seventh line"
pre-commit: no arguments; nothing has been written yet
subject-rule: the subject must begin with yard:, oven: or gate:

$ git commit -q -a -m "gate: a seventh line"
pre-commit: no arguments; nothing has been written yet
post-commit: HEAD is now bb68c9f

$ git log --oneline -2
bb68c9f gate: a seventh line
2bc9729 yard: a sixth line
```

`commit-msg` exits non-zero and the commit does not happen: no object, no reference update, and an exit status of 1 from `git commit`. Changing the subject to one the rule accepts is enough, with nothing else altered.

This is the shape of every message policy: one hook, reading the first line of `$1`, deciding. It is also the reason such rules belong on the server as well — the previous lesson's `--no-verify` is still right there.

## A hook that cannot refuse

```console runnable
$ cp ../policy/angry-post-commit .git/hooks/post-commit

$ printf "%s\n" "The keys hang by the door." >> yard.md

$ git commit -q -a -m "gate: an eighth line"
pre-commit: no arguments; nothing has been written yet
angry-post-commit: I object, for the record

$ git log --oneline -1
2b4b3bc gate: an eighth line
```

`post-commit` exits 3, says so, and the commit is made anyway. By the time it runs the object exists and the branch has moved; there is nothing left to refuse. Its exit status is ignored entirely, and the same is true of `post-merge`, `post-checkout` and `post-rewrite`.

That makes `post-commit` the right place for things that react — refreshing tags for an editor, sending a notification, kicking off a build — and the wrong place for anything that is meant to stop you.

```quiz
id: cmsg-noverify
question: "Which hooks run on `git commit --no-verify`?"
options:
  - text: "`prepare-commit-msg` and `post-commit`"
    correct: true
  - "None of the four"
  - "All four; the option only affects the server"
  - "`pre-commit` and `post-commit`"
explain: "The option skips the two hooks that can reject a commit. The ones that prepare and react still run."
```

## Trailers, by hand

The lines at the end of a message — `Signed-off-by`, `Reviewed-by`, `Co-authored-by`, `Fixes` — are called trailers, and Git has a command for them so that hooks do not have to parse messages with `sed`.

```console runnable
$ rm -f .git/hooks/pre-commit .git/hooks/prepare-commit-msg .git/hooks/commit-msg .git/hooks/post-commit

$ printf "%s\n" "oven: raise the deck temperature" "" "The bread was pale all week." > ../draft.txt

$ git interpret-trailers --trailer "Signed-off-by: Day Baker <day@yard.example>" --trailer "Reviewed-by: Night Baker <night@yard.example>" ../draft.txt
oven: raise the deck temperature

The bread was pale all week.

Signed-off-by: Day Baker <day@yard.example>
Reviewed-by: Night Baker <night@yard.example>

$ git interpret-trailers --in-place --trailer "Signed-off-by: Day Baker <day@yard.example>" ../draft.txt

$ git interpret-trailers --only-trailers ../draft.txt
Signed-off-by: Day Baker <day@yard.example>

$ printf "%s\n" "oven: x" "" "Acked-by:" "Signed-off-by: Day Baker <day@yard.example>" > ../messy.txt

$ git interpret-trailers --trim-empty ../messy.txt
oven: x

Signed-off-by: Day Baker <day@yard.example>
```

Four things in that block. Given a message, `--trailer` adds one and can be repeated; the command writes the result to standard output and leaves the file alone unless `--in-place` is given. `--only-trailers` prints the trailer block and nothing else, which is how a validating hook reads what is there. And `--trim-empty` drops trailers with no value, which is how a template full of blank `Acked-by:` lines gets cleaned up before the commit.

The command knows where the trailer block is: after the last blank line, provided every line there looks like a trailer. It inserts the blank line itself if the message has none.

## Trailers, by configuration

```console runnable
$ git config set --local trailer.sign.key "Signed-off-by"

$ git interpret-trailers --trailer "sign: Night Baker <night@yard.example>" ../draft.txt
oven: raise the deck temperature

The bread was pale all week.

Signed-off-by: Day Baker <day@yard.example>
Signed-off-by: Night Baker <night@yard.example>

$ printf "%s\n" "The bread is pale on Mondays." >> yard.md

$ git commit -q -s -a -m "oven: a ninth line"

$ git log -1 --format=%B
oven: a ninth line

Signed-off-by: Day Baker <day@yard.example>
```

`trailer.<name>.key` defines a shorthand, so `--trailer "sign: …"` writes the full `Signed-off-by:`. There are more settings in the same family: `trailer.<name>.where` places the line, `trailer.<name>.ifExists` decides what a duplicate does, and `trailer.<name>.cmd` runs a command to produce the value.

`git commit -s` is the one trailer Git adds for you, from `user.name` and `user.email`, and it goes through the same machinery.

## Reading them back

```console runnable
$ git log --format="%h %s%n  %(trailers:only,unfold)" -3
bd20971 oven: a ninth line
  Signed-off-by: Day Baker <day@yard.example>

2b4b3bc gate: an eighth line
  Yard: night shift

bb68c9f gate: a seventh line
  Yard: night shift


$ git log --format="%h" --grep="night shift" --all
2b4b3bc
bb68c9f
2bc9729
```

`%(trailers:only,unfold)` in a log format prints a commit's trailers — `only` drops the rest of the message, `unfold` joins a trailer that was wrapped over two lines. There are more: `key=` filters to one kind, `valueonly` drops the keys, `separator=` chooses what goes between them. That is how a release script collects every `Fixes:` since the last tag, and it works on history nobody planned for, because `git log --grep` can find the trailer text as well.

Trailers are also the currency of a patch sent by mail, where `Signed-off-by` is a statement about provenance rather than a note; that is [[email-and-patches]]. The full set of formatting placeholders is [[inspecting-history]].

## Where that leaves the lab

```console runnable
$ git config unset --local trailer.sign.key

$ ls .git/hooks | wc -l
14

$ git status --short

$ git log --oneline
bd20971 oven: a ninth line
2b4b3bc gate: an eighth line
bb68c9f gate: a seventh line
2bc9729 yard: a sixth line
a6653c0 yard: a fifth line
1649d0b yard: merge the stall list
64ca300 yard: a fourth line
d6ffbba yard: add the stall list
9c24576 yard: a third line
04e96c9 yard: start the book
```

The hooks directory is back to its fourteen samples, the shorthand is unset, and ten commits record what happened: one refused, one made over a hook's objection, three carrying a trailer a hook added, and one signed off.

What to take away. `pre-commit`, `prepare-commit-msg`, `commit-msg`, `post-commit`, in that order. The two message hooks get a file path and may rewrite it; the first three can refuse by exiting non-zero and `post-commit` cannot. `--no-verify` skips exactly the two that can refuse. And `git interpret-trailers` is the supported way to add, trim and read the structured lines at the end of a message, from a hook or from a script.

## Practice

```task
id: cmsg-watch-the-order
title: Watch all four hooks fire
goal: |
  In the lab's `book`, install the four tracing hooks from the `policy` folder under the names Git will look for, then add a line to `yard.md` and commit it with the message `yard: a second line`.

  Capture everything the hooks printed during that commit into `../order.txt`.
hints:
  - 'Each `trace-<name>` script is installed as `.git/hooks/<name>`.'
  - 'They are already executable, so a plain `cp` is enough.'
  - 'Hooks write to standard error: `git commit -q -a -m "yard: a second line" 2> ../order.txt`.'
setup: |
  CHOOKS_DIR=/home/learner/lab/hooks-and-policy/ordering
  @include shared/commit-hooks-start.sh
checks:
  - name: All four ran, in order
    run: "grep -oE '^[a-z-]+:' /home/learner/lab/hooks-and-policy/ordering/order.txt | uniq | tr -d ':'"
    expect: |
      pre-commit
      prepare-commit-msg
      commit-msg
      post-commit
  - name: And the message hook was told where the message came from
    run: "sed -n '2p' /home/learner/lab/hooks-and-policy/ordering/order.txt"
    expect: "prepare-commit-msg: file is .git/COMMIT_EDITMSG, source is message, object is none"
  - name: The commit was made
    run: "cd /home/learner/lab/hooks-and-policy/ordering/book && git log --oneline | wc -l"
    expect: "2"
solution: |
  cd ~/lab/hooks-and-policy/ordering/book
  cp ../policy/trace-pre-commit .git/hooks/pre-commit
  cp ../policy/trace-prepare-commit-msg .git/hooks/prepare-commit-msg
  cp ../policy/trace-commit-msg .git/hooks/commit-msg
  cp ../policy/trace-post-commit .git/hooks/post-commit
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'yard: a second line' 2> ../order.txt
  cat ../order.txt
```

```task
id: cmsg-add-a-trailer
title: Have a hook write the trailer
goal: |
  In the lab's `book`, install the `add-trailer` script from the `policy` folder as the hook that runs before the editor, so that every message gains a trailer without anybody typing it.

  Add a line to `yard.md` and commit it with the message `oven: a second line`, then write `../message.txt` with the full message of the commit that resulted.
hints:
  - 'The hook that runs before the editor, with the message file as its first argument, is `prepare-commit-msg`.'
  - 'Nothing else needs installing; the script already calls `git interpret-trailers`.'
  - '`git log -1 --format=%B` prints a commit message in full.'
setup: |
  CHOOKS_DIR=/home/learner/lab/hooks-and-policy/trailering
  @include shared/commit-hooks-start.sh
checks:
  - name: The message carries the trailer
    run: "cat /home/learner/lab/hooks-and-policy/trailering/message.txt"
    expect: |
      oven: a second line

      Yard: night shift
  - name: And Git reads it back as a trailer
    run: "cd /home/learner/lab/hooks-and-policy/trailering/book && git log -1 --format='%(trailers:only,unfold)'"
    expect: "Yard: night shift"
  - name: Installed under the right name, and nothing else
    run: "ls /home/learner/lab/hooks-and-policy/trailering/book/.git/hooks | grep -v sample"
    expect: "prepare-commit-msg"
solution: |
  cd ~/lab/hooks-and-policy/trailering/book
  cp ../policy/add-trailer .git/hooks/prepare-commit-msg
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'oven: a second line'
  git log -1 --format=%B > ../message.txt
  cat ../message.txt
```

```task
id: cmsg-enforce-a-subject
title: Refuse a subject, then satisfy it
goal: |
  In the lab's `book`, install the `subject-rule` script from the `policy` folder as the hook that sees the finished message.

  Add a line to `yard.md` and try to commit it with the message `a second line`. Write what the hook said to `../refused.txt` and the exit status `git commit` returned to `../status.txt`.

  Then commit the same change with the message `gate: a second line`.
hints:
  - 'The hook that is handed the finished message is `commit-msg`.'
  - 'The hook writes to standard error, and `$?` holds the status of the command that just ran.'
  - 'Record the status immediately, before running anything else.'
setup: |
  CHOOKS_DIR=/home/learner/lab/hooks-and-policy/subjects
  @include shared/commit-hooks-start.sh
checks:
  - name: The hook said why
    run: "cat /home/learner/lab/hooks-and-policy/subjects/refused.txt"
    expect: "subject-rule: the subject must begin with yard:, oven: or gate:"
  - name: And the commit failed
    run: "cat /home/learner/lab/hooks-and-policy/subjects/status.txt"
    expect: "1"
  - name: The second attempt is the only commit added
    run: "cd /home/learner/lab/hooks-and-policy/subjects/book && git log --format=%s | head -1; git log --oneline | wc -l"
    expect: |
      gate: a second line
      2
solution: |
  cd ~/lab/hooks-and-policy/subjects/book
  cp ../policy/subject-rule .git/hooks/commit-msg
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -a -m 'a second line' 2> ../refused.txt
  echo $? > ../status.txt
  git commit -q -a -m 'gate: a second line'
  cat ../refused.txt ../status.txt
```

```task
id: cmsg-sign-and-read-back
title: Sign a commit off, and define a shorthand
goal: |
  In the lab's `book`, add a line to `yard.md` and commit it with the message `yard: a second line` and your sign-off on it. Write `../signed.txt` with the full message of that commit and `../only.txt` with its trailers alone.

  Then define a repository shorthand so that a trailer written as `ack: <value>` becomes an `Acked-by` line, write a file `../draft.txt` holding the single line `oven: raise the deck temperature`, and use `git interpret-trailers` to produce `../acked.txt` from it with the trailer `ack: Night Baker <night@yard.example>` added.
hints:
  - 'The sign-off option is `git commit -s`, and `%B` prints a whole message.'
  - '`%(trailers:only,unfold)` prints a commit trailers and nothing else.'
  - 'The setting is `trailer.ack.key`, and its value is the full key with the colon left off.'
setup: |
  CHOOKS_DIR=/home/learner/lab/hooks-and-policy/reading
  @include shared/commit-hooks-start.sh
checks:
  - name: The commit is signed off
    run: "cat /home/learner/lab/hooks-and-policy/reading/signed.txt"
    expect: |
      yard: a second line

      Signed-off-by: Day Baker <day@yard.example>
  - name: And that is the only trailer on it
    run: "cat /home/learner/lab/hooks-and-policy/reading/only.txt"
    expect: "Signed-off-by: Day Baker <day@yard.example>"
  - name: The shorthand expands to the full key
    run: "cat /home/learner/lab/hooks-and-policy/reading/acked.txt"
    expect: |
      oven: raise the deck temperature

      Acked-by: Night Baker <night@yard.example>
solution: |
  cd ~/lab/hooks-and-policy/reading/book
  printf '%s\n' 'The compost goes out on Thursday.' >> yard.md
  git commit -q -s -a -m 'yard: a second line'
  git log -1 --format=%B > ../signed.txt
  git log -1 --format='%(trailers:only,unfold)' > ../only.txt
  git config set --local trailer.ack.key 'Acked-by'
  printf '%s\n' 'oven: raise the deck temperature' > ../draft.txt
  git interpret-trailers --trailer 'ack: Night Baker <night@yard.example>' ../draft.txt > ../acked.txt
  cat ../signed.txt ../only.txt ../acked.txt
```
