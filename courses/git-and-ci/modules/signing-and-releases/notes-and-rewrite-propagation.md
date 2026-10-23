---
id: notes-and-rewrite-propagation
title: "Notes and rewritten commits"
summary: "A commit message is signed into the commit and can never be changed. Everything learned afterwards — who reviewed it, which build it passed, why it was reverted — has nowhere to go. Notes are Git's answer: a separate ref holding text attached to an object by name, editable forever, and surprisingly easy to lose when history is rewritten."
minutes: 85
objectives:
  - "Attach text to a commit with `git notes add`, and read it with `git notes show`"
  - "Find where notes are stored, and read the ref by hand with `git ls-tree`"
  - "Replace, extend and remove a note with `-f`, `git notes append` and `git notes remove`"
  - "Keep several kinds of note apart with `--ref` and `core.notesRef`"
  - "Show notes in the log with `notes.displayRef`, `--notes` and the `%N` placeholder"
  - "Copy a note between commits with `git notes copy`"
  - "Carry notes across `git commit --amend` and `git rebase` with `notes.rewriteRef`"
sources:
  - title: "git-notes(1)"
    url: https://git-scm.com/docs/git-notes
  - title: "git-config(1), notes.rewriteRef"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-notesrewriteRef
  - title: "git-log(1), --notes"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt---notesltrefgt
resources:
  - title: "gitglossary(7), notes"
    url: https://git-scm.com/docs/gitglossary#def_notes
    kind: reference
    note: "The one-paragraph definition, and how a notes ref maps object names to blobs."
  - title: "git-notes(1), NOTES MERGE STRATEGIES"
    url: https://git-scm.com/docs/git-notes#_notes_merge_strategies
    kind: reference
    note: "What happens when two people annotate the same commit, which the next lesson uses."
---

## Things learned after the fact

A commit is immutable. Its message was written before anyone knew whether the change worked, and it cannot be edited afterwards without producing a different commit with a different name. That is the property the whole system is built on, and it is also a nuisance, because most of what is worth knowing about a commit is learned later.

Who reviewed it. Which build it passed. That it was the one that broke the deploy. That it has been backported. None of that can go in the message, and all of it is about that specific commit.

Notes are the answer. A note is a blob of text attached to an object by name, kept in a ref of its own. Adding one does not touch the commit; the commit's hash never changes. Notes can be edited, replaced and deleted as often as you like.

The lab starts with four commits, a branch, and no notes at all.

```console runnable
$ cd ~/lab/signing-and-releases/notes/book

$ git log --oneline --decorate --all
ad6a97b (side) bench: add the long bench
24f4ff2 (HEAD -> main) stall: add the jam stall
86b8037 oven: note the deck oven
45f763a yard: note the gate
2b46ede yard: start the book

$ git for-each-ref refs/notes

$ git notes list
```

`git for-each-ref refs/notes` prints nothing, and so does `git notes list`. The storage does not exist yet.

## Attaching one

```console runnable
$ git notes add -m "Reviewed by Night Baker." HEAD

$ git notes show HEAD
Reviewed by Night Baker.

$ git log -1
commit 24f4ff20c7aeda078e4a29b2817416872dbc39c0
Author: Day Baker <day@yard.example>
Date:   Wed Sep 23 07:00:00 2026 +0000

    stall: add the jam stall

Notes:
    Reviewed by Night Baker.
```

`git notes add` is silent on success. `git notes show` prints the text back, and `git log` picks it up automatically and prints it under a `Notes:` heading after the message.

That heading is the part worth looking at twice. The note is not part of the commit — the commit's hash is exactly what it was — but the default log output shows it as if it were, which is the whole design. Notes read like part of the message and are stored like a branch.

## Where a note actually lives

```console runnable
$ git notes list
7b948082b98a2826ebc41367e1442b4c9de976fe 24f4ff20c7aeda078e4a29b2817416872dbc39c0

$ git ls-tree refs/notes/commits
100644 blob 7b948082b98a2826ebc41367e1442b4c9de976fe	24f4ff20c7aeda078e4a29b2817416872dbc39c0

$ git cat-file -p "$(git notes list HEAD)"
Reviewed by Night Baker.
```

`git notes list` prints two object names per line: the blob holding the text, then the object it is attached to.

`git ls-tree` shows why. `refs/notes/commits` is an ordinary ref pointing at an ordinary commit, whose tree holds one file per annotated object — and the **file name is the annotated object's full hash**. The content of that file is the note. That is the entire mechanism: a tree used as a lookup table from object name to text.

Because it is a blob like any other, `git cat-file -p` reads it directly.

```console runnable
$ git for-each-ref --format="%(refname) %(objecttype)" refs/notes
refs/notes/commits commit

$ git log --oneline refs/notes/commits
9aa0e14 Notes added by 'git notes add'

$ git notes get-ref
refs/notes/commits
```

The notes ref is a commit, so the notes themselves have a history: every change makes a new commit on `refs/notes/commits` with a message saying which command made it. `git notes get-ref` prints the ref the current settings point at, which is `refs/notes/commits` unless something says otherwise.

Note the name, which trips people up: the ref is `refs/notes/commits`, plural, and `git notes` without `--ref` always means that one.

## Replacing and extending

```console runnable
$ git notes add -m "Something else." HEAD
error: Cannot add notes. Found existing notes for object 24f4ff20c7aeda078e4a29b2817416872dbc39c0. Use '-f' to overwrite existing notes

$ git notes add -f -m "Reviewed by Night Baker on the deck." HEAD
Overwriting existing notes for object 24f4ff20c7aeda078e4a29b2817416872dbc39c0

$ git notes append -m "Tested twice." HEAD

$ git notes show HEAD
Reviewed by Night Baker on the deck.

Tested twice.
```

`git notes add` refuses to overwrite, because losing a review comment to a typo would be a bad afternoon. `-f` overwrites and says so.

`git notes append` adds to what is there, with a blank line between the old text and the new. That makes a note into a small log, which is what a build system wants: one line per run, appended.

There is also `git notes edit`, which opens the note in an editor, and `git notes show` reads it back whichever way it was written.

## More than one

```console runnable
$ git notes add -m "Checked the oven temperature." HEAD~1

$ git notes list
1421c7f3db2291561fce7f375b750926fec533c5 24f4ff20c7aeda078e4a29b2817416872dbc39c0
1f230bc331952b5f6840964439e9622a89277481 86b8037986c7be920dab841ae4d7b108491b6175

$ git log --format="%h %s%n%N" -3
24f4ff2 stall: add the jam stall
Reviewed by Night Baker on the deck.

Tested twice.

86b8037 oven: note the deck oven
Checked the oven temperature.

45f763a yard: note the gate
```

`%N` is the note in a log format. It expands to the note text and nothing if there is none, which is why the third commit shows a blank line.

## Keeping kinds of note apart

Review comments and build results are different things, and putting them in one blob means whoever writes one has to parse around the other. `--ref` picks a different notes ref for the command.

```console runnable
$ git notes --ref=builds add -m "build 41 green" HEAD

$ git notes --ref=builds show HEAD
build 41 green

$ git notes show HEAD
Reviewed by Night Baker on the deck.

Tested twice.

$ git for-each-ref --format="%(refname)" refs/notes
refs/notes/builds
refs/notes/commits
```

`refs/notes/builds` and `refs/notes/commits` now hold separate text for the same commit, and neither knows about the other. A short name given to `--ref` is expanded to `refs/notes/<name>` automatically.

A project usually settles on a handful: one for reviews, one for build results, one for whatever the release process wants to record.

## Showing them

By default `git log` shows only the default ref. Two settings change that.

```console runnable
$ git log -1 --format="%h%n%N"
24f4ff2
Reviewed by Night Baker on the deck.

Tested twice.


$ git config set --local notes.displayRef "refs/notes/*"

$ git log -1 --format="%h%n%N"
24f4ff2
Reviewed by Night Baker on the deck.

Tested twice.
build 41 green


$ git config set --local core.notesRef refs/notes/builds

$ git notes get-ref
refs/notes/builds

$ git notes show HEAD
build 41 green

$ git config unset --local core.notesRef
```

`notes.displayRef` takes a ref or a glob, and can be given more than once; `refs/notes/*` means all of them, and the log then prints each one. On the command line, `--notes=<ref>` does the same for one run, `--notes` with no value means the default, and `--no-notes` turns the display off entirely.

`core.notesRef` is different: it changes which ref `git notes` **operates** on, not just which ones are displayed. With it set to `refs/notes/builds`, a bare `git notes show` reads the build note, and a bare `git notes add` would write one. It is the setting to reach for when a script should only ever touch one namespace.

## Copying a note

```console runnable
$ git notes copy HEAD~1 HEAD
error: Cannot copy notes. Found existing notes for object 24f4ff20c7aeda078e4a29b2817416872dbc39c0. Use '-f' to overwrite existing notes

$ git notes copy -f HEAD HEAD~2

$ git notes show HEAD~2
Reviewed by Night Baker on the deck.

Tested twice.
```

`git notes copy <from> <to>` takes the note attached to one object and attaches the same text to another. It refuses to overwrite without `-f`, exactly as `add` does.

This is what moves a note when a commit is replaced — and doing it by hand is almost never necessary, because Git can do it during a rewrite. That is the rest of the lesson.

## Notes do not follow a rewrite

```console runnable
$ git log --format="%h %s" -1
24f4ff2 stall: add the jam stall

$ echo "The jam stall takes cash only." >> jam.md

$ git commit -q -a --amend --no-edit

$ git log --format="%h %s" -1
895ee7b stall: add the jam stall

$ git notes show HEAD
error: no note found for object 895ee7b7771558d668e3a7d8855c505fb761d5c3.

$ git notes list | wc -l
3
```

The amend produced a new commit with a new hash. The note is still attached to the old one, which nothing points at any more, so `git notes show HEAD` finds nothing. `git notes list` still counts three notes: one of them is now attached to a commit that has fallen out of the history.

This is the single most common complaint about notes, and it is not a bug. Git knows how to copy notes across a rewrite; it just will not do it unless told which refs to copy.

## Telling it to follow

```console runnable
$ git config set --local notes.rewriteRef "refs/notes/*"

$ git notes add -m "Reviewed by Night Baker on the deck." HEAD

$ echo "The jam stall closes at two." >> jam.md

$ git commit -q -a --amend --no-edit

$ git notes show HEAD
Reviewed by Night Baker on the deck.

$ git log --format="%h %s" -1
485ac4b stall: add the jam stall
```

`notes.rewriteRef` is the switch. It takes a ref or a glob, may be given several times, and **has no default** — which is why the first amend lost the note. With `refs/notes/*` set, every notes ref follows a rewrite.

The companion settings say which rewrites count. `notes.rewrite.amend` and `notes.rewrite.rebase` are both true by default, so once `notes.rewriteRef` is set, both commands carry notes over. `notes.rewriteMode` says what to do when the new commit already has a note: `overwrite` is the default, and `concatenate`, `cat_sort_uniq` and `ignore` are the alternatives.

## Across a rebase

```console runnable
$ git switch side
Switched to branch 'side'

$ git notes add -m "Built by the carpenter." HEAD

$ git rebase main
Successfully rebased and updated refs/heads/side.

$ git notes show HEAD
Built by the carpenter.

$ git log --format="%h %s%n%N" -1
de413ee bench: add the long bench
Built by the carpenter.
```

Rebasing writes a new commit for every commit it moves, and with `notes.rewriteRef` set, the notes come with them. For a review comment attached to work that is about to be rebased onto a moving branch, this is the difference between notes being useful and notes being a trap.

```console runnable
$ git config set --local notes.rewrite.amend false

$ echo "The bench is oiled every spring." >> bench.md

$ git commit -q -a --amend --no-edit

$ git notes show HEAD
error: no note found for object c13fd3575caf811b91e976ca620cb366246effea.

$ git config set --local notes.rewrite.amend true
```

Turning `notes.rewrite.amend` off puts the original behaviour back for that one command, while leaving rebase alone.

## Removing one

```console runnable
$ git switch -q main

$ git notes remove HEAD~2
Removing note for object HEAD~2

$ git notes list | wc -l
6

$ git notes show HEAD~2
error: no note found for object 45f763aa7304a11b17c5049f1bf6a5efc2b4099b.
```

`git notes remove` echoes the revision exactly as it was typed, deletes the note, and leaves the commit alone.

The count went up rather than down, and that is the amends and the rebase: every commit they replaced kept its note, and those notes are still in the tree even though nothing in the history points at the objects they annotate. `git notes prune` removes notes whose object no longer exists at all — which is not the same as unreachable, so it will not tidy these up until garbage collection has actually removed the commits. [[maintenance-and-integrity]] is where that happens.

## Where everything ended up

```console runnable
$ git for-each-ref --format="%(refname)" refs/notes
refs/notes/builds
refs/notes/commits

$ git log --oneline refs/notes/commits | head -3
acaa54b Notes removed by 'git notes remove'
9c75970 Notes added by 'git notes copy'
3f04883 Notes added by 'git notes add'

$ git config list --local | grep -E "^(notes|core.notes)"
notes.displayref=refs/notes/*
notes.rewriteref=refs/notes/*
notes.rewrite.amend=true
```

Two notes refs, a history of edits on one of them, and three settings. Nothing has left this machine: notes are not fetched or pushed by default, and a fresh clone of this repository would have none of them. Getting them to somebody else is the next lesson.

Rewriting history on purpose, rather than one amend at a time, is [[migration-and-history-repair]], and the same `notes.rewriteRef` setting applies there.

## Practice

```task
id: notes-attach-and-read
title: Annotate two commits
goal: |
  In the lab, attach the note `Reviewed by Night Baker.` to the tip of `main`, and the note `Checked the oven temperature.` to its parent.

  Write `git notes list` into `../list.txt`, the tip's note on its own into `../note.txt`, and what `git log -1` prints into `../log.txt`.
hints:
  - '`git notes add -m "..." HEAD` attaches one; `HEAD~1` is the parent.'
  - '`git notes show HEAD > ../note.txt` writes just the text.'
  - '`git log -1 > ../log.txt` includes the note, because the default ref is shown automatically.'
setup: |
  NOTES_DIR=/home/learner/lab/signing-and-releases/annotating
  @include shared/notes-start.sh
checks:
  - name: The tip's note reads back
    run: "cat /home/learner/lab/signing-and-releases/annotating/note.txt"
    expect: "Reviewed by Night Baker."
  - name: Two objects are annotated
    run: "grep -c . /home/learner/lab/signing-and-releases/annotating/list.txt"
    expect: "2"
  - name: The log prints the note under its own heading
    run: "grep -o '^Notes:' /home/learner/lab/signing-and-releases/annotating/log.txt"
    expect: "Notes:"
  - name: And the notes ref holds one file per annotated commit
    run: "cd /home/learner/lab/signing-and-releases/annotating/book && git ls-tree refs/notes/commits | wc -l"
    expect: "2"
solution: |
  cd ~/lab/signing-and-releases/annotating/book
  git notes add -m "Reviewed by Night Baker." HEAD
  git notes add -m "Checked the oven temperature." HEAD~1
  git notes list > ../list.txt
  git notes show HEAD > ../note.txt
  git log -1 > ../log.txt
  cat ../list.txt ../note.txt
```

```task
id: notes-second-namespace
title: Keep builds and reviews apart
goal: |
  In the lab, attach `Reviewed by Night Baker.` to the tip of `main` in the default notes ref, and `build 41 green` to the same commit in a notes ref called `builds`.

  Then set the repository to display every notes ref, and write what `git log -1 --format="%h%n%N"` prints into `../both.txt`, and the names of the notes refs that now exist into `../refs.txt`.
hints:
  - '`git notes --ref=builds add -m "build 41 green" HEAD` writes to the second ref; a short name is expanded to `refs/notes/builds`.'
  - '`notes.displayRef` is the setting, and `refs/notes/*` means all of them.'
  - '`git for-each-ref --format="%(refname)" refs/notes > ../refs.txt` lists them.'
setup: |
  NOTES_DIR=/home/learner/lab/signing-and-releases/namespacing
  @include shared/notes-start.sh
checks:
  - name: Both notes refs exist
    run: "cat /home/learner/lab/signing-and-releases/namespacing/refs.txt"
    expect: |
      refs/notes/builds
      refs/notes/commits
  - name: The log shows the build note
    run: "grep -o 'build 41 green' /home/learner/lab/signing-and-releases/namespacing/both.txt"
    expect: "build 41 green"
  - name: And the review note beside it
    run: "grep -o 'Reviewed by Night Baker.' /home/learner/lab/signing-and-releases/namespacing/both.txt"
    expect: "Reviewed by Night Baker."
  - name: The build note is really in its own ref
    run: "cd /home/learner/lab/signing-and-releases/namespacing/book && git notes --ref=builds show HEAD"
    expect: "build 41 green"
solution: |
  cd ~/lab/signing-and-releases/namespacing/book
  git notes add -m "Reviewed by Night Baker." HEAD
  git notes --ref=builds add -m "build 41 green" HEAD
  git config set --local notes.displayRef "refs/notes/*"
  git log -1 --format="%h%n%N" > ../both.txt
  git for-each-ref --format="%(refname)" refs/notes > ../refs.txt
  cat ../both.txt ../refs.txt
```

```task
id: notes-survive-an-amend
title: Lose a note, then keep one
goal: |
  In the lab, attach the note `Reviewed by Night Baker.` to the tip of `main`, then add the line `The jam stall takes cash only.` to `jam.md` and amend the tip with it, keeping the message. Write what `git notes show HEAD` says now into `../lost.txt`, catching both streams.

  Then set the repository to carry every notes ref across a rewrite, attach the same note to the new tip, add the line `The jam stall closes at two.` to `jam.md` and amend again. Write what `git notes show HEAD` says this time into `../kept.txt`.
hints:
  - '`git commit -q -a --amend --no-edit` amends without opening an editor.'
  - 'The first `git notes show` fails, so redirect with `> ../lost.txt 2>&1`.'
  - '`notes.rewriteRef` is the setting; `refs/notes/*` covers all of them. It has no default, which is why the first attempt lost the note.'
setup: |
  NOTES_DIR=/home/learner/lab/signing-and-releases/amending
  @include shared/notes-start.sh
checks:
  - name: The first amend left the note behind
    run: "grep -o 'no note found for object' /home/learner/lab/signing-and-releases/amending/lost.txt"
    expect: "no note found for object"
  - name: The second amend carried it over
    run: "cat /home/learner/lab/signing-and-releases/amending/kept.txt"
    expect: "Reviewed by Night Baker."
  - name: The setting that made the difference is recorded
    run: "cd /home/learner/lab/signing-and-releases/amending/book && git config get notes.rewriteRef"
    expect: "refs/notes/*"
  - name: And both lines reached the file
    run: "wc -l < /home/learner/lab/signing-and-releases/amending/book/jam.md"
    expect: "3"
solution: |
  cd ~/lab/signing-and-releases/amending/book
  git notes add -m "Reviewed by Night Baker." HEAD
  printf '%s\n' 'The jam stall takes cash only.' >> jam.md
  git commit -q -a --amend --no-edit
  git notes show HEAD > ../lost.txt 2>&1
  git config set --local notes.rewriteRef "refs/notes/*"
  git notes add -m "Reviewed by Night Baker." HEAD
  printf '%s\n' 'The jam stall closes at two.' >> jam.md
  git commit -q -a --amend --no-edit
  git notes show HEAD > ../kept.txt 2>&1
  cat ../lost.txt ../kept.txt
```

```task
id: notes-follow-a-rebase
title: Carry a note through a rebase
goal: |
  In the lab, switch to `side`, attach the note `Built by the carpenter.` to its tip, and set the repository to carry every notes ref across a rewrite.

  Then rebase `side` onto `main`, writing what the rebase prints into `../rebase.txt`, and the note on the new tip into `../note.txt`.
hints:
  - '`git switch side` first, and the note goes on `HEAD`.'
  - '`notes.rewriteRef` has to be set *before* the rebase, or the note stays on the old commit.'
  - '`git rebase main > ../rebase.txt 2>&1` catches the summary line.'
setup: |
  NOTES_DIR=/home/learner/lab/signing-and-releases/rebasingnotes
  @include shared/notes-start.sh
checks:
  - name: The note is on the rebased commit
    run: "cat /home/learner/lab/signing-and-releases/rebasingnotes/note.txt"
    expect: "Built by the carpenter."
  - name: And asking the branch directly agrees
    run: "cd /home/learner/lab/signing-and-releases/rebasingnotes/book && git notes show side"
    expect: "Built by the carpenter."
  - name: The rebase said it succeeded
    run: "grep -o 'Successfully rebased and updated refs/heads/side.' /home/learner/lab/signing-and-releases/rebasingnotes/rebase.txt"
    expect: "Successfully rebased and updated refs/heads/side."
  - name: And side now sits on top of main
    run: "cd /home/learner/lab/signing-and-releases/rebasingnotes/book && git merge-base --is-ancestor main side && echo linear"
    expect: "linear"
solution: |
  cd ~/lab/signing-and-releases/rebasingnotes/book
  git switch side
  git notes add -m "Built by the carpenter." HEAD
  git config set --local notes.rewriteRef "refs/notes/*"
  git rebase main > ../rebase.txt 2>&1
  git notes show HEAD > ../note.txt
  cat ../rebase.txt ../note.txt
```

## Check yourself

```quiz
id: notes-where-stored
question: "What is `refs/notes/commits` actually pointing at?"
options:
  - id: a
    text: "A blob holding every note, one per line."
  - id: b
    text: "A commit whose tree holds one file per annotated object, named after that object's full hash."
    correct: true
  - id: c
    text: "A file in `.git/notes` outside the object store."
  - id: d
    text: "Nothing — notes are stored inside the commits they annotate."
explanation: "It is an ordinary ref pointing at an ordinary commit. The tree is a lookup table: the file name is the annotated object's hash and the file content is the note, which is why `git ls-tree` and `git cat-file -p` read it with no special commands. Every change to a note makes a new commit on that ref, so the notes have their own history."
```

```quiz
id: notes-amend-loses
question: "A commit with a note is amended, and `git notes show HEAD` now says no note was found. Why?"
options:
  - id: a
    text: "Amending deletes notes."
  - id: b
    text: "The note is attached to the old commit's hash, and the amend made a new commit with a different hash; `notes.rewriteRef` is unset, so nothing copied it over."
    correct: true
  - id: c
    text: "`notes.rewrite.amend` defaults to false."
  - id: d
    text: "The note was written to the wrong ref."
explanation: "Notes are attached by object name. An amend produces a different object, so the note stays where it was. `notes.rewrite.amend` is true by default, but `notes.rewriteRef` has no default at all, so Git does not know which refs to carry and carries none."
```

```quiz
id: notes-coreref-vs-displayref
question: "What is the difference between `core.notesRef` and `notes.displayRef`?"
options:
  - id: a
    text: "They are the same setting under two names."
  - id: b
    text: "`core.notesRef` changes which ref `git notes` reads and writes; `notes.displayRef` only changes which refs `git log` prints."
    correct: true
  - id: c
    text: "`core.notesRef` is for the server and `notes.displayRef` for the client."
  - id: d
    text: "`notes.displayRef` accepts one ref, `core.notesRef` accepts a glob."
explanation: "One moves the target of the commands, the other widens the view. Setting `notes.displayRef` to `refs/notes/*` shows every namespace in the log while `git notes add` still writes to `refs/notes/commits`; setting `core.notesRef` makes a bare `git notes` command operate on whichever ref it names."
```

```quiz
id: notes-append
question: "A commit already has the note `Reviewed by Night Baker.` What does `git notes append -m \"Tested twice.\"` leave on it?"
options:
  - id: a
    text: "Only `Tested twice.`"
  - id: b
    text: "Both lines, with a blank line between them."
    correct: true
  - id: c
    text: "An error, because a note already exists."
  - id: d
    text: "Both lines joined with a space."
explanation: "`append` extends the existing note, separating the old text from the new with a blank line, which makes a note usable as a running log. `add` would refuse with an error naming the object and suggesting `-f`, and `add -f` would replace the text outright."
```
