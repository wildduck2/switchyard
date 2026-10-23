---
id: cleaning-with-preview
title: Cleaning with a preview
summary: "git clean deletes files that are in no commit, so there is nothing to recover them from. Learn the four previews — untracked files, untracked directories, ignored files, both — read the list before every run, and keep the one combination that removes a nested repository for the rare case that needs it."
minutes: 30
objectives:
  - Preview a removal with git clean -n before running it
  - Distinguish untracked files, untracked directories and ignored files with -d, -X and -x
  - Narrow a removal with a pathspec or with -e
  - Remove files with -f, and recognise that nothing is recoverable afterwards
  - Explain why a nested repository is skipped until -ff
sources:
  - title: "Pro Git, 7.3 Stashing and Cleaning"
    url: https://git-scm.com/book/en/v2/Git-Tools-Stashing-and-Cleaning#_cleaning_your_working_directory
  - title: "git-clean"
    url: https://git-scm.com/docs/git-clean
  - title: "git-config: clean.requireForce"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-cleanrequireForce
resources:
  - title: "git-clean: options"
    url: https://git-scm.com/docs/git-clean#_options
    kind: reference
    note: "Including -i for an interactive run, which asks before each group and is worth knowing when the list is long."
  - title: "git-stash"
    url: https://git-scm.com/docs/git-stash
    kind: reference
    note: "The reversible alternative: git stash push -u takes untracked files somewhere you can get them back from."
---

## The one command with no undo

Everything else in this module can be reversed. A reset is in the reflog, a revert is a commit, a stash is a list, and even `git restore` only destroys an edit to a file that is in a commit.

`git clean` deletes files that are in no commit, no index and no stash. There is nothing to recover them from, and Git knows it: the command refuses to run at all unless you tell it twice that you mean it. Treat the preview as part of the command rather than an optional extra, and this is a safe tool. Skip the preview and it is the one command in this course that can cost you a day.

Build a working tree with all three kinds of expendable file in it:

```console runnable
$ mkdir -p ~/lab/everyday-git/cleaning

$ cd ~/lab/everyday-git/cleaning

$ git config set --global user.name "John Doe"

$ git config set --global user.email john@example.com

$ mkdir orders

$ cd orders

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\n' > recipes.txt

$ printf 'seven until two\n' > hours.txt

$ printf '%s\n' '*.log' 'build/' > .gitignore

$ git add .

$ git commit -q -m "Record the first order sheet"

$ mkdir -p build/cache scratch/more

$ printf 'draft note\n' > notes.tmp

$ printf 'a draft\n' > draft.txt

$ printf 'an idea\n' > scratch/idea.txt

$ printf 'deeper\n' > scratch/more/deep.txt

$ printf 'delivered 12\n' > delivery.log

$ printf 'page 1\n' > build/report.pdf

$ printf 'warm\n' > build/cache/stamp

$ git status --short
?? draft.txt
?? notes.tmp
?? scratch/

$ git status --short --ignored
?? draft.txt
?? notes.tmp
?? scratch/
!! build/
!! delivery.log
```

Three tracked files in a commit, three untracked paths, and two ignored ones. Those three groups are exactly what the options select between.

## It refuses by default

```console runnable
$ git clean
fatal: clean.requireForce is true and -f not given: refusing to clean

$ git config get clean.requireForce
```

The message names the setting responsible: **`clean.requireForce`**, which is true unless you change it, and `git config get` printing nothing confirms nobody set it here — true is the built-in default.

So a bare `git clean` does nothing. You have to add **`-n`** to preview, **`-f`** to delete, or **`-i`** to go through the list interactively. There is no accidental run.

That default is worth leaving alone. Setting `clean.requireForce false` makes `git clean -d` delete without further argument, which saves one character and removes the only guard the command has.

## Four previews

**`-n`** stands for dry run, and prints what a removal would take:

```console runnable
$ git clean -n
Would remove draft.txt
Would remove notes.tmp

$ git clean -nd
Would remove draft.txt
Would remove notes.tmp
Would remove scratch/

$ git clean -ndX
Would remove build/
Would remove delivery.log

$ git clean -ndx
Would remove build/
Would remove delivery.log
Would remove draft.txt
Would remove notes.tmp
Would remove scratch/
```

Four runs, four different answers, and the difference between them is the whole lesson:

- **`git clean -n`** takes untracked **files** only. `scratch/` is missing from the list: without `-d` the command does not descend into or remove untracked directories, so a build directory full of output survives a run that looked like it would clear everything.
- **`-d`** adds untracked directories. The list now has **`scratch/`** with a trailing slash, and that one entry stands for both files inside it.
- **`-X`**, capital, selects **only ignored** files: `build/` and `delivery.log`, and neither of the untracked ones. This is the one to reach for after a build, because it deletes exactly what your ignore file describes as disposable and leaves anything you have written but not yet committed.
- **`-x`**, lowercase, means *also* ignored: untracked and ignored together, which is the most destructive form and the one that clears a tree completely.

The two letters are easy to confuse and do almost opposite things. Read them as **X**clusively ignored against also the e**x**cluded ones, or simply run the preview, which is the point.

```quiz
id: clean-x-vs-X
question: Your ignore file covers build/ and *.log. Which preview lists the build directory but leaves your uncommitted draft.txt alone?
options:
  - git clean -nd
  - text: git clean -ndX
    correct: true
  - git clean -ndx
  - git clean -n
explain: Capital -X selects only the ignored paths. Lowercase -x adds them to the untracked ones, and without either, the untracked draft.txt is exactly what would go.
```

## Narrowing the removal

A pathspec limits a run to part of the tree, and `-e` adds a pattern to spare:

```console runnable
$ git clean -nd scratch
Would remove scratch/

$ git clean -ndx -e '*.log'
Would remove build/
Would remove draft.txt
Would remove notes.tmp
Would remove scratch/

$ git clean -nd -e draft.txt
Would remove notes.tmp
Would remove scratch/
```

`git clean -nd scratch` considers that directory and nothing else, which is the safest way to clear one build output directory in a large tree.

**`-e <pattern>`** takes an extra exclude, treated exactly like a line in an ignore file. The second command would have taken `delivery.log` as part of `-x`; the pattern spares it. The third spares one named file. Both are the right move when the preview shows one entry you want to keep: add it to `-e` and run the preview again, rather than deleting and recreating it.

## A repository inside the tree

Before removing anything, add the one kind of directory `git clean` will not take:

```console runnable
$ mkdir -p vendor/lib

$ git init -q -b main vendor/lib

$ printf 'vendored\n' > vendor/lib/tool.sh

$ git status --short
?? draft.txt
?? notes.tmp
?? scratch/
?? vendor/

$ git clean -nd
Would remove draft.txt
Would remove notes.tmp
Would remove scratch/
Would skip repository vendor/lib

$ git clean -nd vendor
Would skip repository vendor/lib
```

**`Would skip repository vendor/lib`** is a refusal, not a removal. A directory with its own `.git` holds commits of its own, and deleting it would destroy a history this repository knows nothing about — someone's half-finished vendored dependency, or a clone they left in the tree. Git will not do that on one `-f`.

```quiz
id: clean-nested
question: git clean -fd prints "Skipping repository vendor/lib". Why?
options:
  - The directory is ignored
  - text: It contains its own .git, so removing it would delete commits Git cannot see from here
    correct: true
  - It is tracked
  - The pathspec excluded it
explain: A nested repository has a history of its own. One -f is not enough to destroy it; -ff is, which is why that form deserves a preview of its own.
```

## Doing it

With the preview read, swap `-n` for `-f`. Ignored files first:

```console runnable
$ git clean -fdX
Removing build/
Removing delivery.log

$ ls
draft.txt
hours.txt
notes.tmp
recipes.txt
scratch
vendor

$ git status --short --ignored
?? draft.txt
?? notes.tmp
?? scratch/
?? vendor/
```

`Would remove` became **`Removing`**, one line per path, and that is the only difference between the two runs. The build output is gone, every untracked path is untouched, and `git status --short --ignored` has nothing left to list under `!!`.

Then the untracked ones:

```console runnable
$ git clean -fd
Removing draft.txt
Removing notes.tmp
Removing scratch/
Skipping repository vendor/lib

$ ls
hours.txt
recipes.txt
vendor

$ git status --short
?? vendor/
```

Three removals and one refusal, in the same list. `draft.txt` is gone for good: it was in no commit, so no reflog entry, stash or `git restore` will bring it back. This is the moment to be sure, and the reason the preview exists.

If what you are about to clean might matter, `git stash push -u` puts the same files somewhere you can get them back from. It costs one command and converts an irreversible act into a reversible one.

The nested repository is still there, and `git status` still reports it. Repeat the flag to remove that too:

```console runnable
$ git clean -ffd
Removing vendor/

$ ls
hours.txt
recipes.txt

$ git status --short

$ git status --short --ignored
```

**`-ff`** means *yes, nested repositories too*. It is the only option in this lesson that can destroy commits, so it deserves its own preview and a moment's thought about whose work is in there. If what you want is to keep the dependency and clear everything else, a pathspec or `-e vendor` is the better answer.

Both listings are empty now: nothing untracked, nothing ignored, and the two tracked files plus `.gitignore` still in place.

## Tracked files are never touched

A last reassurance, because the command's reputation suggests otherwise:

```console runnable
$ printf 'spelt 6\n' >> recipes.txt

$ git status --short
 M recipes.txt

$ git clean -ndx

$ git clean -fdx

$ git status --short
 M recipes.txt

$ cat recipes.txt
sourdough 12
rye 8
spelt 6

$ git restore recipes.txt

$ git status --short
```

`recipes.txt` is tracked and has an uncommitted edit. The most destructive form of the command — `-fdx`, everything untracked and everything ignored — printed nothing at all and left the edit in place.

`git clean` only ever considers paths Git does not track. An uncommitted change to a tracked file is `git restore`'s business, and a staged one is `git reset`'s. The two commands divide the working tree between them and never overlap.

## The options

| Command | Takes | Leaves |
| --- | --- | --- |
| `git clean` | nothing; it refuses | everything |
| `git clean -n` | nothing; previews untracked files | everything |
| `git clean -nd` | nothing; previews untracked files and directories | everything |
| `git clean -ndX` | nothing; previews ignored paths only | everything |
| `git clean -ndx` | nothing; previews untracked and ignored | everything |
| `git clean -f` | untracked files | directories, ignored paths, tracked files |
| `git clean -fd` | untracked files and directories | ignored paths, nested repositories, tracked files |
| `git clean -fdX` | ignored paths only | everything untracked and not ignored |
| `git clean -fdx` | untracked and ignored | tracked files, nested repositories |
| `git clean -ffd` | the above, nested repositories included | tracked files |
| `git clean -fd <path>` | only under that path | the rest of the tree |
| `git clean -fd -e <pattern>` | all but the pattern | what the pattern names |
| `git clean -i` | whatever you confirm, group by group | what you decline |

```mistakes
- **Running -f before -n.** The preview is one keystroke different and the removal cannot be undone. Make it a habit, not a decision.
- **Expecting -n to list directories.** Without `-d` neither the preview nor the removal touches an untracked directory, so a preview that looks short may be hiding a tree of files.
- **Confusing -x and -X.** Lowercase adds the ignored paths to the untracked ones; capital selects the ignored paths alone. After a build you almost always want capital `-X`.
- **Reaching for -fdx to tidy up.** It deletes every untracked file, including the notes and drafts you have not committed. `-fdX` removes the build output and leaves your work alone.
- **Using -ff without reading the preview.** It deletes nested repositories, commits and all, which is the only way this command can destroy history.
- **Setting clean.requireForce to false.** It removes the one guard the command has, to save one character.
- **Assuming clean will fix a dirty tracked file.** It never touches tracked paths. Use `git restore` for a working-tree edit and `git reset` for the index.
- **Cleaning before checking whether anything there matters.** `git stash push -u` makes the same tree clean and keeps a copy you can get back.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own repository, with expendable files only.

```task
id: clean-ignored-only
title: Clear the build output and nothing else
goal: |
  The button below creates `~/lab/everyday-git/cleaning/build-only`. Its ignore file covers `*.log` and `build/`, and the working tree holds both kinds of expendable file: ignored build output, and untracked work that has not been committed yet.

  Remove **only** the ignored paths. `draft.txt`, `notes.tmp` and the `scratch` directory must all survive untouched. Preview before you remove.
setup: |
  CLEAN_DIR=/home/learner/lab/everyday-git/cleaning/build-only
  CLEAN_SHAPE=messy
  @include shared/clean-start.sh
hints:
  - 'One of the two case-sensitive options selects ignored paths and nothing else.'
  - 'A directory needs `-d` as well, in the preview and in the removal.'
  - 'Run the preview first and read the list; it should have two entries.'
checks:
  - name: The ignored paths are gone
    run: cd /home/learner/lab/everyday-git/cleaning/build-only && test ! -e delivery.log && test ! -e build && echo ignored-gone
    expect: |
      ignored-gone
  - name: Every untracked path survived
    run: cd /home/learner/lab/everyday-git/cleaning/build-only && ls && cat scratch/more/deep.txt
    expect: |
      draft.txt
      hours.txt
      notes.tmp
      recipes.txt
      scratch
      deeper
  - name: Nothing ignored is left to list, and the commit is untouched
    run: cd /home/learner/lab/everyday-git/cleaning/build-only && git status --short --ignored && git rev-list --count HEAD
    expect: |
      ?? draft.txt
      ?? notes.tmp
      ?? scratch/
      1
solution: |
  cd /home/learner/lab/everyday-git/cleaning/build-only
  git clean -ndX
  git clean -fdX
  git status --short --ignored
  ls
```

```task
id: clean-untracked-only
title: Clear the untracked work and keep the build output
goal: |
  The repository at `~/lab/everyday-git/cleaning/untracked` starts in the same state: ignored build output, plus `draft.txt`, `notes.tmp` and a `scratch` directory that Git does not track.

  This time remove every untracked path, directories included, and leave the ignored `build` directory and `delivery.log` exactly where they are. Afterwards `git status --short` must print nothing.
setup: |
  CLEAN_DIR=/home/learner/lab/everyday-git/cleaning/untracked
  CLEAN_SHAPE=messy
  @include shared/clean-start.sh
hints:
  - 'The default selection is the untracked paths, so no case-sensitive option is needed here.'
  - 'Without `-d` the scratch directory stays.'
  - 'If the preview lists the build directory, you have added one option too many.'
checks:
  - name: The untracked paths are gone
    run: cd /home/learner/lab/everyday-git/cleaning/untracked && test ! -e draft.txt && test ! -e notes.tmp && test ! -e scratch && echo untracked-gone
    expect: |
      untracked-gone
  - name: The ignored paths are still there
    run: cd /home/learner/lab/everyday-git/cleaning/untracked && cat delivery.log && ls build && test ! -e notes.tmp && echo but-the-untracked-are-not
    expect: |
      delivered 12
      cache
      report.pdf
      but-the-untracked-are-not
  - name: The status is empty but the ignored listing is not
    run: cd /home/learner/lab/everyday-git/cleaning/untracked && git status --short; echo end-of-status; git status --short --ignored
    expect: |
      end-of-status
      !! build/
      !! delivery.log
solution: |
  cd /home/learner/lab/everyday-git/cleaning/untracked
  git clean -nd
  git clean -fd
  git status --short
  git status --short --ignored
```

```task
id: clean-nested-repository
title: Clear a tree that contains another repository
goal: |
  The repository at `~/lab/everyday-git/cleaning/vendored` has the same expendable files plus `vendor/lib`, which is a repository of its own. A plain removal skips it and says so.

  Remove every untracked path **including** `vendor`, while leaving the ignored `build` directory and `delivery.log` in place. Afterwards `git status --short` must print nothing and the ignored listing must still show both ignored paths.
setup: |
  CLEAN_DIR=/home/learner/lab/everyday-git/cleaning/vendored
  CLEAN_SHAPE=vendored
  @include shared/clean-start.sh
hints:
  - 'Run `git clean -nd` first and read the line about the repository.'
  - 'One option has to be repeated to allow a nested repository to be removed.'
  - 'Keep the ignored paths out of it: no lowercase x.'
checks:
  - name: The nested repository and the untracked paths are gone
    run: cd /home/learner/lab/everyday-git/cleaning/vendored && test ! -e vendor && test ! -e draft.txt && test ! -e scratch && echo all-gone
    expect: |
      all-gone
  - name: The ignored paths survived
    run: cd /home/learner/lab/everyday-git/cleaning/vendored && cat delivery.log && ls build && test ! -e vendor && echo but-the-repository-did-not
    expect: |
      delivered 12
      cache
      report.pdf
      but-the-repository-did-not
  - name: The status is empty and the commit is untouched
    run: cd /home/learner/lab/everyday-git/cleaning/vendored && git status --short; echo end-of-status; git status --short --ignored && git rev-list --count HEAD
    expect: |
      end-of-status
      !! build/
      !! delivery.log
      1
solution: |
  cd /home/learner/lab/everyday-git/cleaning/vendored
  git clean -nd
  git clean -ffd
  git status --short
  git status --short --ignored
```
