---
id: submodule-moves-removal-and-recovery
title: "Moving, removing and recovering submodules"
summary: "Three pieces of state make a submodule work, and every move or removal touches a different subset of them. A changed URL needs a sync, a changed path needs `git mv`, and a removal leaves a repository behind under `.git/modules` — which is a trap and, more often, a rescue."
minutes: 95
objectives:
  - "Fix a dependency whose server moved, with `.gitmodules` and `git submodule sync --recursive`"
  - "Move a submodule to another path with `git mv`, and see that its name does not move with it"
  - "Unregister a checkout with `git submodule deinit`, and bring it back without a network"
  - "Recover submodule commits after the checkout is deleted by hand"
  - "Read the refusals that protect uncommitted submodule work, and what `-f` discards"
  - "Remove a submodule with `git rm`, and know what is still left behind"
  - "Recognise `A git directory for … is found locally` and clear it properly"
sources:
  - title: "git-submodule(1), sync and deinit"
    url: https://git-scm.com/docs/git-submodule
  - title: "git-mv(1)"
    url: https://git-scm.com/docs/git-mv
  - title: "git-rm(1), submodules"
    url: https://git-scm.com/docs/git-rm#Documentation/git-rm.txt-submodules
resources:
  - title: "gitsubmodules(7), the git directory"
    url: https://git-scm.com/docs/gitsubmodules
    kind: reference
    note: "Why the repository lives under `.git/modules` and what survives a deleted checkout."
  - title: "git-submodule(1), deinit"
    url: https://git-scm.com/docs/git-submodule#Documentation/git-submodule.txt-deinit--f--force--all--ltpathgt82308203
    kind: reference
    note: "What `deinit` removes, what it keeps, and what `--force` is for."
---

## Three pieces, three kinds of move

A submodule is held in place by a gitlink in the tree, a line in `.gitmodules`, and a line in `.git/config`. A move or a removal never touches all three at once, which is why they so often half-work:

- the **URL** changes → `.gitmodules` and `.git/config` disagree
- the **path** changes → the gitlink and `.gitmodules` must change together
- the submodule **goes away** → the config entry, the checkout, the gitlink and the repository under `.git/modules` all have to be dealt with separately

The lab is a project with two dependencies, one of which has a dependency of its own, and an empty `store` directory to move a server into.

```console runnable
$ cd ~/lab/submodules-and-vendoring/moving

$ ls
benchkit.git
book
store
tinylib.git
yard.git
yardlib.git

$ cd book

$ git submodule status --recursive
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
 2abb8b8ce26876e616c32c070321fa980449dbef deps/benchkit/vendor/tinylib (heads/main)
 9a9474f7df1411afe04d5dce31b79cc845e090b0 deps/yardlib (heads/main)

$ git config list --file .gitmodules
submodule.deps/yardlib.path=deps/yardlib
submodule.deps/yardlib.url=../yardlib.git
submodule.deps/benchkit.path=deps/benchkit
submodule.deps/benchkit.url=../benchkit.git
```

## The server moved

```console runnable
$ mv ~/lab/submodules-and-vendoring/moving/yardlib.git ~/lab/submodules-and-vendoring/moving/store/yardlib.git

$ git -C deps/yardlib fetch origin
fatal: '/home/learner/lab/submodules-and-vendoring/moving/yardlib.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
```

The dependency's server is somewhere else now, and the checkout still points at where it used to be. Nothing is broken locally — the commits are all there — but it cannot fetch.

```console runnable
$ git config set --file .gitmodules submodule.deps/yardlib.url ../store/yardlib.git

$ git config get submodule.deps/yardlib.url
/home/learner/lab/submodules-and-vendoring/moving/yardlib.git

$ git -C deps/yardlib fetch origin
fatal: '/home/learner/lab/submodules-and-vendoring/moving/yardlib.git' does not appear to be a git repository
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
```

Correcting the tracked file is the obvious first move, and it changes nothing at all. `.gitmodules` is what a *new* clone would read; this clone read it once, at `git submodule init`, and copied the answer into `.git/config`. That copy is what fetching uses.

```console runnable
$ git submodule sync --recursive
Synchronizing submodule url for 'deps/benchkit'
Synchronizing submodule url for 'deps/benchkit/vendor/tinylib'
Synchronizing submodule url for 'deps/yardlib'

$ git config get submodule.deps/yardlib.url
/home/learner/lab/submodules-and-vendoring/moving/store/yardlib.git

$ git -C deps/yardlib remote -v
origin	/home/learner/lab/submodules-and-vendoring/moving/store/yardlib.git (fetch)
origin	/home/learner/lab/submodules-and-vendoring/moving/store/yardlib.git (push)

$ git -C deps/yardlib fetch origin

$ git commit -q -a -m "deps: yardlib moved to the store"
```

`git submodule sync` is the command that copies the tracked URL over the local one again. With `--recursive` it does the same job in every nested submodule, which is the only sane way to handle a server move in a project with depth.

Notice it fixed two places: `submodule.deps/yardlib.url` in `.git/config`, and `remote.origin.url` inside the submodule's own repository. Both were copies of the same original, and both were stale.

The commit records the new URL for everybody else. They will each need their own `git submodule sync` — the commit cannot reach into their `.git/config`. [[hosting-and-transports]] has more on relative URLs, which are the way to avoid this problem entirely.

## The path moved

```console runnable
$ mkdir vendor

$ git mv deps/yardlib vendor/yardlib

$ git status --short
M  .gitmodules
R  deps/yardlib -> vendor/yardlib

$ git config list --file .gitmodules
submodule.deps/yardlib.path=vendor/yardlib
submodule.deps/yardlib.url=../store/yardlib.git
submodule.deps/benchkit.path=deps/benchkit
submodule.deps/benchkit.url=../benchkit.git

$ cat vendor/yardlib/.git
gitdir: ../../.git/modules/deps/yardlib

$ git config list --local | grep "^submodule"
submodule.active=.
submodule.deps/benchkit.url=/home/learner/lab/submodules-and-vendoring/moving/benchkit.git
submodule.deps/yardlib.url=/home/learner/lab/submodules-and-vendoring/moving/store/yardlib.git

$ git submodule status
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
 9a9474f7df1411afe04d5dce31b79cc845e090b0 vendor/yardlib (heads/main)

$ git commit -q -m "deps: move yardlib under vendor"
```

`git mv` on a submodule does all of it: moves the directory, rewrites `path` in `.gitmodules`, moves the gitlink in the index, and rewrites the `.git` file so it still points at the right place under `.git/modules`.

And now the detail that surprises everybody. The submodule is at `vendor/yardlib`, but its *name* is still `deps/yardlib`: that is what `.gitmodules` uses as the section name, what `.git/config` uses as the key, and what the directory under `.git/modules` is called. The name is fixed when the submodule is added and the path is free to move. They happen to start out the same, which is why the difference only shows up on a day like this.

## Taking a checkout away

```console runnable
$ git submodule deinit deps/benchkit
Cleared directory 'deps/benchkit'
Submodule 'deps/benchkit' (../benchkit.git) unregistered for path 'deps/benchkit'

$ ls deps/benchkit

$ git submodule status
-d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit
 9a9474f7df1411afe04d5dce31b79cc845e090b0 vendor/yardlib (heads/main)

$ ls .git/modules/deps
benchkit
yardlib
```

`git submodule deinit` is the opposite of `git submodule init`: it empties the working directory and removes the entry from `.git/config`. The gitlink is untouched and `.gitmodules` is untouched, so the submodule is still part of the project — this clone has simply stopped carrying it. The status goes back to `-`.

What it does **not** remove is `.git/modules/deps/benchkit`. The repository is still there.

```console runnable
$ git -c protocol.file.allow=always submodule update --init deps/benchkit
Submodule 'deps/benchkit' (/home/learner/lab/submodules-and-vendoring/moving/benchkit.git) registered for path 'deps/benchkit'
Submodule path 'deps/benchkit': checked out 'd45e941d78a3470d1e692d2ba354cb809a915f93'

$ git submodule status deps/benchkit
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
```

Which is why putting it back needs no network. There is no `Cloning into` line this time: `git submodule update --init` found the repository already under `.git/modules` and only had to write out a checkout.

## When the directory is deleted by hand

```console runnable
$ git -C deps/benchkit switch main
Switched to branch 'main'
Your branch is up to date with 'origin/main'.

$ git -C deps/benchkit config set --local user.name "Day Baker"

$ git -C deps/benchkit config set --local user.email day@yard.example

$ echo "Measure twice." >> deps/benchkit/benchkit.md

$ git -C deps/benchkit commit -q -a -m "benchkit: measure twice"

$ rm -rf deps/benchkit

$ git status --short
 D deps/benchkit

$ git submodule status deps/benchkit
-d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit
```

A commit in the submodule that has not been pushed anywhere, and then the directory is gone — the thing that happens at the end of a long day with a careless `rm -rf`.

The superproject reports the path as deleted and the submodule as uninitialised. It looks exactly like the work is gone.

```console runnable
$ git -c protocol.file.allow=always submodule update --init deps/benchkit
Submodule path 'deps/benchkit': checked out 'd45e941d78a3470d1e692d2ba354cb809a915f93'

$ git -C deps/benchkit log --oneline -1
d45e941 benchkit: vendor tinylib

$ git -C deps/benchkit log --oneline -1 main
9eb667d benchkit: measure twice

$ git -C deps/benchkit switch main
Previous HEAD position was d45e941 benchkit: vendor tinylib
Switched to branch 'main'
Your branch is ahead of 'origin/main' by 1 commit.
  (use "git push" to publish your local commits)

$ git submodule status deps/benchkit
+9eb667dcd01c7d9594d8ab7c48a8a9fe78c934ab deps/benchkit (heads/main)
```

It is not. `git submodule update --init` rebuilt the checkout from `.git/modules/deps/benchkit`, which `rm -rf deps/benchkit` never touched.

The checkout comes back at the pin, detached, because that is what `update` does — so the first `git log` looks disappointing. Asking for `main` finds the commit, and switching to it brings the work back, with the superproject reporting `+` because the branch is ahead of the pin again.

This is the real reason for the `.git/modules` layout from the earlier lesson: a submodule's history is kept outside the directory people delete. A submodule whose repository still lives inside its own directory — an old layout, or a clone made by hand — loses everything in the same accident. [[undo-and-recovery]] covers the rest of the rescue toolkit.

## Refusals worth reading

```console runnable
$ git submodule deinit deps/benchkit
error: the following file has local modifications:
    deps/benchkit
(use --cached to keep the file, or -f to force removal)
fatal: Submodule work tree 'deps/benchkit' contains local modifications; use '-f' to discard them

$ git rm deps/benchkit
error: the following file has local modifications:
    deps/benchkit
(use --cached to keep the file, or -f to force removal)
```

Both commands check first. The submodule is ahead of its pin, and neither `deinit` nor `rm` will throw that away without being told to. `local modifications` here means the submodule as a whole is not at its recorded commit — the dirty thing is the gitlink, not a file.

## Removing it properly

```console runnable
$ git submodule deinit -f deps/benchkit
Cleared directory 'deps/benchkit'
Submodule 'deps/benchkit' (../benchkit.git) unregistered for path 'deps/benchkit'

$ git rm deps/benchkit
rm 'deps/benchkit'

$ git status --short
M  .gitmodules
D  deps/benchkit

$ git config list --file .gitmodules
submodule.deps/yardlib.path=vendor/yardlib
submodule.deps/yardlib.url=../store/yardlib.git

$ ls .git/modules/deps
benchkit
yardlib
```

`deinit -f` discards the checkout, `git rm` removes the gitlink from the index and the section from `.gitmodules`, and a commit would make the removal part of the project's history.

Two things are left. The first is harmless: `.git/modules/deps/benchkit`, still holding every commit, including the unpushed one that `-f` discarded from the working tree. Nothing but `rm -rf` clears it, and it is worth not clearing it until you are sure.

```console runnable
$ git -c protocol.file.allow=always submodule add ../benchkit.git deps/benchkit
fatal: A git directory for 'deps/benchkit' is found locally with remote(s):
  origin	/home/learner/lab/submodules-and-vendoring/moving/benchkit.git
If you want to reuse this local git directory instead of cloning again from
  /home/learner/lab/submodules-and-vendoring/moving/benchkit.git
use the '--force' option. If the local git directory is not the correct repo
or you are unsure what this means choose another name with the '--name' option.

$ rm -rf .git/modules/deps/benchkit

$ git -c protocol.file.allow=always submodule add ../benchkit.git deps/benchkit
Cloning into '/home/learner/lab/submodules-and-vendoring/moving/book/deps/benchkit'...
done.

$ git submodule status --recursive
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
-2abb8b8ce26876e616c32c070321fa980449dbef deps/benchkit/vendor/tinylib
 9a9474f7df1411afe04d5dce31b79cc845e090b0 vendor/yardlib (heads/main)
```

The second is this. Adding the submodule back at the same path finds that leftover repository and refuses rather than silently reusing or destroying it. The message offers both ways out: `--force` to reuse what is there, `--name` to pick a different name and leave it alone. Removing the directory first is the third, and it is the one that gives a clean clone.

The re-added submodule does not bring its own dependency with it: `deps/benchkit/vendor/tinylib` shows `-`, because `git submodule add` registers one submodule and does not recurse.

```console runnable
$ git status --short

$ git log --oneline
88ce66d deps: move yardlib under vendor
cf5bd67 deps: yardlib moved to the store
50f8575 deps: pin yardlib and benchkit
148e2ec book: start the book

$ ls .git/modules/deps
benchkit
yardlib

$ git submodule status
 d45e941d78a3470d1e692d2ba354cb809a915f93 deps/benchkit (heads/main)
 9a9474f7df1411afe04d5dce31b79cc845e090b0 vendor/yardlib (heads/main)
```

And the working tree is clean, with nothing to commit — removing a submodule and adding the same commit back at the same path is, as far as the tree is concerned, no change at all.

## Practice

```task
id: moves-follow-a-moved-url
title: Follow a server that moved
goal: |
  In the lab, move `yardlib.git` into the `store` directory, so that the dependency's server is now at `store/yardlib.git`.

  Then make `book` work again: record the new location in the tracked file as `../store/yardlib.git`, push that correction into this clone's own configuration, and commit the change with the message `deps: yardlib moved to the store`.
hints:
  - '`git config set --file .gitmodules submodule.deps/yardlib.url ../store/yardlib.git` edits the tracked file.'
  - 'Editing the tracked file changes nothing by itself; `git submodule sync --recursive` copies it into `.git/config` and into the submodule''s own remote.'
  - 'Check your work with `git -C deps/yardlib fetch origin`.'
setup: |
  SUBMV_DIR=/home/learner/lab/submodules-and-vendoring/relocating
  @include shared/moves-start.sh
checks:
  - name: The tracked file points at the new location
    run: "cd /home/learner/lab/submodules-and-vendoring/relocating/book && git config get --file .gitmodules submodule.deps/yardlib.url"
    expect: "../store/yardlib.git"
  - name: And so does this clone's own configuration
    run: "cd /home/learner/lab/submodules-and-vendoring/relocating/book && git config get submodule.deps/yardlib.url"
    expect: "/home/learner/lab/submodules-and-vendoring/relocating/store/yardlib.git"
  - name: And the submodule's own remote
    run: "cd /home/learner/lab/submodules-and-vendoring/relocating/book/deps/yardlib && git config get remote.origin.url"
    expect: "/home/learner/lab/submodules-and-vendoring/relocating/store/yardlib.git"
  - name: The dependency can be fetched again, and the fix is committed
    run: "cd /home/learner/lab/submodules-and-vendoring/relocating/book && git -C deps/yardlib fetch origin && git log --oneline -1 --format=%s"
    expect: "deps: yardlib moved to the store"
solution: |
  cd ~/lab/submodules-and-vendoring/relocating
  mv yardlib.git store/yardlib.git
  cd book
  git config set --file .gitmodules submodule.deps/yardlib.url ../store/yardlib.git
  git submodule sync --recursive
  git -C deps/yardlib fetch origin
  git commit -q -a -m "deps: yardlib moved to the store"
  git config get submodule.deps/yardlib.url
```

```task
id: moves-rename-the-path
title: Move a submodule to another path
goal: |
  In the lab, work in `book` and move the `deps/yardlib` submodule to `vendor/yardlib`, in the way that keeps the tracked file and the index in step.

  Commit the move with the message `deps: move yardlib under vendor`.
hints:
  - 'The destination directory has to exist first: `mkdir vendor`.'
  - '`git mv deps/yardlib vendor/yardlib` moves the directory, the gitlink and the `path` line together.'
  - 'Look at `vendor/yardlib/.git` afterwards, and at the name the submodule still has in `.git/config`.'
setup: |
  SUBMV_DIR=/home/learner/lab/submodules-and-vendoring/renaming
  @include shared/moves-start.sh
checks:
  - name: The tracked file holds the new path
    run: "cd /home/learner/lab/submodules-and-vendoring/renaming/book && git config get --file .gitmodules submodule.deps/yardlib.path"
    expect: "vendor/yardlib"
  - name: The checkout still points at the repository under its old name
    run: "cat /home/learner/lab/submodules-and-vendoring/renaming/book/vendor/yardlib/.git"
    expect: "gitdir: ../../.git/modules/deps/yardlib"
  - name: The old path is gone and the move is committed
    run: "cd /home/learner/lab/submodules-and-vendoring/renaming/book && (test -d deps/yardlib && echo there || echo gone) && git log --oneline -1 --format=%s"
    expect: |
      gone
      deps: move yardlib under vendor
  - name: And the submodule is reported at its new path
    run: "cd /home/learner/lab/submodules-and-vendoring/renaming/book && git submodule status | grep -c ' vendor/yardlib '"
    expect: "1"
solution: |
  cd ~/lab/submodules-and-vendoring/renaming/book
  mkdir vendor
  git mv deps/yardlib vendor/yardlib
  git status --short
  git commit -q -m "deps: move yardlib under vendor"
  cat vendor/yardlib/.git
```

```task
id: moves-unregister-and-put-back
title: Unregister a checkout, then put it back
goal: |
  In the lab, work in `book`. Unregister the `deps/benchkit` checkout, writing what the command says into `../deinit.txt`, and write the submodule status afterwards into `../gone.txt`.

  Then put the checkout back, writing what that command says into `../backrun.txt` and the status afterwards into `../back.txt`.
hints:
  - '`git submodule deinit deps/benchkit > ../deinit.txt 2>&1` empties the directory and removes the local entry.'
  - '`git submodule status deps/benchkit > ../gone.txt` should show the `-` state.'
  - 'Putting it back is `git -c protocol.file.allow=always submodule update --init deps/benchkit`; look at whether it had to clone anything.'
setup: |
  SUBMV_DIR=/home/learner/lab/submodules-and-vendoring/unregistering
  @include shared/moves-start.sh
checks:
  - name: The directory was emptied and the entry removed
    run: "grep -c -e \"Cleared directory 'deps/benchkit'\" -e 'unregistered for path' /home/learner/lab/submodules-and-vendoring/unregistering/deinit.txt"
    expect: "2"
  - name: The submodule was then unset up
    run: "grep -c '^-' /home/learner/lab/submodules-and-vendoring/unregistering/gone.txt"
    expect: "1"
  - name: And set up again at its recorded commit
    run: "grep -c '^ ' /home/learner/lab/submodules-and-vendoring/unregistering/back.txt"
    expect: "1"
  - name: Putting it back needed no clone
    run: "grep -c 'Cloning into' /home/learner/lab/submodules-and-vendoring/unregistering/backrun.txt"
    expect: "0"
solution: |
  cd ~/lab/submodules-and-vendoring/unregistering/book
  git submodule deinit deps/benchkit > ../deinit.txt 2>&1
  git submodule status deps/benchkit > ../gone.txt
  git -c protocol.file.allow=always submodule update --init deps/benchkit > ../backrun.txt 2>&1
  git submodule status deps/benchkit > ../back.txt
  cat ../deinit.txt ../gone.txt ../backrun.txt ../back.txt
```

```task
id: moves-rescue-the-work
title: Rescue work from a deleted checkout
goal: |
  In the lab, work in `book`. Put the `deps/benchkit` checkout on its own `main`, give it the identity Day Baker and day@yard.example, add the line `Measure twice.` to `deps/benchkit/benchkit.md` and commit it there with the message `benchkit: measure twice`.

  Then delete the whole `deps/benchkit` directory, as if by accident, and get the commit back: restore the checkout and leave it on `main` with the work in it.
hints:
  - '`git -C deps/benchkit switch main` first, so the commit lands on a branch.'
  - 'After `rm -rf deps/benchkit`, the repository is still under `.git/modules/deps/benchkit`.'
  - '`git -c protocol.file.allow=always submodule update --init deps/benchkit` rebuilds the checkout at the pin; `git -C deps/benchkit switch main` brings the commit back.'
setup: |
  SUBMV_DIR=/home/learner/lab/submodules-and-vendoring/rescuing
  @include shared/moves-start.sh
checks:
  - name: The commit survived the deletion
    run: "cd /home/learner/lab/submodules-and-vendoring/rescuing/book/deps/benchkit && git log --oneline -1 --format=%s"
    expect: "benchkit: measure twice"
  - name: And so did the line it carried
    run: "grep -c 'Measure twice.' /home/learner/lab/submodules-and-vendoring/rescuing/book/deps/benchkit/benchkit.md"
    expect: "1"
  - name: The checkout is on its own branch, ahead of the server
    run: "cd /home/learner/lab/submodules-and-vendoring/rescuing/book/deps/benchkit && git status --short --branch"
    expect: "## main...origin/main [ahead 1]"
  - name: And the superproject reports it ahead of the pin
    run: "cd /home/learner/lab/submodules-and-vendoring/rescuing/book && git submodule status deps/benchkit | cut -c1-1"
    expect: "+"
solution: |
  cd ~/lab/submodules-and-vendoring/rescuing/book
  git -C deps/benchkit switch main
  git -C deps/benchkit config set --local user.name "Day Baker"
  git -C deps/benchkit config set --local user.email day@yard.example
  echo "Measure twice." >> deps/benchkit/benchkit.md
  git -C deps/benchkit commit -q -a -m "benchkit: measure twice"
  rm -rf deps/benchkit
  git status --short
  git -c protocol.file.allow=always submodule update --init deps/benchkit
  git -C deps/benchkit switch main
  git submodule status deps/benchkit
```

## Check yourself

```quiz
id: moves-sync-why
question: "`.gitmodules` has been corrected to the dependency's new URL and committed, but fetching in the submodule still tries the old one. Why?"
options:
  - id: a
    text: "The commit has not been pushed yet."
  - id: b
    text: "`.gitmodules` is only read when a submodule is initialised; the URL in use is the copy in `.git/config`, which `git submodule sync` refreshes."
    correct: true
  - id: c
    text: "The submodule has to be deinitialised and initialised again."
  - id: d
    text: "Relative URLs cannot be changed after the submodule is added."
explanation: "The tracked file is the project's statement of where the dependency lives; `.git/config` is this clone's working copy of that answer, made once at init time. `git submodule sync` re-copies it, into the local config and into the submodule's own `origin`, and every other clone has to run it too."
```

```quiz
id: moves-name-vs-path
question: "After `git mv deps/yardlib vendor/yardlib`, what is the submodule's repository directory called?"
options:
  - id: a
    text: "`.git/modules/vendor/yardlib`, renamed along with the path."
  - id: b
    text: "`.git/modules/deps/yardlib`, because the name was fixed when the submodule was added and does not move with the path."
    correct: true
  - id: c
    text: "`.git/modules/yardlib`, which is the basename."
  - id: d
    text: "It has no directory until the next `git submodule update`."
explanation: "Name and path are different things that usually start out equal. `git mv` changes the path — in the index, in `.gitmodules` and on disk — and leaves the name alone, which is why the `.git` file still points at the old-looking directory. `git submodule add --name` is what chooses a name that differs from the start."
```

```quiz
id: moves-deinit-keeps
question: "What does `git submodule deinit <path>` leave in place?"
options:
  - id: a
    text: "Nothing; it is a complete removal."
  - id: b
    text: "The gitlink, the `.gitmodules` entry and the repository under `.git/modules` — only the checkout and the local config entry go."
    correct: true
  - id: c
    text: "Only the `.gitmodules` entry."
  - id: d
    text: "The checkout, but not the configuration."
explanation: "`deinit` is the exact opposite of `init`: it removes this clone's decision to carry the submodule, and the files that decision produced. The project still records the submodule, and the history is still on disk — which is why putting it back needs no network."
```

```quiz
id: moves-found-locally
question: "`git submodule add` refuses with `A git directory for 'deps/benchkit' is found locally`. What happened?"
options:
  - id: a
    text: "The path already has a checked-out submodule."
  - id: b
    text: "A previous removal left `.git/modules/deps/benchkit` behind, and Git will not silently reuse or destroy it."
    correct: true
  - id: c
    text: "The URL is wrong."
  - id: d
    text: "`.gitmodules` still has an entry for the path."
explanation: "`git rm` removes the gitlink and the `.gitmodules` section but never touches `.git/modules`, deliberately — that directory may hold unpushed commits. Adding the same name again finds it and stops. `--force` reuses it, `--name` sidesteps it, and `rm -rf` of that directory is the clean slate."
```
