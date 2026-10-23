---
id: moving-and-removing-files
title: Moving and removing files
summary: "Git tracks content, not file identity, so a rename is a deletion and an addition that happen to look alike. Record moves with git mv or by hand, remove files from the project with git rm, untrack one without deleting it with git rm --cached, and stage a batch of filesystem changes with git add -u."
minutes: 35
objectives:
  - Record a rename with git mv and read the R status it produces
  - Produce the same result by moving a file and staging both halves
  - Stage changes to tracked files, deletions included, with git add -u
  - Remove files and directories from the project with git rm and git rm -r
  - Stop tracking a file while keeping it on disk with git rm --cached
  - Explain why a renamed and rewritten file is recorded as a delete and an add
sources:
  - title: "Pro Git, 2.2 Recording Changes - Moving Files"
    url: https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository#_git_mv
  - title: "git-mv"
    url: https://git-scm.com/docs/git-mv
  - title: "git-rm"
    url: https://git-scm.com/docs/git-rm
  - title: "git-add"
    url: https://git-scm.com/docs/git-add
resources:
  - title: "git-diff: rename detection"
    url: https://git-scm.com/docs/git-diff#Documentation/git-diff.txt--Mltngt
    kind: reference
    note: "The -M option and its similarity threshold, which is what turns a delete and an add back into a rename when Git shows you a commit."
  - title: "git-log: --follow"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt---follow
    kind: reference
    note: "Following a single file's history across renames, which is the reader's side of what this lesson records."
---

## Git has no rename

A commit is a snapshot of paths and contents. There is no field in it for *this file used to be called something else*, so there is nothing for a rename to record. When Git tells you a file was renamed, it worked that out afterwards by noticing that one path disappeared and another appeared with the same content.

That single fact explains everything in this lesson: why `git mv` is a convenience rather than a feature, why a rename plus a rewrite is reported as two unrelated changes, and why removing a file from the project and deleting it from the disk are two different operations that one command happens to do together.

Build a small project to move things around in:

```console runnable
$ mkdir -p ~/lab/everyday-git/moving-and-removing

$ cd ~/lab/everyday-git/moving-and-removing

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ mkdir -p docs/2026

$ printf 'sourdough 12\nrye 8\nspelt 6\nolive 3\n' > recipes.txt

$ printf 'seven until two\n' > hours.txt

$ printf 'sourdough,3.20\nrye,2.80\n' > prices.csv

$ printf 'cinnamon 6\nbrioche 5\nstollen 2\npanettone 1\n' > specials.txt

$ printf 'Weekly order sheet\n' > docs/notes.md

$ printf 'Open the second oven\n' > docs/2026/plan.md

$ printf 'BAKERY_PORT=8080\n' > local.env

$ git add .

$ git commit -q -m "Record the first order sheet"

$ git ls-files
docs/2026/plan.md
docs/notes.md
hours.txt
local.env
prices.csv
recipes.txt
specials.txt
```

## git mv

```console runnable
$ git mv recipes.txt menu.txt

$ git status --short
R  recipes.txt -> menu.txt

$ ls
docs
hours.txt
local.env
menu.txt
prices.csv
specials.txt

$ git diff --cached --stat
 recipes.txt => menu.txt | 0
 1 file changed, 0 insertions(+), 0 deletions(-)

$ git diff --cached --name-status
R100	recipes.txt	menu.txt

$ git commit -q -m "Rename the order sheet to the menu"

$ git show --stat HEAD
commit ee5c4c147ff085fe4a032277919fb647a4246ce7
Author: John Doe <john@example.com>
Date:   Mon Oct 19 20:30:20 2026 +0000

    Rename the order sheet to the menu

 recipes.txt => menu.txt | 0
 1 file changed, 0 insertions(+), 0 deletions(-)
```

The file moved on disk and the change is staged, in one command. Read the three reports of it:

- **`R  recipes.txt -> menu.txt`** — `R` for renamed, in the first column because it is staged.
- **`recipes.txt => menu.txt | 0`** in the diffstat: zero lines changed, because nothing about the content did.
- **`R100`** in `--name-status`: a rename with a similarity of 100 percent. That number is the measurement Git made, and the next section is about what happens when it is lower.

## The same thing, by hand

`git mv old new` is exactly `mv old new`, then `git rm --cached old`, then `git add new`. Doing it the long way shows what Git is actually recording:

```console runnable
$ mv hours.txt opening.txt

$ git status --short
 D hours.txt
?? opening.txt

$ git add -u

$ git status --short
D  hours.txt
?? opening.txt

$ git add opening.txt

$ git status --short
R  hours.txt -> opening.txt

$ git diff --cached --name-status
R100	hours.txt	opening.txt

$ git commit -q -m "Rename the hours file to opening"
```

After the plain `mv`, Git sees a tracked file missing — **` D hours.txt`**, unstaged — and a file it has never heard of. Nothing connects them.

`git add -u` stages the deletion. `git add opening.txt` stages the addition. And the moment both halves are staged, the same status that showed a delete and an untracked file shows **`R  hours.txt -> opening.txt`**: Git compared the content of the added blob with the content of the deleted one, found them identical, and reported a rename.

The rename was never recorded. It was inferred, from a snapshot that contains only paths and contents, which is why `git mv` saves keystrokes and nothing else. It is still worth using, because it keeps the two halves in step and fails loudly when something is wrong.

```quiz
id: paths-mv-is-convenience
question: You move a tracked file with the shell's mv and stage both the deletion and the new file. How does the resulting commit differ from one made with git mv?
options:
  - It records a delete and an add instead of a rename
  - text: Not at all - both produce the same snapshot, and the rename is detected when the commit is read
    correct: true
  - git mv stores the old name in the commit
  - The commit made by hand cannot be followed with git log --follow
explain: A commit holds paths and contents, with no field for a rename. Both routes produce the identical snapshot, and anything that reports a rename is comparing contents after the fact.
```

## git add -u and git add -A

The command that staged the deletion above is worth a section of its own, because the difference between its two forms is the difference between *the files Git knows about* and *everything*:

```console runnable
$ printf 'spelt 7\n' >> menu.txt

$ rm prices.csv

$ printf 'rye,2.90\n' > rates.csv

$ git status --short
 M menu.txt
 D prices.csv
?? rates.csv

$ git add -u

$ git status --short
M  menu.txt
D  prices.csv
?? rates.csv

$ git add -A

$ git status --short
M  menu.txt
D  prices.csv
A  rates.csv

$ git diff --cached --name-status
M	menu.txt
D	prices.csv
A	rates.csv

$ git commit -q -m "Replace the price list with rates"
```

Three different changes: a modified tracked file, a tracked file deleted with the shell, and a new file.

**`git add -u`** — for *update* — staged the first two and left the third alone. It visits the paths already in the index and brings each one up to date with the working tree, deletions included. That makes it the command for *record what I did to the files this project already has*, with no risk of sweeping in something untracked.

**`git add -A`** — for *all* — adds the new file as well. There is also `git add .`, which is `-A` restricted to the current directory and below, with the scope surprise *Staging and committing* went through.

So: `-u` for tracked paths only, `-A` for everything including new files. Neither of them stages anything an ignore rule covers.

```quiz
id: paths-add-u
question: You delete three tracked files with rm and want the deletions staged, without staging a new scratch file you also created. Which command?
options:
  - git add .
  - text: git add -u
    correct: true
  - git add -A
  - git rm --cached
explain: -u updates the paths already in the index, which includes recording their deletion, and never adds a path Git does not already track.
```

## git rm

`git rm` deletes the file and stages the deletion, in that one command:

```console runnable
$ git rm rates.csv
rm 'rates.csv'

$ git status --short
D  rates.csv

$ ls
docs
local.env
menu.txt
opening.txt
specials.txt

$ git rm --dry-run docs/notes.md
rm 'docs/notes.md'

$ git status --short
D  rates.csv

$ git rm docs
fatal: not removing 'docs' recursively without -r

$ git rm -r --dry-run docs
rm 'docs/2026/plan.md'
rm 'docs/notes.md'

$ git rm -r docs/2026
rm 'docs/2026/plan.md'

$ git status --short
D  docs/2026/plan.md
D  rates.csv

$ git commit -q -m "Drop the rates file and the 2026 plan"

$ git ls-files
docs/notes.md
local.env
menu.txt
opening.txt
specials.txt
```

Each removal prints **`rm '<path>'`** — a line per file, not per command, which is how a recursive removal tells you what it took.

**`--dry-run`** prints those lines without doing anything: the status is unchanged after it, and `docs/notes.md` is still there. On a directory it is the habit worth forming, because `git rm -r` on the wrong path is a lot of files.

A directory needs **`-r`**. Without it the command refuses — `not removing 'docs' recursively without -r` — and exits nonzero, which is a deliberate guard rather than an inconvenience.

Note what the removal left: `docs/notes.md` is still tracked, and the now-empty `docs/2026` is gone from the listing, because Git does not track directories at all. A directory exists in a repository exactly as long as a file inside it does.

## Removing a file with unsaved work in it

`git rm` has a second guard:

```console runnable
$ printf 'pretzel 4\n' >> menu.txt

$ git status --short
 M menu.txt

$ git rm menu.txt
error: the following file has local modifications:
    menu.txt
(use --cached to keep the file, or -f to force removal)

$ ls
docs
local.env
menu.txt
opening.txt
specials.txt

$ git restore menu.txt

$ git status --short
```

The file has an edit that is in no commit, so deleting it would destroy work that cannot be recovered. Git refuses and names both ways forward: **`--cached`** to take the path out of the project while leaving the file alone, or **`-f`** to delete it anyway. `ls` confirms nothing happened.

The same guard applies to a staged change. A file whose content matches HEAD removes without complaint, because the content is in a commit.

## git rm --cached

`--cached` removes the path from the index only. The file stays exactly where it is:

```console runnable
$ git rm --cached local.env
rm 'local.env'

$ git status --short
D  local.env
?? local.env

$ ls
docs
local.env
menu.txt
opening.txt
specials.txt

$ cat local.env
BAKERY_PORT=8080

$ printf '/local.env\n' > .gitignore

$ git add .gitignore

$ git status --short
A  .gitignore
D  local.env

$ git commit -q -m "Stop tracking the local settings file"

$ git ls-files
.gitignore
docs/notes.md
menu.txt
opening.txt
specials.txt

$ git status --short
```

Look at the status straight after the removal. The same file appears twice: **`D  local.env`** says the next commit will not contain it, and **`?? local.env`** says there is a file of that name Git does not track. Both are true at once, and that pair is the signature of a `--cached` removal.

That is the fix for the problem *Ignoring files* ended on. A pattern cannot hide a tracked file, so a settings file committed by mistake needs two steps: `git rm --cached` to stop tracking it, and an ignore rule so it is not offered straight back. After the commit, `git ls-files` no longer lists it and the status is empty, with the file still on the disk where it is needed.

One warning. The path is removed from the project, so the next person to pull this commit loses their copy of the file. That is correct for build output and a surprise for a settings file somebody needs: tell them, and commit an example file alongside the ignore rule.

```quiz
id: paths-rm-cached
question: After git rm --cached config.ini, what does git status report?
options:
  - Nothing, the file is unchanged
  - text: A staged deletion of config.ini and an untracked config.ini
    correct: true
  - A staged deletion only, and the file is gone from disk
  - A modification to config.ini
explain: The path left the index, so the next commit drops it, while the file itself was never touched and is therefore untracked. Add an ignore rule to keep it out of the untracked list.
```

## When git mv refuses

```console runnable
$ git mv menu.txt opening.txt
fatal: destination exists, source=menu.txt, destination=opening.txt

$ printf 'draft\n' > notes.tmp

$ git mv notes.tmp draft.tmp
fatal: not under version control, source=notes.tmp, destination=draft.tmp

$ git mv missing.txt elsewhere.txt
fatal: bad source, source=missing.txt, destination=elsewhere.txt

$ rm notes.tmp
```

Three refusals, each naming both paths so there is no doubt which argument was wrong:

- **`destination exists`** — overwriting a file that is already there needs `-f`. A plain `mv` would have done it silently.
- **`not under version control`** — `git mv` only moves tracked files. For an untracked one, use `mv`.
- **`bad source`** — there is no such file.

This is the practical reason to prefer `git mv`: all three of these are mistakes a shell `mv` would carry out.

## Rename detection has a threshold

`R100` was a measurement. Change the content enough and the measurement no longer supports the conclusion:

```console runnable
$ git mv specials.txt weekend.txt

$ git status --short
R  specials.txt -> weekend.txt

$ git diff --cached --name-status
R100	specials.txt	weekend.txt

$ printf 'coffee beans 20\ntea 8\nmilk 30\njuice 12\n' > weekend.txt

$ git add weekend.txt

$ git status --short
D  specials.txt
A  weekend.txt

$ git diff --cached --name-status
D	specials.txt
A	weekend.txt

$ git diff --cached --find-renames=20% --name-status
D	specials.txt
A	weekend.txt

$ git commit -q -m "Turn the specials sheet into a drinks order"

$ git log --oneline --name-status -2
009d6c4 Turn the specials sheet into a drinks order
D	specials.txt
A	weekend.txt
e3beb93 Stop tracking the local settings file
A	.gitignore
D	local.env
```

The rename was staged and reported as `R100`. Then every line of the new file was replaced, and the same staged state became **`D  specials.txt`** and **`A  weekend.txt`** — a deletion and an addition, with no link between them.

Nothing was lost and nothing is wrong. The snapshot is the same either way, and only the report changed, because the two blobs now have no line in common. **`--find-renames=20%`** asks for a much more generous threshold and still finds nothing, which is the honest answer: the files share nothing at all, so there is no evidence of a rename to find.

The practical consequence is for the reader, not the writer. A commit that renames a file **and** rewrites it is a commit whose history cannot be followed through, so split the two: rename in one commit, rewrite in the next. [[inspecting-history]] has `git log --follow`, which is the tool that walks through a rename when the evidence is there.

## The commands

| Command | Index | Working tree | Notes |
| --- | --- | --- | --- |
| `git mv <old> <new>` | records the move | moves the file | refuses if the destination exists or the source is untracked |
| `mv` then `git add -u` then `git add <new>` | the same | already moved | identical result; `git mv` is the short form |
| `git rm <path>` | stages the deletion | deletes the file | refuses if the file has uncommitted changes |
| `git rm -r <dir>` | stages every deletion | deletes the tree | `-r` is required for a directory |
| `git rm --cached <path>` | stages the deletion | leaves the file | the path becomes untracked |
| `git rm --dry-run <path>` | nothing | nothing | prints what it would remove |
| `git rm -f <path>` | stages the deletion | deletes the file | overrides the uncommitted-changes guard |
| `git add -u` | updates tracked paths, deletions included | nothing | never adds an untracked path |
| `git add -A` | the same, plus new paths | nothing | the whole working tree |

```mistakes
- **Expecting a commit to record a rename.** It records paths and contents. Every rename you see was worked out by comparing them, which is why the report can change without the commit changing.
- **Renaming and rewriting a file in one commit.** The evidence of the rename disappears, and so does the ability to follow the file's history through that point. Use two commits.
- **Using git rm to untrack a file.** That deletes it. `git rm --cached` is the one that leaves the file on disk.
- **Forgetting the ignore rule after git rm --cached.** The path comes straight back as untracked, and the next careless `git add -A` commits it again.
- **Not telling anyone about a --cached removal.** The commit deletes the file for everyone who pulls it. That is right for build output and painful for a settings file.
- **Reaching for git rm -r without --dry-run.** One wrong path argument is a lot of files, and the preview costs one command.
- **Using git add . after deleting files in a subdirectory.** It stages what it finds below the current directory; `git add -u` is the one that covers every tracked path wherever you are standing.
- **Using the shell's mv on a tracked file and committing only the new one.** The result is an addition plus an unstaged deletion, and the commit contains the file twice over.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository.

```task
id: paths-record-two-renames
title: Record two renames in one commit
goal: |
  The button below creates `~/lab/everyday-git/moving-and-removing/renames` with one commit. Someone has already renamed `hours.txt` to `opening.txt` with the shell, so Git sees a missing tracked file and an untracked one.

  Rename `recipes.txt` to `menu.txt` as well, make Git record **both** moves as renames, and commit them together with the message `Rename the order sheet and the hours file`. Nothing else may change, and the working tree must be clean afterwards.
setup: |
  PATHS_DIR=/home/learner/lab/everyday-git/moving-and-removing/renames
  PATHS_SHAPE=halfmoved
  @include shared/paths-start.sh
hints:
  - 'One command does the move and stages it in a single step.'
  - 'For the move that already happened, stage the deletion and the new file; the rename appears once both halves are staged.'
  - 'Check with `git status --short` before committing: two `R` lines, nothing else.'
checks:
  - name: The commit records two renames and nothing else
    run: cd /home/learner/lab/everyday-git/moving-and-removing/renames && git diff --name-status HEAD~1 HEAD | sort
    expect: |
      R100	hours.txt	opening.txt
      R100	recipes.txt	menu.txt
  - name: The message and the commit count are right
    run: cd /home/learner/lab/everyday-git/moving-and-removing/renames && git rev-list --count HEAD && git log -1 --format=%s
    expect: |
      2
      Rename the order sheet and the hours file
  - name: The tracked files are the new names and the tree is clean
    run: cd /home/learner/lab/everyday-git/moving-and-removing/renames && git ls-files && git status --porcelain; echo clean-tree
    expect: |
      docs/2026/plan.md
      docs/notes.md
      local.env
      menu.txt
      opening.txt
      prices.csv
      clean-tree
solution: |
  cd /home/learner/lab/everyday-git/moving-and-removing/renames
  git status --short
  git mv recipes.txt menu.txt
  git add -u
  git add opening.txt
  git status --short
  git commit -q -m 'Rename the order sheet and the hours file'
  git diff --name-status HEAD~1 HEAD
```

```task
id: paths-untrack-settings
title: Stop tracking a settings file
goal: |
  The repository at `~/lab/everyday-git/moving-and-removing/untrack` tracks `local.env`, which holds a port number for this machine and should never have been committed.

  Take it out of the project while keeping the file on disk, and add a `.gitignore` rule so that it is not offered as an untracked file either. Commit both changes together. Afterwards the repository must have two commits, a clean working tree, and `local.env` still readable on disk.
setup: |
  PATHS_DIR=/home/learner/lab/everyday-git/moving-and-removing/untrack
  PATHS_SHAPE=plain
  @include shared/paths-start.sh
hints:
  - 'One option on the removal command keeps the file and removes only the path.'
  - 'Without an ignore rule the file comes straight back as untracked.'
  - '`git status --short` right after the removal shows the same name twice, which is expected.'
checks:
  - name: The path is gone from the project but the file is still there
    run: cd /home/learner/lab/everyday-git/moving-and-removing/untrack && git ls-files && cat local.env
    expect: |
      .gitignore
      docs/2026/plan.md
      docs/notes.md
      hours.txt
      prices.csv
      recipes.txt
      BAKERY_PORT=8080
  - name: An ignore rule keeps it out of the untracked list
    run: cd /home/learner/lab/everyday-git/moving-and-removing/untrack && git check-ignore local.env && git status --porcelain; echo clean-tree
    expect: |
      local.env
      clean-tree
  - name: Both changes are in one new commit
    run: cd /home/learner/lab/everyday-git/moving-and-removing/untrack && git rev-list --count HEAD && git diff --name-status HEAD~1 HEAD
    expect: |
      2
      A	.gitignore
      D	local.env
solution: |
  cd /home/learner/lab/everyday-git/moving-and-removing/untrack
  git rm --cached local.env
  git status --short
  printf '/local.env\n' > .gitignore
  git add .gitignore
  git status --short
  git commit -q -m 'Stop tracking the local settings file'
  cat local.env
```

```task
id: paths-remove-a-tree
title: Remove a directory and a file
goal: |
  The repository at `~/lab/everyday-git/moving-and-removing/remove` has a `docs/2026` directory whose plan is obsolete, and a `prices.csv` that has been replaced by a spreadsheet elsewhere.

  Remove `docs/2026` and `prices.csv` from the project and from the disk, keeping `docs/notes.md`, and record both removals in one commit. The repository must end with two commits and a clean working tree.
setup: |
  PATHS_DIR=/home/learner/lab/everyday-git/moving-and-removing/remove
  PATHS_SHAPE=plain
  @include shared/paths-start.sh
hints:
  - 'A directory needs an option that a single file does not.'
  - 'Preview a recursive removal before running it for real.'
  - 'The removal stages itself, so no `git add` is needed afterwards.'
checks:
  - name: Both paths are gone from the project
    run: cd /home/learner/lab/everyday-git/moving-and-removing/remove && git ls-files
    expect: |
      docs/notes.md
      hours.txt
      local.env
      recipes.txt
  - name: Both are gone from the disk, and the notes are not
    run: cd /home/learner/lab/everyday-git/moving-and-removing/remove && ls docs && test ! -e prices.csv && test ! -e docs/2026 && echo both-gone
    expect: |
      notes.md
      both-gone
  - name: One new commit holds the two deletions
    run: cd /home/learner/lab/everyday-git/moving-and-removing/remove && git rev-list --count HEAD && git diff --name-status HEAD~1 HEAD && git status --porcelain; echo clean-tree
    expect: |
      2
      D	docs/2026/plan.md
      D	prices.csv
      clean-tree
solution: |
  cd /home/learner/lab/everyday-git/moving-and-removing/remove
  git rm -r --dry-run docs/2026
  git rm -r docs/2026
  git rm prices.csv
  git status --short
  git commit -q -m 'Drop the 2026 plan and the old price list'
  git ls-files
```
