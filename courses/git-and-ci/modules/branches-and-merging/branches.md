---
id: branches
title: Branches
summary: "A branch is a file with a commit hash in it, and HEAD is a file with a branch name in it. Everything git branch and git switch do follows from that: creating one is forty-one bytes, switching rewrites the files that differ and refuses rather than lose your work, renaming is one command with one or two arguments, and deleting one is reversible as long as you keep the hash the deletion prints."
minutes: 40
objectives:
  - "Explain a branch as a file under .git/refs/heads, and HEAD as a symbolic ref to one of them"
  - "Create a branch at the current commit or at any start point with git branch, and create and switch in one step with git switch -c"
  - "Switch branches with git switch, return with git switch -, and read what happened to the working tree"
  - "Recognize the two reasons Git refuses to switch, and clear each one"
  - "Rename the current branch or another with git branch -m, and validate a name with git check-ref-format --branch"
  - "List and audit branches with git branch -v, --list, --sort and git for-each-ref"
  - "Delete a merged branch with -d, force an unmerged one with -D, and recreate it from the hash the deletion printed"
sources:
  - title: "Pro Git, 3.1 Branches in a Nutshell"
    url: https://git-scm.com/book/en/v2/Git-Branching-Branches-in-a-Nutshell
  - title: "git-branch"
    url: https://git-scm.com/docs/git-branch
  - title: "git-switch"
    url: https://git-scm.com/docs/git-switch
  - title: "git-show-ref"
    url: https://git-scm.com/docs/git-show-ref
resources:
  - title: "gitglossary"
    url: https://git-scm.com/docs/gitglossary
    kind: reference
    note: "The definitions this lesson leans on: ref, symref, head, branch, detached HEAD."
  - title: "git-check-ref-format"
    url: https://git-scm.com/docs/git-check-ref-format
    kind: reference
    note: "The full list of what a reference name may not contain, which is what a rejected branch name violated."
  - title: "git-for-each-ref"
    url: https://git-scm.com/docs/git-for-each-ref
    kind: reference
    note: "The scriptable listing: every field available to --format, and --sort."
---

## A branch is a file with a hash in it

Branching in Git is cheap because a branch is not a copy of anything. It is a file containing the hash of one commit. Create one and Git writes forty-one bytes; delete one and Git removes a file. Nothing in the object database changes either way.

Build a small history to look at.

```console runnable
$ mkdir -p ~/lab/branches-and-merging/branches

$ cd ~/lab/branches-and-merging/branches

$ git init -b main -q

$ git config set --local user.name "Hillside Bakery"

$ git config set --local user.email bakery@example.com

$ printf 'The yard opens at five.\n' > yard.md

$ git add yard.md

$ GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' git commit -q -m 'Start the yard book'

$ printf 'Deck oven: 40 minutes\nRack oven: 25 minutes\n' > oven.md

$ git add oven.md

$ GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' git commit -q -m 'Add the oven list'

$ printf 'Deliveries leave at six.\n' >> yard.md

$ GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' git commit -q -a -m 'Note the delivery window'

$ git log --oneline
d2d6949 Note the delivery window
9a50de4 Add the oven list
f49d96f Start the yard book
```

Three commits, and one branch named `main`. Now read the branch off the disk.

```console runnable
$ cat .git/refs/heads/main
d2d69496d42fd01cb089efcdf87d2b3be21707c4

$ git rev-parse main
d2d69496d42fd01cb089efcdf87d2b3be21707c4

$ cat .git/HEAD
ref: refs/heads/main

$ git symbolic-ref HEAD
refs/heads/main

$ git branch --show-current
main

$ git rev-parse --abbrev-ref HEAD
main

$ git show-ref
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main

$ git show-ref --heads
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main

$ ls .git/refs/heads
main
```

`.git/refs/heads/main` contains one line: the hash of the commit at the tip of `main`. That is the whole branch. `git rev-parse main` prints the same thing by resolving the name properly, which is what you should use in a script — the file is an implementation detail, and the next section shows Git moving it somewhere else.

`.git/HEAD` is the other half, and it does not contain a hash. It contains `ref: refs/heads/main`, a pointer to a pointer, which Git calls a **symbolic ref**. That one line is the answer to *which branch is checked out*, and three commands read it: `git symbolic-ref HEAD` prints the full ref, `git branch --show-current` prints the short name, and `git rev-parse --abbrev-ref HEAD` prints the short name too. Prefer `--show-current` when you want the branch and `rev-parse` when you want the hash.

So committing is not *adding to a branch*. Git writes the commit object, then writes the new hash into the file that `HEAD` points at. The branch moves because that file was rewritten; every other branch file is untouched.

`git show-ref` lists every reference with its hash, and `--heads` limits it to branches. It is worth knowing alongside `git branch` because it is a plumbing command: stable output, one ref per line, no decoration.

## Making one

```console runnable
$ git branch oven-timer

$ git branch
* main
  oven-timer

$ git rev-parse main oven-timer
d2d69496d42fd01cb089efcdf87d2b3be21707c4
d2d69496d42fd01cb089efcdf87d2b3be21707c4

$ git branch delivery-notes HEAD~2

$ git log --oneline -1 delivery-notes
f49d96f Start the yard book

$ git show-ref --heads
f49d96fb56139e30464c25d76d9ecec73d4176f6 refs/heads/delivery-notes
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/oven-timer

$ cat .git/HEAD
ref: refs/heads/main

$ ls .git/refs/heads
delivery-notes
main
oven-timer
```

`git branch oven-timer` creates a branch at the current commit and leaves you where you are. The listing marks the current branch with `*`, both names resolve to the same hash, and `.git/HEAD` still says `main`. That is worth dwelling on: creating a branch is not starting work on it.

A second argument is the **start point** — any revision. `git branch delivery-notes HEAD~2` puts a branch at the first commit, which is how you start work from a point in the past, and `git log -1 delivery-notes` confirms where it landed. Anything that names a commit works here: a hash, a tag, another branch, `HEAD~2`.

Three files in `.git/refs/heads` now, one per branch. Nothing was copied; the three names share the same objects.

## Switching, and what moves with you

```console runnable
$ git switch oven-timer
Switched to branch 'oven-timer'

$ cat .git/HEAD
ref: refs/heads/oven-timer

$ git branch --show-current
oven-timer

$ printf 'Timer runs from the wall socket.\n' > timer.md

$ printf 'Timer: 90 seconds a side\n' >> oven.md

$ git add timer.md

$ GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' git commit -q -a -m 'Describe the timer'

$ git log --oneline -2
f0e064c Describe the timer
d2d6949 Note the delivery window

$ git rev-parse main oven-timer
d2d69496d42fd01cb089efcdf87d2b3be21707c4
f0e064c638fe97d4939e8318734224a731f91704

$ git switch -
Switched to branch 'main'

$ git branch --show-current
main

$ ls
oven.md
yard.md

$ git log --oneline --graph --all
* f0e064c Describe the timer
* d2d6949 Note the delivery window
* 9a50de4 Add the oven list
* f49d96f Start the yard book
```

`git switch oven-timer` rewrites `.git/HEAD` to point at the new branch and updates the working tree to match that branch's commit. Then a commit on `oven-timer` moves `oven-timer` alone: `git rev-parse main oven-timer` prints two different hashes, and `main` is still exactly where it was.

`git switch -` goes back to the branch you were on before, the same convention as `cd -`. Back on `main`, `ls` shows that `timer.md` is gone — not deleted, just not part of this commit. The file exists in the repository, on the other branch, and it comes back when you switch.

`git log --graph --all` draws every branch in one picture. The graph is a straight line here because `oven-timer` is simply ahead of `main`; the moment two branches both have commits, the line forks, and the merging lessons that follow are about exactly that shape.

Two spellings do the same job, and both appear in every codebase: `git switch -c <name>` creates a branch and switches to it, and `git checkout -b <name>` is the older form. `git switch` and `git restore` were introduced to split what `git checkout` did — moving between branches, and restoring files — into two commands with two names. New work should use `switch`; older scripts and older colleagues will use `checkout`, and the two are the same operation.

## When Git refuses to switch

Switching is a working-tree operation, so it can collide with work you have not committed. Git refuses rather than lose it, in two different ways.

```console runnable
$ git switch oven-timer
Switched to branch 'oven-timer'

$ printf 'Spiral mixer: 12 minutes\n' >> oven.md

$ git switch main
error: Your local changes to the following files would be overwritten by checkout:
	oven.md
Please commit your changes or stash them before you switch branches.
Aborting

$ git status --short
 M oven.md

$ git restore oven.md

$ git switch main
Switched to branch 'main'

$ ls
oven.md
yard.md

$ printf 'Draft timer note, not committed.\n' > timer.md

$ git switch oven-timer
error: The following untracked working tree files would be overwritten by checkout:
	timer.md
Please move or remove them before you switch branches.
Aborting

$ rm timer.md

$ git switch oven-timer
Switched to branch 'oven-timer'

$ git switch main
Switched to branch 'main'
```

The first refusal is **local changes**. `oven.md` differs between the two branches, and there is an uncommitted edit to it, so checking out the other version would throw the edit away. Git prints the files at fault and stops with `Aborting`, and `git status --short` shows the change is still there. `git restore oven.md` throws the edit away deliberately, and then the switch succeeds — commit it or stash it instead when you want to keep it.

The second refusal is **untracked files**. `timer.md` is untracked on `main` and tracked on `oven-timer`, so the switch would have to write over a file Git has no record of, and losing it would be unrecoverable. The message says *move or remove them*, which is exactly the choice: `rm` the draft, or rename it out of the way first.

Both messages name the files. Read them instead of reaching for `-f`, because `git switch -f` is *discard the changes and switch*, and it does that silently.

## Names

```console runnable
$ git switch -c price-sheet
Switched to a new branch 'price-sheet'

$ git branch --show-current
price-sheet

$ git rev-parse --abbrev-ref HEAD main
price-sheet
main

$ git branch -m prices

$ git branch --show-current
prices

$ git branch -m prices price-list

$ git branch
  delivery-notes
  main
  oven-timer
* price-list

$ git branch -m price-list delivery-notes
fatal: a branch named 'delivery-notes' already exists

$ git branch kitchen/oven

$ ls .git/refs/heads
delivery-notes
kitchen
main
oven-timer
price-list

$ ls .git/refs/heads/kitchen
oven

$ git branch kitchen
fatal: cannot lock ref 'refs/heads/kitchen': 'refs/heads/kitchen/oven' exists; cannot create 'refs/heads/kitchen'

$ git branch
  delivery-notes
  kitchen/oven
  main
  oven-timer
* price-list

$ git check-ref-format --branch 'kitchen/oven'
kitchen/oven

$ git check-ref-format --branch 'oven timer'
fatal: 'oven timer' is not a valid branch name

$ git branch 'oven timer'
fatal: 'oven timer' is not a valid branch name
hint: See 'git help check-ref-format'
hint: Disable this message with "git config set advice.refSyntax false"
```

`git branch -m` renames. With **one** argument it renames the branch you are on — `price-sheet` to `prices` without naming the old one. With **two** it renames another branch, old name first. The current branch follows the rename: `HEAD` is updated to the new name, which is why `--show-current` keeps working.

Renaming onto a name that exists is refused: `fatal: a branch named 'delivery-notes' already exists`. `-M` is the forcing form, and it does what forcing means — the branch already there is overwritten and its hash is gone from the listing. Reach for it only when you know what you are discarding.

A slash in a branch name is not special to Git, but it is special to the filesystem: `kitchen/oven` becomes a directory `kitchen` with a file `oven` in it. The consequence is the error after it. Once `refs/heads/kitchen/oven` exists, `refs/heads/kitchen` cannot — a path cannot be a file and a directory at once — and Git says so in those terms. Pick one level of naming and keep to it: either `kitchen` or `kitchen/oven`, never both.

The rest of the naming rules live in `git check-ref-format`, and `--branch` is the form that checks a branch name: it prints the name back when it is valid and fails when it is not. A space is not allowed, which is why `git branch 'oven timer'` is rejected with the same message plus a hint pointing at that command. Use hyphens.

## Listing and auditing

```console runnable
$ git branch -v
  delivery-notes f49d96f Start the yard book
  kitchen/oven   d2d6949 Note the delivery window
  main           d2d6949 Note the delivery window
  oven-timer     f0e064c Describe the timer
* price-list     d2d6949 Note the delivery window

$ git for-each-ref --format='%(refname:short) %(objectname:short) %(contents:subject)' refs/heads
delivery-notes f49d96f Start the yard book
kitchen/oven d2d6949 Note the delivery window
main d2d6949 Note the delivery window
oven-timer f0e064c Describe the timer
price-list d2d6949 Note the delivery window

$ git branch --list 'o*'
  oven-timer

$ git branch --sort=-committerdate -v
  oven-timer     f0e064c Describe the timer
  kitchen/oven   d2d6949 Note the delivery window
  main           d2d6949 Note the delivery window
* price-list     d2d6949 Note the delivery window
  delivery-notes f49d96f Start the yard book

$ git branch --all
  delivery-notes
  kitchen/oven
  main
  oven-timer
* price-list
```

`git branch` on its own prints names. `-v` adds the tip hash and its subject line, which is the fastest way to see what a branch actually is, and `--list` takes a pattern so a long list can be narrowed to the branches you mean.

`--sort` reorders the listing by any field, and `-committerdate` — the leading minus means descending — puts the most recently worked-on branch first. That is a better default than alphabetical when you have more branches than fit on a screen.

`git for-each-ref` is the scriptable version. `--format` takes the fields by name, `%(refname:short)`, `%(objectname:short)` and `%(contents:subject)` here, and the output has no `*`, no padding and no colour, so a script can split it on spaces. Use `git branch` to look, and `for-each-ref` to parse.

`--all` adds remote-tracking branches to the listing. There are none here, because this repository has no remote yet; the remotes module is where that half of the listing fills up.

## Where the files went

```console runnable
$ ls .git/refs/heads
delivery-notes
kitchen
main
oven-timer
price-list

$ git pack-refs --all

$ ls .git/refs/heads

$ cat .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
f49d96fb56139e30464c25d76d9ecec73d4176f6 refs/heads/delivery-notes
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/kitchen/oven
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main
f0e064c638fe97d4939e8318734224a731f91704 refs/heads/oven-timer
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/price-list

$ git show-ref --heads
f49d96fb56139e30464c25d76d9ecec73d4176f6 refs/heads/delivery-notes
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/kitchen/oven
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main
f0e064c638fe97d4939e8318734224a731f91704 refs/heads/oven-timer
d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/price-list

$ git branch -v
  delivery-notes f49d96f Start the yard book
  kitchen/oven   d2d6949 Note the delivery window
  main           d2d6949 Note the delivery window
  oven-timer     f0e064c Describe the timer
* price-list     d2d6949 Note the delivery window
```

`git pack-refs --all` moves every loose ref file into one sorted `.git/packed-refs`, which is what Git does for you as a repository grows or gets cloned. After it, `.git/refs/heads` is empty and the branches are all still there — `git show-ref` and `git branch -v` answer exactly as before.

This is the reason to read refs with a command rather than with `cat`. A branch is *a ref with a hash*, and whether that ref is a loose file or a line in `packed-refs` is Git's business. `git rev-parse`, `git show-ref` and `git for-each-ref` all read either form.

## Deleting, and getting one back

```console runnable
$ git branch --show-current
price-list

$ git branch -d price-list
error: cannot delete branch 'price-list' used by worktree at '/home/learner/lab/branches-and-merging/branches'

$ git switch main
Switched to branch 'main'

$ git branch -d kitchen/oven
Deleted branch kitchen/oven (was d2d6949).

$ git branch -d delivery-notes
Deleted branch delivery-notes (was f49d96f).

$ git branch -d price-list
Deleted branch price-list (was d2d6949).

$ git branch -d oven-timer
error: the branch 'oven-timer' is not fully merged
hint: If you are sure you want to delete it, run 'git branch -D oven-timer'
hint: Disable this message with "git config set advice.forceDeleteBranch false"

$ git branch -D oven-timer
Deleted branch oven-timer (was f0e064c).

$ git branch
* main

$ git branch oven-timer f0e064c

$ git log --oneline -1 oven-timer
f0e064c Describe the timer
```

Two refusals and one warning are worth reading closely here.

`git branch -d` will not delete the branch you are standing on, and the message says why in the words Git uses internally: the branch is *used by worktree at* this path. Switch somewhere else first.

`-d` then deletes three branches without complaint, because each one's commits are already contained in the branch you are on. `kitchen/oven` and `price-list` sat on `main`'s tip; `delivery-notes` sat two commits behind it. Deleting those names loses nothing.

`oven-timer` is different: it has a commit that `main` does not, so `-d` refuses with `the branch 'oven-timer' is not fully merged` and a hint naming the forcing form. This refusal is the one that saves work. It is not saying the branch is bad — it is saying that the only reference to a commit is about to be removed.

`-D` forces it, and prints the hash it was at: `Deleted branch oven-timer (was f0e064c)`. That line is the recovery. Pass the hash to `git branch` as a start point and the branch is back, pointing at the same commit, with the same files in it. If the message has already scrolled away, `git reflog` still has the hash; [[undo-and-recovery]] is the lesson on getting commits back when nothing printed them.

Deleting a branch deletes a pointer. The commits stay in the object database until Git eventually collects what nothing can reach, so a deletion is recoverable for as long as that takes — but it is a race you do not want to run. Write the hash down.

```quiz
id: branches-what-is-a-branch
question: What does creating a branch do to the object database?
options:
  - text: "Nothing: it writes one small file containing the hash of a commit that already exists"
    correct: true
  - "It copies the commits of the current branch so the two histories are independent"
  - "It writes a new commit whose parent is the current commit"
  - "It copies the working tree into .git so the files can be restored"
explain: "A branch is a ref: a file under .git/refs/heads, or a line in .git/packed-refs, holding one commit hash. That is why branching is instant and why deleting a branch loses no objects."
```

```quiz
id: branches-create-does-not-switch
question: You run git branch oven-timer and then commit. Which branch moves?
options:
  - text: "main, because git branch creates a branch without switching to it, so HEAD still points at main"
    correct: true
  - "oven-timer, because the newest branch becomes current"
  - "Both, because they point at the same commit"
  - "Neither: a commit made right after creating a branch is rejected"
explain: "Committing writes the new hash into the file HEAD points at. git branch does not touch HEAD, so the commit lands on the branch you were already on. git switch -c creates and switches in one step."
```

```quiz
id: branches-refused-switch
question: git switch main fails with `Your local changes to the following files would be overwritten by checkout`. Which of these does NOT resolve it?
options:
  - text: "git branch -d on the branch you are leaving, since the change belongs to a branch that is going away"
    correct: true
  - "Committing the change on the current branch"
  - "Stashing the change"
  - "git restore on the named file, which discards the change on purpose"
explain: "The conflict is between an uncommitted edit and the version of that file on the other branch. Commit it, stash it, or discard it. Deleting a branch does not touch the working tree — and Git refuses to delete the branch you are on anyway."
```

```quiz
id: branches-nested-names
question: Why does git branch kitchen fail once a branch named kitchen/oven exists?
options:
  - text: "Because refs are files: refs/heads/kitchen/oven makes kitchen a directory, and the same path cannot also be a file"
    correct: true
  - "Because Git reserves the first component of a slashed branch name"
  - "Because kitchen would be ambiguous with the kitchen/ directory in the working tree"
  - "Because branch names may not be a prefix of another branch name"
explain: "Git says it in those terms: cannot lock ref 'refs/heads/kitchen': 'refs/heads/kitchen/oven' exists. Slashes in branch names are directories on disk, so pick one level of naming and keep to it."
```

```quiz
id: branches-recover-deleted
question: git branch -D oven-timer printed `Deleted branch oven-timer (was f0e064c)`. How do you get the branch back?
options:
  - text: "git branch oven-timer f0e064c, which creates the branch again at that commit"
    correct: true
  - "You cannot: -D deleted the commits along with the branch"
  - "git restore --source=f0e064c, which restores the branch from the commit"
  - "git switch f0e064c, which recreates the branch automatically"
explain: "Deleting a branch removes a pointer, not objects. The hash in the deletion message is a start point like any other, and git reflog still has it if the message has scrolled away."
```

```mistakes
- mistake: "Creating a branch and then committing, expecting the commit to land on the new branch."
  fix: "git branch creates without switching. Use git switch -c <name> to create and switch in one step, or check git branch --show-current before committing."
- mistake: "Reading a branch with cat .git/refs/heads/<name>."
  fix: "It works until the refs are packed, and then the file is gone. Use git rev-parse <name>, git show-ref or git for-each-ref, which read either form."
- mistake: "Reaching for git switch -f when a switch is refused."
  fix: "-f means discard the changes. Read the file names in the message and commit, stash or restore them deliberately."
- mistake: "Naming branches with spaces, or with a name already used as a directory of refs."
  fix: "git check-ref-format --branch '<name>' tells you before you try. Use hyphens, and keep to one level of slash naming."
- mistake: "Using git branch -M to get past `a branch named X already exists`."
  fix: "-M overwrites the branch that is already there and its tip is gone from the listing. Look at what X is first, then pick a different name or delete X on purpose."
- mistake: "Treating `the branch is not fully merged` as a reason to run -D immediately."
  fix: "That refusal means the branch holds commits no other branch does. Confirm with git log main..<branch> that you mean to lose them."
- mistake: "Letting the output of git branch -D scroll away."
  fix: "The hash in parentheses is how you recreate the branch. Keep it, or find it again with git reflog."
- mistake: "Parsing the output of git branch in a script."
  fix: "It has a leading asterisk, padding and colour. git for-each-ref --format='%(refname:short) %(objectname:short)' refs/heads is the machine-readable version."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the yard book, with the same fixed dates, so every hash in an expected listing is the one you will see.

```task
id: branches-point-at-commits
title: Put two branches on one history
goal: |
  The button below creates `~/lab/branches-and-merging/point/`: three commits on `main` and no other branch.

  Without switching branches, create two more:

  - `oven-timer`, at the commit `main` is on
  - `delivery-notes`, at the **first** commit of the three

  Then write `refs.txt` in the repository, holding the output of the plumbing command that lists every branch with its full hash, one per line.
setup: |
  BRANCH_DIR=/home/learner/lab/branches-and-merging/point
  @include shared/branch-start.sh
hints:
  - 'git branch <name> creates at the current commit; a second argument is the start point.'
  - 'The first of three commits is HEAD~2.'
  - 'git show-ref --heads lists branches with full hashes and no decoration.'
checks:
  - name: The three branches point at the right commits
    run: cd /home/learner/lab/branches-and-merging/point && git show-ref --heads
    expect: |
      f49d96fb56139e30464c25d76d9ecec73d4176f6 refs/heads/delivery-notes
      d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main
      d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/oven-timer
  - name: refs.txt holds the same listing
    run: cd /home/learner/lab/branches-and-merging/point && cat refs.txt
    expect: |
      f49d96fb56139e30464c25d76d9ecec73d4176f6 refs/heads/delivery-notes
      d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/main
      d2d69496d42fd01cb089efcdf87d2b3be21707c4 refs/heads/oven-timer
  - name: Nothing was committed and main is still checked out
    run: cd /home/learner/lab/branches-and-merging/point && ls -1 refs.txt && git branch --show-current && git rev-list --count HEAD
    expect: |
      refs.txt
      main
      3
solution: |
  cd /home/learner/lab/branches-and-merging/point
  git branch oven-timer
  git branch delivery-notes HEAD~2
  git show-ref --heads
  git show-ref --heads > refs.txt
```

```task
id: branches-switch-and-commit
title: Commit on a branch and come back
goal: |
  In `~/lab/branches-and-merging/work/` there are three commits on `main`.

  Create a branch called `oven-timer` and switch to it in **one** command. On the branch, add a file `timer.md` containing the single line `Timer runs from the wall socket.`, and commit it with the message `Describe the timer`.

  Then go back to `main` and leave the repository there, with nothing uncommitted.
setup: |
  BRANCH_DIR=/home/learner/lab/branches-and-merging/work
  @include shared/branch-start.sh
hints:
  - 'git switch -c <name> creates the branch and switches to it.'
  - 'printf writes the line without an editor; remember to git add the new file.'
  - 'git switch - goes back to the branch you were on.'
checks:
  - name: The branch has exactly one commit main does not
    run: cd /home/learner/lab/branches-and-merging/work && git rev-list --count main..oven-timer && git show -s --format='%s' oven-timer
    expect: |
      1
      Describe the timer
  - name: timer.md is on the branch and not on main
    run: cd /home/learner/lab/branches-and-merging/work && git show oven-timer:timer.md && ls -1
    expect: |
      Timer runs from the wall socket.
      oven.md
      yard.md
  - name: main is checked out, unmoved and clean
    run: cd /home/learner/lab/branches-and-merging/work && git branch --show-current && git rev-list --count oven-timer && git rev-parse main && git status --short
    expect: |
      main
      4
      d2d69496d42fd01cb089efcdf87d2b3be21707c4
solution: |
  cd /home/learner/lab/branches-and-merging/work
  git switch -c oven-timer
  printf 'Timer runs from the wall socket.\n' > timer.md
  git add timer.md
  git commit -q -m 'Describe the timer'
  git switch -
  git branch -v
```

```task
id: branches-rename-and-report
title: Rename a branch and report the listing
goal: |
  `~/lab/branches-and-merging/rename/` starts with three branches: `main`, `delivery-notes` at the first commit, and `oven-timer` one commit ahead of `main`.

  Do three things:

  - rename `delivery-notes` to `delivery-window`, without switching to it
  - create a branch `kitchen/oven` at the commit `main` is on
  - write `branches.txt` holding one line per branch, `<short name> <short hash>`, produced by the scriptable listing command rather than by `git branch`

  Stay on `main`.
setup: |
  BRANCH_DIR=/home/learner/lab/branches-and-merging/rename
  BRANCH_SHAPE=branched
  @include shared/branch-start.sh
hints:
  - 'git branch -m takes the old name and the new one when the branch is not the current one.'
  - 'git for-each-ref --format=... refs/heads prints exactly the fields you ask for.'
  - 'The fields are %(refname:short) and %(objectname:short).'
checks:
  - name: branches.txt lists the four branches with their hashes
    run: cd /home/learner/lab/branches-and-merging/rename && cat branches.txt
    expect: |
      delivery-window f49d96f
      kitchen/oven d2d6949
      main d2d6949
      oven-timer f0e064c
  - name: The old name is gone and the nested ref is a directory
    run: cd /home/learner/lab/branches-and-merging/rename && git branch --list 'delivery-*' | sed 's/^ *//' && ls .git/refs/heads/kitchen
    expect: |
      delivery-window
      oven
  - name: main is still checked out and still at its commit
    run: cd /home/learner/lab/branches-and-merging/rename && ls -1 branches.txt && git branch --show-current && git rev-parse main
    expect: |
      branches.txt
      main
      d2d69496d42fd01cb089efcdf87d2b3be21707c4
solution: |
  cd /home/learner/lab/branches-and-merging/rename
  git branch -m delivery-notes delivery-window
  git branch kitchen/oven
  git for-each-ref --format='%(refname:short) %(objectname:short)' refs/heads
  git for-each-ref --format='%(refname:short) %(objectname:short)' refs/heads > branches.txt
```

```task
id: branches-delete-and-recover
title: Delete a branch and put it back
goal: |
  `~/lab/branches-and-merging/prune/` has `main`, `delivery-notes` behind it, and `oven-timer` one commit ahead of it.

  Clean it up and then undo half of the cleanup:

  - delete `delivery-notes` with the safe form of the delete option
  - delete `oven-timer` too. The safe form will refuse it; use the forcing form, and keep the hash it prints
  - create `oven-timer` again at that same commit
  - write `recovered.txt` holding the subject line of the commit the recreated branch points at

  Stay on `main`.
setup: |
  BRANCH_DIR=/home/learner/lab/branches-and-merging/prune
  BRANCH_SHAPE=branched
  @include shared/branch-start.sh
hints:
  - '-d is the safe form and -D is the forcing form.'
  - 'Deleted branch oven-timer (was <hash>) is the line to keep; that hash is a start point like any other.'
  - "git show -s --format='%s' <branch> prints a subject line on its own."
checks:
  - name: Only main and the recreated oven-timer are left
    run: cd /home/learner/lab/branches-and-merging/prune && git for-each-ref --format='%(refname:short) %(objectname)' refs/heads
    expect: |
      main d2d69496d42fd01cb089efcdf87d2b3be21707c4
      oven-timer f0e064c638fe97d4939e8318734224a731f91704
  - name: recovered.txt names the commit the branch is back at
    run: cd /home/learner/lab/branches-and-merging/prune && cat recovered.txt
    expect: |
      Describe the timer
  - name: The branch still carries its file, and main is checked out
    run: cd /home/learner/lab/branches-and-merging/prune && ls -1 recovered.txt && git ls-tree --name-only oven-timer && git branch --show-current
    expect: |
      recovered.txt
      oven.md
      timer.md
      yard.md
      main
solution: |
  cd /home/learner/lab/branches-and-merging/prune
  git branch -d delivery-notes
  git branch -d oven-timer
  git branch -D oven-timer
  git branch oven-timer f0e064c
  git show -s --format='%s' oven-timer > recovered.txt
  git branch -v
```
