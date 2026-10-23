---
id: trees-from-index-and-input
title: "Trees from an index or stream"
summary: "A tree object is a sorted list of mode, name and object name — nothing else, as the raw bytes show. This lesson reads trees with every useful form of `git ls-tree`, writes them from an index with `git write-tree --prefix`, and writes them straight from a stream with `git mktree`, which is `ls-tree` run backwards. Along the way: the sorting rule that puts `yard.md` before `yard`, and the two commands' matching refusals when an object named in a tree does not exist."
minutes: 90
objectives:
  - "Read a tree one level at a time, recursively, and with its subtrees included"
  - "Select trees only, sizes, a custom format and NUL-terminated output from `git ls-tree`"
  - "Read the raw bytes of a tree object and account for every one of them"
  - "Name trees with `HEAD^{tree}` and `HEAD:<dir>`"
  - "Write a subtree from the index with `git write-tree --prefix=<dir>`"
  - "Write a tree from a stream with `git mktree`, including `-z`"
  - "Round-trip `git ls-tree` output through `git mktree` and get the same object"
  - "Explain why `yard.md` sorts before the directory `yard`"
  - "Recognise what `git mktree` refuses, and what `--missing` allows"
sources:
  - title: "git-ls-tree(1)"
    url: https://git-scm.com/docs/git-ls-tree
  - title: "git-mktree(1)"
    url: https://git-scm.com/docs/git-mktree
  - title: "Git Internals — Git Objects"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-Objects
resources:
  - title: "git-write-tree(1)"
    url: https://git-scm.com/docs/git-write-tree
    kind: reference
    note: "`--prefix` and what it means for the index."
  - title: "gitformat-tree"
    url: https://git-scm.com/docs/gitformat-tree
    kind: spec
    note: "The byte layout this lesson dumps with `od`."
---

## What a tree is

A tree object is a directory listing. For each entry it stores three things — a mode, a name, and the object name of what the entry points at — and it stores them sorted. There is no timestamp, no owner, no size, no path and no history in a tree. Every one of those comes from somewhere else.

```console runnable
$ find . -path ./.git -prune -o -type f -print | sort
./hours.md
./yard/bakery/bread.md
./yard/bakery/cakes.md
./yard/mill/wheels.md

$ git ls-tree HEAD
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard
```

One level of the repository's top tree: a blob and a subtree. The directory `yard` is a single entry pointing at another tree object, which is how a nested layout is stored.

## Reading it

```console runnable
$ git ls-tree -r HEAD
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	yard/bakery/bread.md
100644 blob 5b1b07f13e2bb7415e817f71692cb426264fee55	yard/bakery/cakes.md
100644 blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c	yard/mill/wheels.md

$ git ls-tree -r -t HEAD
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard
040000 tree bf49cba658144f2a2985e3faad2df2fec877c555	yard/bakery
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	yard/bakery/bread.md
100644 blob 5b1b07f13e2bb7415e817f71692cb426264fee55	yard/bakery/cakes.md
040000 tree 4ba89f889b0640774075efcd10eb669b15fde65b	yard/mill
100644 blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c	yard/mill/wheels.md

$ git ls-tree -d -r HEAD
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard
040000 tree bf49cba658144f2a2985e3faad2df2fec877c555	yard/bakery
040000 tree 4ba89f889b0640774075efcd10eb669b15fde65b	yard/mill
```

`-r` recurses, printing the files with their full paths and leaving the directories out. `-r -t` puts the directories back in, each one before its contents — this is the form a script walks when it needs the tree objects as well as the blobs. `-d` keeps only the directories, and with `-r` it gives every directory at every depth.

```console runnable
$ git ls-tree -l HEAD
100644 blob a73183460a2c58182234890e77c181ef946c474f      24	hours.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9       -	yard

$ git ls-tree --format="%(objecttype) %(objectname) %(path)" HEAD
blob a73183460a2c58182234890e77c181ef946c474f hours.md
tree 9b2e183de046a8ec8d998221933a30b6aee7baf9 yard

$ git ls-tree -z HEAD | od -c | head -4
0000000   1   0   0   6   4   4       b   l   o   b       a   7   3   1
0000020   8   3   4   6   0   a   2   c   5   8   1   8   2   2   3   4
0000040   8   9   0   e   7   7   c   1   8   1   e   f   9   4   6   c
0000060   4   7   4   f  \t   h   o   u   r   s   .   m   d  \0   0   4
```

`-l` adds the size of each blob, with `-` where the entry is a tree, because a tree's size is not a useful number for the question `-l` is usually asked. `--format` takes the same placeholders as `git for-each-ref`, so a script can ask for exactly the fields it wants in the order it wants them. And `-z` terminates each record with a NUL instead of a newline: the `od` dump shows the TAB before the name and the NUL after it, which is the only safe way to read a listing when a file name might contain a newline.

## The bytes themselves

```console runnable
$ git cat-file -s HEAD^{tree}
67

$ git cat-file tree HEAD^{tree} | od -c
0000000   1   0   0   6   4   4       h   o   u   r   s   .   m   d  \0
0000020 247   1 203   F  \n   ,   X 030   "   4 211 016   w 301 201 357
0000040 224   l   G   O   4   0   0   0   0       y   a   r   d  \0 233
0000060   . 030   = 340   F 250 354 215 231 202   ! 223   :   0 266 256
0000100 347 272 371
0000103

$ git cat-file -p HEAD^{tree}
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard
```

Sixty-seven bytes, and we can account for all of them. Each entry is the mode in ASCII, a space, the name, a NUL, and then **twenty raw bytes** of object name — not the forty hex characters you read on screen. `100644 hours.md\0` is sixteen bytes plus twenty, `40000 yard\0` is eleven plus twenty, and sixteen plus twenty plus eleven plus twenty is sixty-seven.

Two details in that dump are worth keeping. The mode of a directory is stored as `40000`, with no leading zero — the `040000` that `git ls-tree` prints is padding for the sake of a tidy column. And a name is just a name: there is no `yard/` and no path, which is why the same tree object can appear under any number of different paths in any number of repositories.

`git cat-file -p` prints the same listing as `git ls-tree`, in a readable form, which is the one you want for reading and the raw one you want for believing.

## Naming and writing trees

```console runnable
$ git rev-parse HEAD^{tree}
fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83

$ git write-tree
fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83

$ git write-tree --prefix=yard
9b2e183de046a8ec8d998221933a30b6aee7baf9

$ git rev-parse HEAD:yard
9b2e183de046a8ec8d998221933a30b6aee7baf9

$ git write-tree --prefix=yard/bakery
bf49cba658144f2a2985e3faad2df2fec877c555
```

`HEAD^{tree}` is the tree of a commit; `HEAD:yard` is a path inside it. `git write-tree` writes a tree from the index and prints its name — identical to `HEAD^{tree}` here, because the index matches the commit.

`--prefix=<dir>` writes only that part of the index, so `git write-tree --prefix=yard` gives the same object `HEAD:yard` already names. That is the command a repository-splitting tool reaches for, and the reason it costs nothing: if the subtree is unchanged, the tree object already exists and `write-tree` just recomputes its name.

## The inverse of ls-tree

```console runnable
$ git ls-tree HEAD:yard/bakery
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	bread.md
100644 blob 5b1b07f13e2bb7415e817f71692cb426264fee55	cakes.md

$ git ls-tree HEAD:yard/bakery | git mktree
bf49cba658144f2a2985e3faad2df2fec877c555

$ git cat-file -t bf49cba658144f2a2985e3faad2df2fec877c555
tree

$ git cat-file -s bf49cba658144f2a2985e3faad2df2fec877c555
72
```

`git mktree` reads `ls-tree` output on standard input and writes one tree object from it. Feeding it the listing of `yard/bakery` reproduced `bf49cba6…` exactly — the object it already was, because a tree is a function of its entries.

```console runnable
$ git ls-tree -z HEAD | git mktree -z
fb7fa85c1eb4d3f3237e74dc3cf2cc7589affd83
```

With `-z` on both sides, the top-level listing round-trips to `fb7fa85c…`, the very tree the commit points at. That is the strongest statement of the lesson: `git ls-tree` prints everything in a tree and nothing else, so running it backwards lands on the same object.

Note which entries it round-tripped: the top-level listing contains a `tree` line for `yard`, and `mktree` wrote that entry as given. It does not recurse and it does not build subtrees for you — a `tree` entry must name a tree object that already exists, which is why building a deep layout means working from the leaves up.

```console runnable
$ printf "100644 blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c\twheels.md\n100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f\tbread.md\n" | git mktree
a732c1471455a1fbe51b4cd2c5986110313c1103

$ git ls-tree a732c1471455a1fbe51b4cd2c5986110313c1103
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	bread.md
100644 blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c	wheels.md
```

Order of input does not matter: `mktree` sorts the entries before writing them. That is a kindness, because the sort is not the obvious one.

```console runnable
$ printf "040000 tree bf49cba658144f2a2985e3faad2df2fec877c555\tbakery\n" | git mktree
548996a69a1e1d1ecde2c790610fbb12448df9ab

$ git ls-tree -r 548996a69a1e1d1ecde2c790610fbb12448df9ab
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	bakery/bread.md
100644 blob 5b1b07f13e2bb7415e817f71692cb426264fee55	bakery/cakes.md
```

And here is a tree built by hand holding only another tree, at a name the subtree has never had before. `git ls-tree -r` on it reports `bakery/bread.md` — a path that exists nowhere in the repository's history. Reusing an existing tree object under a new name costs one new object, and it is how subtree merges, vendoring and repository splits move whole directories about without copying anything. [[submodules-and-vendoring]] and [[rewriting-history]] both lean on it.

## The sorting rule

```console runnable
$ printf "The whole yard.\n" | git hash-object -w --stdin
aace6b6a01980d4789e7f9ad6483d583d6035605

$ GIT_INDEX_FILE=../s.index git read-tree HEAD

$ GIT_INDEX_FILE=../s.index git update-index --add --cacheinfo 100644,aace6b6a01980d4789e7f9ad6483d583d6035605,yard.md

$ GIT_INDEX_FILE=../s.index git write-tree
cba8fff129716c893d9d3b5c8d4a03943b01edf9

$ git ls-tree cba8fff129716c893d9d3b5c8d4a03943b01edf9
100644 blob a73183460a2c58182234890e77c181ef946c474f	hours.md
100644 blob aace6b6a01980d4789e7f9ad6483d583d6035605	yard.md
040000 tree 9b2e183de046a8ec8d998221933a30b6aee7baf9	yard
```

Look at the order: `hours.md`, then `yard.md`, then `yard`. That is not a mistake and it is not plain alphabetical order, where `yard` would come before `yard.md`.

Git sorts tree entries by name, **comparing a directory as though its name ended in a slash**. So the comparison is `yard.md` against `yard/`, and since `.` is 0x2E and `/` is 0x2F, the file comes first. Get this wrong in a program that writes trees and Git will accept the object — the bytes hash fine — while `git fsck` reports `not properly sorted` and other implementations disagree with yours about what the tree contains. [[embedding-git]] is where that becomes your problem; `git mktree` and `git write-tree` are where it stops being your problem.

## What mktree refuses

```console runnable
$ printf "100644 blob 1111111111111111111111111111111111111111\tghost.md\n" | git mktree
fatal: entry 'ghost.md' object 1111111111111111111111111111111111111111 is unavailable

$ printf "100644 blob 1111111111111111111111111111111111111111\tghost.md\n" | git mktree --missing
10039517c193e4cf0ac46aab2ffbe238c7e9b6cb
```

`fatal: entry 'ghost.md' object 1111… is unavailable`, exit status 128: `mktree` looks up every object it is given. `--missing` turns the check off and writes the tree anyway, exactly as `git write-tree --missing-ok` does for an index, and with the same consequence — a tree pointing at an object the repository does not have, which is the `missing blob` of [[maintenance-and-integrity]].

```console runnable
$ git ls-tree -r -t HEAD | wc -l
7

$ git status --short

$ git fsck --no-dangling
```

Seven entries in the full recursive listing, a clean working tree, and `git fsck --no-dangling` silent: the objects this lesson wrote are unreferenced, but nothing is damaged.

## Practice

```task
id: tree-name-the-subtrees
title: Name every tree in the commit
goal: |
  Work in `~/lab/index-and-tree-plumbing/treeread/book`.

  Write the object names of the three directory trees in the current commit — `yard`, `yard/bakery` and `yard/mill`, in that order, one per line — into `~/lab/index-and-tree-plumbing/treeread/subtrees.txt`.
hints:
  - '`git ls-tree -d -r HEAD` lists every directory at every depth, in that order.'
  - 'The third column is the object name.'
  - '`awk "{print \$3}"` keeps it.'
checks:
  - name: The three object names
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeread && cat subtrees.txt"
    expect: |
      9b2e183de046a8ec8d998221933a30b6aee7baf9
      bf49cba658144f2a2985e3faad2df2fec877c555
      4ba89f889b0640774075efcd10eb669b15fde65b
  - name: All three are trees
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeread/book && git cat-file --batch-check < ../subtrees.txt | awk '{print $2}' | sort -u"
    expect: "tree"
  - name: The second one is the bakery
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeread/book && git ls-tree --name-only $(sed -n 2p ../subtrees.txt)"
    expect: |
      bread.md
      cakes.md
  - name: And the commit really has three directories
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeread/book && test -s ../subtrees.txt && git ls-tree -d -r HEAD | wc -l"
    expect: "3"
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/treeread
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/treeread/book
  git ls-tree -d -r HEAD
  git ls-tree -d -r HEAD | awk '{print $3}' > ../subtrees.txt
  cat ../subtrees.txt
```

```task
id: tree-build-with-mktree
title: Write a tree from a stream
goal: |
  Work in `~/lab/index-and-tree-plumbing/treemake/book`.

  Build a tree holding exactly two ordinary files, both blobs that already exist in this repository: `bread.md` with the bakery's bread blob, and `wheels.md` with the mill's wheels blob. Do it with `git mktree`, without touching the index or the working tree, and write the tree's object name into `~/lab/index-and-tree-plumbing/treemake/tree.txt`.
hints:
  - 'The input format is the output format of `git ls-tree`: mode, space, type, space, object name, TAB, name.'
  - '`printf` with `\t` writes the tab; `git rev-parse HEAD:yard/bakery/bread.md` names a blob.'
  - 'The order you feed the lines in does not matter.'
checks:
  - name: The tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/treemake && cat tree.txt"
    expect: "a732c1471455a1fbe51b4cd2c5986110313c1103"
  - name: It holds the two names
    run: "cd /home/learner/lab/index-and-tree-plumbing/treemake/book && git ls-tree --name-only $(cat ../tree.txt)"
    expect: |
      bread.md
      wheels.md
  - name: With the blobs they came from
    run: "cd /home/learner/lab/index-and-tree-plumbing/treemake/book && git cat-file -p $(cat ../tree.txt):wheels.md"
    expect: "The mill runs on Tuesday."
  - name: And the index was not involved
    run: "cd /home/learner/lab/index-and-tree-plumbing/treemake/book && test -s ../tree.txt && git status --short | wc -l && git ls-files | wc -l"
    expect: |
      0
      4
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/treemake
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/treemake/book
  git rev-parse HEAD:yard/bakery/bread.md HEAD:yard/mill/wheels.md
  printf "100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f\tbread.md\n100644 blob 2561a0045b0e6ed8e800fe56f0cedcaa08f9625c\twheels.md\n" | git mktree > ../tree.txt
  cat ../tree.txt
  git ls-tree $(cat ../tree.txt)
```

```task
id: tree-nest-it
title: Hang a directory under a new name
goal: |
  Work in `~/lab/index-and-tree-plumbing/treenest/book`.

  Build a tree whose single entry is the existing `yard/bakery` tree, under the name `pantry`. Write its object name into `~/lab/index-and-tree-plumbing/treenest/tree.txt`.
hints:
  - 'A directory entry has mode `040000` and type `tree`.'
  - '`git rev-parse HEAD:yard/bakery` names the tree to reuse.'
  - 'No new blob is needed — the contents already exist.'
checks:
  - name: The tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/treenest && cat tree.txt"
    expect: "146b72dd270f690de41687433e720507b3782e9c"
  - name: Its paths are under the new name
    run: "cd /home/learner/lab/index-and-tree-plumbing/treenest/book && git ls-tree -r --name-only $(cat ../tree.txt)"
    expect: |
      pantry/bread.md
      pantry/cakes.md
  - name: The entry is the bakery tree itself
    run: "cd /home/learner/lab/index-and-tree-plumbing/treenest/book && git ls-tree $(cat ../tree.txt) | awk '{print $1, $2, $3}'"
    expect: "040000 tree bf49cba658144f2a2985e3faad2df2fec877c555"
  - name: And nothing new was added to the working tree
    run: "cd /home/learner/lab/index-and-tree-plumbing/treenest/book && test -s ../tree.txt && ls"
    expect: |
      hours.md
      yard
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/treenest
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/treenest/book
  git rev-parse HEAD:yard/bakery
  printf "040000 tree bf49cba658144f2a2985e3faad2df2fec877c555\tpantry\n" | git mktree > ../tree.txt
  cat ../tree.txt
  git ls-tree -r $(cat ../tree.txt)
```

```task
id: tree-prefix-from-the-index
title: Write one directory out of the index
goal: |
  Work in `~/lab/index-and-tree-plumbing/treeprefix/book`.

  Using the index rather than a stream, write the tree for the `yard/mill` directory alone, and put its object name into `~/lab/index-and-tree-plumbing/treeprefix/mill.txt`. Then write the name that `HEAD:yard/mill` resolves to into `~/lab/index-and-tree-plumbing/treeprefix/head.txt` — the two should be the same.
hints:
  - '`git write-tree` takes a `--prefix` option.'
  - 'The prefix is a path inside the index, with no trailing slash.'
  - '`git rev-parse` resolves `HEAD:<path>`.'
checks:
  - name: The subtree from the index
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeprefix && cat mill.txt"
    expect: "4ba89f889b0640774075efcd10eb669b15fde65b"
  - name: The same name from the commit
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeprefix && cat head.txt"
    expect: "4ba89f889b0640774075efcd10eb669b15fde65b"
  - name: Which is a tree of one file
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeprefix/book && git ls-tree --name-only $(cat ../mill.txt)"
    expect: "wheels.md"
  - name: And the two files agree
    run: "cd /home/learner/lab/index-and-tree-plumbing/treeprefix && test -s mill.txt && test \"$(cat mill.txt)\" = \"$(cat head.txt)\" && echo same"
    expect: "same"
setup: |
  TREE_DIR=/home/learner/lab/index-and-tree-plumbing/treeprefix
  @include shared/tree-start.sh
solution: |
  cd ~/lab/index-and-tree-plumbing/treeprefix/book
  git write-tree --prefix=yard/mill > ../mill.txt
  git rev-parse HEAD:yard/mill > ../head.txt
  cat ../mill.txt ../head.txt
```

## Check yourself

```quiz
id: tree-what-is-stored
question: "Which of these is stored inside a tree object?"
options:
  - id: a
    text: "A mode, a name and an object name for each entry, sorted — and nothing else"
    correct: true
  - id: b
    text: "The full path of every file beneath it"
  - id: c
    text: "The size and modification time of each file"
  - id: d
    text: "A pointer back to the commit that introduced it"
explanation: |
  Paths are built by walking: `yard/bakery/bread.md` is three entries in three trees, and no single object holds that string. Sizes come from the blobs, times and authorship come from commits, and a tree has no idea which commits use it — which is exactly what lets one unchanged directory's tree be shared by thousands of commits.
```

```quiz
id: tree-mktree-roundtrip
question: "`git ls-tree -z HEAD | git mktree -z` printed the same object name as `HEAD^{tree}`. What does that demonstrate?"
options:
  - id: a
    text: "That `ls-tree` prints exactly the tree's entries, so writing them back produces the identical object"
    correct: true
  - id: b
    text: "That `mktree` recognised the tree and returned it from a cache"
  - id: c
    text: "That `-z` makes `mktree` reuse the input tree rather than building one"
  - id: d
    text: "Nothing: `mktree` always returns the name of the tree its input came from"
explanation: |
  There is no cache and no provenance involved. `mktree` builds an object out of the entries it is handed and hashes it; getting the same name back means the entries it was handed are byte-for-byte the entries the original tree holds. Feed it one changed mode and the name changes.
```

```quiz
id: tree-sorting
question: "A tree holds a file `yard.md` and a directory `yard`. In what order does Git store them?"
options:
  - id: a
    text: "`yard.md` first, because a directory is compared as though its name ended in `/`, and `.` sorts before `/`"
    correct: true
  - id: b
    text: "`yard` first, because directories always sort before files"
  - id: c
    text: "`yard` first, plain alphabetical order"
  - id: d
    text: "Either order; tree entries are unordered"
explanation: |
  The slash is part of the comparison, and it changes the answer for exactly the names that share a prefix with a directory. Writing trees from another language and ignoring this gives objects Git will read but `git fsck` calls `not properly sorted` — and two implementations that disagree about a tree's bytes disagree about its name.
```

```quiz
id: tree-prefix
question: "What does `git write-tree --prefix=yard` write?"
options:
  - id: a
    text: "A tree for the `yard` part of the index, naming the same object as `HEAD:yard` when the index matches the commit"
    correct: true
  - id: b
    text: "A tree of the whole index, with every path prefixed by `yard/`"
  - id: c
    text: "A tree of the working tree's `yard` directory, ignoring the index"
  - id: d
    text: "Nothing — it only prints the name of an existing tree"
explanation: |
  `--prefix` narrows which part of the index is written, and the result is an ordinary tree object for that directory. It writes objects when they are new and is free when they are not, because the name is computed from the entries either way — which is what makes splitting a directory out of a repository cheap.
```
