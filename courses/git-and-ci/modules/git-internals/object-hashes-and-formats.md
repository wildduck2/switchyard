---
id: object-hashes-and-formats
title: "Object hashes and formats"
summary: "An object's name is `sha1sum` run over its type, its length, a NUL byte and its contents — this lesson proves it at a shell prompt, then runs `sha256sum` over the same bytes and keeps the number. The batch interfaces of `git cat-file` come next, then `--literally` writes an object Git itself calls bogus, and finally `git init --object-format=sha256` builds a repository where that remembered SHA-256 number is the blob's real name, and where a fetch from its SHA-1 twin is refused outright."
minutes: 90
objectives:
  - "Reproduce a blob's object name with `printf` and `sha1sum`"
  - "Compute the same object's SHA-256 name before any SHA-256 repository exists"
  - "Ask about many objects at once with `git cat-file --batch-check` and `--batch`"
  - "Choose fields with a `--batch-check=<format>` string"
  - "Issue `info` and `contents` requests with `git cat-file --batch-command`"
  - "Abbreviate and resolve object names with `git rev-parse --short=<n>`"
  - "Write a deliberately malformed object with `git hash-object --literally` and find it with `git fsck`"
  - "Create a SHA-256 repository with `git init --object-format=sha256` and read `git repo info object.format`"
sources:
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
  - title: "Git hash function transition"
    url: https://git-scm.com/docs/hash-function-transition
resources:
  - title: "git-init(1)"
    url: https://git-scm.com/docs/git-init
    kind: reference
    note: "`--object-format` and what it writes into the config."
  - title: "git-repo(1)"
    url: https://git-scm.com/docs/git-repo
    kind: reference
    note: "`object.format` without reading the config by hand."
---

## The name is a computation

Git does not assign names to objects. It computes them, from the object itself, with a formula short enough to carry in your head:

```text
<type> <length in bytes>\0<contents>
```

Hash those bytes and you have the object's name. That is the whole of content addressing, and everything else — deduplication, integrity, two people independently producing the same hash for the same file, a commit whose identity depends on its parent's — falls out of it.

The lab is a repository with one commit over two small files.

```console runnable
$ git log --oneline
b106677 book: the opening page

$ git cat-file --batch-all-objects --batch-check
59012685bdc60fd809a538600f98b4425da22c7f tree 73
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14
a73183460a2c58182234890e77c181ef946c474f blob 24
b1066779316fff25c211139e06839cdc4fd8b25d commit 179

$ wc -c hours.md bakery.md
24 hours.md
14 bakery.md
38 total
```

Four objects: a commit, a tree and two blobs, with sizes that match the files on disk exactly, because a blob is the contents and nothing else.

## Doing it by hand

```console runnable
$ git rev-parse HEAD:bakery.md
6fcb3fa9811daf40a18595ff4b46c871736abc7f

$ git cat-file -s HEAD:bakery.md
14

$ printf "blob 14\0Bread at six.\n" | sha1sum
6fcb3fa9811daf40a18595ff4b46c871736abc7f  -

$ printf "Bread at six.\n" | git hash-object --stdin
6fcb3fa9811daf40a18595ff4b46c871736abc7f
```

Four lines, one claim. `bakery.md` is 14 bytes, Git calls its blob `6fcb3fa9…`, and `printf 'blob 14\0Bread at six.\n' | sha1sum` prints the same forty characters. No Git was involved in the third command: a shell, a `printf` and the ordinary SHA-1 program produced an object name.

`git hash-object --stdin` does exactly that computation and nothing else — it does not look in the repository, it does not write anything without `-w`, and it would print the same name in an empty directory.

## The same bytes, a different function

```console runnable
$ printf "blob 14\0Bread at six.\n" | sha256sum
c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187  -
```

Keep that number. It is the SHA-256 of the same header and the same contents, there is no SHA-256 repository anywhere on this machine yet, and by the end of the lesson it will be an object's real name.

## Asking about many objects at once

Running `git cat-file -t` once per object means one process per object. The batch interfaces exist so that a script can ask thousands of questions down one pipe.

```console runnable
$ printf "HEAD\nHEAD^{tree}\nHEAD:bakery.md\n" | git cat-file --batch-check
b1066779316fff25c211139e06839cdc4fd8b25d commit 179
59012685bdc60fd809a538600f98b4425da22c7f tree 73
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14

$ printf "HEAD:bakery.md\n" | git cat-file --batch
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14
Bread at six.
```

`--batch-check` reads revisions on standard input and prints name, type and size for each. `--batch` prints the same header line and then the contents, followed by a blank line so the reader knows where each object ends.

```console runnable
$ git cat-file --batch-all-objects --batch-check='%(objecttype) %(objectsize) %(objectname)'
tree 73 59012685bdc60fd809a538600f98b4425da22c7f
blob 14 6fcb3fa9811daf40a18595ff4b46c871736abc7f
blob 24 a73183460a2c58182234890e77c181ef946c474f
commit 179 b1066779316fff25c211139e06839cdc4fd8b25d

$ printf 'HEAD\n' | git cat-file --batch-check='%(objectname) is a %(objecttype) of %(objectsize) bytes'
b1066779316fff25c211139e06839cdc4fd8b25d is a commit of 179 bytes
```

A format string picks the fields, in any order and with any text around them. `%(objectname)`, `%(objecttype)`, `%(objectsize)` and `%(objectsize:disk)` are the common ones, and `--batch-all-objects` replaces standard input with every object in the repository — the inventory command from earlier in this module, now with a shape you choose. This is the interface a tool written against Git should be using, rather than parsing the output of porcelain, as [[embedding-git]] goes into.

```console runnable
$ printf "info HEAD:bakery.md\ncontents HEAD:bakery.md\n" | git cat-file --batch-command
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14
6fcb3fa9811daf40a18595ff4b46c871736abc7f blob 14
Bread at six.
```

`--batch-command` is the version that takes verbs: `info` for the header, `contents` for the whole object, and `flush` when you are driving it interactively and need the answer now. One process, as many questions as you like, in whichever mode each one needs.

## Short names

```console runnable
$ git rev-parse --short HEAD
b106677

$ git rev-parse --short=4 HEAD
b106

$ git rev-parse --short=12 HEAD
b1066779316f

$ git rev-parse b10667
b1066779316fff25c211139e06839cdc4fd8b25d

$ git log --oneline --abbrev=12 -1
b1066779316f book: the opening page
```

An abbreviation is just a prefix: `git rev-parse --short` gives the length Git thinks is safe for this repository's size, `--short=<n>` gives exactly `<n>` characters, and any prefix long enough to be unambiguous can be typed wherever a full name can.

Git lengthens the default as a repository grows, because a prefix that is unique among four objects will not stay unique among four million. That is why log output in [[inspecting-history]] shows seven characters here and ten or twelve in a large project, and why a script should store full names and abbreviate only for display.

## An object Git refuses to make

```console runnable
$ cd /home/learner/lab/git-internals/hash

$ git init -q -b main scratch

$ cd scratch

$ printf "this is not a commit\n" | git hash-object -t commit --stdin
error: object fails fsck: missingTree: invalid format - expected 'tree' line
fatal: refusing to create malformed object

$ printf "this is not a commit\n" | git hash-object -t commit --literally --stdin -w
4976e67684f879287c6198c121965912a86ca2e5

$ git cat-file -t 4976e67684f879287c6198c121965912a86ca2e5
commit

$ git cat-file -p 4976e67684f879287c6198c121965912a86ca2e5
this is not a commit

$ git fsck
error: bogus commit object 4976e67684f879287c6198c121965912a86ca2e5
error: 4976e67684f879287c6198c121965912a86ca2e5: object could not be parsed: .git/objects/49/76e67684f879287c6198c121965912a86ca2e5
notice: No default references
```

`git hash-object -t commit` checks what you gave it before writing: `error: object fails fsck: missingTree: invalid format - expected 'tree' line`, then `fatal: refusing to create malformed object`, exit status 128. The check is a courtesy, added because people wrote broken objects by accident.

`--literally` turns it off. Now the object exists, Git reports its type as `commit` because the header says so, and prints its contents without complaint — the storage layer never parsed them. It is `git fsck` that notices, with `error: bogus commit object`, and exits 1.

The lesson in that is worth stating plainly: **the hash does not validate anything**. It proves the bytes are the bytes that were hashed, and nothing more. Structural correctness is a separate check, run by separate commands, which is why [[maintenance-and-integrity]] treats `git fsck` as its own job rather than something storage does for you.

## A repository that uses SHA-256

```console runnable
$ cd /home/learner/lab/git-internals/hash

$ git init -q -b main --object-format=sha256 yard256

$ cd yard256

$ cat .git/config
[extensions]
	objectformat = sha256
[core]
	repositoryformatversion = 1
	filemode = true
	bare = false
	logallrefupdates = true

$ git repo info --all
layout.bare=false
layout.shallow=false
object.format=sha256
references.format=files
```

`--object-format=sha256` writes two things into the config: `extensions.objectformat = sha256`, and `core.repositoryformatversion = 1` — the version number that tells an older Git "there is an extension here you may not understand; refuse rather than guess". `git repo info --all` reports `object.format=sha256` without your having to read the file.

```console runnable
$ git config set --local user.name "Day Baker"

$ git config set --local user.email day@yard.example

$ printf "The yard opens at five.\n" > hours.md

$ printf "Bread at six.\n" > bakery.md

$ git add hours.md bakery.md

$ GIT_AUTHOR_DATE=2026-09-01T07:00:00+00:00 GIT_COMMITTER_DATE=2026-09-01T07:00:00+00:00 git commit -q -m "book: the opening page"

$ git rev-parse HEAD:bakery.md
c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187

$ printf "Bread at six.\n" | git hash-object --stdin
c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187
```

The same two files, the same message, the same dates. And `bakery.md`'s blob is `c05c3735…` — the number `sha256sum` printed at the start of this lesson, before this repository existed.

That is the payoff. The rule did not change: type, space, length, NUL, contents. Only the function applied to those bytes did.

```console runnable
$ git cat-file --batch-all-objects --batch-check
6c9ff60aef03ee7ebfe18725332c2393afd54992afa978beacd2f6c8357c157a blob 24
7f6687869e830ad976e8db15741e8f42e99a62a0495767e848b0e5bc935c637d commit 203
a132f6d3cdac40402cfbb80f94021361b957d4177c0c6f336a0533bcc03f20cb tree 97
c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187 blob 14

$ ls .git/objects/c0
5c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187

$ git rev-parse --short HEAD
7f66878

$ git log --oneline
7f66878 book: the opening page
```

Everything else is the same shape with longer names: the same fan-out directories, the same four objects, the same seven-character abbreviation by default. The tree is 97 bytes against the SHA-1 tree's 73, because each of its two entries carries a 32-byte object name instead of a 20-byte one.

## The two cannot talk

```console runnable
$ git fetch ../book main
fatal: mismatched algorithms: client sha256; server sha1

$ cd ../book

$ git fetch ../yard256 main
fatal: mismatched algorithms: client sha1; server sha256
```

`fatal: mismatched algorithms: client sha256; server sha1`, exit status 128 — in both directions. There is no translation today: a repository is SHA-1 or SHA-256 for its whole life, and the two cannot fetch from each other, which [[hosting-and-transports]] has to take as given when you choose a format for a new project.

Interoperability is designed and partially built — the transition document in the sources is the plan — but it is not something you can use now. The practical advice is dull: use SHA-1 for anything that must exchange history with the world, and SHA-256 when a repository is self-contained and you want the stronger hash.

```console runnable
$ git -C /home/learner/lab/git-internals/hash/book rev-parse HEAD:bakery.md
6fcb3fa9811daf40a18595ff4b46c871736abc7f

$ git -C /home/learner/lab/git-internals/hash/yard256 rev-parse HEAD:bakery.md
c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187

$ git -C /home/learner/lab/git-internals/hash/book cat-file -p HEAD:bakery.md
Bread at six.

$ git -C /home/learner/lab/git-internals/hash/yard256 cat-file -p HEAD:bakery.md
Bread at six.
```

Same content, two names, two repositories that each think their name is the obvious one.

```console runnable
$ git -C /home/learner/lab/git-internals/hash/book cat-file -s HEAD^{tree}
73

$ git -C /home/learner/lab/git-internals/hash/yard256 cat-file -s HEAD^{tree}
97

$ git -C /home/learner/lab/git-internals/hash/book repo info object.format
object.format=sha1

$ git -C /home/learner/lab/git-internals/hash/yard256 repo info object.format
object.format=sha256
```

## Practice

```task
id: hash-name-it-by-hand
title: Compute an object name without Git
goal: |
  Work in `~/lab/git-internals/hash-byhand/book`.

  Work out the object name of the blob holding `hours.md` using nothing but `printf` and `sha1sum`, and write it into `~/lab/git-internals/hash-byhand/answers.txt` as the first line. Then ask Git for the same name and write its answer as the second line.
hints:
  - 'The bytes that are hashed are `blob`, a space, the length, a NUL byte, then the contents.'
  - '`wc -c` gives the length; `printf` writes a NUL with the escape for zero.'
  - '`sha1sum` prints the hash and a filename; `cut -d" " -f1` keeps the hash.'
checks:
  - name: Both lines are the blob's name
    run: "cd /home/learner/lab/git-internals/hash-byhand && cat answers.txt"
    expect: |
      a73183460a2c58182234890e77c181ef946c474f
      a73183460a2c58182234890e77c181ef946c474f
  - name: The two answers agree
    run: "cd /home/learner/lab/git-internals/hash-byhand && test -s answers.txt && test \"$(sed -n 1p answers.txt)\" = \"$(sed -n 2p answers.txt)\" && echo same"
    expect: "same"
  - name: And Git knows that object
    run: "cd /home/learner/lab/git-internals/hash-byhand/book && git cat-file -t $(sed -n 1p ../answers.txt)"
    expect: "blob"
  - name: With the size that went into the header
    run: "cd /home/learner/lab/git-internals/hash-byhand/book && git cat-file -s $(sed -n 1p ../answers.txt)"
    expect: "24"
setup: |
  HASH_DIR=/home/learner/lab/git-internals/hash-byhand
  @include shared/hash-start.sh
solution: |
  cd ~/lab/git-internals/hash-byhand/book
  wc -c hours.md
  printf "blob 24\0The yard opens at five.\n" | sha1sum | cut -d' ' -f1 > ../answers.txt
  printf "The yard opens at five.\n" | git hash-object --stdin >> ../answers.txt
  cat ../answers.txt
```

```task
id: hash-report-the-objects
title: Report every object with one command
goal: |
  Work in `~/lab/git-internals/hash-report/book`.

  Using a single `git cat-file` invocation with a format string, write one line per object — the type, a space, the size, nothing else — sorted, into `~/lab/git-internals/hash-report/objects.txt`. Then write the total of those sizes, the number alone, into `~/lab/git-internals/hash-report/total.txt`.
hints:
  - '`--batch-all-objects` replaces standard input with every object there is.'
  - 'A format string looks like `--batch-check=%(objecttype) %(objectsize)`; quote it.'
  - '`awk "{ s += \$2 } END { print s }"` adds a column up.'
checks:
  - name: One line per object, sorted
    run: "cd /home/learner/lab/git-internals/hash-report && cat objects.txt"
    expect: |
      blob 14
      blob 24
      commit 179
      tree 73
  - name: Two of them are blobs
    run: "cd /home/learner/lab/git-internals/hash-report && grep -c '^blob' objects.txt"
    expect: "2"
  - name: The sizes add up
    run: "cd /home/learner/lab/git-internals/hash-report && cat total.txt"
    expect: "290"
  - name: And the repository really holds four objects
    run: "cd /home/learner/lab/git-internals/hash-report/book && test -s ../objects.txt && git cat-file --batch-all-objects --batch-check | wc -l"
    expect: "4"
setup: |
  HASH_DIR=/home/learner/lab/git-internals/hash-report
  @include shared/hash-start.sh
solution: |
  cd ~/lab/git-internals/hash-report/book
  git cat-file --batch-all-objects --batch-check='%(objecttype) %(objectsize)' | sort > ../objects.txt
  cat ../objects.txt
  awk '{ s += $2 } END { print s }' ../objects.txt > ../total.txt
  cat ../total.txt
```

```task
id: hash-build-a-sha256-repo
title: Build the same repository with SHA-256
goal: |
  Work in `~/lab/git-internals/hash-256`.

  Create a repository called `yard256` whose objects are named with SHA-256, on a branch called `main`, with `Day Baker <day@yard.example>` as its identity. Put the same two files in it — `hours.md` holding `The yard opens at five.` and `bakery.md` holding `Bread at six.` — and commit them with the message `book: the opening page`.

  Then write the object name of `bakery.md`'s blob into `~/lab/git-internals/hash-256/sha256.txt`.
hints:
  - '`git init` takes `--object-format`.'
  - 'Both files are one line each, with a newline at the end.'
  - '`git rev-parse HEAD:<path>` names a blob by its path.'
checks:
  - name: The blob has its SHA-256 name
    run: "cd /home/learner/lab/git-internals/hash-256 && cat sha256.txt"
    expect: "c05c37357d3487c278f49b64dcfaa0055f6cac3fb92635d10f503f6bccce4187"
  - name: The repository really uses SHA-256
    run: "cd /home/learner/lab/git-internals/hash-256/yard256 && git repo info object.format"
    expect: "object.format=sha256"
  - name: The contents are right
    run: "cd /home/learner/lab/git-internals/hash-256/yard256 && git cat-file -p HEAD:bakery.md"
    expect: "Bread at six."
  - name: And the name is the hash of the header and the contents
    run: "cd /home/learner/lab/git-internals/hash-256 && test \"$(cat sha256.txt)\" = \"$(printf 'blob 14\\0Bread at six.\\n' | sha256sum | cut -d' ' -f1)\" && echo same"
    expect: "same"
setup: |
  HASH_DIR=/home/learner/lab/git-internals/hash-256
  @include shared/hash-start.sh
solution: |
  cd ~/lab/git-internals/hash-256
  git init -q -b main --object-format=sha256 yard256
  cd yard256
  git config set --local user.name "Day Baker"
  git config set --local user.email day@yard.example
  printf "The yard opens at five.\n" > hours.md
  printf "Bread at six.\n" > bakery.md
  git add hours.md bakery.md
  git commit -q -m "book: the opening page"
  git rev-parse HEAD:bakery.md > ../sha256.txt
  cat ../sha256.txt
```

```task
id: hash-they-cannot-talk
title: Show that the two formats cannot exchange history
goal: |
  Work in `~/lab/git-internals/hash-both`, which holds `book` with SHA-1 objects and `yard256` with SHA-256 objects.

  Try to fetch `main` from each into the other, and capture what Git says. Put the message from the attempt made inside `book` into `~/lab/git-internals/hash-both/mismatch.txt`, and the message from the attempt made inside `yard256` into `~/lab/git-internals/hash-both/mismatch256.txt`. One line each, and do not add a remote to either repository.
hints:
  - '`git fetch <path> <branch>` fetches without configuring a remote.'
  - 'The message is on standard error; `2>` redirects it.'
  - 'Run one attempt from inside each repository, so the client and server roles swap.'
checks:
  - name: The SHA-1 side's message
    run: "cd /home/learner/lab/git-internals/hash-both && cat mismatch.txt"
    expect: "fatal: mismatched algorithms: client sha1; server sha256"
  - name: The SHA-256 side's message
    run: "cd /home/learner/lab/git-internals/hash-both && cat mismatch256.txt"
    expect: "fatal: mismatched algorithms: client sha256; server sha1"
  - name: Nothing was fetched
    run: "cd /home/learner/lab/git-internals/hash-both && test -s mismatch.txt && git -C book cat-file --batch-all-objects --batch-check | wc -l"
    expect: "4"
  - name: And no remote was added
    run: "cd /home/learner/lab/git-internals/hash-both && test -s mismatch256.txt && git -C yard256 remote | wc -l"
    expect: "0"
setup: |
  HASH_DIR=/home/learner/lab/git-internals/hash-both
  HASH_STAGE=both
  @include shared/hash-start.sh
solution: |
  cd ~/lab/git-internals/hash-both/book
  git fetch ../yard256 main 2> ../mismatch.txt
  cd ../yard256
  git fetch ../book main 2> ../mismatch256.txt
  cat ../mismatch.txt ../mismatch256.txt
```

## Check yourself

```quiz
id: hash-what-is-hashed
question: "Two files in different repositories hold exactly the same bytes. What are their blob names?"
options:
  - id: a
    text: "Identical, as long as both repositories use the same hash function — the name depends only on the type, the length and the contents"
    correct: true
  - id: b
    text: "Different, because the hash includes the file's path"
  - id: c
    text: "Different, because the hash includes the repository's identity"
  - id: d
    text: "Identical only if both files were committed by the same author"
explanation: |
  The hashed bytes are `<type> <length>\0<contents>` and nothing else — no path, no author, no repository, no timestamp. That is what lets two people who have never met produce the same object, what makes a fetch able to say "I already have that one", and what makes `printf … | sha1sum` reproduce Git's answer exactly.
```

```quiz
id: hash-literally
question: "`git hash-object -t commit --literally` wrote an object whose contents are the line `this is not a commit`. What is wrong with the object?"
options:
  - id: a
    text: "Nothing, as far as storage is concerned: its name is the hash of its bytes. It is invalid as a commit, which is what `git fsck` reports"
    correct: true
  - id: b
    text: "Its hash is wrong, because the contents do not parse"
  - id: c
    text: "It was written to the index rather than the object store"
  - id: d
    text: "Nothing at all; `git fsck` accepts it because the header says `commit`"
explanation: |
  Storage and meaning are separate layers. The object store takes a type, a length and some bytes, computes a name and writes a file — it never parses the contents. Everything that cares what a commit looks like, from `git log` to `git fsck`, is above that layer, which is why the write succeeds and the structural check later fails.
```

```quiz
id: hash-sha256-same-rule
question: "You compute `printf 'blob 14\\0Bread at six.\\n' | sha256sum` on a machine with no SHA-256 repository. Later you create one and commit that file. What is the blob's name?"
options:
  - id: a
    text: "Exactly the number `sha256sum` printed — the rule is the same, only the hash function differs"
    correct: true
  - id: b
    text: "A different number, because Git salts SHA-256 names with the repository's format version"
  - id: c
    text: "A SHA-1 name, because the blob content is converted before hashing"
  - id: d
    text: "Unpredictable, because SHA-256 names include the commit date"
explanation: |
  The header is built the same way, the contents are the same bytes, and only the function applied to them changes. That is the whole of the SHA-256 work from a user's point of view — the names are 64 characters instead of 40, trees are correspondingly larger, and nothing about the model moves.
```

```quiz
id: hash-mismatched-algorithms
question: "`git fetch` between a SHA-1 and a SHA-256 repository fails with `mismatched algorithms`. What is the fix?"
options:
  - id: a
    text: "There is none today: pick one format per repository and keep it; interoperability is designed but not usable yet"
    correct: true
  - id: b
    text: "Fetch with `--no-verify-objects`, which skips the name check"
  - id: c
    text: "Convert the client with `git init --object-format` in the existing repository"
  - id: d
    text: "Use a bundle instead of a fetch; bundles are format-neutral"
explanation: |
  Every name in the history — every tree entry, every parent line — is written in one algorithm, so exchanging history means translating all of it, which is what the hash function transition document specifies and what Git cannot yet do. A repository's format is chosen at `git init` or `git clone` time and is effectively permanent, so choose SHA-1 for anything that must exchange history with other people.
```
