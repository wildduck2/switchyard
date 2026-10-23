---
id: subrepo-and-vendor-comparison
title: "Vendored copies and the comparison"
summary: "The oldest dependency layout is a copy of somebody else's files in your tree. It needs no tooling and it breaks in one specific way: the day you take an update, your local changes go quietly. This lesson vendors a dependency properly, keeps a local change through an update, and then lines all four layouts up against each other."
minutes: 85
objectives:
  - "Vendor a dependency with `git archive` rather than a copied clone"
  - "Record where it came from in a manifest beside the files"
  - "See that vendored files have the project's own history, not the dependency's"
  - "Watch a re-import silently take a local change away"
  - "Keep local changes as patches and re-apply them with `git apply --3way`"
  - "Resolve the conflict that produces, and record the result"
  - "Choose between submodule, subtree, vendored copy and an external tool"
sources:
  - title: "git-archive(1)"
    url: https://git-scm.com/docs/git-archive
  - title: "git-apply(1), --3way"
    url: https://git-scm.com/docs/git-apply#Documentation/git-apply.txt---3way
  - title: "gitsubmodules(7), alternatives"
    url: https://git-scm.com/docs/gitsubmodules
resources:
  - title: "git-subrepo"
    url: https://github.com/ingydotnet/git-subrepo
    kind: reference
    note: "A third-party command that keeps a `.gitrepo` manifest in the imported directory. Not installed in this sandbox; read it for the design, not to run it here."
  - title: "git-apply(1)"
    url: https://git-scm.com/docs/git-apply
    kind: reference
    note: "Applying a patch to the working tree, with and without three-way fallback."
---

## Copying it in

Before submodules and before subtrees, the way to depend on somebody else's code was to put a copy of it in your tree and get on with your day. It is still the right answer surprisingly often: there is nothing to configure, nothing to clone, nothing to go stale, and no command anybody has to remember.

It has one failure, and this lesson is mostly about that failure.

```console runnable
$ cd ~/lab/submodules-and-vendoring/vendored

$ ls
book
yardlib.git

$ git -C book log --oneline
5a7efcb book: one repository
148e2ec book: start the book

$ git -C yardlib.git log --oneline
957bef7 yardlib: gate times
e8b190c yardlib: opening times
```

## Taking the files, not the repository

```console runnable
$ cd book

$ mkdir -p vendor/yardlib

$ git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib

$ ls vendor/yardlib
yardlib.md

$ printf "%s\n" "upstream: ../yardlib.git" "branch: main" "commit: $(git -C ../yardlib.git rev-parse main)" > vendor/yardlib/VENDOR.md

$ cat vendor/yardlib/VENDOR.md
upstream: ../yardlib.git
branch: main
commit: 957bef78f00afc55003222f7c40ce935edee6749
```

Two details worth keeping.

The import uses `git archive` rather than a clone. A clone would bring a `.git` directory with it, and a `.git` directory inside a project is the beginning of a bad afternoon — Git will not track it, tools will trip over it, and nothing records what it was. An archive is just the files at one commit.

And the manifest. A vendored directory with no record of where it came from is a directory nobody dares to touch: not the upstream version, not the branch, not whether local changes were made. Three lines in a file fix that. This is exactly what the third-party `git subrepo` automates, with a `.gitrepo` file it writes and maintains in the imported directory; the idea is the same whether a tool writes it or you do.

```console runnable
$ git add vendor

$ git commit -q -m "vendor: import yardlib"

$ git ls-tree -r HEAD --name-only
README.md
vendor/yardlib/VENDOR.md
vendor/yardlib/yardlib.md

$ git log --oneline
7deae16 vendor: import yardlib
5a7efcb book: one repository
148e2ec book: start the book
```

There is nothing special in the tree: files, in the project, at a path. [[attributes-and-portability]] applies to them like any other file.

## The history is yours now

```console runnable
$ echo "The bins go out on Friday." >> vendor/yardlib/yardlib.md

$ git commit -q -a -m "vendor: local bin day note"

$ git log --oneline -- vendor/yardlib
0194abf vendor: local bin day note
7deae16 vendor: import yardlib
```

A local fix, committed in the project like any other change.

And now a real difference from a subtree: `git log -- vendor/yardlib` works. The vendored files were recorded at these paths from the first commit, so path-limited history finds everything that touched them. The cost is the mirror image: the dependency's own history is nowhere, so `git log` cannot tell you why upstream wrote a line.

```console runnable
$ mkdir patches

$ git diff HEAD~1 -- vendor/yardlib > patches/0001-bin-day.patch

$ cat patches/0001-bin-day.patch
diff --git a/vendor/yardlib/yardlib.md b/vendor/yardlib/yardlib.md
index bdaf86c..bca71ff 100644
--- a/vendor/yardlib/yardlib.md
+++ b/vendor/yardlib/yardlib.md
@@ -1,2 +1,3 @@
 Opening times for the yard.
 The gate is locked at nine.
+The bins go out on Friday.

$ git add patches

$ git commit -q -m "vendor: keep the local change as a patch"
```

Saving the local change as a patch, in the project, next to the thing it patches. This is the discipline that makes vendoring survivable, and the next block shows why.

Patches are an entire subject of their own — [[email-and-patches]] covers producing and applying them properly.

## The failure

Upstream does what upstream does.

```console runnable
$ cd ..

$ git clone -q yardlib.git work

$ git -C work config set --local user.name "Night Baker"

$ git -C work config set --local user.email night@yard.example

$ echo "The side gate opens at six." >> work/yardlib.md

$ git -C work commit -q -a -m "yardlib: the side gate"

$ git -C work push -q origin main

$ git -C yardlib.git log --oneline
0cad7c0 yardlib: the side gate
957bef7 yardlib: gate times
e8b190c yardlib: opening times
```

Nothing in the project has noticed. A vendored dependency has no link to its origin at all — no remote, no gitlink, nothing to fetch. The only thing that knows an update exists is the person who goes and looks.

```console runnable
$ cd book

$ git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib

$ git status --short
 M vendor/yardlib/yardlib.md

$ git diff -- vendor/yardlib
diff --git a/vendor/yardlib/yardlib.md b/vendor/yardlib/yardlib.md
index bca71ff..9e1c14b 100644
--- a/vendor/yardlib/yardlib.md
+++ b/vendor/yardlib/yardlib.md
@@ -1,3 +1,3 @@
 Opening times for the yard.
 The gate is locked at nine.
-The bins go out on Friday.
+The side gate opens at six.
```

Read that diff carefully. Taking the update added the upstream line **and removed the local one**, in a single working-tree change, with no warning of any kind. `git status` reports one modified file.

A submodule or a subtree would have merged here, and said so. A re-import is a copy, and a copy overwrites.

The only thing that saved this is that the change was committed first, so Git can still show what the directory used to hold. Vendoring over uncommitted work loses it outright.

```console runnable
$ printf "%s\n" "upstream: ../yardlib.git" "branch: main" "commit: $(git -C ../yardlib.git rev-parse main)" > vendor/yardlib/VENDOR.md

$ git commit -q -a -m "vendor: re-import yardlib at the side gate"

$ cat vendor/yardlib/VENDOR.md
upstream: ../yardlib.git
branch: main
commit: 0cad7c0c5a4750328acac349dae313488d8fa2f1
```

The manifest is updated in the same commit as the files. A manifest that lags behind the content is worse than no manifest, because it is believed.

## Putting the local change back

```console runnable
$ git apply --3way patches/0001-bin-day.patch
Applied patch to 'vendor/yardlib/yardlib.md' with conflicts.
U vendor/yardlib/yardlib.md

$ cat vendor/yardlib/yardlib.md
Opening times for the yard.
The gate is locked at nine.
<<<<<<< ours
The side gate opens at six.
=======
The bins go out on Friday.
>>>>>>> theirs

$ git status --short
UU vendor/yardlib/yardlib.md
```

The patch does not apply cleanly — the file it was written against no longer exists — so `--3way` falls back to a merge, using the blob the patch names as the base. That produces an ordinary conflict, with ordinary markers, which is a far better outcome than either half of the change disappearing.

```console runnable
$ printf '%s\n' 'Opening times for the yard.' 'The gate is locked at nine.' 'The side gate opens at six.' 'The bins go out on Friday.' > vendor/yardlib/yardlib.md

$ git add vendor/yardlib/yardlib.md

$ git commit -q -m "vendor: reapply the bin day note"

$ cat vendor/yardlib/yardlib.md
Opening times for the yard.
The gate is locked at nine.
The side gate opens at six.
The bins go out on Friday.
```

Both lines, one commit, and the project is back in a known state: upstream at a recorded commit, local changes recorded as patches that have been re-applied.

That loop — import, patch, re-import, re-apply — is what vendoring actually costs. Done once a year it is nothing. Done weekly, it is the argument for a subtree.

```console runnable
$ cd ..

$ git clone -q book plain

$ ls plain plain/vendor/yardlib
plain:
README.md
patches
vendor

plain/vendor/yardlib:
VENDOR.md
yardlib.md

$ cat plain/vendor/yardlib/VENDOR.md
upstream: ../yardlib.git
branch: main
commit: 0cad7c0c5a4750328acac349dae313488d8fa2f1

$ rm -rf plain
```

And here is what is bought with it: a clone of the project has the dependency, the local changes, the patches and the record of where it all came from. No second server, no second command, nothing to initialise.

```console runnable
$ git -C book log --oneline
fb3fc00 vendor: reapply the bin day note
a995980 vendor: re-import yardlib at the side gate
39a1cd4 vendor: keep the local change as a patch
0194abf vendor: local bin day note
7deae16 vendor: import yardlib
5a7efcb book: one repository
148e2ec book: start the book

$ git -C book log --oneline -- vendor/yardlib
fb3fc00 vendor: reapply the bin day note
a995980 vendor: re-import yardlib at the side gate
0194abf vendor: local bin day note
7deae16 vendor: import yardlib
```

## The four layouts

| | Submodule | Subtree | Vendored copy | External tool (`git subrepo`) |
| --- | --- | --- | --- | --- |
| What is in the tree | a gitlink and `.gitmodules` | the files | the files | the files and a `.gitrepo` manifest |
| Clone of the project | needs `--recurse-submodules` | nothing extra | nothing extra | nothing extra |
| Dependency's history | kept, in its own repository | optional, in this one | not kept | kept, by the tool |
| Path-limited `git log` | not applicable | misses upstream commits | works | works |
| Taking an update | `git submodule update --remote` | `git subtree pull` | copy again, re-apply patches | `git subrepo pull` |
| Local changes | commits in the dependency | ordinary commits | patches you maintain | ordinary commits |
| Sending work back | push the submodule | `git subtree split` and push | by hand | `git subrepo push` |
| Needs installing | no | no | no | yes |

`git subrepo` is a third party command, not part of Git, and it is not installed in this sandbox. It sits between a subtree and a vendored copy: the files are in the tree as a vendored copy, and a `.gitrepo` file in the imported directory records the remote, the branch and the upstream commit, so `pull` and `push` know what to do without being told the prefix every time. If you meet it in a project, the `.gitrepo` file is the thing to read.

The decision, in one line each:

- **Submodule** when the dependency must stay a separate project with its own releases, and everyone cloning can reach its server.
- **Subtree** when you want one clone to be enough but still want to exchange commits with upstream.
- **Vendored copy** when the dependency is small, rarely updated, and possibly patched — and you want no tooling at all.
- **External tool** when you are doing vendoring often enough that maintaining the manifest by hand has become the job.

[[monorepo-operations]] is the fifth answer: stop having a dependency and put both projects in one repository.

## Practice

```task
id: vendor-copy-it-in
title: Copy a dependency in
goal: |
  In the lab, work in `book`. Vendor `yardlib.git` into `vendor/yardlib` — the files at `main`, with no `.git` directory anywhere in them — and commit it with the message `vendor: import yardlib`.
hints:
  - '`mkdir -p vendor/yardlib` first.'
  - '`git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib` extracts the files at that commit.'
  - 'A clone would bring a `.git` directory; an archive brings only the files.'
setup: |
  VEND_DIR=/home/learner/lab/submodules-and-vendoring/copying
  @include shared/vendor-start.sh
checks:
  - name: The files are in the project's tree
    run: "cd /home/learner/lab/submodules-and-vendoring/copying/book && git ls-tree -r HEAD --name-only"
    expect: |
      README.md
      vendor/yardlib/yardlib.md
  - name: With the dependency's content
    run: "cat /home/learner/lab/submodules-and-vendoring/copying/book/vendor/yardlib/yardlib.md"
    expect: |
      Opening times for the yard.
      The gate is locked at nine.
  - name: The import is one commit
    run: "cd /home/learner/lab/submodules-and-vendoring/copying/book && git log --oneline | wc -l && git log -1 --format=%s"
    expect: |
      3
      vendor: import yardlib
  - name: And no repository came with it
    run: "cd /home/learner/lab/submodules-and-vendoring/copying/book && ls -a vendor/yardlib"
    expect: |
      .
      ..
      yardlib.md
solution: |
  cd ~/lab/submodules-and-vendoring/copying/book
  mkdir -p vendor/yardlib
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  git add vendor
  git commit -q -m "vendor: import yardlib"
  git ls-tree -r HEAD
```

```task
id: vendor-record-where-it-came-from
title: Record where it came from
goal: |
  In the lab, vendor `yardlib.git` into `book` at `vendor/yardlib` as before, and beside the files write a manifest `vendor/yardlib/VENDOR.md` with exactly three lines: `upstream: ../yardlib.git`, `branch: main`, and `commit: ` followed by the full commit id that was imported.

  Commit the files and the manifest together with the message `vendor: import yardlib`.
hints:
  - '`git -C ../yardlib.git rev-parse main` prints the commit id to record.'
  - 'A `printf` with three arguments writes the three lines in one command.'
  - 'Commit the manifest in the same commit as the files, so the record can never lag behind them.'
setup: |
  VEND_DIR=/home/learner/lab/submodules-and-vendoring/recording
  @include shared/vendor-start.sh
checks:
  - name: The manifest names the upstream and the branch
    run: "cat /home/learner/lab/submodules-and-vendoring/recording/book/vendor/yardlib/VENDOR.md | head -2"
    expect: |
      upstream: ../yardlib.git
      branch: main
  - name: And the commit it actually imported
    run: "cd /home/learner/lab/submodules-and-vendoring/recording && test \"$(sed -n 's/^commit: //p' book/vendor/yardlib/VENDOR.md)\" = \"$(git -C yardlib.git rev-parse main)\" && echo matched"
    expect: "matched"
  - name: Files and manifest went in together
    run: "cd /home/learner/lab/submodules-and-vendoring/recording/book && git show --stat --format=%s HEAD | head -1 && git show --name-only --format= HEAD"
    expect: |
      vendor: import yardlib
      vendor/yardlib/VENDOR.md
      vendor/yardlib/yardlib.md
  - name: And nothing is left uncommitted
    run: "cd /home/learner/lab/submodules-and-vendoring/recording/book && git status --short | wc -l && git log --oneline | wc -l"
    expect: |
      0
      3
solution: |
  cd ~/lab/submodules-and-vendoring/recording/book
  mkdir -p vendor/yardlib
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  printf "%s\n" "upstream: ../yardlib.git" "branch: main" "commit: $(git -C ../yardlib.git rev-parse main)" > vendor/yardlib/VENDOR.md
  git add vendor
  git commit -q -m "vendor: import yardlib"
  cat vendor/yardlib/VENDOR.md
```

```task
id: vendor-take-an-update
title: Take an update, and see what it costs
goal: |
  In the lab, vendor `yardlib.git` into `book` at `vendor/yardlib` with its manifest, and commit it with the message `vendor: import yardlib`.

  Then move the dependency on: clone `yardlib.git` into `work`, give it the identity Night Baker and night@yard.example, add the line `The side gate opens at six.` to `yardlib.md`, commit it with the message `yardlib: the side gate` and push.

  Back in `book`, re-import, write what the re-import changed into `../update.txt` before committing, and commit the files and the updated manifest with the message `vendor: re-import yardlib`.
hints:
  - 'Re-importing is the same archive command again; it overwrites the files in place.'
  - '`git diff -- vendor/yardlib > ../update.txt` records the change before you commit it.'
  - 'Rewrite `VENDOR.md` with the new commit id in the same commit as the files.'
setup: |
  VEND_DIR=/home/learner/lab/submodules-and-vendoring/reimporting
  @include shared/vendor-start.sh
checks:
  - name: The update brought the new line in
    run: "grep -c '^+The side gate opens at six.$' /home/learner/lab/submodules-and-vendoring/reimporting/update.txt"
    expect: "1"
  - name: The vendored file now holds all three lines
    run: "cat /home/learner/lab/submodules-and-vendoring/reimporting/book/vendor/yardlib/yardlib.md"
    expect: |
      Opening times for the yard.
      The gate is locked at nine.
      The side gate opens at six.
  - name: The manifest moved with it
    run: "cd /home/learner/lab/submodules-and-vendoring/reimporting && test \"$(sed -n 's/^commit: //p' book/vendor/yardlib/VENDOR.md)\" = \"$(git -C yardlib.git rev-parse main)\" && echo matched"
    expect: "matched"
  - name: And the project has both vendoring commits
    run: "cd /home/learner/lab/submodules-and-vendoring/reimporting/book && git log --oneline | wc -l && git log -1 --format=%s"
    expect: |
      4
      vendor: re-import yardlib
solution: |
  cd ~/lab/submodules-and-vendoring/reimporting/book
  mkdir -p vendor/yardlib
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  printf "%s\n" "upstream: ../yardlib.git" "branch: main" "commit: $(git -C ../yardlib.git rev-parse main)" > vendor/yardlib/VENDOR.md
  git add vendor
  git commit -q -m "vendor: import yardlib"
  cd ..
  git clone -q yardlib.git work
  cd work
  git config set --local user.name "Night Baker"
  git config set --local user.email night@yard.example
  echo "The side gate opens at six." >> yardlib.md
  git commit -q -a -m "yardlib: the side gate"
  git push -q origin main
  cd ../book
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  git diff -- vendor/yardlib > ../update.txt
  printf "%s\n" "upstream: ../yardlib.git" "branch: main" "commit: $(git -C ../yardlib.git rev-parse main)" > vendor/yardlib/VENDOR.md
  git commit -q -a -m "vendor: re-import yardlib"
  cat ../update.txt
```

```task
id: vendor-keep-a-local-patch
title: Keep a local change through an update
goal: |
  In the lab, vendor `yardlib.git` into `book` at `vendor/yardlib` and commit it with the message `vendor: import yardlib`. Add the line `The bins go out on Friday.` to the vendored `yardlib.md`, commit it with the message `vendor: local bin day note`, and save that change as `patches/0001-bin-day.patch`, committed with the message `vendor: keep the local change as a patch`.

  Then let the dependency move on exactly as before — Night Baker adds `The side gate opens at six.` and pushes — re-import it, commit with the message `vendor: re-import yardlib`, and get the local line back so that the file ends with both new lines, the side gate first.

  Commit the restored line with the message `vendor: reapply the bin day note`.
hints:
  - '`git diff HEAD~1 -- vendor/yardlib > patches/0001-bin-day.patch` saves the local change.'
  - 'Commit the re-import before re-applying; `git apply --3way` needs the working tree to match the index.'
  - 'The three-way apply conflicts. Resolve it by writing the four lines you want, then `git add` and commit.'
setup: |
  VEND_DIR=/home/learner/lab/submodules-and-vendoring/patching
  @include shared/vendor-start.sh
checks:
  - name: Both lines survived the update
    run: "cat /home/learner/lab/submodules-and-vendoring/patching/book/vendor/yardlib/yardlib.md"
    expect: |
      Opening times for the yard.
      The gate is locked at nine.
      The side gate opens at six.
      The bins go out on Friday.
  - name: The patch is kept in the project
    run: "grep -c '^+The bins go out on Friday.$' /home/learner/lab/submodules-and-vendoring/patching/book/patches/0001-bin-day.patch"
    expect: "1"
  - name: The re-import and the re-apply are separate commits, with no markers left
    run: "cd /home/learner/lab/submodules-and-vendoring/patching/book && git log --format=%s -3 && git grep -c '<<<<<<<' HEAD -- vendor | wc -l"
    expect: |
      vendor: reapply the bin day note
      vendor: re-import yardlib
      vendor: keep the local change as a patch
      0
  - name: And the whole story is five commits on top of the project
    run: "cd /home/learner/lab/submodules-and-vendoring/patching/book && git log --oneline | wc -l && git status --short | wc -l"
    expect: |
      7
      0
solution: |
  cd ~/lab/submodules-and-vendoring/patching/book
  mkdir -p vendor/yardlib
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  git add vendor
  git commit -q -m "vendor: import yardlib"
  echo "The bins go out on Friday." >> vendor/yardlib/yardlib.md
  git commit -q -a -m "vendor: local bin day note"
  mkdir patches
  git diff HEAD~1 -- vendor/yardlib > patches/0001-bin-day.patch
  git add patches
  git commit -q -m "vendor: keep the local change as a patch"
  cd ..
  git clone -q yardlib.git work
  cd work
  git config set --local user.name "Night Baker"
  git config set --local user.email night@yard.example
  echo "The side gate opens at six." >> yardlib.md
  git commit -q -a -m "yardlib: the side gate"
  git push -q origin main
  cd ../book
  git -C ../yardlib.git archive --format=tar main | tar -x -C vendor/yardlib
  git commit -q -a -m "vendor: re-import yardlib"
  git apply --3way patches/0001-bin-day.patch
  printf '%s\n' 'Opening times for the yard.' 'The gate is locked at nine.' 'The side gate opens at six.' 'The bins go out on Friday.' > vendor/yardlib/yardlib.md
  git add vendor/yardlib/yardlib.md
  git commit -q -m "vendor: reapply the bin day note"
  cat vendor/yardlib/yardlib.md
```

## Check yourself

```quiz
id: vendor-archive-not-clone
question: "Why import a vendored dependency with `git archive` rather than `git clone`?"
options:
  - id: a
    text: "It is faster."
  - id: b
    text: "A clone brings a `.git` directory into the project, which Git will not track and tools will trip over; an archive brings only the files at one commit."
    correct: true
  - id: c
    text: "`git clone` cannot read a bare repository."
  - id: d
    text: "An archive keeps the dependency's history, which a clone discards."
explanation: "A nested `.git` directory is the worst of both worlds: not a submodule, not tracked, and no record of what it was. `git archive <commit>` produces exactly the files, which is what vendoring means."
```

```quiz
id: vendor-the-failure
question: "A vendored directory holds a local fix. The dependency is re-imported over it. What does Git report?"
options:
  - id: a
    text: "A merge conflict in the changed file."
  - id: b
    text: "One modified file, with no indication that a local change was removed — the diff shows the removal and the addition together."
    correct: true
  - id: c
    text: "Nothing; the local change is preserved."
  - id: d
    text: "It refuses the overwrite until the local change is stashed."
explanation: "A re-import is a copy. Git sees a file whose content changed, exactly as if you had edited it, and the fact that the edit removed your fix is visible only if you read the diff. This is the one failure mode vendoring has, and it is why local changes are kept as patches."
```

```quiz
id: vendor-3way
question: "A saved patch no longer applies after a re-import. What does `git apply --3way` do?"
options:
  - id: a
    text: "Applies it with fuzz, ignoring context mismatches."
  - id: b
    text: "Falls back to a three-way merge using the blob the patch names as the base, producing a normal conflict if both sides changed the same place."
    correct: true
  - id: c
    text: "Applies the patch to the index only."
  - id: d
    text: "Rejects the patch and writes a `.rej` file."
explanation: "The patch header names the blob it was written against. If that blob is in the repository, `--3way` can merge instead of matching context, which turns an outright failure into a conflict you can resolve. It needs the working tree to match the index, so commit the re-import first."
```

```quiz
id: vendor-choose
question: "A small library is vendored, patched locally, and updated about once a year. Which layout fits?"
options:
  - id: a
    text: "A submodule, so the patch can be a commit in the dependency."
  - id: b
    text: "A vendored copy with a manifest and the patches kept in the project."
    correct: true
  - id: c
    text: "A subtree with full history."
  - id: d
    text: "An external tool, to automate the manifest."
explanation: "At one update a year the re-import loop costs almost nothing, and nobody cloning the project needs to know anything. The manifest and the patch directory are what make it maintainable; without them the directory becomes untouchable."
```
