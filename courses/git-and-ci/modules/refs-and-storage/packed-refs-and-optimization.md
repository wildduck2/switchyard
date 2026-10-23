---
id: packed-refs-and-optimization
title: "Packed refs and optimization"
summary: "A ref is either a file under `.git/refs` or a line in `.git/packed-refs`, and the second form exists because ten thousand tiny files is a bad way to store ten thousand refs. This lesson packs refs with `git pack-refs` and `git refs optimize`, reads the packed file including its peel lines, and proves that a loose ref always wins over a packed one of the same name."
minutes: 85
objectives:
  - "Find a repository's loose refs, and see that `packed-refs` does not exist until something packs them"
  - "Pack with `git pack-refs` and explain why the default only takes the tags"
  - "Pack everything with `--all`, and confirm the ref listing is unchanged"
  - "Read the `packed-refs` header and the `^` peel lines"
  - "Watch an update to a packed ref write a loose file, and prove the loose one wins"
  - "Keep the loose files with `--no-prune`, and know when that matters"
  - "Delete a packed ref and see it removed from the packed file"
  - "Pack a subset with `--include` and `--exclude`"
  - "Use `git refs optimize --all`, `git refs list` and `git refs exists`"
  - "Explain why `HEAD` is never in `packed-refs`"
sources:
  - title: "git-pack-refs(1)"
    url: https://git-scm.com/docs/git-pack-refs
  - title: "git-refs(1)"
    url: https://git-scm.com/docs/git-refs
  - title: "gitrepository-layout(5)"
    url: https://git-scm.com/docs/gitrepository-layout
resources:
  - title: "git-show-ref(1)"
    url: https://git-scm.com/docs/git-show-ref
    kind: reference
    note: "The command that reads both halves of the store and never says which half it came from."
  - title: "Git Internals — Git References"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-References
    kind: article
    note: "Where the packed file is introduced."
---

## One file per ref, until it is not

A fresh repository keeps every ref as its own file: a path under `.git/refs` matching the ref name, holding forty hex characters and a newline.

```console runnable
$ find .git/refs -type f | sort
.git/refs/heads/feature/bakery
.git/refs/heads/main
.git/refs/heads/release/1.0
.git/refs/remotes/origin/main
.git/refs/tags/v1
.git/refs/tags/v2
.git/refs/tags/v2.1

$ ls .git/packed-refs; print "status $?"
ls: cannot access '.git/packed-refs': No such file or directory
status 2

$ git show-ref
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
```

Seven refs, seven files, and no `packed-refs` — the file does not exist until something creates it. `git show-ref` lists all seven, because it reads the ref store rather than the directory.

The loose form is the simplest thing that can work and it has two problems at scale. Each ref costs an inode and a directory entry, so a repository with fifty thousand tags makes a listing slow on any filesystem; and reading them all means fifty thousand `open` calls. Packing replaces the lot with a single sorted text file.

## Packing

```console runnable
$ git pack-refs

$ find .git/refs -type f | sort
.git/refs/heads/feature/bakery
.git/refs/heads/main
.git/refs/heads/release/1.0
.git/refs/remotes/origin/main

$ cat .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
^29a9f8dab29878728dcc96dd9466e1a91d778f84
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
^d382c36e2247d971aa504b7b5f0682a4f3c95608
```

`git pack-refs` with no options packs **tags only**. The four branch and remote-tracking files are still there; the three tag files are gone, and `.git/packed-refs` has appeared with their contents.

The reason for that default is churn. A tag is written once and never moved, so packing it costs nothing later. A branch moves on every commit, and every move to a packed ref has to write a loose file anyway — so packing branches is only worth it when there are enough of them that listing is slow.

The file starts with a header line naming the properties this packer guaranteed — `peeled fully-peeled sorted` — then one line per ref: object name, space, full ref name, sorted by ref name. Any line beginning with `^` belongs to the ref above it and holds the commit that ref peels to. `refs/tags/v2` is an annotated tag, so its line is followed by `^29a9f8da…`, the commit inside the tag object. `refs/tags/v1` is lightweight and already a commit, so it has no `^` line.

```console runnable
$ git pack-refs --all

$ find .git/refs -type f | sort

$ find .git/refs -type f | wc -l
0

$ cat .git/packed-refs
# pack-refs with: peeled fully-peeled sorted 
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
^29a9f8dab29878728dcc96dd9466e1a91d778f84
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
^d382c36e2247d971aa504b7b5f0682a4f3c95608

$ git show-ref
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
```

`--all` takes everything. No files are left under `.git/refs` at all — the directories remain, empty — and `git show-ref` prints exactly the same seven lines it printed before. That is the invariant worth holding on to: packing is a storage decision and changes nothing a Git command can observe about which refs exist or what they point at.

```console runnable
$ git for-each-ref --format='%(refname) %(objecttype) %(*objectname)' refs/tags
refs/tags/v1 commit 
refs/tags/v2 tag 29a9f8dab29878728dcc96dd9466e1a91d778f84
refs/tags/v2.1 tag d382c36e2247d971aa504b7b5f0682a4f3c95608
```

The `^` lines are the same information `%(*objectname)` gives, precomputed. Without them, listing tags and sorting by the date of the commit each one names would mean reading every tag object; with them it is one pass over one file. That is what `fully-peeled` in the header promises: every annotated tag in this file has its peel line, so a reader may trust their absence to mean "not a tag object".

## A loose ref always wins

Packing is not a one-way door, because any update writes a loose file again.

```console runnable
$ M=$(git rev-parse main)

$ P=$(git rev-parse main~1)

$ git update-ref refs/heads/main $P

$ find .git/refs -type f | sort
.git/refs/heads/main

$ cat .git/refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84

$ grep refs/heads/main .git/packed-refs
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main

$ git show-ref --heads
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0

$ git rev-parse main
29a9f8dab29878728dcc96dd9466e1a91d778f84
```

`refs/heads/main` was packed a moment ago. Moving it created `.git/refs/heads/main` holding the new object name — and the old line is still sitting in `packed-refs`, now stale.

That is not a corruption. The rule is simple and absolute: **if a loose file exists for a ref name, it is the ref, and the packed line for that name is ignored.** `git show-ref` and `git rev-parse` both report the loose value. This is also why you must never delete a ref by deleting its file: the packed line would be uncovered and the ref would come back from the dead, at its old value.

```console runnable
$ git pack-refs --all

$ find .git/refs -type f | wc -l
0

$ grep refs/heads/main .git/packed-refs
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/main

$ git rev-parse main
29a9f8dab29878728dcc96dd9466e1a91d778f84
```

Packing again folds the loose file back in and the stale line is replaced. There is no accumulation: `pack-refs` rewrites the whole file from the current state of the store.

## Keeping the loose copy

```console runnable
$ git update-ref refs/heads/extra $M

$ git pack-refs --all --no-prune

$ find .git/refs -type f | sort
.git/refs/heads/extra

$ grep refs/heads/extra .git/packed-refs
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/extra
```

`--no-prune` writes the packed file but leaves the loose files where they are, so `refs/heads/extra` is now in both places with the same value. It is harmless — the loose file wins and says the same thing — and the option exists for a specific reason: a very old Git, or a tool that reads `.git/refs` directly, will not find a ref that only exists in the packed file. Pruning is the default precisely because nothing current needs that.

```console runnable
$ git update-ref -d refs/heads/extra

$ find .git/refs -type f | sort

$ grep refs/heads/extra .git/packed-refs; print "status $?"
status 1

$ git show-ref --heads
fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
```

Deleting goes through `git update-ref -d` and it handles both halves: the loose file goes and the packed line is removed too, which means rewriting `packed-refs`. `git show-ref` no longer lists it. Doing this by hand — `rm .git/refs/heads/extra` — would have left the packed line behind and the branch would still exist.

## Packing part of the store

```console runnable
$ git update-ref refs/heads/a $M

$ git update-ref refs/heads/b $M

$ git pack-refs --include 'refs/heads/a'

$ find .git/refs -type f | sort
.git/refs/heads/b

$ git update-ref refs/heads/keep $M

$ git pack-refs --all --exclude 'refs/heads/keep'

$ find .git/refs -type f | sort
.git/refs/heads/keep
```

`--include <pattern>` packs only the refs matching it: `refs/heads/a` is packed and pruned, `refs/heads/b` is left loose. `--exclude <pattern>` is the complement, and combines with `--all`: everything is packed except `refs/heads/keep`, which keeps its file.

These matter in a repository where one namespace churns and another does not — a mirror with a hundred thousand tags and a handful of active branches can pack `refs/tags` and leave `refs/heads` alone. The patterns are the same glob syntax `git for-each-ref` takes.

## The newer spelling

```console runnable
$ git refs optimize --all

$ find .git/refs -type f | wc -l
0

$ git refs list refs/heads
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/a
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/b
fc42cf8e892751440226a0ed2a1a31d465135413 commit	refs/heads/feature/bakery
d382c36e2247d971aa504b7b5f0682a4f3c95608 commit	refs/heads/keep
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/main
29a9f8dab29878728dcc96dd9466e1a91d778f84 commit	refs/heads/release/1.0

$ git refs exists refs/heads/main; print "status $?"
status 0

$ git refs exists refs/heads/nope; print "status $?"
error: reference does not exist
status 2

$ git repo info references.format
references.format=files
```

`git refs optimize --all` does what `git pack-refs --all` does. The `git refs` command is the backend-neutral front end for all of this: `optimize` means "make the ref store as efficient as this backend can", which for the files backend means writing `packed-refs`, and for reftable means compacting its tables. It takes the same `--no-prune`, `--include` and `--exclude`, plus `--auto`, which optimizes only if the store looks like it needs it — that is what `git gc` and `git maintenance` call.

`git refs list` is `git for-each-ref` under another name, with the same formatting and selection options. `git refs exists` is the one from two lessons ago: nothing printed and status 0 when the ref is there, `error: reference does not exist` and status 2 when it is not.

`git repo info references.format` names the backend, `files` here. The other value is `reftable`, which is two lessons away, and the point of doing all of this through `git refs` is that the commands do not change when the answer does.

## HEAD is never packed

```console runnable
$ cat .git/HEAD
ref: refs/heads/main

$ grep HEAD .git/packed-refs; print "status $?"
status 1

$ git show-ref --head | head -3
29a9f8dab29878728dcc96dd9466e1a91d778f84 HEAD
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/a
d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/b
```

`packed-refs` holds refs under `refs/`. `HEAD` is not one — it is a per-worktree file in the git directory, and packing never touches it. Nor are the other pseudorefs, nor the reflogs, which stay in `.git/logs` whatever the refs do.

`git show-ref --head` adds `HEAD` to the listing as a convenience, printing it first with the object name it currently resolves to, so a script that needs the current commit alongside the refs does not have to ask twice. It is still not a packed ref, and it is still not in the file.

The cost model behind all of this is worth keeping: loose refs are cheap to write and expensive to enumerate, packed refs are the reverse, and `packed-refs` must be rewritten whole for any change to it. At a few hundred refs none of it is measurable. At a hundred thousand, every command that lists refs — including `git status` with a prompt that counts branches — is reading that one file, and it being one file is the reason it is fast. Scheduling the packing is [[maintenance-and-integrity]]; the storage format that solves the rewrite-whole-file problem properly is two lessons from here.

## Practice

```task
id: packed-pack-them-up
title: Pack the refs and read the file
goal: |
  Work in `~/lab/refs-and-storage/pack/book`.

  Write four files in the directory above the book:

  - `../before.txt`: the loose ref files, as `find .git/refs -type f | sort` prints them;
  - `../after-tags.txt`: the same listing after running `git pack-refs` with no options;
  - `../after-all.txt`: the number of loose ref files after running it again with `--all`;
  - `../packed.txt`: the contents of `.git/packed-refs` with its first line, the header, left out.
hints:
  - 'Run the commands from inside the book, so the paths come out starting with `.git/`.'
  - '`find ... | wc -l` counts them.'
  - '`tail -n +2` prints a file from its second line on.'
checks:
  - name: Every ref started loose
    run: "cd /home/learner/lab/refs-and-storage/pack && cat before.txt"
    expect: |
      .git/refs/heads/feature/bakery
      .git/refs/heads/main
      .git/refs/heads/release/1.0
      .git/refs/remotes/origin/main
      .git/refs/tags/v1
      .git/refs/tags/v2
      .git/refs/tags/v2.1
  - name: The default took only the tags
    run: "cd /home/learner/lab/refs-and-storage/pack && cat after-tags.txt"
    expect: |
      .git/refs/heads/feature/bakery
      .git/refs/heads/main
      .git/refs/heads/release/1.0
      .git/refs/remotes/origin/main
  - name: And --all took the rest
    run: "cd /home/learner/lab/refs-and-storage/pack && cat after-all.txt"
    expect: "0"
  - name: What ended up in the file
    run: "cd /home/learner/lab/refs-and-storage/pack && cat packed.txt"
    expect: |
      fc42cf8e892751440226a0ed2a1a31d465135413 refs/heads/feature/bakery
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/main
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/remotes/origin/main
      56494d86e21d9cbc61c1971192bfd813d732ea61 refs/tags/v1
      dc67111c991eaaea3fa7e625ec508e54795eeb43 refs/tags/v2
      ^29a9f8dab29878728dcc96dd9466e1a91d778f84
      88728855a76e62849d106f88b5de087758e23f15 refs/tags/v2.1
      ^d382c36e2247d971aa504b7b5f0682a4f3c95608
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/pack
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/pack/book
  find .git/refs -type f | sort > ../before.txt
  git pack-refs
  find .git/refs -type f | sort > ../after-tags.txt
  git pack-refs --all
  find .git/refs -type f | wc -l > ../after-all.txt
  tail -n +2 .git/packed-refs > ../packed.txt
  cat ../before.txt ../after-tags.txt ../after-all.txt ../packed.txt
```

```task
id: packed-loose-wins
title: Prove the loose ref wins
goal: |
  Work in `~/lab/refs-and-storage/shadow/book`.

  Pack every ref, then move `refs/heads/release/1.0` to wherever `main` is, with `git update-ref`. Then write four files above the book:

  - `../loose.txt`: the loose ref files that exist now;
  - `../both.txt`: two lines — the contents of the loose file for that branch, then the line for that branch still sitting in `.git/packed-refs`;
  - `../resolved.txt`: what `git rev-parse refs/heads/release/1.0` reports;
  - `../after.txt`: two lines — the number of loose ref files after packing again with `--all`, then the line for that branch in `.git/packed-refs`.
hints:
  - '`grep` the branch name out of `.git/packed-refs`; the ref name is on the line.'
  - 'The loose file is at the path that matches the ref name.'
  - 'Append with `>>` to build the two-line files.'
checks:
  - name: One ref went loose again
    run: "cd /home/learner/lab/refs-and-storage/shadow && cat loose.txt"
    expect: ".git/refs/heads/release/1.0"
  - name: Two values for one name
    run: "cd /home/learner/lab/refs-and-storage/shadow && cat both.txt"
    expect: |
      d382c36e2247d971aa504b7b5f0682a4f3c95608
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/release/1.0
  - name: And Git used the loose one
    run: "cd /home/learner/lab/refs-and-storage/shadow && cat resolved.txt"
    expect: "d382c36e2247d971aa504b7b5f0682a4f3c95608"
  - name: Repacking folded it back in
    run: "cd /home/learner/lab/refs-and-storage/shadow && cat after.txt"
    expect: |
      0
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/release/1.0
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/shadow
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/shadow/book
  git pack-refs --all
  git update-ref refs/heads/release/1.0 $(git rev-parse main)
  find .git/refs -type f | sort > ../loose.txt
  cat .git/refs/heads/release/1.0 > ../both.txt
  grep 'refs/heads/release/1.0' .git/packed-refs >> ../both.txt
  git rev-parse refs/heads/release/1.0 > ../resolved.txt
  git pack-refs --all
  find .git/refs -type f | wc -l > ../after.txt
  grep 'refs/heads/release/1.0' .git/packed-refs >> ../after.txt
  cat ../loose.txt ../both.txt ../resolved.txt ../after.txt
```

```task
id: packed-choose-what-to-pack
title: Pack some of them
goal: |
  Work in `~/lab/refs-and-storage/choose/book`.

  Pack everything first, then create `refs/heads/alpha`, `refs/heads/beta` and `refs/heads/gamma`, all at `main`. Now:

  - pack `refs/heads/alpha` and nothing else, and write `../after-include.txt` with the loose ref files;
  - pack everything except `refs/heads/beta`, and write `../after-exclude.txt` with the loose ref files;
  - create `refs/heads/delta` at `main~1`, pack everything while keeping the loose files, and write `../after-noprune.txt` with the loose ref files;
  - write `../packedlines.txt` with the lines for `beta` and `delta` from `.git/packed-refs`.
hints:
  - '`--include <pattern>` and `--exclude <pattern>`, both quoted so the shell leaves them alone.'
  - '`--no-prune` keeps the loose files.'
  - "`grep -E 'refs/heads/(beta|delta)'` picks the two lines in the order the file has them."
checks:
  - name: Only alpha was packed
    run: "cd /home/learner/lab/refs-and-storage/choose && cat after-include.txt"
    expect: |
      .git/refs/heads/beta
      .git/refs/heads/gamma
  - name: Everything but beta
    run: "cd /home/learner/lab/refs-and-storage/choose && cat after-exclude.txt"
    expect: ".git/refs/heads/beta"
  - name: Packed and still loose
    run: "cd /home/learner/lab/refs-and-storage/choose && cat after-noprune.txt"
    expect: |
      .git/refs/heads/beta
      .git/refs/heads/delta
  - name: Both are in the packed file too
    run: "cd /home/learner/lab/refs-and-storage/choose && cat packedlines.txt"
    expect: |
      d382c36e2247d971aa504b7b5f0682a4f3c95608 refs/heads/beta
      29a9f8dab29878728dcc96dd9466e1a91d778f84 refs/heads/delta
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/choose
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/choose/book
  git pack-refs --all
  M=$(git rev-parse main)
  git update-ref refs/heads/alpha $M
  git update-ref refs/heads/beta $M
  git update-ref refs/heads/gamma $M
  git pack-refs --include 'refs/heads/alpha'
  find .git/refs -type f | sort > ../after-include.txt
  git pack-refs --all --exclude 'refs/heads/beta'
  find .git/refs -type f | sort > ../after-exclude.txt
  git update-ref refs/heads/delta $(git rev-parse main~1)
  git pack-refs --all --no-prune
  find .git/refs -type f | sort > ../after-noprune.txt
  grep -E 'refs/heads/(beta|delta)' .git/packed-refs > ../packedlines.txt
  cat ../after-include.txt ../after-exclude.txt ../after-noprune.txt ../packedlines.txt
```

```task
id: packed-the-refs-command
title: Do it through git refs
goal: |
  Work in `~/lab/refs-and-storage/optimize/book`.

  Four files above the book:

  - `../format.txt`: what `git repo info references.format` prints;
  - `../loose.txt`: the number of loose ref files after creating `refs/heads/zeta` at `main` and then running `git refs optimize --all`;
  - `../listed.txt`: every branch, as `git refs list` prints it with the format `%(refname:short) %(objectname:short)`;
  - `../exists.txt`: two lines, the exit status of `git refs exists refs/heads/zeta` and then of `git refs exists refs/heads/nope`.
hints:
  - '`git refs optimize --all` is the backend-neutral `git pack-refs --all`.'
  - '`git refs list` takes the same `--format` as `git for-each-ref`, and a pattern.'
  - 'Send the error from the second `git refs exists` to `/dev/null` so only the status is recorded.'
checks:
  - name: Which backend this is
    run: "cd /home/learner/lab/refs-and-storage/optimize && cat format.txt"
    expect: "references.format=files"
  - name: Nothing left loose
    run: "cd /home/learner/lab/refs-and-storage/optimize && cat loose.txt"
    expect: "0"
  - name: The branches it lists
    run: "cd /home/learner/lab/refs-and-storage/optimize && cat listed.txt"
    expect: |
      feature/bakery fc42cf8
      main d382c36
      release/1.0 29a9f8d
      zeta d382c36
  - name: The two answers to exists
    run: "cd /home/learner/lab/refs-and-storage/optimize && cat exists.txt"
    expect: |
      0
      2
setup: |
  REFS_DIR=/home/learner/lab/refs-and-storage/optimize
  @include shared/refs-start.sh
solution: |
  cd ~/lab/refs-and-storage/optimize/book
  git repo info references.format > ../format.txt
  git update-ref refs/heads/zeta $(git rev-parse main)
  git refs optimize --all
  find .git/refs -type f | wc -l > ../loose.txt
  git refs list --format='%(refname:short) %(objectname:short)' refs/heads > ../listed.txt
  git refs exists refs/heads/zeta; echo $? > ../exists.txt
  git refs exists refs/heads/nope 2> /dev/null; echo $? >> ../exists.txt
  cat ../format.txt ../loose.txt ../listed.txt ../exists.txt
```

## Check yourself

```quiz
id: packed-default-tags
question: "Why does `git pack-refs` with no options pack only the tags?"
options:
  - id: a
    text: "Tags do not move, so packing them is permanent; a branch would be written loose again on its next update"
    correct: true
  - id: b
    text: "Branches cannot be stored in `packed-refs` at all"
  - id: c
    text: "Because tags are usually the most numerous refs in any repository"
  - id: d
    text: "Because packing a branch would break `git branch`"
explanation: |
  Packing a ref that is about to move buys nothing: the next update writes a loose file, and the packed line becomes dead weight until the next repack. Tags are written once, so packing them is a one-time win. `--all` exists for when there are enough branches that enumeration is the cost that matters, and `git gc` passes it.
```

```quiz
id: packed-loose-precedence
question: "A ref has a loose file *and* a line in `packed-refs`, with different object names. Which one does Git use?"
options:
  - id: a
    text: "The loose file, always — the packed line is ignored while a loose file for that name exists"
    correct: true
  - id: b
    text: "The packed one, since the packed file is written later"
  - id: c
    text: "Whichever has the newer modification time"
  - id: d
    text: "Neither; Git reports the ref as corrupt"
explanation: |
  Loose always wins, which is what makes an update to a packed ref cheap: write one small file and stop. It is also the trap behind deleting a ref with `rm`. Removing the loose file uncovers the packed line, and the branch reappears at whatever value it had when it was last packed. `git update-ref -d` removes both.
```

```quiz
id: packed-peel-lines
question: "What is a line beginning with `^` in `packed-refs`?"
options:
  - id: a
    text: "The commit that the annotated tag on the line above peels to, precomputed so readers need not open the tag object"
    correct: true
  - id: b
    text: "A ref that has been deleted but not yet pruned"
  - id: c
    text: "The previous value of the ref above it"
  - id: d
    text: "A comment"
explanation: |
  It is a cache of `%(*objectname)`. The header's `fully-peeled` promises that every tag object in the file has one, so a reader can take the absence of a `^` line to mean the ref is not an annotated tag, instead of opening the object to find out. For a repository with tens of thousands of tags that is the difference between one file read and tens of thousands of object reads.
```

```quiz
id: packed-refs-optimize
question: "What is the advantage of `git refs optimize --all` over `git pack-refs --all`?"
options:
  - id: a
    text: "It means the same thing to every ref backend, so the command does not change when the store is reftable rather than files"
    correct: true
  - id: b
    text: "It is faster, because it skips the peel lines"
  - id: c
    text: "It optimizes the object store as well"
  - id: d
    text: "It is the only one that can be run automatically"
explanation: |
  `pack-refs` is named after what the files backend does. `refs optimize` is named after what is wanted, and each backend decides what that means — writing `packed-refs` here, compacting tables under reftable. Both take `--auto`, which is the form `git gc` and `git maintenance` use so that nothing is rewritten unless the store has drifted enough to be worth it.
```
