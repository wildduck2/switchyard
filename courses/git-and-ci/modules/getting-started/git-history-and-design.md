---
id: git-history-and-design
title: Git history and design
summary: "Git was written in 2005 for the Linux kernel, after BitKeeper stopped being free to use, with five goals its design still shows. Take a commit apart with git cat-file: the tree it names, the blobs in that tree, the parent behind it. Rebuild a blob's name with sha1sum to see where the names come from, watch two identical files share one object, drop a commit and read it back by name, and make 300 commits in under a second."
minutes: 35
objectives:
  - Say why Git was written in 2005, and name the five goals it was written to meet
  - Read a commit, a tree and a blob with git cat-file, and name every field in them
  - Explain why every object's name is a hash of its content, and reproduce one with sha1sum
  - Show that a commit is a snapshot that shares unchanged content with its parent
  - Show that Git adds objects rather than replacing them, and find a commit after dropping it
  - Measure that history, searching and committing need nothing but the local disk
sources:
  - title: "Pro Git, 1.2 A Short History of Git"
    url: https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git
  - title: "Pro Git, 1.3 What is Git?"
    url: https://git-scm.com/book/en/v2/Getting-Started-What-is-Git%3F
  - title: "git-cat-file"
    url: https://git-scm.com/docs/git-cat-file
  - title: "git-hash-object"
    url: https://git-scm.com/docs/git-hash-object
  - title: "gitglossary"
    url: https://git-scm.com/docs/gitglossary
resources:
  - title: "Git from the Bottom Up"
    url: https://jwiegley.github.io/git-from-the-bottom-up/
    kind: book
    note: "John Wiegley starts at the blob and builds up to branches. The book this lesson's middle half is closest to."
  - title: "Tech Talk: Linus Torvalds on Git (2007)"
    url: https://www.youtube.com/watch?v=4XpnKHJAok8
    kind: video
    note: "Git's author explaining, a year and a half in, what he was trying to fix. Opinionated and worth the hour."
  - title: "Git Rev News"
    url: https://git.github.io/rev_news/
    kind: article
    note: "A monthly newsletter about Git's own development: what is landing in the next release and why."
  - title: "The SHA-256 transition"
    url: https://git-scm.com/docs/hash-function-transition
    kind: reference
    note: "Git's own plan for moving off SHA-1, and why repositories can already be created with SHA-256 names."
---

## Where Git came from

"The Linux kernel is an open source software project of fairly large scope. During the early years of the Linux kernel maintenance (1991–2002), changes to the software were passed around as patches and archived files. In 2002, the Linux kernel project began using a proprietary DVCS called BitKeeper" (Pro Git, *A Short History of Git*).

Then it stopped: "In 2005, the relationship between the community that developed the Linux kernel and the commercial company that developed BitKeeper broke down, and the tool's free-of-charge status was revoked. This prompted the Linux development community (and in particular Linus Torvalds, the creator of Linux) to develop their own tool based on some of the lessons they learned while using BitKeeper" (Pro Git).

A project with thousands of contributors needed a replacement in weeks, so the goals were written down plainly (Pro Git lists them):

- **Speed**
- **Simple design**
- **Strong support for non-linear development (thousands of parallel branches)**
- **Fully distributed**
- **Able to handle large projects like the Linux kernel efficiently (speed and data size)**

"Since its birth in 2005, Git has evolved and matured to be easy to use and yet retain these initial qualities" (Pro Git). Every one of those goals is visible from a terminal, and the rest of this lesson looks at four of them: the simple design, in the three kinds of object Git stores; the data size, in what happens when two files are identical; the fully distributed part, in what a commit's name is made of; and the speed, with a clock.

Branching is the fifth, and [[branches-and-merging]] is where it belongs.

## A repository to look into

Each lesson starts on a machine with Git installed and nothing configured, so set a name and an address again. *Setting up Git*, later in this module, explains where they go and why they do not follow you from lesson to lesson:

```console runnable
$ mkdir -p ~/lab/getting-started/git-history-and-design
$ cd ~/lab/getting-started/git-history-and-design
$ git config set --global user.name "John Doe"
$ git config set --global user.email "john@example.com"
```

```console runnable
$ mkdir bakery
$ cd bakery
$ git init -b main
Initialized empty Git repository in /home/learner/lab/getting-started/git-history-and-design/bakery/.git/
```

```console runnable
$ printf 'sourdough\nrye\n' > menu.txt
$ printf 'seven until two\n' > hours.txt
$ cat menu.txt hours.txt
sourdough
rye
seven until two
```

`printf` writes exactly what it is given: `\n` is a newline, and there is one at the end of each file, as text files have.

```console runnable
$ git add . && git commit -m "Open the shop"
[main (root-commit) 2472ac0] Open the shop
 2 files changed, 3 insertions(+)
 create mode 100644 hours.txt
 create mode 100644 menu.txt
```

One commit, three lines, two files. Now open it up.

## A commit, taken apart

```console runnable
$ git rev-parse HEAD
2472ac03d06841e69191f2dafa7e0a2331b8d801
```

`git rev-parse` turns something you can type into the full name of the thing it means. `HEAD` means where you are now, and the answer is 40 hexadecimal characters: 160 bits, which is the size of a SHA-1 hash. Your own repository prints something different, because your name, your address and your clock went into the name, and the whole of this lesson is about why.

```console runnable
$ git rev-parse --short HEAD
2472ac0
```

`--short` gives the abbreviation Git prints in `git log --oneline`: enough characters to be unambiguous in this repository today, seven here, more in a big one.

```console runnable
$ git cat-file -t HEAD
commit
```

`git cat-file` is the command that reads Git's storage directly. `-t` asks what **type** of object a name refers to. There are four types in Git, and this lesson meets three: **commit**, **tree** and **blob**. (The fourth is **tag**, which [[signing-and-releases]] uses.)

```console runnable
$ git cat-file -p HEAD
tree e6c3609290e2d2483a9633f9dd96a56cda1d77d1
author John Doe <john@example.com> 1792437446 +0000
committer John Doe <john@example.com> 1792437446 +0000

Open the shop
```

`-p` **p**rints the object the way its type deserves. This is the whole commit, and it is a few lines of text:

- **`tree e6c3609…`** — the one thing a commit says about your files: the name of a tree, which is the snapshot. The commit does not contain the files; it names a tree that does.
- **`author`** — who wrote the change, with the time as **seconds since 1970** (`1792437446`) and the offset from UTC the clock was set to (`+0000`). [[rewriting-history]] uses the fact that this is just text.
- **`committer`** — who created this commit. The same person here, but a patch applied from an email, or a rebase, leaves the author alone and makes the committer whoever ran the command. [[email-and-patches]] shows that split.
- **a blank line, then the message** — the subject, and a body if there is one. The blank line is what separates them, which is why Git conventions make so much of it.

There is no `parent` line, because this is the first commit. Everything else in this repository hangs off that one `tree` name:

```console runnable
$ git cat-file -t HEAD^{tree}
tree
$ git cat-file -p HEAD^{tree}
100644 blob 55665956f17d5cfecf82db4e0a9fae6b2317e023	hours.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu.txt
```

`HEAD^{tree}` means "the tree that `HEAD` points at", one of several spellings [[index-and-tree-plumbing]] covers in full. A **tree** is a directory: one line per entry, with the mode (`100644`, a regular file), the type, the name of the content, and the file name. A folder inside the project would be another `tree` line here, which is where the name comes from.

The last step down is the content itself:

```console runnable
$ git cat-file -t HEAD:menu.txt
blob
$ git cat-file -p HEAD:menu.txt
sourdough
rye
```

`HEAD:menu.txt` means "that path, in that commit's snapshot". A **blob** is the content of one file, with no name, no date and no permissions: those live in the tree that points at it. The size Git stored is the content's own:

```console runnable
$ git cat-file -s HEAD:menu.txt
14
```

Fourteen bytes: `sourdough` and `rye`, each with its newline. That is a **commit → tree → blob** chain, and it is the whole of Git's storage model. Pro Git's word for it is simple design, and [[git-internals]] is the module that walks every corner of it.

## Why the names are hashes

"Everything in Git is checksummed before it is stored and is then referred to by that checksum. This means it's impossible to change the contents of any file or directory without Git knowing about it" (Pro Git, *What is Git?*). The name of an object **is** the checksum of what is in it. You can compute one yourself:

```console runnable
$ git rev-parse HEAD:menu.txt
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30
$ git hash-object menu.txt
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30
```

`git hash-object` reads a file and prints the name Git would store it under, without storing anything. The same answer as the blob already in the repository, from a file Git was not consulted about: the name depends only on the content.

What exactly is hashed is written down, and `sha1sum` can do it:

```console runnable
$ printf "blob %s\0" "$(wc -c < menu.txt)" | cat - menu.txt | sha1sum
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30  -
```

The same 40 characters, from a command that knows nothing about Git. An object's name is the SHA-1 of its **header plus its content**, where the header is the type, a space, the size in bytes, and a zero byte:

- `printf "blob %s\0" "$(wc -c < menu.txt)"` writes `blob 14` and then the zero byte. `wc -c` counts bytes, and `< menu.txt` feeds it the file so it prints the number alone.
- `cat - menu.txt` puts that header first and the file after it; `-` means standard input.
- `sha1sum` hashes the lot and prints the hash and then `-`, its name for standard input.

Two consequences run through the whole course. **Nothing is silently different**: a changed byte anywhere changes every name above it, so a commit's name covers its tree, which covers every file, which is why `git fsck` can check a repository against itself ([[maintenance-and-integrity]]). And **nobody has to hand out names**: two people who have never met, with no server between them, produce the same name for the same content, which is what makes "fully distributed" work at all.

SHA-1 is the default, and not the only option:

```console runnable
$ git rev-parse --show-object-format
sha1
```

Git can also create repositories whose names are SHA-256, and the transition document in this lesson's resources explains the plan. Everything in this course works the same way in both; only the length of the names changes.

Finally, the whole repository, listed:

```console runnable
$ git cat-file --batch-all-objects --batch-check
2472ac03d06841e69191f2dafa7e0a2331b8d801 commit 168
55665956f17d5cfecf82db4e0a9fae6b2317e023 blob 16
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30 blob 14
e6c3609290e2d2483a9633f9dd96a56cda1d77d1 tree 73
```

`--batch-all-objects` walks every object there is, `--batch-check` prints each one's name, type and size instead of its content. Four objects for one commit of two files: the commit, its tree, and one blob per file. Nothing else exists yet.

```quiz
id: object-name-source
question: What determines an object's name in Git?
options:
  - The time it was created
  - The name of the file it came from
  - text: A hash of the object's type, size and content
    correct: true
  - A counter the repository keeps
explain: "`git hash-object` prints the name without storing anything, and `printf 'blob 14\\0' | cat - menu.txt | sha1sum` reproduces it. Nothing about the file name, the clock or the machine goes into a blob's name."
```

```quiz
id: commit-names-a-tree
question: What does a commit object contain about your files?
options:
  - The files themselves
  - The patch against the previous commit
  - text: The name of one tree, which names the content of every file
    correct: true
  - A list of the files that changed
explain: "`git cat-file -p HEAD` has exactly one `tree` line. Diffs and lists of changed files are computed from two snapshots when you ask for them."
```

## The same content is stored once

Copy a file and commit the copy:

```console runnable
$ cp menu.txt menu-copy.txt
$ git add menu-copy.txt && git commit -m "Keep a copy of the menu"
[main 8817468] Keep a copy of the menu
 1 file changed, 2 insertions(+)
 create mode 100644 menu-copy.txt
```

```console runnable
$ git ls-tree HEAD
100644 blob 55665956f17d5cfecf82db4e0a9fae6b2317e023	hours.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu-copy.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu.txt
```

`git ls-tree` is the same listing as `git cat-file -p HEAD^{tree}`, with a friendlier name and more options. Look at the two menu lines: **one name, two paths**. Because a blob's name is its content's hash, identical content cannot be stored twice:

```console runnable
$ git rev-parse HEAD:menu.txt HEAD:menu-copy.txt
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30
7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30
```

```console runnable
$ git cat-file --batch-all-objects --batch-check | wc -l
6
```

Six objects, not seven: the new commit, its new tree, and no new blob. Pro Git's fifth goal was handling large projects efficiently, and this is the first half of how: a file that does not change, or that already exists somewhere else in the project, costs nothing to record again. The second half is packing, at the end of this lesson.

## A commit is a snapshot with a parent

Change one file and commit:

```console runnable
$ printf 'spelt\n' >> menu.txt
$ git add menu.txt && git commit -m "Add spelt to the menu"
[main 49923dd] Add spelt to the menu
 1 file changed, 1 insertion(+)
```

```console runnable
$ git cat-file -p HEAD
tree 3a935eabd8e0f28a985e4f9cfe0f52fe7ddb8a66
parent 881746846ebcbeb4b2c512405a695aad6378e2da
author John Doe <john@example.com> 1792437446 +0000
committer John Doe <john@example.com> 1792437446 +0000

Add spelt to the menu
```

Now there is a **`parent`** line, and that is all a history is: each commit naming the one before it. A merge commit has two parent lines, or more, and [[merge-engine]] is built on that. Both of Git's spellings for "the parent" give the same name:

```console runnable
$ git rev-parse HEAD^ HEAD~1
881746846ebcbeb4b2c512405a695aad6378e2da
881746846ebcbeb4b2c512405a695aad6378e2da
```

`HEAD^` means the first parent; `HEAD~1` means one commit back along first parents. They differ only where a merge has several parents, which [[inspecting-history]] makes precise.

The snapshot claim is checkable. Compare this commit's tree with its parent's:

```console runnable
$ git ls-tree HEAD
100644 blob 55665956f17d5cfecf82db4e0a9fae6b2317e023	hours.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu-copy.txt
100644 blob 9cf48d2988bb79498539c225fda3061fa73d5747	menu.txt
$ git ls-tree HEAD~1
100644 blob 55665956f17d5cfecf82db4e0a9fae6b2317e023	hours.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu-copy.txt
100644 blob 7d780ff3fc7baa207ef8a4309a9b3c6b2c2f0d30	menu.txt
```

Every file is listed in both, which is what makes each commit a complete snapshot. `menu.txt` has a new blob, because its content changed. The other two lines are **character for character the same**, so the new commit's tree reuses those objects rather than copying them. That is the answer to the obvious objection to snapshots: a snapshot of a large project costs one new blob per changed file, plus one small tree per changed directory, and nothing for everything else.

```console runnable
$ git log --oneline
49923dd Add spelt to the menu
8817468 Keep a copy of the menu
2472ac0 Open the shop
```

## Git mostly only adds

"When you do actions in Git, nearly all of them only add data to the Git database. It is hard to get the system to do anything that is not undoable or to make it erase data in any way" (Pro Git, *What is Git?*). Try to lose a commit:

```console runnable
$ LOST=$(git rev-parse HEAD); echo "$LOST"
49923dd975cfa851371795868201a37040a9efc6
```

`LOST=$(…)` keeps the newest commit's name in a shell variable, because in a moment nothing in the repository will point at it.

```console runnable
$ git reset --hard HEAD~1
HEAD is now at 8817468 Keep a copy of the menu
```

```console runnable
$ git log --oneline
8817468 Keep a copy of the menu
2472ac0 Open the shop
$ cat menu.txt
sourdough
rye
```

`git reset --hard` moves the branch back a commit and makes the files match. The log has two commits, the spelt line is gone from the file, and by every normal measure the work is lost. It is not:

```console runnable
$ git cat-file -t "$LOST"
commit
$ git cat-file -p "$LOST"
tree 3a935eabd8e0f28a985e4f9cfe0f52fe7ddb8a66
parent 881746846ebcbeb4b2c512405a695aad6378e2da
author John Doe <john@example.com> 1792437446 +0000
committer John Doe <john@example.com> 1792437446 +0000

Add spelt to the menu
```

The commit, its tree and its blobs are all still in the repository. `reset` moved a branch; it did not delete objects. And you do not need to have saved the name, because Git writes down every move of `HEAD`:

```console runnable
$ git reflog
8817468 HEAD@{0}: reset: moving to HEAD~1
49923dd HEAD@{1}: commit: Add spelt to the menu
8817468 HEAD@{2}: commit: Keep a copy of the menu
2472ac0 HEAD@{3}: commit (initial): Open the shop
```

The **reflog** is a local record of where `HEAD` has been, newest first, including the reset that threw the commit away. The name on the second line is the one that was supposed to be lost.

```console runnable
$ git reset --hard "$LOST"
HEAD is now at 49923dd Add spelt to the menu
$ git log --oneline
49923dd Add spelt to the menu
8817468 Keep a copy of the menu
2472ac0 Open the shop
$ cat menu.txt
sourdough
rye
spelt
```

Back, file and all. The word in Pro Git's sentence is *nearly*: commits nothing points at are eventually removed, and there are commands that drop work on purpose. [[undo-and-recovery]] is the module for this — every way back, what the reflog's expiry means, and the few ways to lose work for real.

```quiz
id: reset-does-not-delete
question: You run `git reset --hard HEAD~1` and the commit vanishes from `git log`. What happened to the commit object?
options:
  - It was deleted from the repository
  - It was turned into a patch
  - text: It is still there; the branch moved, so nothing points at it any more
    correct: true
  - It was pushed to the remote first
explain: "`git cat-file -p` prints it by name, and `git reflog` still lists the name. Objects nothing points at are only removed later, by garbage collection."
```

## Nearly every operation is local

"Most operations in Git need only local files and resources to operate — generally no information is needed from another computer on your network … Because you have the entire history of the project right there on your local disk, most operations seem almost instantaneous" (Pro Git, *What is Git?*). Measure it. Make a repository with 300 commits:

```console runnable
$ cd ~/lab/getting-started/git-history-and-design
$ mkdir ledger && cd ledger && git init -b main -q
$ time (for i in {1..300}; do echo "line $i" >> ledger.txt; git add ledger.txt; git commit -q -m "Add line $i"; done)
  0.27s user 0.35s system 101% cpu 0.612 total
```

`time` reports how long a command took: `0.612 total` is the wall clock, and the two numbers before it are the time spent in the program and in the kernel. Three hundred commits, each one a real commit with a real author and a real snapshot, in two thirds of a second. `-q` keeps `commit` quiet, or there would be 300 blocks of output.

```console runnable
$ git rev-list --count HEAD
300
```

Now ask questions of that history:

```console runnable
$ time git log --oneline > /dev/null
  0.00s user 0.00s system 98% cpu 0.003 total
```

```console runnable
$ time git log --stat > /dev/null
  0.01s user 0.00s system 99% cpu 0.012 total
```

```console runnable
$ time git log -S "line 150" --oneline
5555c82 Add line 150
  0.01s user 0.00s system 99% cpu 0.008 total
```

Three milliseconds to walk all 300 commits; twelve to also compute what each one changed; eight to find **the commit that introduced a string anywhere in the project's history**, which is what `-S` does ([[inspecting-history]] uses it properly). No server was asked, no cache was warmed on anyone else's machine. Pro Git's point about speed is not that Git is fast at talking to a server — it is that it rarely needs to.

The cost is on disk, and the last design goal is about that:

```console runnable
$ du -sh .git
4.8M	.git
$ git count-objects -vH
count: 900
size: 3.52 MiB
in-pack: 0
packs: 0
size-pack: 0 bytes
prune-packable: 0
garbage: 0
size-garbage: 0 bytes
```

`git count-objects -v` counts what is in the repository, and `-H` prints sizes for people. **900** loose objects: 300 commits, 300 trees, 300 blobs, one object per file each time. 3.52 MiB, because each blob holds the whole file, and the file grew a line at a time.

```console runnable
$ time git gc -q
  0.01s user 0.03s system 81% cpu 0.052 total
$ git count-objects -vH
count: 0
size: 0 bytes
in-pack: 900
packs: 1
size-pack: 90.62 KiB
prune-packable: 0
garbage: 0
size-garbage: 0 bytes
```

`git gc` packs the loose objects into one file. The same 900 objects now take **90.62 KiB** instead of 3.52 MiB, because inside a pack Git stores similar objects as differences against each other. Snapshots in the model, deltas in the file: the two ideas are not in conflict, and they live in different places. [[packs-and-performance]] is the module on packing, and [[maintenance-and-integrity]] on when `gc` runs by itself.

```console runnable
$ du -sh .git
356K	.git
$ time git log --oneline > /dev/null
  0.00s user 0.00s system 98% cpu 0.001 total
```

Smaller, and no slower to read.

```mistakes
- **"Git stores differences between versions."** It stores snapshots, and computes differences on request. A pack file stores deltas, but that is compression inside one file, not the model: `git cat-file -p HEAD` has one `tree` line, never a patch.
- **Thinking a commit knows what changed.** It knows its tree and its parents. "What changed" is Git comparing two snapshots when you ask.
- **Expecting a file's name or date to affect its blob.** A blob is content only. The name, the mode and the folder live in the tree; the time lives in the commit.
- **Reading `git reset --hard` as deletion.** It moves a branch and rewrites your files. The old commit is still in the repository, and `git reflog` still has its name.
- **Assuming two copies of a file cost twice the space.** Identical content is one object, however many paths point at it.
- **Taking loose-object size for repository size.** 900 loose objects at 3.52 MiB became a 90.62 KiB pack with no loss. Measure after `git gc`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**.

```task
id: read-a-commit
title: Walk from a commit to a file's content
goal: |
  The button below makes a three-commit repository in `~/lab/getting-started/git-history-and-design/bakery`.

  In that repository, write three lines into `answers.txt`, in this order and nothing else:

  1. the type of the object `HEAD` names
  2. the name of the tree that commit names
  3. the name of the blob that holds `menu.txt` in that commit

  Use `git cat-file` and `git rev-parse` to find them, not the files on disk.
setup: |
  rm -f /home/learner/lab/getting-started/git-history-and-design/bakery/answers.txt
  @include shared/bakery-objects.sh
hints:
  - "`git cat-file -t HEAD` prints the type."
  - "`git rev-parse \"HEAD^{tree}\"` prints the tree, and `git rev-parse HEAD:menu.txt` the blob."
  - "Append to the file with `>>`, or write all three at once with one `printf`."
checks:
  - name: The three lines name the commit's type, its tree and the menu blob
    run: cd /home/learner/lab/getting-started/git-history-and-design/bakery && test "$(cat answers.txt)" = "$(printf 'commit\n%s\n%s' "$(git rev-parse "HEAD^{tree}")" "$(git rev-parse HEAD:menu.txt)")" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/git-history-and-design/bakery
  git cat-file -t HEAD > answers.txt
  git rev-parse "HEAD^{tree}" >> answers.txt
  git rev-parse HEAD:menu.txt >> answers.txt
  cat answers.txt
```

```task
id: compute-a-blob-name
title: Compute a blob's name without Git
goal: |
  In the same `bakery` repository, work out the name Git gives to the content of `hours.txt` **without asking Git for it**: build the object header, hash it together with the file, and write the 40 characters, and nothing else, into `hash.txt`.

  The header is the word `blob`, a space, the size of the file in bytes, and a zero byte.
hints:
  - "`wc -c < hours.txt` prints the size in bytes, with no file name."
  - "`printf \"blob %s\\0\" SIZE` writes the header, zero byte and all."
  - "`cat - hours.txt` puts standard input first and the file after it, and `sha1sum` hashes what it is given."
  - "`cut -d\" \" -f1` keeps the hash and drops the `-` that `sha1sum` adds."
checks:
  - name: The computed name is the one Git stores the blob under
    run: cd /home/learner/lab/getting-started/git-history-and-design/bakery && test "$(cat hash.txt)" = "$(git rev-parse HEAD:hours.txt)" && echo same
    expect: same
  - name: It was computed, not copied out of Git
    run: cd /home/learner/lab/getting-started/git-history-and-design/bakery && test "$(cat hash.txt)" = "$(printf "blob %s\0" "$(wc -c < hours.txt)" | cat - hours.txt | sha1sum | cut -d" " -f1)" && echo same
    expect: same
solution: |
  cd /home/learner/lab/getting-started/git-history-and-design/bakery
  printf "blob %s\0" "$(wc -c < hours.txt)" | cat - hours.txt | sha1sum | cut -d" " -f1 > hash.txt
  cat hash.txt
```

```task
id: find-the-dropped-commit
title: Get a dropped commit back
goal: |
  The button below makes a repository in `~/lab/getting-started/git-history-and-design/dropped` with three commits, and then throws the newest one away with `git reset --hard HEAD~1`. Nothing points at it any more, and its name is not written down anywhere you were told about.

  Find that commit and put the branch back on it, so the repository has three commits again and `menu.txt` has its third line back.
setup: |
  rm -rf /home/learner/lab/getting-started/git-history-and-design/dropped
  BAKERY=/home/learner/lab/getting-started/git-history-and-design/dropped
  @include shared/bakery-objects.sh
  cd /home/learner/lab/getting-started/git-history-and-design/dropped
  git reset --hard HEAD~1 -q
hints:
  - "`git reflog` lists every position HEAD has had, including the one before the reset."
  - "`git reset --hard NAME` moves the branch to that commit and makes the files match."
checks:
  - name: The branch is back on the third commit
    run: git -C /home/learner/lab/getting-started/git-history-and-design/dropped log -1 --format=%s
    expect: Add spelt to the menu
  - name: Three commits, and the file matches
    run: cd /home/learner/lab/getting-started/git-history-and-design/dropped && git rev-list --count HEAD && cat menu.txt && git status --porcelain | wc -l
    match: '3\nsourdough\nrye\nspelt\n0'
solution: |
  cd /home/learner/lab/getting-started/git-history-and-design/dropped
  git reflog
  git reset --hard "HEAD@{1}"
  git log --oneline
```
