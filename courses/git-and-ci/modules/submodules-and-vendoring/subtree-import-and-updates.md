---
id: subtree-import-and-updates
title: "Importing and exporting with git subtree"
summary: "A subtree answers the dependency question the other way round from a submodule: copy the code in, keep it in the tree, and let everyone clone the project and nothing else. `git subtree` is the tooling that makes the copy maintainable in both directions."
minutes: 90
objectives:
  - "Import a dependency into a prefix with `git subtree add --squash`"
  - "Import one with its full history, and see what that does to the project's log"
  - "See why a clone of the project needs no extra commands at all"
  - "Take an upstream update with `git subtree pull --squash`"
  - "Turn a prefix back into a project with `git subtree split`"
  - "Send local changes upstream with `git subtree push`"
  - "Choose between a subtree and a submodule for a given dependency"
sources:
  - title: "git-subtree(1)"
    url: https://git-scm.com/docs/git-subtree
  - title: "git-subtree(1), add"
    url: https://git-scm.com/docs/git-subtree#Documentation/git-subtree.txt-add
  - title: "git-subtree(1), split"
    url: https://git-scm.com/docs/git-subtree#Documentation/git-subtree.txt-split
resources:
  - title: "git-subtree(1), options for add, merge, push and pull"
    url: https://git-scm.com/docs/git-subtree#_options_for_add_merge_push_and_pull
    kind: reference
    note: "What `--squash` changes, and the message options for the commits these commands make."
  - title: "git-read-tree(1), --prefix"
    url: https://git-scm.com/docs/git-read-tree#Documentation/git-read-tree.txt---prefixltprefixgt
    kind: reference
    note: "The plumbing underneath a subtree import: reading a tree in at a path."
---

## The other answer

A submodule says *the code lives over there, and here is which commit of it we want*. A subtree says *the code lives here now*.

With a subtree there is no gitlink, no `.gitmodules`, no second repository to clone and no second repository to keep in step. The dependency's files are ordinary files in ordinary commits. The cost is that updating from upstream, and sending anything back, is a deliberate act with a command of its own.

`git subtree` is that command. It ships with Git and needs nothing set up.

```console runnable
$ cd ~/lab/submodules-and-vendoring/subtrees

$ ls
benchkit.git
book
yardlib.git

$ git -C book log --oneline
5a7efcb book: one repository
148e2ec book: start the book

$ git -C yardlib.git log --oneline
957bef7 yardlib: gate times
e8b190c yardlib: opening times

$ git -C benchkit.git log --oneline
839b0e5 benchkit: oiling
44c4fef benchkit: measuring
```

## Importing with the history squashed

```console runnable
$ cd book

$ git subtree add --prefix=vendor/yardlib ../yardlib.git main --squash
git fetch ../yardlib.git main
From ../yardlib
 * branch            main       -> FETCH_HEAD
Added dir 'vendor/yardlib'

$ git log --oneline
3afa9aa Merge commit 'e24767452914eede77851f82afea243787cc302e' as 'vendor/yardlib'
e247674 Squashed 'vendor/yardlib/' content from commit 957bef7
5a7efcb book: one repository
148e2ec book: start the book

$ git ls-tree -r HEAD
100644 blob 2b1667d0c95a6dd12a4e21b1e168b1f2d2d7cbcf	README.md
100644 blob bdaf86ca13b7ef9c8fec85b2b479c7c5de0cdca7	vendor/yardlib/yardlib.md

$ ls vendor/yardlib
yardlib.md
```

Three things happened. Git fetched the dependency, built a single commit holding its content (`Squashed 'vendor/yardlib/' content from commit 957bef7`), and merged that commit into the project under the prefix.

Look at `git ls-tree`: `vendor/yardlib/yardlib.md` is a blob, like any other file. There is no mode `160000` anywhere, and no `.gitmodules` — the project simply has more files than it did.

## Importing with the history

```console runnable
$ git subtree add --prefix=vendor/benchkit ../benchkit.git main
git fetch ../benchkit.git main
From ../benchkit
 * branch            main       -> FETCH_HEAD
Added dir 'vendor/benchkit'

$ git log --oneline --graph -8
*   b2ee1e7 Add 'vendor/benchkit/' from commit '839b0e5d64777e385e9bd6b953a59360ad5ccb02'
|\  
| * 839b0e5 benchkit: oiling
| * 44c4fef benchkit: measuring
*   3afa9aa Merge commit 'e24767452914eede77851f82afea243787cc302e' as 'vendor/yardlib'
|\  
| * e247674 Squashed 'vendor/yardlib/' content from commit 957bef7
* 5a7efcb book: one repository
* 148e2ec book: start the book
```

Without `--squash`, the dependency's own commits become part of the project's history. The graph shows it plainly: `benchkit: measuring` and `benchkit: oiling` are now commits in this repository, reachable from its `main`, sitting on a second line of development that the import merged in.

Which to choose is a real decision. Squashing keeps the project's log readable and loses the dependency's history; importing it keeps everything and means `git log` now mixes two projects' commit messages forever. For a vendored library that is read and rarely touched, squash. For code that was always yours and is coming home, do not.

```console runnable
$ git log --oneline -- vendor/yardlib
3afa9aa Merge commit 'e24767452914eede77851f82afea243787cc302e' as 'vendor/yardlib'

$ git log --oneline -- vendor/benchkit
b2ee1e7 Add 'vendor/benchkit/' from commit '839b0e5d64777e385e9bd6b953a59360ad5ccb02'
```

A detail that catches people out: asking for the history of the prefix shows only the import commits. The dependency's own commits are in the repository, but they recorded paths like `benchkit.md`, not `vendor/benchkit/benchkit.md`, so a path-limited log does not reach them. [[rewriting-history]] explains the path rewriting that would be needed to change that.

## What a clone sees

```console runnable
$ cd ..

$ git clone -q book plain

$ ls plain/vendor/yardlib plain/vendor/benchkit
plain/vendor/benchkit:
benchkit.md

plain/vendor/yardlib:
yardlib.md

$ cat plain/.gitmodules
cat: plain/.gitmodules: No such file or directory

$ rm -rf plain
```

This is the whole argument for subtrees. A clone of the project has the dependency, at the right version, with no `--recurse-submodules`, no `git submodule update`, no second server to be reachable, and nothing to go stale. There is no `.gitmodules` because there is nothing to configure.

## Taking an update

```console runnable
$ git clone -q yardlib.git work

$ git -C work config set --local user.name "Night Baker"

$ git -C work config set --local user.email night@yard.example

$ echo "The side gate opens at six." >> work/yardlib.md

$ git -C work commit -q -a -m "yardlib: the side gate"

$ git -C work push -q origin main

$ git -C yardlib.git log --oneline
521c3fc yardlib: the side gate
957bef7 yardlib: gate times
e8b190c yardlib: opening times
```

The dependency moves on, in its own repository, with no idea that the project has a copy.

```console runnable
$ cd book

$ GIT_MERGE_AUTOEDIT=no git subtree pull --prefix=vendor/yardlib ../yardlib.git main --squash
From ../yardlib
 * branch            main       -> FETCH_HEAD
Merge made by the 'ort' strategy.
 vendor/yardlib/yardlib.md | 1 +
 1 file changed, 1 insertion(+)

$ git log --oneline -4
6ad7944 Merge commit '0632949a02faa5fd3b6dd87f9e7c78a763646cfd'
b2ee1e7 Add 'vendor/benchkit/' from commit '839b0e5d64777e385e9bd6b953a59360ad5ccb02'
0632949 Squashed 'vendor/yardlib/' changes from 957bef7..521c3fc
3afa9aa Merge commit 'e24767452914eede77851f82afea243787cc302e' as 'vendor/yardlib'

$ cat vendor/yardlib/yardlib.md
Opening times for the yard.
The gate is locked at nine.
The side gate opens at six.
```

`git subtree pull` fetches, squashes the new commits into one, and merges that under the prefix. The squash commit names the range it covers — `changes from 957bef7..521c3fc` — which is the record of what was taken and when.

`git subtree pull` finishes with a merge, so run from a terminal it stops to open an editor for the message. `GIT_MERGE_AUTOEDIT=no` in front of the command takes the default `Merge commit ...` subject, which is what is shown here; `-m` would name it yourself, as in [[advanced-git]].

The prefix and the `--squash` flag have to match what was used for `add`. Mixing them produces a merge that looks like a wholesale rewrite of the directory, which is the most common subtree complaint and almost always this mistake.

## Sending something back

```console runnable
$ echo "The bins go out on Friday." >> vendor/yardlib/yardlib.md

$ git commit -q -a -m "yardlib: bin day"

$ echo "A note in the book itself." >> README.md

$ git commit -q -a -m "book: a note"

$ git log --oneline -3
0f7a6d9 book: a note
4b47fc3 yardlib: bin day
6ad7944 Merge commit '0632949a02faa5fd3b6dd87f9e7c78a763646cfd'
```

Two commits in the project: one that happens to touch the vendored code, one that does not. Nothing distinguishes them from any other commit.

```console runnable
$ git subtree split --prefix=vendor/yardlib -b fromtheyard
Created branch 'fromtheyard'
23ba24221d8cfbe850b14889ba87ef52fd02392a

$ git log --oneline fromtheyard
23ba242 yardlib: bin day
521c3fc yardlib: the side gate
957bef7 yardlib: gate times
e8b190c yardlib: opening times

$ git ls-tree fromtheyard
100644 blob 4e57dccdb423f52fa4e1017ea3b5f9c4a6b2e513	yardlib.md
```

`git subtree split` is the clever half of the tool. It walks the project's history, picks out every commit that touched the prefix, and builds a parallel history in which the prefix is the root — look at `git ls-tree`, there is no `vendor/yardlib/` any more, just `yardlib.md`.

And it recognised the squash commits: the branch it produced sits on top of the dependency's real commits, rather than restarting from nothing. The commit that only touched `README.md` is not in it. The commit id it printed is the tip it created.

```console runnable
$ git subtree push --prefix=vendor/yardlib ../yardlib.git fromtheyard
git push using:  ../yardlib.git fromtheyard
To ../yardlib.git
 * [new branch]      23ba24221d8cfbe850b14889ba87ef52fd02392a -> fromtheyard

$ git -C ../yardlib.git log --oneline --all --decorate
23ba242 (fromtheyard) yardlib: bin day
521c3fc (HEAD -> main) yardlib: the side gate
957bef7 yardlib: gate times
e8b190c yardlib: opening times
```

`git subtree push` does a split and a push in one step, so the dependency's server gets a branch whose history is the dependency's own, plus the work done in the project. From there it is an ordinary branch: review it, merge it into `main`, or throw it away.

```console runnable
$ git log --oneline --graph -6
* 0f7a6d9 book: a note
* 4b47fc3 yardlib: bin day
*   6ad7944 Merge commit '0632949a02faa5fd3b6dd87f9e7c78a763646cfd'
|\  
| * 0632949 Squashed 'vendor/yardlib/' changes from 957bef7..521c3fc
* |   b2ee1e7 Add 'vendor/benchkit/' from commit '839b0e5d64777e385e9bd6b953a59360ad5ccb02'
|\ \  
| * | 839b0e5 benchkit: oiling

$ git status --short --branch
## main

$ ls vendor
benchkit
yardlib
```

The project keeps one history, with both imports merged into it and the local work on top. [[monorepo-operations]] takes the same idea further — several projects in one repository, with tooling to keep them apart.

## Subtree or submodule

| | Submodule | Subtree |
| --- | --- | --- |
| In the tree | a gitlink and `.gitmodules` | the files themselves |
| Clone | needs `--recurse-submodules` | nothing extra |
| Dependency's server | must stay reachable | only needed to update |
| Taking an update | `git submodule update --remote` | `git subtree pull` |
| Sending work back | push the submodule | `git subtree split` and push |
| Repository size | small | holds the dependency's content |
| Who can get it wrong | anyone cloning | whoever runs the update |

The honest summary: submodules push the complexity onto everyone who clones, subtrees push it onto whoever maintains the import.

## Practice

```task
id: subtree-import-squashed
title: Import a dependency, squashed
goal: |
  In the lab, work in `book`. Import `yardlib.git` into the prefix `vendor/yardlib`, taking its content as a single commit rather than its whole history.
hints:
  - '`git subtree add --prefix=vendor/yardlib ../yardlib.git main --squash` is the whole command.'
  - 'Look at `git log --oneline` afterwards: two new commits, not the dependency''s two.'
  - '`git ls-tree -r HEAD` shows the imported files as ordinary blobs.'
setup: |
  SUBT_DIR=/home/learner/lab/submodules-and-vendoring/importing
  @include shared/subtree-start.sh
checks:
  - name: The dependency's files are in the tree
    run: "cd /home/learner/lab/submodules-and-vendoring/importing/book && git ls-tree -r HEAD --name-only"
    expect: |
      README.md
      vendor/yardlib/yardlib.md
  - name: Both of its lines came across
    run: "cat /home/learner/lab/submodules-and-vendoring/importing/book/vendor/yardlib/yardlib.md"
    expect: |
      Opening times for the yard.
      The gate is locked at nine.
  - name: The import added two commits, not the dependency's history
    run: "cd /home/learner/lab/submodules-and-vendoring/importing/book && git log --oneline | wc -l"
    expect: "4"
  - name: And the tip is the merge that brought the prefix in
    run: "cd /home/learner/lab/submodules-and-vendoring/importing/book && git log -1 --format=%s | sed 's/[0-9a-f]\\{40\\}/<commit>/'"
    expect: "Merge commit '<commit>' as 'vendor/yardlib'"
solution: |
  cd ~/lab/submodules-and-vendoring/importing/book
  git subtree add --prefix=vendor/yardlib ../yardlib.git main --squash
  git log --oneline
  git ls-tree -r HEAD
```

```task
id: subtree-import-with-history
title: Import a dependency with its history
goal: |
  In the lab, work in `book`. Import `benchkit.git` into the prefix `vendor/benchkit`, keeping the dependency's own commits.
hints:
  - 'It is the same command as the squashed import, without `--squash`.'
  - 'Afterwards `git log --oneline --graph` shows the dependency''s commits on their own line of development.'
setup: |
  SUBT_DIR=/home/learner/lab/submodules-and-vendoring/vendoring
  @include shared/subtree-start.sh
checks:
  - name: The project's history now holds the dependency's commits too
    run: "cd /home/learner/lab/submodules-and-vendoring/vendoring/book && git log --oneline | wc -l"
    expect: "5"
  - name: Including the one at its tip
    run: "cd /home/learner/lab/submodules-and-vendoring/vendoring/book && git log --oneline | grep -c 'benchkit: oiling'"
    expect: "1"
  - name: The files are in the prefix
    run: "cat /home/learner/lab/submodules-and-vendoring/vendoring/book/vendor/benchkit/benchkit.md"
    expect: |
      How to measure a bench.
      And how to oil one.
  - name: And the import commit says where it came from
    run: "cd /home/learner/lab/submodules-and-vendoring/vendoring/book && git log -1 --format=%s | sed 's/[0-9a-f]\\{40\\}/<commit>/'"
    expect: "Add 'vendor/benchkit/' from commit '<commit>'"
solution: |
  cd ~/lab/submodules-and-vendoring/vendoring/book
  git subtree add --prefix=vendor/benchkit ../benchkit.git main
  git log --oneline --graph
```

```task
id: subtree-pull-an-update
title: Take an upstream update
goal: |
  In the lab, import `yardlib.git` into `book` at the prefix `vendor/yardlib`, squashed.

  Then play the other side: clone `yardlib.git` into `work`, give it the identity Night Baker and night@yard.example, add the line `The side gate opens at six.` to `yardlib.md`, commit it with the message `yardlib: the side gate` and push it.

  Back in `book`, take that update into the prefix.
hints:
  - 'The clone is an ordinary `git clone yardlib.git work`; it needs its own identity before it can commit.'
  - '`GIT_MERGE_AUTOEDIT=no git subtree pull --prefix=vendor/yardlib ../yardlib.git main --squash` takes the update, with the variable so the merge takes its default message instead of opening an editor.'
  - 'The `--prefix` and the `--squash` have to match the ones used for the import.'
setup: |
  SUBT_DIR=/home/learner/lab/submodules-and-vendoring/updating
  @include shared/subtree-start.sh
checks:
  - name: The dependency's server has the new commit
    run: "git -C /home/learner/lab/submodules-and-vendoring/updating/yardlib.git log --oneline | wc -l"
    expect: "3"
  - name: The new line arrived in the prefix
    run: "grep -c 'The side gate opens at six.' /home/learner/lab/submodules-and-vendoring/updating/book/vendor/yardlib/yardlib.md"
    expect: "1"
  - name: The update came in as a squash and a merge
    run: "cd /home/learner/lab/submodules-and-vendoring/updating/book && git log --oneline | wc -l"
    expect: "6"
  - name: And the squash commit records the range it covered
    run: "cd /home/learner/lab/submodules-and-vendoring/updating/book && git log --oneline | grep -c \"Squashed 'vendor/yardlib/' changes from\""
    expect: "1"
solution: |
  cd ~/lab/submodules-and-vendoring/updating
  cd book
  git subtree add --prefix=vendor/yardlib ../yardlib.git main --squash
  cd ..
  git clone -q yardlib.git work
  cd work
  git config set --local user.name "Night Baker"
  git config set --local user.email night@yard.example
  echo "The side gate opens at six." >> yardlib.md
  git commit -q -a -m "yardlib: the side gate"
  git push -q origin main
  cd ../book
  GIT_MERGE_AUTOEDIT=no git subtree pull --prefix=vendor/yardlib ../yardlib.git main --squash
  git log --oneline -4
```

```task
id: subtree-export-the-change
title: Send a change back upstream
goal: |
  In the lab, import `yardlib.git` into `book` at the prefix `vendor/yardlib`, squashed. Then add the line `The bins go out on Friday.` to `vendor/yardlib/yardlib.md` and commit it in the project with the message `yardlib: bin day`.

  Turn that work into a branch shaped like the dependency, called `fromtheyard`, and push it to `yardlib.git`.
hints:
  - '`git subtree split --prefix=vendor/yardlib -b fromtheyard` builds the branch locally.'
  - '`git subtree push --prefix=vendor/yardlib ../yardlib.git fromtheyard` splits and pushes in one step.'
  - 'On the branch, the prefix is gone: the dependency''s files are at the root.'
setup: |
  SUBT_DIR=/home/learner/lab/submodules-and-vendoring/exporting
  @include shared/subtree-start.sh
checks:
  - name: The dependency's server has the branch
    run: "git -C /home/learner/lab/submodules-and-vendoring/exporting/yardlib.git log --oneline fromtheyard | wc -l"
    expect: "3"
  - name: With the project's commit on top
    run: "git -C /home/learner/lab/submodules-and-vendoring/exporting/yardlib.git log -1 --format=%s fromtheyard"
    expect: "yardlib: bin day"
  - name: And the prefix stripped off
    run: "git -C /home/learner/lab/submodules-and-vendoring/exporting/yardlib.git ls-tree --name-only fromtheyard"
    expect: "yardlib.md"
  - name: The project's own history is untouched by the split
    run: "cd /home/learner/lab/submodules-and-vendoring/exporting/book && git log --oneline main | wc -l"
    expect: "5"
solution: |
  cd ~/lab/submodules-and-vendoring/exporting/book
  git subtree add --prefix=vendor/yardlib ../yardlib.git main --squash
  echo "The bins go out on Friday." >> vendor/yardlib/yardlib.md
  git commit -q -a -m "yardlib: bin day"
  git subtree split --prefix=vendor/yardlib -b fromtheyard
  git subtree push --prefix=vendor/yardlib ../yardlib.git fromtheyard
  git log --oneline fromtheyard
```

## Check yourself

```quiz
id: subtree-what-is-in-the-tree
question: "After `git subtree add --prefix=vendor/yardlib`, what does `git ls-tree -r HEAD` show for that path?"
options:
  - id: a
    text: "A `160000 commit` entry, as for a submodule."
  - id: b
    text: "Ordinary blobs, because the dependency's files are now files in this project."
    correct: true
  - id: c
    text: "Nothing until the subtree is initialised."
  - id: d
    text: "A symbolic link to the dependency's repository."
explanation: "That is the whole difference. A subtree import copies content into the project's trees, so there is no gitlink, no `.gitmodules` and nothing for a clone to set up. The cost is that the project now carries the dependency's content in its own objects."
```

```quiz
id: subtree-squash-choice
question: "What does `--squash` change about an import?"
options:
  - id: a
    text: "It compresses the objects more tightly."
  - id: b
    text: "The dependency's commits are replaced by one synthetic commit holding its content, instead of joining the project's history."
    correct: true
  - id: c
    text: "It imports only the latest file, not the directory."
  - id: d
    text: "It makes the import a fast-forward rather than a merge."
explanation: "Without it, every commit of the dependency becomes a commit of the project and shows up in `git log` forever. With it, you get one commit saying where the content came from. Whichever is chosen, `git subtree pull` has to be given the same flag."
```

```quiz
id: subtree-split-what
question: "What does `git subtree split --prefix=vendor/yardlib -b fromtheyard` produce?"
options:
  - id: a
    text: "A branch of the project with everything except the prefix."
  - id: b
    text: "A branch whose history contains only the commits that touched the prefix, with the prefix stripped so those files are at the root."
    correct: true
  - id: c
    text: "A patch file for the dependency."
  - id: d
    text: "A new clone of the dependency in a subdirectory."
explanation: "It rebuilds the prefix as a project in its own right, and recognises earlier imports so the result continues the dependency's real history rather than starting again. That branch is what `git subtree push` sends upstream."
```

```quiz
id: subtree-vs-submodule
question: "A dependency must be present for anyone who clones the project, including people with no access to the dependency's server. Subtree or submodule?"
options:
  - id: a
    text: "Submodule, with `--recurse-submodules` in the clone instructions."
  - id: b
    text: "Subtree: the content is in the project's own objects, so a clone of the project is all anyone needs."
    correct: true
  - id: c
    text: "Either; both store the dependency's content in the project."
  - id: d
    text: "Neither; use a package manager."
explanation: "A submodule records a pointer, so every clone needs the dependency's server to be reachable and the extra command to be run. A subtree records the files, so a plain clone has everything. The trade is repository size and a deliberate update step."
```
