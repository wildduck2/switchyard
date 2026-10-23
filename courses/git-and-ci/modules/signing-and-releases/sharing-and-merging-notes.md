---
id: sharing-and-merging-notes
title: "Sharing and merging notes"
summary: "Notes are not branches and not tags, so nothing fetches or pushes them for you — a clone of a repository full of notes arrives with none. This lesson moves them by hand and then by configuration, makes two people annotate the same commit, and works through every way Git offers to settle the argument."
minutes: 90
objectives:
  - "See exactly what an ordinary clone leaves behind, and why"
  - "Move notes with an explicit refspec on `git fetch` and `git push`"
  - "Keep fetched notes in their own namespace with an extra `remote.origin.fetch` line"
  - "Read a rejected push of a notes ref, and why it is rejected"
  - "Resolve a notes conflict by hand in `.git/NOTES_MERGE_WORKTREE`"
  - "Settle one automatically with `ours`, `theirs`, `union` and `cat_sort_uniq`"
  - "Set a default with `notes.mergeStrategy`"
sources:
  - title: "git-notes(1), NOTES MERGE STRATEGIES"
    url: https://git-scm.com/docs/git-notes#_notes_merge_strategies
  - title: "git-config(1), notes.mergeStrategy"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-notesmergeStrategy
  - title: "git-fetch(1), refspecs"
    url: https://git-scm.com/docs/git-fetch#Documentation/git-fetch.txt-ltrefspecgt
resources:
  - title: "gitrevisions(7)"
    url: https://git-scm.com/docs/gitrevisions
    kind: reference
    note: "How a ref name is resolved, which is what a notes refspec is naming on both sides."
  - title: "git-notes(1), --ref"
    url: https://git-scm.com/docs/git-notes#Documentation/git-notes.txt---refltrefgt
    kind: reference
    note: "Short names and full ref names, and how a merge target is spelled."
---

## Nothing moves them for you

A clone brings branches and tags. It does not bring notes.

That is not an oversight. A branch is work; a tag is a release; a note is an opinion somebody had about a commit, and Git takes the view that opinions should travel only when asked for. The cost is that the first time anyone uses notes on a project, they appear to vanish the moment somebody else clones it.

The lab has a server, the repository that wrote a note and pushed it, and a clone made afterwards.

```console runnable
$ cd ~/lab/signing-and-releases/sharing

$ ls
book
desk
server.git

$ git -C book notes list
2d57224989a266c5029df686d80a0cb50674e4de be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ git -C book ls-remote origin
be590d6621f057c28c46eaaa7a8afe1aeca634d5	HEAD
be590d6621f057c28c46eaaa7a8afe1aeca634d5	refs/heads/main
299b1ad94b9c1605ba882ec3fe73dab49ef0a5dc	refs/notes/commits
```

The note is on the server: `git ls-remote` lists `refs/notes/commits` right next to `refs/heads/main`. It is a ref like any other and the server is holding it.

```console runnable
$ cd desk

$ git log --oneline -1
be590d6 stall: add the jam stall

$ git for-each-ref refs/notes

$ git notes list

$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
```

The clone has the commit, and nothing else. No notes ref, no notes, and no `Notes:` section in the log.

The last line is the reason. A clone writes one fetch refspec into the config — `+refs/heads/*:refs/remotes/origin/*` — and that is the whole of what `git fetch` will ever bring back. Notes are not under `refs/heads`, so they are never asked for.

## Asking for them

```console runnable
$ git fetch origin "refs/notes/*:refs/notes/*"
From ../server
 * [new ref]         refs/notes/commits -> refs/notes/commits

$ git notes show HEAD
Reviewed by Day Baker.

$ git log -1
commit be590d6621f057c28c46eaaa7a8afe1aeca634d5
Author: Day Baker <day@yard.example>
Date:   Tue Sep 22 07:00:00 2026 +0000

    stall: add the jam stall

Notes:
    Reviewed by Day Baker.
```

One refspec on the command line, and the notes arrive. `refs/notes/*:refs/notes/*` says: take every ref under `refs/notes` on the other side and write it to the same name here. The note shows up in `git log` immediately, because the default display ref is the one that was just created.

This works, and for a one-off it is fine. As a habit it is a trap, and the trap is worth seeing before building it into the configuration.

The refspec writes straight onto the local `refs/notes/commits`. Today that ref did not exist. Tomorrow it will hold notes written here, and a fetch with `+` in front of it would overwrite them with the server's copy, silently. Local notes are not stashed anywhere; they would simply be gone.

The fix is the same one Git uses for branches. A fetched branch does not land on `refs/heads/main`; it lands on `refs/remotes/origin/main`, and a merge brings it into the local branch afterwards. Notes get the same treatment, with a namespace of their own.

```console runnable
$ git update-ref -d refs/notes/commits

$ git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"

$ git config get --all remote.origin.fetch
+refs/heads/*:refs/remotes/origin/*
+refs/notes/*:refs/notes/origin/*

$ git fetch origin
From ../server
 * [new ref]         refs/notes/commits -> refs/notes/origin/commits

$ git for-each-ref --format="%(refname)" refs/notes
refs/notes/origin/commits

$ git notes merge refs/notes/origin/commits

$ git notes show HEAD
Reviewed by Day Baker.
```

Now the config has two fetch refspecs. The first brings branches to `refs/remotes/origin/*`; the second brings notes to `refs/notes/origin/*`, which is a plain ref name and not a special kind of remote-tracking ref — Git has no such thing for notes, so the convention is just to write `origin` into the path and keep it out of the way.

A plain `git fetch origin` now collects both. The local `refs/notes/commits` is untouched, and `git notes merge` is what brings the fetched copy into it — here a fast-forward onto nothing, since there was nothing local.

## Two people, one commit

```console runnable
$ git notes add -f -m "Checked by Night Baker on the deck." HEAD
Overwriting existing notes for object be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ git -C ../book notes append -m "Also tested on the deck oven." HEAD

$ git -C ../book push origin refs/notes/commits
To ../server.git
   299b1ad..c1136b8  refs/notes/commits -> refs/notes/commits
```

Night overwrote the note here; Day appended to it over there and pushed. Both started from the same note, and both notes refs now have commits the other does not.

```console runnable
$ git push origin refs/notes/commits
To ../server.git
 ! [rejected]        refs/notes/commits -> refs/notes/commits (fetch first)
error: failed to push some refs to '../server.git'
hint: Updates were rejected because the remote contains work that you do not
hint: have locally. This is usually caused by another repository pushing to
hint: the same ref. If you want to integrate the remote changes, use
hint: 'git pull' before pushing again.
hint: See the 'Note about fast-forwards' in 'git push --help' for details.
```

That is an ordinary non-fast-forward rejection, and it reads exactly like one on a branch, because `refs/notes/commits` on the server is an ordinary ref. The hint suggests `git pull`, which is not the command here — notes are merged with `git notes merge`, not `git merge` — but the diagnosis is right: fetch first.

```console runnable
$ git fetch origin
From ../server
   299b1ad..c1136b8  refs/notes/commits -> refs/notes/origin/commits

$ git rev-parse refs/notes/commits > ../mine.txt

$ git log --oneline -1 refs/notes/commits
2e7efa1 Notes added by 'git notes add'

$ git log --oneline -1 refs/notes/origin/commits
c1136b8 Notes added by 'git notes append'
```

The fetch updates the `origin` copy and leaves the local one alone, which is what the extra refspec bought. The two notes refs now point at different commits, and the current local one is written to a file so the rest of the lesson can put it back between experiments.

## Conflict

```console runnable
$ git notes merge refs/notes/origin/commits
Automatic notes merge failed. Fix conflicts in .git/NOTES_MERGE_WORKTREE and commit the result with 'git notes merge --commit', or abort the merge with 'git notes merge --abort'.
Auto-merging notes for be590d6621f057c28c46eaaa7a8afe1aeca634d5
CONFLICT (content): Merge conflict in notes for object be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ ls .git/NOTES_MERGE_WORKTREE
be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ cat .git/NOTES_MERGE_WORKTREE/*
<<<<<<< refs/notes/commits
Checked by Night Baker on the deck.
=======
Reviewed by Day Baker.

Also tested on the deck oven.
>>>>>>> refs/notes/origin/commits
```

Notes are merged three-way, note by note, exactly like files. Both sides changed the note on the same commit, so the merge stops.

`.git/NOTES_MERGE_WORKTREE` is where it stops. It is a real directory containing one file per unresolved note, named after the annotated object — the same naming the notes tree itself uses — and the file holds the usual conflict markers, with the local ref's name on the first and the merged ref's name on the last. [[merge-engine]] covers what those markers mean in detail; they mean the same thing here.

```console runnable
$ git notes merge --abort

$ git notes show HEAD
Checked by Night Baker on the deck.
```

`git notes merge --abort` removes the worktree and leaves the local notes ref exactly as it was.

## Letting Git decide

Four strategies settle a notes conflict without opening anything.

```console runnable
$ git notes merge -s theirs refs/notes/origin/commits
Using remote notes for be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ git notes show HEAD
Reviewed by Day Baker.

Also tested on the deck oven.

$ git update-ref refs/notes/commits "$(cat ../mine.txt)"
```

`theirs` takes the note from the ref being merged and says so.

```console runnable
$ git notes merge -s ours refs/notes/origin/commits
Using local notes for be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ git notes show HEAD
Checked by Night Baker on the deck.

$ git update-ref refs/notes/commits "$(cat ../mine.txt)"
```

`ours` keeps the local one. Notice that both of these are per-note decisions, not per-merge: a merge of a hundred notes with two conflicts resolves ninety-eight of them normally and applies the strategy only to the two.

```console runnable
$ git notes merge -s union refs/notes/origin/commits
Concatenating local and remote notes for be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ git notes show HEAD
Checked by Night Baker on the deck.

Reviewed by Day Baker.

Also tested on the deck oven.

$ git update-ref refs/notes/commits "$(cat ../mine.txt)"
```

`union` concatenates, local first, with a blank line between. For notes used as a running log — build results, deployment stamps — this is almost always the right answer, because every line is worth keeping and the order barely matters.

There is a fourth, `cat_sort_uniq`, which concatenates and then sorts the lines and drops duplicates. It is for notes that are a set of one-line facts rather than prose, where the same line being added twice means nothing.

## Resolving by hand

```console runnable
$ git notes merge refs/notes/origin/commits
Automatic notes merge failed. Fix conflicts in .git/NOTES_MERGE_WORKTREE and commit the result with 'git notes merge --commit', or abort the merge with 'git notes merge --abort'.
Auto-merging notes for be590d6621f057c28c46eaaa7a8afe1aeca634d5
CONFLICT (content): Merge conflict in notes for object be590d6621f057c28c46eaaa7a8afe1aeca634d5

$ printf "Reviewed by Day Baker.\nChecked by Night Baker on the deck.\n" > .git/NOTES_MERGE_WORKTREE/$(git rev-parse HEAD)

$ git notes merge --commit

$ git notes show HEAD
Reviewed by Day Baker.
Checked by Night Baker on the deck.
```

The worktree file is an ordinary file. Writing the wanted text over it and running `git notes merge --commit` finishes the merge with that content, and the result is one note with both halves and nothing else.

`--commit` is silent on success, which after the noise of the conflict is slightly unnerving. `git notes show` is the confirmation.

## Sending it back

```console runnable
$ git push origin refs/notes/commits
To ../server.git
   c1136b8..1170e20  refs/notes/commits -> refs/notes/commits

$ git -C ../book fetch origin "refs/notes/*:refs/notes/origin/*"
From ../server
 * [new ref]         refs/notes/commits -> refs/notes/origin/commits

$ git -C ../book notes merge refs/notes/origin/commits
Fast-forward

$ git -C ../book notes show HEAD
Reviewed by Day Baker.
Checked by Night Baker on the deck.
```

Now the push is a fast-forward and the server takes it. Day's repository fetches into its own `origin` namespace and merges, and this time the merge is a fast-forward: nothing changed on Day's side since the push, so the local notes ref simply catches up.

Both sides now hold the same note, and the server holds it too. Pushing notes needs the refspec spelled out every time, exactly like fetching did — `git push origin refs/notes/commits`, or `refs/notes/*:refs/notes/*` for all of them. There is a `remote.<name>.push` setting for that, and the same warning applies as for fetch: it makes every `git push` send notes, which is usually what a project that uses notes wants. [[hosting-and-transports]] covers the refspec grammar in full.

## A default strategy

```console runnable
$ git config set --local notes.mergeStrategy union

$ git config get notes.mergeStrategy
union
```

`notes.mergeStrategy` sets the strategy for every `git notes merge` that does not pass `-s`. There is a per-ref form too, `notes.<name>.mergeStrategy`, where `<name>` is the notes ref without the `refs/notes/` prefix — so reviews can stay manual while build logs take the union.

## Where everything ended up

```console runnable
$ git ls-remote origin
be590d6621f057c28c46eaaa7a8afe1aeca634d5	HEAD
be590d6621f057c28c46eaaa7a8afe1aeca634d5	refs/heads/main
1170e20a993c7750ec3d494161a30e17c50e7241	refs/notes/commits

$ git for-each-ref --format="%(refname)" refs/notes
refs/notes/commits
refs/notes/origin/commits

$ git log --oneline refs/notes/commits
1170e20 Merged notes from refs/notes/origin/commits into refs/notes/commits
2e7efa1 Notes added by 'git notes add'
c1136b8 Notes added by 'git notes append'
299b1ad Notes added by 'git notes add'
```

Two notes refs locally, one on the server, and a notes history with a merge in it. The merge commit's message names both refs, which makes the notes ref's own log a readable account of who annotated what and when the opinions were reconciled.

## Practice

```task
id: notes-fetch-what-a-clone-missed
title: Collect the notes a clone left behind
goal: |
  In the lab, work in `desk`, the clone. Add a fetch refspec to `origin` that brings every notes ref back under `refs/notes/origin/`, fetch, and merge the fetched notes into the local notes ref.

  Write the note that lands on the tip into `../note.txt`, what `git log -1` prints into `../log.txt`, and the names of the notes refs that now exist into `../refs.txt`.
hints:
  - '`git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"` adds a second refspec without replacing the first.'
  - 'A plain `git fetch origin` then collects both branches and notes.'
  - '`git notes merge refs/notes/origin/commits` brings the fetched copy into the local ref.'
  - '`git for-each-ref --format="%(refname)" refs/notes > ../refs.txt` lists them.'
setup: |
  NSHARE_DIR=/home/learner/lab/signing-and-releases/fetching
  @include shared/notes-sharing-start.sh
checks:
  - name: The note arrived
    run: "cat /home/learner/lab/signing-and-releases/fetching/note.txt"
    expect: "Reviewed by Day Baker."
  - name: And the log prints it
    run: "grep -o '^Notes:' /home/learner/lab/signing-and-releases/fetching/log.txt"
    expect: "Notes:"
  - name: Both the local and the fetched ref exist
    run: "cat /home/learner/lab/signing-and-releases/fetching/refs.txt"
    expect: |
      refs/notes/commits
      refs/notes/origin/commits
  - name: And asking the clone directly agrees
    run: "cd /home/learner/lab/signing-and-releases/fetching/desk && git notes show HEAD"
    expect: "Reviewed by Day Baker."
solution: |
  cd ~/lab/signing-and-releases/fetching/desk
  git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"
  git fetch origin
  git notes merge refs/notes/origin/commits
  git notes show HEAD > ../note.txt
  git log -1 > ../log.txt
  git for-each-ref --format="%(refname)" refs/notes > ../refs.txt
  cat ../note.txt ../refs.txt
```

```task
id: notes-push-and-be-refused
title: Annotate from both sides
goal: |
  In the lab, first collect the server's notes into `desk` as in the previous task.

  Then replace the note on `desk`'s tip with `Checked by Night Baker on the deck.`, and in `book` append `Also tested on the deck oven.` to the same commit's note and push it to the server.

  Now try to push the notes ref from `desk`, and write what the attempt prints into `../rejected.txt`, catching both streams.
hints:
  - '`git notes add -f -m "..." HEAD` replaces an existing note.'
  - '`git -C ../book notes append -m "..." HEAD` works on the other repository without leaving this one.'
  - 'Pushing notes needs the ref spelled out: `git push origin refs/notes/commits`.'
  - 'The push fails, so redirect with `> ../rejected.txt 2>&1`.'
setup: |
  NSHARE_DIR=/home/learner/lab/signing-and-releases/diverging
  @include shared/notes-sharing-start.sh
checks:
  - name: The server refused the push
    run: "grep -o '\\[rejected\\]' /home/learner/lab/signing-and-releases/diverging/rejected.txt"
    expect: "[rejected]"
  - name: And said to fetch first
    run: "grep -o 'fetch first' /home/learner/lab/signing-and-releases/diverging/rejected.txt"
    expect: "fetch first"
  - name: The clone kept its own note
    run: "cd /home/learner/lab/signing-and-releases/diverging/desk && git notes show HEAD"
    expect: "Checked by Night Baker on the deck."
  - name: And the other repository has the appended one
    run: "cd /home/learner/lab/signing-and-releases/diverging/book && git notes show HEAD | tail -1"
    expect: "Also tested on the deck oven."
solution: |
  cd ~/lab/signing-and-releases/diverging/desk
  git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"
  git fetch origin
  git notes merge refs/notes/origin/commits
  git notes add -f -m "Checked by Night Baker on the deck." HEAD
  git -C ../book notes append -m "Also tested on the deck oven." HEAD
  git -C ../book push origin refs/notes/commits
  git push origin refs/notes/commits > ../rejected.txt 2>&1
  cat ../rejected.txt
```

```task
id: notes-resolve-a-conflict
title: Settle it by hand
goal: |
  In the lab, reach the same divergence as before: collect the notes into `desk`, replace its note with `Checked by Night Baker on the deck.`, append `Also tested on the deck oven.` in `book` and push that.

  Then fetch in `desk` and merge the fetched notes. Write what the failed merge prints into `../conflict.txt`, catching both streams.

  Resolve it so the note reads exactly these two lines, in this order, and finish the merge:

  ```
  Reviewed by Day Baker.
  Checked by Night Baker on the deck.
  ```

  Write the resolved note into `../resolved.txt`.
hints:
  - 'The conflicted file is `.git/NOTES_MERGE_WORKTREE/$(git rev-parse HEAD)` — one file per unresolved note, named after the annotated commit.'
  - 'Write the wanted text over it; `printf` with two lines is enough.'
  - '`git notes merge --commit` finishes the merge and is silent on success.'
setup: |
  NSHARE_DIR=/home/learner/lab/signing-and-releases/resolving
  @include shared/notes-sharing-start.sh
checks:
  - name: The merge really conflicted
    run: "grep -o 'CONFLICT (content): Merge conflict in notes for object' /home/learner/lab/signing-and-releases/resolving/conflict.txt"
    expect: "CONFLICT (content): Merge conflict in notes for object"
  - name: The resolved note holds both halves
    run: "cat /home/learner/lab/signing-and-releases/resolving/resolved.txt"
    expect: |
      Reviewed by Day Baker.
      Checked by Night Baker on the deck.
  - name: And that is what the repository shows
    run: "cd /home/learner/lab/signing-and-releases/resolving/desk && git notes show HEAD"
    expect: |
      Reviewed by Day Baker.
      Checked by Night Baker on the deck.
  - name: The notes ref records the merge
    run: "cd /home/learner/lab/signing-and-releases/resolving/desk && git log --oneline -1 refs/notes/commits | cut -d' ' -f2-"
    expect: "Merged notes from refs/notes/origin/commits into refs/notes/commits"
solution: |
  cd ~/lab/signing-and-releases/resolving/desk
  git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"
  git fetch origin
  git notes merge refs/notes/origin/commits
  git notes add -f -m "Checked by Night Baker on the deck." HEAD
  git -C ../book notes append -m "Also tested on the deck oven." HEAD
  git -C ../book push origin refs/notes/commits
  git fetch origin
  git notes merge refs/notes/origin/commits > ../conflict.txt 2>&1
  printf 'Reviewed by Day Baker.\nChecked by Night Baker on the deck.\n' > .git/NOTES_MERGE_WORKTREE/$(git rev-parse HEAD)
  git notes merge --commit
  git notes show HEAD > ../resolved.txt
  cat ../conflict.txt ../resolved.txt
```

```task
id: notes-keep-everything
title: Keep both and publish the result
goal: |
  In the lab, reach the same divergence once more: collect the notes into `desk`, replace its note with `Checked by Night Baker on the deck.`, append `Also tested on the deck oven.` in `book`, push that, and fetch again in `desk`.

  Then merge the fetched notes keeping every line from both sides, and write what the merge prints into `../union.txt`.

  Push the merged notes ref back to the server, and in `book` fetch it into `refs/notes/origin/` and merge it there too, so both repositories hold the same note.
hints:
  - '`-s union` is the strategy that concatenates rather than choosing.'
  - 'The merge prints one line per note it had to settle; redirect it with `> ../union.txt 2>&1`.'
  - 'Pushing is `git push origin refs/notes/commits`, and it is a fast-forward now.'
  - 'In the other repository, `git -C ../book fetch origin "refs/notes/*:refs/notes/origin/*"` then `git -C ../book notes merge refs/notes/origin/commits`.'
setup: |
  NSHARE_DIR=/home/learner/lab/signing-and-releases/publishing
  @include shared/notes-sharing-start.sh
checks:
  - name: The merge concatenated rather than chose
    run: "grep -o 'Concatenating local and remote notes for' /home/learner/lab/signing-and-releases/publishing/union.txt"
    expect: "Concatenating local and remote notes for"
  - name: The local half comes first
    run: "cd /home/learner/lab/signing-and-releases/publishing/desk && git notes show HEAD | head -1"
    expect: "Checked by Night Baker on the deck."
  - name: And the fetched half is still there at the end
    run: "cd /home/learner/lab/signing-and-releases/publishing/desk && git notes show HEAD | tail -1"
    expect: "Also tested on the deck oven."
  - name: The other repository ended up with all five lines
    run: "cd /home/learner/lab/signing-and-releases/publishing/book && git notes show HEAD | wc -l"
    expect: "5"
solution: |
  cd ~/lab/signing-and-releases/publishing/desk
  git config --add remote.origin.fetch "+refs/notes/*:refs/notes/origin/*"
  git fetch origin
  git notes merge refs/notes/origin/commits
  git notes add -f -m "Checked by Night Baker on the deck." HEAD
  git -C ../book notes append -m "Also tested on the deck oven." HEAD
  git -C ../book push origin refs/notes/commits
  git fetch origin
  git notes merge -s union refs/notes/origin/commits > ../union.txt 2>&1
  git push origin refs/notes/commits
  git -C ../book fetch origin "refs/notes/*:refs/notes/origin/*"
  git -C ../book notes merge refs/notes/origin/commits
  git notes show HEAD
  cat ../union.txt
```

## Check yourself

```quiz
id: notes-clone-omits
question: "Why does a fresh clone of a repository whose server holds `refs/notes/commits` arrive with no notes?"
options:
  - id: a
    text: "The server refuses to serve notes refs."
  - id: b
    text: "Clone writes a single fetch refspec covering `refs/heads/*`, and notes are not under `refs/heads`, so they are never requested."
    correct: true
  - id: c
    text: "Notes are stored outside the object database and cannot be transferred."
  - id: d
    text: "Notes are only transferred by `git pull`, not by `git clone`."
explanation: "`git ls-remote` shows the notes ref sitting on the server alongside the branches. Nothing hides it; the clone simply never asks, because the one refspec it configures names branches only. Adding a second refspec, or naming one on the command line, brings them over."
```

```quiz
id: notes-fetch-destination
question: "Why fetch notes into `refs/notes/origin/*` rather than straight onto `refs/notes/*`?"
options:
  - id: a
    text: "Git refuses to fetch onto `refs/notes/*`."
  - id: b
    text: "Because a forced fetch onto the local notes ref would overwrite notes written here, with nothing kept anywhere."
    correct: true
  - id: c
    text: "Because the notes ref must stay empty for `git notes merge` to work."
  - id: d
    text: "It makes no difference; it is only a naming convention."
explanation: "It is the same reason branches land on `refs/remotes/origin/*`. Fetching onto the ref you also write to means the server's copy replaces yours silently. Keeping them apart lets `git notes merge` combine the two, which is where the conflict handling lives."
```

```quiz
id: notes-merge-worktree
question: "A notes merge conflicts. What is in `.git/NOTES_MERGE_WORKTREE`?"
options:
  - id: a
    text: "A copy of the whole notes tree."
  - id: b
    text: "One file per unresolved note, named after the annotated object, holding the usual conflict markers."
    correct: true
  - id: c
    text: "A patch to apply with `git apply`."
  - id: d
    text: "The merge's log output."
explanation: "Only the notes that could not be merged automatically appear there, each named after the commit it annotates. Edit the file to what the note should say and run `git notes merge --commit`, or run `git notes merge --abort` to drop the whole attempt and leave the local notes ref untouched."
```

```quiz
id: notes-union-strategy
question: "A notes ref is used as a build log, one line appended per run, and two machines both appended before either pushed. Which merge strategy fits?"
options:
  - id: a
    text: "`ours`, so the local machine's log wins."
  - id: b
    text: "`theirs`, so the server's copy wins."
  - id: c
    text: "`union`, or `cat_sort_uniq` if duplicate lines should collapse."
    correct: true
  - id: d
    text: "None; the merge has to be resolved by hand every time."
explanation: "Both halves are worth keeping, so concatenation is the right answer, and `notes.mergeStrategy` or the per-ref `notes.<name>.mergeStrategy` makes it the default for that ref. `cat_sort_uniq` additionally sorts and removes duplicates, which suits a set of one-line facts rather than prose."
```
