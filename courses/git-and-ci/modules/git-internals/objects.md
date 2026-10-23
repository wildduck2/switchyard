---
id: objects
title: "Objects"
summary: "Git has four kinds of object and no fifth. This lesson opens each one with `git cat-file`, decompresses a loose object to show that its name really is the hash of its contents, and then goes the other way: a blob written with `git hash-object -w`, a tree assembled with `git mktree`, a commit made with `git commit-tree`, and a branch pointed at it with `git update-ref` — a commit built entirely out of plumbing, with no `git add` and no `git commit` anywhere."
minutes: 90
objectives:
  - "Name the four object types and ask Git which is which with `git cat-file -t`"
  - "Read a commit, a tree, a blob and an annotated tag with `git cat-file -p`"
  - "List every object in a repository with `git cat-file --batch-all-objects --batch-check`"
  - "Decompress a loose object and find the `<type> <length>\\0` header"
  - "Reproduce an object name from its contents with `sha1sum`"
  - "Write a blob with `git hash-object -w --stdin`"
  - "Assemble a tree with `git mktree`, including an existing subtree"
  - "Make a commit with `git commit-tree` and reach it with `git update-ref`"
sources:
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
  - title: "Git Internals — Git Objects (Pro Git, chapter 10.2)"
    url: https://git-scm.com/book/en/v2/Git-Internals-Git-Objects
resources:
  - title: "git-mktree(1)"
    url: https://git-scm.com/docs/git-mktree
    kind: reference
    note: "The input format, which is exactly `git ls-tree` output."
  - title: "git-commit-tree(1)"
    url: https://git-scm.com/docs/git-commit-tree
    kind: reference
    note: "The one command underneath every commit Git has ever made."
---

## Four kinds of thing

Everything Git stores is one of four kinds of object:

- a **blob** is the contents of a file, with no name and no permissions;
- a **tree** is a directory listing: names, modes, and the object each name points at;
- a **commit** is one tree, zero or more parents, two people with two dates, and a message;
- a **tag** — the annotated kind — is a pointer to another object, with a name, a tagger and a message.

There is no fifth kind. Branches are not objects, the index is not an object, and a file's name is not part of its blob. Everything else in Git is built from these four, and knowing that is what makes the rest of the plumbing readable.

Each object is named by the hash of its contents, so an object with a given name always has the same contents, everywhere, forever.

The lab is a repository with two commits.

```console runnable
$ git log --oneline
dee3c46 book: the gate and the mill
9a5a9ab book: the opening page

$ git ls-files
bakery/rota.md
hours.md
mill/notes.md

$ git count-objects -v | head -2
count: 11
size: 44

$ find .git/objects -type f | sort
.git/objects/34/1920d72e9e1ea3d81eab8956ace8100e201cb9
.git/objects/69/21c44db16f1c8b89523dff0ef232d452eeb9dd
.git/objects/6f/cb3fa9811daf40a18595ff4b46c871736abc7f
.git/objects/89/3ecbfb9e1d871fa535b4f9c03b2ad4bbefb937
.git/objects/95/131e0a08c745791c19c3b3201e815dcc38ec33
.git/objects/9a/5a9ab814ec89ad0465b12be3ceddf6a820f0c5
.git/objects/a7/3183460a2c58182234890e77c181ef946c474f
.git/objects/b5/7094932684ec7ed90c9a5c66d22e2d8f92ec37
.git/objects/ba/2958e85f21af27b00e86deab9dc7d74750050b
.git/objects/de/e3c4609df25e87ed0ff9e0ba43492be62b50b2
.git/objects/eb/76d63e98c0b73302d4e6348dfa91ca660a9bff
```

Eleven objects for three files and two commits. We will account for every one of them.

## Asking what something is

```console runnable
$ git cat-file -t HEAD
commit

$ git cat-file -t HEAD^{tree}
tree

$ git cat-file -t HEAD:hours.md
blob

$ git cat-file -t v1
tag

$ git cat-file --batch-all-objects --batch-check
341920d72e9e1ea3d81eab8956ace8100e201cb9 blob 52
6921c44db16f1c8b89523dff0ef232d452eeb9dd blob 26
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14
893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937 tree 36
95131e0a08c745791c19c3b3201e815dcc38ec33 tree 100
9a5a9ab814ec89ad0465b12be3ceddf6a820f0c5 commit 179
a73183460a2c58182234890e77c181ef946c474f blob 24
b57094932684ec7ed90c9a5c66d22e2d8f92ec37 tree 69
ba2958e85f21af27b00e86deab9dc7d74750050b tree 35
dee3c4609df25e87ed0ff9e0ba43492be62b50b2 commit 232
eb76d63e98c0b73302d4e6348dfa91ca660a9bff tag 138
```

`git cat-file -t` prints a type. The arguments are *revisions*, in the notation [[inspecting-history]] uses: `HEAD` is a commit, `HEAD^{tree}` is the tree that commit points at, `HEAD:hours.md` is the blob at that path, and `v1` is the tag object.

`git cat-file --batch-all-objects --batch-check` is the whole inventory: every object the repository holds, with its type and size, sorted by name. Eleven objects: five blobs, four trees, two commits — and the tag, which makes eleven.

That list is worth a second look, because it is the entire repository. Two commits, four trees — a root tree per commit, plus `bakery` and `mill` — and five blobs: `hours.md` in both its versions, `rota.md`, `notes.md`. Nothing else exists.

## A commit

```console runnable
$ git rev-parse HEAD
dee3c4609df25e87ed0ff9e0ba43492be62b50b2

$ git cat-file -p HEAD
tree 95131e0a08c745791c19c3b3201e815dcc38ec33
parent 9a5a9ab814ec89ad0465b12be3ceddf6a820f0c5
author Day Baker <day@yard.example> 1788332400 +0000
committer Day Baker <day@yard.example> 1788332400 +0000

book: the gate and the mill

$ git cat-file -s HEAD
232

$ git cat-file -p HEAD~1
tree b57094932684ec7ed90c9a5c66d22e2d8f92ec37
author Day Baker <day@yard.example> 1788246000 +0000
committer Day Baker <day@yard.example> 1788246000 +0000

book: the opening page
```

A commit is a short text file. The first line names its tree; the second names its parent, and the first commit has no parent line at all, which is how `git log` knows where to stop. Then an author with a timestamp, a committer with another, a blank line, and the message.

The timestamps are seconds since 1970 followed by the offset the author was at. Two hundred and thirty-two bytes is the whole thing: a commit records no file contents whatsoever. It points at a tree, and the tree does the rest.

This is also the answer to why rewriting history changes every commit after it: the parent is part of the contents, so a new parent is a new hash, and every descendant's contents change with it. [[rewriting-history]] is that fact applied.

## A tree

```console runnable
$ git cat-file -p HEAD^{tree}
040000 tree ba2958e85f21af27b00e86deab9dc7d74750050b	bakery
100644 blob 341920d72e9e1ea3d81eab8956ace8100e201cb9	hours.md
040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937	mill

$ git ls-tree HEAD
040000 tree ba2958e85f21af27b00e86deab9dc7d74750050b	bakery
100644 blob 341920d72e9e1ea3d81eab8956ace8100e201cb9	hours.md
040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937	mill

$ git ls-tree -l HEAD
040000 tree ba2958e85f21af27b00e86deab9dc7d74750050b       -	bakery
100644 blob 341920d72e9e1ea3d81eab8956ace8100e201cb9      52	hours.md
040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937       -	mill

$ git ls-tree -r HEAD
100644 blob 6fcb3fa9811daf40a18595ff4b46c871736abc7f	bakery/rota.md
100644 blob 341920d72e9e1ea3d81eab8956ace8100e201cb9	hours.md
100644 blob 6921c44db16f1c8b89523dff0ef232d452eeb9dd	mill/notes.md

$ git cat-file -p HEAD:mill
100644 blob 6921c44db16f1c8b89523dff0ef232d452eeb9dd	notes.md
```

Mode, type, object name, and the entry's name. `040000` is a directory, `100644` an ordinary file, `100755` an executable, `120000` a symbolic link, `160000` a submodule — those are all the modes Git has.

`git ls-tree` is the same information with options: `-l` adds the size (trees have none, so they get a hyphen), `-r` recurses so you see the leaves instead of the directories, and a path argument shows a subtree directly.

The key thing is that a tree holds names and a subtree is just another tree object. The name `mill` exists only in the parent tree; the `mill` tree itself has no idea what it is called. That is why moving a directory changes exactly one tree entry and nothing underneath it.

## A blob

```console runnable
$ git cat-file -p HEAD:hours.md
The yard opens at five.
The gate is locked at nine.

$ git rev-parse HEAD:hours.md
341920d72e9e1ea3d81eab8956ace8100e201cb9

$ git cat-file -s HEAD:hours.md
52

$ git cat-file -p HEAD~1:hours.md
The yard opens at five.

$ git rev-parse HEAD~1:hours.md
a73183460a2c58182234890e77c181ef946c474f

$ git rev-parse HEAD:mill/notes.md HEAD~1:bakery/rota.md
6921c44db16f1c8b89523dff0ef232d452eeb9dd
6fcb3fa9811daf40a18595ff4b46c871736abc7f
```

The blob is the contents and only the contents. `HEAD:hours.md` and `HEAD~1:hours.md` are different objects because the file changed; each is stored whole, and the packing that makes that affordable is in [[packs-and-performance]].

The blob has no name, no mode and no timestamp. Two files with identical contents in different directories are *the same object*, stored once — which is why `git rev-parse` on two different paths will sometimes print the same hash, and why adding a thousand copies of the same file costs one blob.

## A tag, and a tag that is not an object

```console runnable
$ git cat-file -t v1
tag

$ git cat-file -p v1
object 9a5a9ab814ec89ad0465b12be3ceddf6a820f0c5
type commit
tag v1
tagger Day Baker <day@yard.example> 1788246000 +0000

the first season

$ git rev-parse v1 v1^{commit}
eb76d63e98c0b73302d4e6348dfa91ca660a9bff
9a5a9ab814ec89ad0465b12be3ceddf6a820f0c5

$ git cat-file -t season-one
commit

$ git for-each-ref refs/tags
dee3c4609df25e87ed0ff9e0ba43492be62b50b2 commit	refs/tags/season-one
eb76d63e98c0b73302d4e6348dfa91ca660a9bff tag	refs/tags/v1

$ cat .git/refs/tags/season-one .git/refs/tags/v1
dee3c4609df25e87ed0ff9e0ba43492be62b50b2
eb76d63e98c0b73302d4e6348dfa91ca660a9bff
```

`v1` is an annotated tag: a real object, 138 bytes, with its own hash, naming the commit it points at along with a tagger and a message. `v1^{commit}` is how you ask for the commit at the end of that pointer.

`season-one` is a lightweight tag, and `git cat-file -t` says `commit` — because there is no tag object at all. A lightweight tag is a file under `.git/refs/tags` containing a commit's name, and that is the whole of it.

`git for-each-ref` shows the difference in one line each: `refs/tags/v1` points at an object of type `tag`, `refs/tags/season-one` at a `commit`. Signing attaches to the annotated kind, which is why [[signing-and-releases]] insists on it.

## What is actually on the disk

```console runnable
$ git rev-parse HEAD:hours.md
341920d72e9e1ea3d81eab8956ace8100e201cb9

$ ls -l .git/objects/34
total 4
-r--r--r-- 1 learner learner 62 Oct 20 16:13 1920d72e9e1ea3d81eab8956ace8100e201cb9

$ python3 -c "import zlib,sys;print(repr(zlib.decompress(open(sys.argv[1],chr(114)+chr(98)).read())))" .git/objects/34/1920d72e9e1ea3d81eab8956ace8100e201cb9
b'blob 52\x00The yard opens at five.\nThe gate is locked at nine.\n'

$ printf "blob 52\\0The yard opens at five.\\nThe gate is locked at nine.\\n" | sha1sum
341920d72e9e1ea3d81eab8956ace8100e201cb9  -
```

Here is the whole storage format, in one line of output.

A loose object is a file at `.git/objects/<first two characters>/<the other thirty-eight>`, holding the zlib-compressed bytes of: the type, a space, the length in bytes, a NUL byte, and then the content. That is it. The file is read-only, because an object never changes.

And the name is the SHA-1 of exactly those uncompressed bytes — header included. `sha1sum` on the same bytes prints the same forty characters Git did, which is the whole of content addressing: the name is not assigned, it is computed, so two people who write the same content get the same object without talking to each other.

(The repository here uses SHA-1. A repository created with `--object-format=sha256` computes the same header the same way through a different hash, and the object names come out a different length; that is the subject of a later lesson in this module.)

## Making a blob

Now the other direction. Everything from here on builds a commit without `git add` and without `git commit`.

```console runnable
$ printf "The orchard is quiet.\n" | git hash-object --stdin
825c5372092a85d1a3d1192995cf86feda34546a

$ git count-objects -v | head -2
count: 11
size: 44

$ printf "The orchard is quiet.\n" | git hash-object -w --stdin
825c5372092a85d1a3d1192995cf86feda34546a

$ git count-objects -v | head -2
count: 12
size: 48

$ git cat-file -p 825c5372092a85d1a3d1192995cf86feda34546a
The orchard is quiet.

$ git cat-file -t 825c5372092a85d1a3d1192995cf86feda34546a
blob
```

`git hash-object --stdin` computes the name and prints it, changing nothing: the object count is still eleven. With `-w` it also writes the object, and the count goes to twelve.

The object is now in the repository, reachable from nothing at all. That is a perfectly legal state — it is where every `git add` leaves its blob until a commit arrives, and [[index-and-tree-plumbing]] is that side of the story.

## Making a tree

A tree is built from a listing in exactly the format `git ls-tree` prints: mode, space, type, space, object name, a **tab**, and the entry name.

```console runnable
$ printf "100644 blob 825c5372092a85d1a3d1192995cf86feda34546a\torchard.md\n" > ../scratch/tree.txt

$ cat -A ../scratch/tree.txt
100644 blob 825c5372092a85d1a3d1192995cf86feda34546a^Iorchard.md$

$ git mktree < ../scratch/tree.txt
5c65f31d9c98ea266b8f44e850137aecbf51c192

$ git cat-file -p 5c65f31d9c98ea266b8f44e850137aecbf51c192
100644 blob 825c5372092a85d1a3d1192995cf86feda34546a	orchard.md

$ git cat-file -t 5c65f31d9c98ea266b8f44e850137aecbf51c192
tree
```

`cat -A` shows the tab as `^I` and the end of the line as `$`. That tab is the part people get wrong; a space there produces `fatal: input format error`.

`git mktree` read one entry and wrote a tree object. It checked that the object named exists and that the mode is a legal one, and it computed the name from the result — so building the same listing twice gives the same tree, and building it in a different order gives the same tree too, because `mktree` sorts.

## Trees inside trees

```console runnable
$ git rev-parse HEAD:mill
893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937

$ printf "040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937\tmill\n100644 blob 825c5372092a85d1a3d1192995cf86feda34546a\torchard.md\n" > ../scratch/tree2.txt

$ git mktree < ../scratch/tree2.txt
f995af37fac5f344b58888da0b44ed949417678e

$ git ls-tree -r f995af37fac5f344b58888da0b44ed949417678e
100644 blob 6921c44db16f1c8b89523dff0ef232d452eeb9dd	mill/notes.md
100644 blob 825c5372092a85d1a3d1192995cf86feda34546a	orchard.md
```

The second tree has two entries: a blob, and the `mill` tree that already exists in the repository. Nothing was copied. `git ls-tree -r` walks into it and finds `mill/notes.md`, a file this new tree has never seen and now contains.

This is the deduplication that makes Git's storage work. A commit that changes one file in one directory of a large repository writes a new blob, a new tree for that directory, and new trees along the path to the root — everything else is reused by name, because an unchanged directory has an unchanged hash.

## Making a commit

```console runnable
$ GIT_AUTHOR_DATE="2026-09-03T07:00:00+00:00" GIT_COMMITTER_DATE="2026-09-03T07:00:00+00:00" git commit-tree 5c65f31d9c98ea266b8f44e850137aecbf51c192 -p HEAD -m "book: an orchard, by hand"
50290010b0993a376164a5b680bbd09726563498

$ git cat-file -p 50290010b0993a376164a5b680bbd09726563498
tree 5c65f31d9c98ea266b8f44e850137aecbf51c192
parent dee3c4609df25e87ed0ff9e0ba43492be62b50b2
author Day Baker <day@yard.example> 1788418800 +0000
committer Day Baker <day@yard.example> 1788418800 +0000

book: an orchard, by hand

$ git log --oneline 50290010b0993a376164a5b680bbd09726563498
5029001 book: an orchard, by hand
dee3c46 book: the gate and the mill
9a5a9ab book: the opening page

$ git branch --all
* main

$ git log --oneline --all
dee3c46 book: the gate and the mill
9a5a9ab book: the opening page
```

`git commit-tree` takes a tree, any number of `-p` parents and a message, and writes a commit object. The author and committer come from the configuration, and the dates from the environment — set explicitly here so this lesson's hash matches yours.

The commit exists. `git log` walks it and finds the real history behind it, because its parent is the branch tip. And `git branch --all` does not mention it, `git log --all` does not show it: nothing points at it, so by every ordinary measure it is not there.

## Making it reachable

```console runnable
$ git update-ref refs/heads/orchard 50290010b0993a376164a5b680bbd09726563498

$ git branch --all
* main
  orchard

$ git log --oneline orchard
5029001 book: an orchard, by hand
dee3c46 book: the gate and the mill
9a5a9ab book: the opening page

$ git show --stat orchard | head -8
commit 50290010b0993a376164a5b680bbd09726563498
Author: Day Baker <day@yard.example>
Date:   Thu Sep 3 07:00:00 2026 +0000

    book: an orchard, by hand

 bakery/rota.md | 1 -
 hours.md       | 2 --

$ cat .git/refs/heads/orchard
50290010b0993a376164a5b680bbd09726563498
```

`git update-ref` writes an object name into a ref, and the ref is forty characters in a file. That one write is the difference between an object nobody can find and a branch.

`git show --stat` is worth reading closely: against its parent, this commit *deletes* `hours.md` and `bakery/rota.md`, because the tree we built has one entry and a commit's tree is the complete state of the project, not a change to it. Checking the branch out proves it: `orchard.md` and nothing else.

That is the last misconception this lesson is for. A commit does not record a change. It records a whole tree, and the change you see in `git show` is computed, every time, by comparing that tree with its parent's.

## What is left over

```console runnable
$ git count-objects -v | head -2
count: 15
size: 60

$ git fsck --unreachable
unreachable tree f995af37fac5f344b58888da0b44ed949417678e

$ git switch -q orchard && ls
orchard.md

$ git switch -q main && ls
bakery
hours.md
mill
```

Fifteen objects now: the eleven we started with, plus the blob, two trees and the commit we made.

`git fsck --unreachable` names the one piece of litter: the second tree, the one with `mill` in it, which nothing points at because we never made a commit from it. The orphan blob and the first tree are not listed, because the commit on `orchard` reaches both. Unreachable objects are not an error — they are the normal residue of any experiment — and what Git eventually does about them is garbage collection, which [[maintenance-and-integrity]] covers.

## Practice

```task
id: objects-read-the-history-by-hand
title: Read the history with cat-file alone
goal: |
  Work in `~/lab/git-internals/objects/book`.

  Using `git cat-file` and `git rev-parse` only — no `git log`, no `git show` — write three lines into `~/lab/git-internals/objects/answers.txt`: the object name of the tree belonging to the tip commit, the object name of that commit's parent, and the object name of the blob holding `hours.md` as it was in the parent commit.
hints:
  - '`git cat-file -p HEAD` prints the commit, and the first two lines are the two names you need.'
  - 'A path can be named with a revision: `<commit>:<path>`.'
  - 'Order matters: tree, parent, blob, one per line.'
checks:
  - name: Three lines, in order
    run: "cd /home/learner/lab/git-internals/objects && cat answers.txt"
    expect: |
      95131e0a08c745791c19c3b3201e815dcc38ec33
      9a5a9ab814ec89ad0465b12be3ceddf6a820f0c5
      a73183460a2c58182234890e77c181ef946c474f
  - name: The first is a tree
    run: "cd /home/learner/lab/git-internals/objects/book && git cat-file -t $(sed -n 1p ../answers.txt)"
    expect: "tree"
  - name: The second is a commit
    run: "cd /home/learner/lab/git-internals/objects/book && git cat-file -t $(sed -n 2p ../answers.txt)"
    expect: "commit"
  - name: And the third is the older version of the file
    run: "cd /home/learner/lab/git-internals/objects/book && git cat-file -p $(sed -n 3p ../answers.txt)"
    expect: "The yard opens at five."
setup: |
  OBJ_DIR=/home/learner/lab/git-internals/objects
  @include shared/objects-start.sh
solution: |
  cd ~/lab/git-internals/objects/book
  git cat-file -p HEAD
  git rev-parse HEAD^{tree} > ../answers.txt
  git rev-parse HEAD~1 >> ../answers.txt
  git rev-parse HEAD~1:hours.md >> ../answers.txt
  cat ../answers.txt
```

```task
id: objects-write-a-blob
title: Write a blob into the object store
goal: |
  Work in `~/lab/git-internals/objects-blob/book`.

  Write the single line `The orchard is quiet.` into the object store as a blob, without putting it in the index or in a commit, and without creating a file in the working tree. Then confirm the object is there by reading it back.
hints:
  - '`git hash-object` reads standard input with `--stdin`.'
  - 'Without `-w` it only computes the name.'
  - '`printf` is the way to get exactly one newline at the end; `echo` in some shells is less predictable.'
checks:
  - name: The object exists with the name its contents give it
    run: "cd /home/learner/lab/git-internals/objects-blob/book && git cat-file -t 825c5372092a85d1a3d1192995cf86feda34546a"
    expect: "blob"
  - name: And reads back correctly
    run: "cd /home/learner/lab/git-internals/objects-blob/book && git cat-file -p 825c5372092a85d1a3d1192995cf86feda34546a"
    expect: "The orchard is quiet."
  - name: It is a loose object on the disk
    run: "cd /home/learner/lab/git-internals/objects-blob/book && test -f .git/objects/82/5c5372092a85d1a3d1192995cf86feda34546a && echo loose"
    expect: "loose"
  - name: The working tree was left alone
    run: "cd /home/learner/lab/git-internals/objects-blob/book && git cat-file -e 825c5372092a85d1a3d1192995cf86feda34546a && git status --porcelain | wc -l"
    expect: "0"
setup: |
  OBJ_DIR=/home/learner/lab/git-internals/objects-blob
  @include shared/objects-start.sh
solution: |
  cd ~/lab/git-internals/objects-blob/book
  printf "The orchard is quiet.\n" | git hash-object -w --stdin
  git cat-file -t 825c5372092a85d1a3d1192995cf86feda34546a
  git cat-file -p 825c5372092a85d1a3d1192995cf86feda34546a
```

```task
id: objects-build-a-tree
title: Assemble a tree out of what is there
goal: |
  Work in `~/lab/git-internals/objects-tree/book`, where the blob `825c5372092a85d1a3d1192995cf86feda34546a` holding `The orchard is quiet.` has already been written.

  Build a tree with two entries: the existing `mill` subtree from the tip commit under the name `mill`, and that blob as an ordinary file called `orchard.md`. Write the listing you feed it into `~/lab/git-internals/objects-tree/listing.txt` so it can be checked.
hints:
  - 'The input format is exactly what `git ls-tree` prints: mode, type, object name, a tab, then the name.'
  - 'A directory entry has mode `040000` and type `tree`.'
  - 'The separator before the name is a tab, not spaces. `cat -A` will show you.'
checks:
  - name: The tree was written
    run: "cd /home/learner/lab/git-internals/objects-tree/book && git cat-file -t f995af37fac5f344b58888da0b44ed949417678e"
    expect: "tree"
  - name: It holds both entries
    run: "cd /home/learner/lab/git-internals/objects-tree/book && git ls-tree -r --name-only f995af37fac5f344b58888da0b44ed949417678e"
    expect: |
      mill/notes.md
      orchard.md
  - name: The subtree was reused, not rebuilt
    run: "cd /home/learner/lab/git-internals/objects-tree/book && git cat-file -p f995af37fac5f344b58888da0b44ed949417678e | sed -n 1p | cut -c1-53"
    expect: "040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937"
  - name: The listing has a tab before each name
    run: "cd /home/learner/lab/git-internals/objects-tree && grep -c \"$(printf '\\t')\" listing.txt"
    expect: "2"
setup: |
  OBJ_DIR=/home/learner/lab/git-internals/objects-tree
  @include shared/objects-start.sh
  cd /home/learner/lab/git-internals/objects-tree/book
  printf 'The orchard is quiet.\n' | git hash-object -w --stdin > /dev/null
solution: |
  cd ~/lab/git-internals/objects-tree/book
  git rev-parse HEAD:mill
  printf "040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937\tmill\n" > ../listing.txt
  printf "100644 blob 825c5372092a85d1a3d1192995cf86feda34546a\torchard.md\n" >> ../listing.txt
  cat -A ../listing.txt
  git mktree < ../listing.txt
  git ls-tree -r f995af37fac5f344b58888da0b44ed949417678e
```

```task
id: objects-commit-by-hand
title: Commit a tree and point a branch at it
goal: |
  Work in `~/lab/git-internals/objects-commit/book`, where the tree `f995af37fac5f344b58888da0b44ed949417678e` has already been built.

  Make a commit of that tree whose only parent is the current tip of `main` and whose message is exactly `book: an orchard, by hand`, then create a branch called `orchard` pointing at it. Do not use `git commit`, `git branch` or `git switch`.
hints:
  - '`git commit-tree <tree> -p <parent> -m <message>` prints the new commit name.'
  - 'A branch is a ref: there is a plumbing command that writes one.'
  - 'The full ref name is `refs/heads/orchard`.'
checks:
  - name: The branch exists and reaches three commits
    run: "cd /home/learner/lab/git-internals/objects-commit/book && git rev-list --count orchard"
    expect: "3"
  - name: Its tree is the one that was built
    run: "cd /home/learner/lab/git-internals/objects-commit/book && git cat-file -p orchard | sed -n 1p"
    expect: "tree f995af37fac5f344b58888da0b44ed949417678e"
  - name: Its parent is the tip of main
    run: "cd /home/learner/lab/git-internals/objects-commit/book && git cat-file -p orchard | sed -n 2p"
    expect: "parent dee3c4609df25e87ed0ff9e0ba43492be62b50b2"
  - name: And main did not move
    run: "cd /home/learner/lab/git-internals/objects-commit/book && git rev-parse --verify --quiet orchard >/dev/null && git rev-parse main"
    expect: "dee3c4609df25e87ed0ff9e0ba43492be62b50b2"
setup: |
  OBJ_DIR=/home/learner/lab/git-internals/objects-commit
  @include shared/objects-start.sh
  cd /home/learner/lab/git-internals/objects-commit/book
  printf 'The orchard is quiet.\n' | git hash-object -w --stdin > /dev/null
  printf '040000 tree 893ecbfb9e1d871fa535b4f9c03b2ad4bbefb937\tmill\n100644 blob 825c5372092a85d1a3d1192995cf86feda34546a\torchard.md\n' | git mktree > /dev/null
solution: |
  cd ~/lab/git-internals/objects-commit/book
  git commit-tree f995af37fac5f344b58888da0b44ed949417678e -p main -m "book: an orchard, by hand"
  git update-ref refs/heads/orchard $(git commit-tree f995af37fac5f344b58888da0b44ed949417678e -p main -m "book: an orchard, by hand")
  git log --oneline orchard
  git rev-parse main orchard
```

## Check yourself

```quiz
id: objects-what-holds-the-name
question: "A file is renamed from `hours.md` to `opening.md` with no change to its contents. Which objects are new in the commit that does it?"
options:
  - id: a
    text: "A new root tree, and any trees along the path; the blob is the same object under a different entry name"
    correct: true
  - id: b
    text: "A new blob, because the name is part of the blob"
  - id: c
    text: "A new blob and a new tree, because Git stores renames explicitly"
  - id: d
    text: "Nothing new; Git records the rename in the commit object"
explanation: |
  A blob holds contents and nothing else — no name, no mode, no path. The name lives in the tree entry that points at it, so a pure rename writes new trees and reuses the blob. Git never records a rename anywhere: `git log --follow` and the rename detection in `git diff` work it out afterwards by noticing the same blob under a new name.
```

```quiz
id: objects-loose-format
question: "You decompress `.git/objects/34/1920d…` and the first bytes are `blob 52\\x00`. What is the 52?"
options:
  - id: a
    text: "The length in bytes of the content that follows, and it is part of what the object name hashes"
    correct: true
  - id: b
    text: "The compressed size of the file on disk"
  - id: c
    text: "An internal version number for the loose object format"
  - id: d
    text: "The number of objects in this fan-out directory"
explanation: |
  The loose format is `<type> <length>\0<content>`, zlib-compressed, and the object's name is the hash of those uncompressed bytes including the header — which is why `printf 'blob 52\0…' | sha1sum` reproduces the name exactly. The compressed size, 62 bytes here, is what `ls -l` shows and is not hashed.
```

```quiz
id: objects-commit-tree-unreachable
question: "`git commit-tree` printed a commit name, but `git log --all` does not show it and `git branch` lists nothing new. What is wrong?"
options:
  - id: a
    text: "Nothing: the commit exists, and no ref points at it, so nothing finds it until one does"
    correct: true
  - id: b
    text: "The commit was written to the index and needs `git commit` to be finalised"
  - id: c
    text: "`commit-tree` only prints what the commit would be; `-w` writes it"
  - id: d
    text: "The commit is on a detached HEAD and needs checking out"
explanation: |
  Writing an object and making it findable are two separate acts. `commit-tree` does the first; `git update-ref refs/heads/<name> <commit>` does the second, and it is all `git branch` does either. Until then the commit is reachable only by typing its name, and `git fsck --unreachable` is where it will show up.
```

```quiz
id: objects-tree-is-the-whole-state
question: "You commit a tree with one entry, `orchard.md`, on top of a parent containing three files. `git show --stat` reports two deletions. Why?"
options:
  - id: a
    text: "A commit's tree is the complete state of the project; the diff against the parent is computed, and the two missing files are therefore deletions"
    correct: true
  - id: b
    text: "`git mktree` removed the files from the parent tree"
  - id: c
    text: "The two files were unreachable and got pruned"
  - id: d
    text: "`git show --stat` is comparing against the index, which still has them"
explanation: |
  Git stores snapshots, not changes. Every commit names one tree, and that tree is everything the project contains at that point; a file absent from it is absent from the project. The change you read in `git show` or `git log -p` does not exist until the command computes it by comparing two trees.
```
