---
id: exporting-index-and-blobs
title: "Exporting index entries and blobs"
summary: "`git checkout-index` writes index content into files, and that is all it does: no branch moves, no HEAD changes, no merge. With `--prefix` it writes them somewhere else entirely, which — pointed at an alternate index — exports any commit's tree into a plain directory while the working tree carries on untouched. `git unpack-file` does the same job for one blob, and a conflicted path shows what both commands do with three stages."
minutes: 90
objectives:
  - "Restore a deleted file from the index with `git checkout-index`, and overwrite an existing one with `-f`"
  - "Check out the whole index with `--all`, and read paths from standard input with `-z --stdin`"
  - "Recognise what `-n` and `-q` change, and what happens to a path that is not in the index"
  - "Write index content somewhere else with `--prefix`, as a directory and as a plain string"
  - "Export any commit's tree with `GIT_INDEX_FILE` and `--prefix` without switching branches"
  - "Refresh the index's stat information with `-u`"
  - "Write content to temporary files with `--temp`, and all three sides with `--stage=all`"
  - "Pick one side of a conflict out of the index with `--stage=<n>`"
  - "Extract a single blob to a file with `git unpack-file`, and read its refusal"
sources:
  - title: "git-checkout-index(1)"
    url: https://git-scm.com/docs/git-checkout-index
  - title: "git-unpack-file(1)"
    url: https://git-scm.com/docs/git-unpack-file
  - title: "Git Internals — Plumbing and Porcelain"
    url: https://git-scm.com/book/en/v2/Git-Internals-Plumbing-and-Porcelain
resources:
  - title: "git-checkout(1)"
    url: https://git-scm.com/docs/git-checkout
    kind: reference
    note: "The porcelain that calls this one, with everything else attached."
  - title: "git-archive(1)"
    url: https://git-scm.com/docs/git-archive
    kind: reference
    note: "The other way to get a tree out of a repository, as one file."
---

## One job

`git checkout-index` copies content out of the index and into files. It does not read HEAD, does not move a branch, does not merge, and does not care which commit you are on. The index is its only input.

```console runnable
$ git log --oneline
63c5913 book: the opening page

$ git ls-files --stage
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	yard/bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	yard/bakery/cakes.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	yard/mill/wheels.md
```

Two commits and four entries, all at stage zero. Delete one of the files and ask for it back:

```console runnable
$ rm hours.md

$ ls
yard

$ git checkout-index hours.md

$ cat hours.md
The yard opens at five.
```

No arguments beyond the path, no `--`, no branch name. The entry in the index names a blob, the blob gets written to the path, done.

```console runnable
$ printf "scribbled over\n" > hours.md

$ git checkout-index hours.md
hours.md already exists, no checkout

$ cat hours.md
scribbled over

$ git checkout-index -f hours.md

$ cat hours.md
The yard opens at five.
```

The second attempt refused: `hours.md already exists, no checkout`, with exit status 1 and the file left exactly as it was. `checkout-index` will not overwrite your work by accident — you have to say `-f`. This is the opposite of `git checkout --`, which overwrites without asking, and it is why plumbing is the safer thing to put in a script.

```console runnable
$ rm -rf hours.md yard

$ ls

$ git checkout-index --all

$ find . -path ./.git -prune -o -type f -print | sort
./hours.md
./yard/bakery/bread.md
./yard/bakery/cakes.md
./yard/mill/wheels.md
```

`--all` (or `-a`) means every entry in the index, directories created as needed. Again: no commit was consulted. If the index has been staged into since the last commit, `--all` writes the staged content, not the committed content.

```console runnable
$ rm hours.md

$ git checkout-index -n hours.md

$ ls
yard

$ git checkout-index nosuch.md
git checkout-index: nosuch.md is not in the cache

$ git checkout-index -q nosuch.md

$ git checkout-index hours.md

$ ls
hours.md
yard
```

Three more switches worth knowing:

- `-n` is "don't create new files" — it only refreshes files that already exist, so with `hours.md` gone it did nothing.
- a path that is not in the index gets `git checkout-index: nosuch.md is not in the cache` and exit status 1.
- `-q` silences that message. The exit status is still 1, so a script can keep checking it without the noise.

`--ignore-skip-worktree-bits` is a fourth: by default entries marked skip-worktree are passed over, which is what makes a sparse checkout sparse — [[sparse-and-partial]] has that story.

## Writing it somewhere else

```console runnable
$ git checkout-index --all --prefix=../export/

$ find ../export -type f | sort
../export/hours.md
../export/yard/bakery/bread.md
../export/yard/bakery/cakes.md
../export/yard/mill/wheels.md

$ cat ../export/yard/bakery/bread.md
Bread at six.
```

`--prefix` is the whole reason this command is interesting. The index was written into a directory that did not exist a moment ago, with the same layout and the same bytes, and the repository was not involved beyond being read. No `.git` goes along: this is content, not a repository.

```console runnable
$ git checkout-index --all --prefix=copy-

$ ls
copy-hours.md
copy-yard
hours.md
yard

$ rm -rf copy-hours.md copy-yard
```

And `--prefix` is a string, not a directory. Git prepends it to each path and makes whatever directories that implies, so `--prefix=copy-` gives you `copy-hours.md` and `copy-yard/`. A trailing slash is what makes it a directory; leave it off and you have renamed everything.

```console runnable
$ printf "yard/bakery/bread.md\0yard/mill/wheels.md\0" | git checkout-index -z --stdin --prefix=../picked/

$ find ../picked -type f | sort
../picked/yard/bakery/bread.md
../picked/yard/mill/wheels.md
```

`--stdin` takes the list of paths to write, and `-z` says they are NUL-separated — the pairing you want whenever paths come from another command rather than from a person, because a file name can contain a newline. [[monorepo-operations]] leans on exactly this when only part of a tree is wanted.

## Exporting a commit without switching to it

The index `checkout-index` reads is the one `GIT_INDEX_FILE` names. Point it at an index you filled from an old tree, and you can write that tree out as plain files while your working tree carries on.

```console runnable
$ printf "The yard opens at four.\n" > hours.md

$ GIT_AUTHOR_DATE="2026-09-02T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-02T07:00:00+00:00" git commit -q -am "book: an earlier opening"

$ git log --oneline
10fd744 book: an earlier opening
63c5913 book: the opening page
```

```console runnable
$ GIT_INDEX_FILE=../alt git read-tree HEAD~1

$ GIT_INDEX_FILE=../alt git ls-files --stage
100644 a73183460a2c58182234890e77c181ef946c474f 0	hours.md
100644 6fcb3fa9811daf40a18595ff4b46c871736abc7f 0	yard/bakery/bread.md
100644 5b1b07f13e2bb7415e817f71692cb426264fee55 0	yard/bakery/cakes.md
100644 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c 0	yard/mill/wheels.md

$ GIT_INDEX_FILE=../alt git checkout-index --all --prefix=../snap/

$ cat ../snap/hours.md
The yard opens at five.

$ cat hours.md
The yard opens at four.

$ git status --short

$ git branch --show-current
main
```

The first commit's content is now in `../snap/`, the working tree still holds the newer `hours.md`, `git status` has nothing to report, and the branch never moved. Two commands, no stash, no second worktree, no detached HEAD. This is the plumbing answer to "I just want to look at the old files": `git archive` is the packaged answer and lives in [[attributes-and-portability]], and a second worktree is the heavyweight one.

The alternate index is the one built two lessons ago: `git read-tree` filled it from a commit, and `GIT_INDEX_FILE` kept it out of the way of the real one.

## Refreshing the stat data

```console runnable
$ git ls-files --debug hours.md
hours.md
  ctime: 1792517850:258748009
  mtime: 1792517850:258748009
  dev: 91	ino: 359202
  uid: 1000	gid: 1000
  size: 24	flags: 0

$ rm hours.md

$ git checkout-index hours.md

$ git ls-files --debug hours.md
hours.md
  ctime: 1792517850:258748009
  mtime: 1792517850:258748009
  dev: 91	ino: 359202
  uid: 1000	gid: 1000
  size: 24	flags: 0

$ git checkout-index -f -u hours.md

$ git ls-files --debug hours.md
hours.md
  ctime: 1792517852:272748010
  mtime: 1792517852:272748010
  dev: 91	ino: 359202
  uid: 1000	gid: 1000
  size: 24	flags: 0
```

Three readings of the same entry. After the plain `checkout-index` the index still holds the *old* mtime, because `checkout-index` wrote a file and said nothing to the index about it; the entry is now stat-dirty, and the next `git status` has to open `hours.md` and hash it to find out that nothing really changed. With `-u`, Git records the new stat data as it writes, and `git status` can trust the shortcut again. On a tree of four files that is invisible. On a tree of four hundred thousand it is the difference [[monorepo-operations]] is about.

## Temporary files

```console runnable
$ git checkout-index --temp hours.md
.merge_file_abhPTj	hours.md

$ cat "$(git checkout-index --temp hours.md | cut -f1)"
The yard opens at four.

$ git checkout-index --temp --all
.merge_file_xJMFlz	hours.md
.merge_file_hFm6pM	yard/bakery/bread.md
.merge_file_dV9TeX	yard/bakery/cakes.md
.merge_file_GiMtt7	yard/mill/wheels.md

$ rm -f .merge_file_*
```

`--temp` writes the content to a temporary file instead of to the entry's path, and prints the temporary name and the path, separated by a tab. The names are random, so read them from the output rather than guessing — `cut -f1` is the usual way. This exists for merge drivers: a program that merges two versions of a file wants three files on disk, not three paths it has to create itself.

## Three stages at once

```console runnable
$ git switch -c winter
Switched to a new branch 'winter'

$ printf "The yard opens at six in winter.\n" > hours.md

$ GIT_AUTHOR_DATE="2026-09-03T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:00:00+00:00" git commit -q -am "book: winter hours"

$ git switch -q main

$ printf "The yard opens at four in summer.\n" > hours.md

$ GIT_AUTHOR_DATE="2026-09-04T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-04T07:00:00+00:00" git commit -q -am "book: summer hours"

$ git merge winter
Auto-merging hours.md
CONFLICT (content): Merge conflict in hours.md
Automatic merge failed; fix conflicts and then commit the result.

$ git ls-files --stage hours.md
100644 301c323d49bd2c4d8ed85e81beb543f5702e20ce 1	hours.md
100644 13934e9bdbe9daf1d396330f8b3d094e0d5d8958 2	hours.md
100644 2ca09041968a01c6381eebc4a03dbbc1523948c2 3	hours.md
```

A conflict, which [[merge-engine]] explains and which here is just a source of three stages: the base at stage 1, ours at stage 2, theirs at stage 3.

```console runnable
$ git checkout-index hours.md
git checkout-index: hours.md is unmerged

$ git checkout-index --stage=1 -f hours.md

$ cat hours.md
The yard opens at four.

$ git checkout-index --stage=2 -f hours.md

$ cat hours.md
The yard opens at four in summer.

$ git checkout-index --stage=3 -f hours.md

$ cat hours.md
The yard opens at six in winter.
```

A plain `checkout-index` on a conflicted path refuses — `git checkout-index: hours.md is unmerged`, exit status 1 — because it does not know which of the three you meant. `--stage=<n>` says which, and the working tree file becomes exactly that side, with no conflict markers anywhere. This is the honest version of "take theirs": it writes one side of the index to the file and changes nothing else, so the path is still unmerged afterwards and still has to be staged.

```console runnable
$ git checkout-index --stage=all hours.md
.merge_file_2kR6N9 .merge_file_DPACWT .merge_file_lIqprx	hours.md

$ rm -f .merge_file_*
```

`--stage=all` writes all three sides to temporary files and prints the three names, in stage order, then a tab and the path. Combined with `--temp`, this is how `git merge-index` feeds a merge driver, which is where this module ends.

## One blob, one file

```console runnable
$ git rev-parse :2:hours.md
13934e9bdbe9daf1d396330f8b3d094e0d5d8958

$ git unpack-file 13934e9bdbe9daf1d396330f8b3d094e0d5d8958
.merge_file_xTjAxs

$ cat "$(git unpack-file $(git rev-parse :1:hours.md))"
The yard opens at four.

$ rm -f .merge_file_*
```

`git unpack-file` takes a blob's object name and nothing else, writes the blob's content to a temporary file in the current directory, and prints the name. It is the smallest tool in this lesson: no index, no paths, no options.

```console runnable
$ git rev-parse HEAD^{tree}
b35577aa204759f15db810a3d4a7cf10092033a8

$ git unpack-file $(git rev-parse HEAD^{tree})
fatal: unable to read blob object b35577aa204759f15db810a3d4a7cf10092033a8

$ git unpack-file 1111111111111111111111111111111111111111
fatal: unable to read blob object 1111111111111111111111111111111111111111
```

Hand it anything that is not a blob and it says `fatal: unable to read blob object`, with exit status 128 — the same message whether the object is of the wrong type or missing altogether, which makes the failure less informative than `git cat-file`'s. For most jobs `git cat-file -p <blob> > file` is clearer and lets you pick the file name; `unpack-file` earns its place inside merge scripts, where a throwaway name is exactly what is wanted.

## Practice

```task
id: export-the-index-elsewhere
title: Export the index to a plain directory
goal: |
  Work in `~/lab/index-and-tree-plumbing/exportidx/book`.

  With a single `git checkout-index` command, write everything in the index into `~/lab/index-and-tree-plumbing/exportidx/export/`, keeping the directory layout. Leave the working tree exactly as you found it.
hints:
  - '`--all` takes every entry.'
  - 'The prefix needs its trailing slash, or the paths get glued onto the name.'
  - 'You do not have to create the directory first.'
checks:
  - name: Everything is there
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportidx && find export -type f | sort"
    expect: |
      export/hours.md
      export/yard/bakery/bread.md
      export/yard/bakery/cakes.md
      export/yard/mill/wheels.md
  - name: With the index's content
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportidx && cat export/hours.md export/yard/mill/wheels.md"
    expect: |
      The yard opens at four.
      The mill runs on Tuesday.
  - name: And no repository went with it
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportidx && test -d export && test ! -e export/.git && echo clean"
    expect: "clean"
  - name: The working tree is untouched
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportidx && test -f export/hours.md && cd book && git status --short | wc -l"
    expect: "0"
setup: |
  EXPORT_DIR=/home/learner/lab/index-and-tree-plumbing/exportidx
  @include shared/export-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/exportidx/book
  git checkout-index --all --prefix=../export/
  find ../export -type f | sort
  git status --short
```

```task
id: export-an-older-snapshot
title: Export a commit you are not on
goal: |
  Work in `~/lab/index-and-tree-plumbing/exportold/book`.

  Write the **first** commit's files into `~/lab/index-and-tree-plumbing/exportold/snap/` — all four of them, in their directories — without switching branches, without a second worktree, and without disturbing the real index or the working tree.
hints:
  - 'Fill an index of your own with `GIT_INDEX_FILE=../first git read-tree HEAD~1`.'
  - 'Then run `git checkout-index` with that same `GIT_INDEX_FILE` in front of it.'
  - '`--prefix=../snap/` says where the files go.'
checks:
  - name: The old snapshot is there
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportold && find snap -type f | sort"
    expect: |
      snap/hours.md
      snap/yard/bakery/bread.md
      snap/yard/bakery/cakes.md
      snap/yard/mill/wheels.md
  - name: Holding the older text
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportold && cat snap/hours.md"
    expect: "The yard opens at five."
  - name: Still on main, still clean
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportold && test -f snap/hours.md && cd book && git branch --show-current && git status --short | wc -l"
    expect: |
      main
      0
  - name: And the real index still has the new version
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportold && test -f snap/hours.md && cd book && git rev-parse :hours.md"
    expect: "301c323d49bd2c4d8ed85e81beb543f5702e20ce"
setup: |
  EXPORT_DIR=/home/learner/lab/index-and-tree-plumbing/exportold
  @include shared/export-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/exportold/book
  GIT_INDEX_FILE=../first git read-tree HEAD~1
  GIT_INDEX_FILE=../first git ls-files --stage
  GIT_INDEX_FILE=../first git checkout-index --all --prefix=../snap/
  cat ../snap/hours.md
  git status --short
```

```task
id: export-the-three-stages
title: Take the three sides out of a conflict
goal: |
  Work in `~/lab/index-and-tree-plumbing/exportstages/book`, where a merge is in progress and `hours.md` is unmerged.

  Using `git checkout-index --stage`, write the three sides of `hours.md` into `../base.txt`, `../ours.txt` and `../theirs.txt` — base first, ours second, theirs third — and finish with **our** side in the working tree's `hours.md`.

  Do not resolve the conflict: the path must still be unmerged when you are done.
hints:
  - 'Stage 1 is the common ancestor, stage 2 is ours, stage 3 is theirs.'
  - '`--stage=<n>` writes that side over the path, so `-f` is needed each time, and then you copy the file.'
  - 'Do the one you want to keep last.'
checks:
  - name: The base side
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportstages && cat base.txt"
    expect: "The yard opens at four."
  - name: Our side
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportstages && cat ours.txt"
    expect: "The yard opens at four in summer."
  - name: Their side
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportstages && cat theirs.txt"
    expect: "The yard opens at six in winter."
  - name: Ours in the working tree, still unmerged
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportstages && test -s theirs.txt && cd book && cat hours.md && git ls-files -u hours.md | wc -l"
    expect: |
      The yard opens at four in summer.
      3
setup: |
  EXPORT_DIR=/home/learner/lab/index-and-tree-plumbing/exportstages
  EXPORT_STAGE=conflict
  @include shared/export-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/exportstages/book
  git checkout-index --stage=1 -f hours.md
  cp hours.md ../base.txt
  git checkout-index --stage=3 -f hours.md
  cp hours.md ../theirs.txt
  git checkout-index --stage=2 -f hours.md
  cp hours.md ../ours.txt
  git ls-files -u hours.md
```

```task
id: export-blobs-one-at-a-time
title: Pull blobs out with unpack-file
goal: |
  Work in `~/lab/index-and-tree-plumbing/exportblobs/book`, where the same merge is in progress.

  Using `git unpack-file` and nothing else to get the content out:

  1. put the **base** side of `hours.md` in `../old.txt`;
  2. put **their** side in `../winter.txt`;
  3. hand `git unpack-file` the object name of `HEAD`'s tree and put the **last line** of what it says in `../error.txt`.

  Then delete the temporary files `git unpack-file` left behind, so the repository reports nothing untracked.
hints:
  - '`git rev-parse :1:hours.md` names the base side.'
  - '`git unpack-file` prints the name of the file it wrote; `cp "$(git unpack-file <oid>)" ../old.txt` catches it.'
  - 'The temporary files are called `.merge_file_` and six random characters.'
checks:
  - name: The base side
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportblobs && cat old.txt"
    expect: "The yard opens at four."
  - name: Their side
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportblobs && cat winter.txt"
    expect: "The yard opens at six in winter."
  - name: What it says about a tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportblobs && cat error.txt"
    expect: "fatal: unable to read blob object b35577aa204759f15db810a3d4a7cf10092033a8"
  - name: And nothing was left lying about
    run: "cd /home/learner/lab/index-and-tree-plumbing/exportblobs && test -s error.txt && cd book && ls -A | grep -c '^.merge_file_'"
    expect: "0"
setup: |
  EXPORT_DIR=/home/learner/lab/index-and-tree-plumbing/exportblobs
  EXPORT_STAGE=conflict
  @include shared/export-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/exportblobs/book
  cp "$(git unpack-file $(git rev-parse :1:hours.md))" ../old.txt
  cp "$(git unpack-file $(git rev-parse :3:hours.md))" ../winter.txt
  git unpack-file $(git rev-parse HEAD^{tree}) 2>&1 | tail -1 > ../error.txt
  rm -f .merge_file_*
  cat ../old.txt ../winter.txt ../error.txt
```

## Check yourself

```quiz
id: export-what-it-reads
question: "You are on `main`, the index has a staged change to `hours.md`, and you run `git checkout-index -f hours.md`. What lands in the file?"
options:
  - id: a
    text: "The staged content, because `checkout-index` reads the index and nothing else"
    correct: true
  - id: b
    text: "The content from the last commit on `main`"
  - id: c
    text: "Whatever was already in the file — the command refuses when the index differs from HEAD"
  - id: d
    text: "A merge of the staged content and the file's current content"
explanation: |
  HEAD never enters into it. `checkout-index` copies the blob the index entry names into the path the entry names, which is why staging a change and then running it writes the staged version back over your edits. If you wanted the committed version you would have to fill an index from that commit first.
```

```quiz
id: export-the-prefix
question: "What is the difference between `--prefix=../out/` and `--prefix=../out`?"
options:
  - id: a
    text: "The first puts the files inside a directory `out`; the second glues `out` onto each top-level name, giving `outhours.md`"
    correct: true
  - id: b
    text: "None — Git adds the slash when the prefix names a directory"
  - id: c
    text: "The second fails, because a prefix must end in a slash"
  - id: d
    text: "The second writes everything into one file called `out`"
explanation: |
  The prefix is prepended to each path as a string, and the slash is just another character in it. That is also what makes `--prefix=copy-` work as a renaming trick, and what makes a forgotten slash scatter files beside the directory you meant to fill.
```

```quiz
id: export-stat-refresh
question: "Why does `git checkout-index -u` exist?"
options:
  - id: a
    text: "Writing the file leaves the index's stat data stale, so the entry looks possibly-modified until something re-hashes it; `-u` records the new stat data as it writes"
    correct: true
  - id: b
    text: "It updates the index to match the working tree, like `git add`"
  - id: c
    text: "It updates the branch to point at the checked-out content"
  - id: d
    text: "It un-stages the paths it writes"
explanation: |
  The index caches size, mtime and inode so `git status` can skip files whose stat data still matches. A file written behind the index's back breaks that cache for that entry, and Git falls back to reading and hashing it. `-u` keeps the cache intact, which matters once "a few entries" becomes "a few hundred thousand".
```

```quiz
id: export-unmerged
question: "`git checkout-index hours.md` says `hours.md is unmerged` and exits 1. What does `--stage=2` change?"
options:
  - id: a
    text: "It picks our side out of the index and writes it to the file; the path stays unmerged until you stage it"
    correct: true
  - id: b
    text: "It resolves the conflict in favour of our side and marks the path merged"
  - id: c
    text: "It writes the file with conflict markers around both sides"
  - id: d
    text: "It stages our side and commits the merge"
explanation: |
  `--stage=<n>` is a read: it says which of the three entries to copy out. Nothing is collapsed, nothing is staged, and `git ls-files -u` still shows three lines afterwards. Resolving means writing a stage-zero entry, which is `git add`'s job.
```
