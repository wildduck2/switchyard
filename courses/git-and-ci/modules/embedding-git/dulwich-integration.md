---
id: dulwich-integration
title: "Dulwich"
summary: "Dulwich is Git reimplemented in Python: no subprocess, no C library, just the object format, the pack format and the wire protocol written out again. Working with it is the clearest way to see that a repository is a content-addressed store with some files pointing into it, because the library hands you the objects themselves. This lesson opens the same fixture Git opens, walks its trees, writes a blob, a tree and a commit by hand, moves a branch, fetches from a local bare repository, and then checks every result with Git — including the places where the two disagree."
minutes: 110
objectives:
  - "Open a repository with `dulwich.repo.Repo` and read `head()`, `get_refs()` and a commit's fields"
  - "Walk a tree object and read a blob, and match the result against `git ls-tree`"
  - "Write a blob, a tree and a commit with the object API and move a branch by assigning to `refs`"
  - "Explain why Git reports a dirty index after a library writes a commit, and repair it"
  - "Check whether a library runs hooks, by making a hook refuse"
  - "Fetch from a local bare repository and say exactly which refs a fetch does and does not update"
  - "Name three places where Dulwich's wording differs from Git's for the same fact"
sources:
  - title: "Dulwich"
    url: https://www.dulwich.io/
  - title: "Dulwich API: dulwich.repo"
    url: https://www.dulwich.io/docs/api/dulwich.repo.html
  - title: "Dulwich API: dulwich.porcelain"
    url: https://www.dulwich.io/docs/api/dulwich.porcelain.html
resources:
  - title: "Dulwich tutorial"
    url: https://www.dulwich.io/docs/tutorial/
    kind: guide
    note: "The object store and porcelain chapters cover the same ground as this lesson."
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
    kind: reference
    note: "The format Dulwich had to reimplement in order to fetch at all."
---

## Two repositories and a library

```console runnable
$ ls; ls tools
origin.git
tools
work
differences.py
fetch-from.py
inspect-repo.py
pre-commit
read-docs.py
try-hook.py
walk-tree.py
write-commit.py

$ python3 -c "import dulwich; print(dulwich.__version__)"
(1, 1, 0)

$ git -C work log --oneline; git -C origin.git log --oneline main
13aa216 the first import
c360093 a commit from upstream
13aa216 the first import
```

A bare repository standing in for a server, a clone called `work`, and a `tools` directory of short Python programs. The bare side is one commit ahead, which is what the fetch at the end of the lesson is for.

Dulwich is version 1.1.0 here and it is pure Python with no bindings: the object format, the pack format, the index format and the smart protocol are all written out again in Python. That is the interesting thing about it. A library with bindings tells you very little about Git, because the understanding stays inside the C. A reimplementation has to expose the model to use it at all.

## Opening the same repository

```console runnable
$ cat tools/inspect-repo.py
"""Open a repository with Dulwich and read what Git would read."""

import sys

from dulwich.repo import Repo

with Repo(sys.argv[1]) as r:
    head = r.head()
    print("HEAD           ", head.decode())
    for name, sha in sorted(r.get_refs().items()):
        print("ref            ", name.decode(), sha.decode()[:12])

    commit = r[head]
    print("object type    ", commit.type_name.decode())
    print("tree           ", commit.tree.decode())
    print("parents        ", [p.decode()[:12] for p in commit.parents])
    print("author         ", commit.author.decode())
    print("author time    ", commit.author_time, "zone", commit.author_timezone)
    print("message        ", repr(commit.message))

$ python3 tools/inspect-repo.py work
HEAD            13aa2163a74dc3c1219fb0d0cffed07fc0b01ce3
ref             HEAD 13aa2163a74d
ref             refs/heads/main 13aa2163a74d
ref             refs/remotes/origin/main 13aa2163a74d
object type     commit
tree            37359062f7d33f34b32f8e8ee1b50bda24238acc
parents         []
author          J Lerner <jl@example.invalid>
author time     1789030800 zone 0
message         b'the first import\n'

$ git -C work rev-parse HEAD; git -C work cat-file -p HEAD
13aa2163a74dc3c1219fb0d0cffed07fc0b01ce3
tree 37359062f7d33f34b32f8e8ee1b50bda24238acc
author J Lerner <jl@example.invalid> 1789030800 +0000
committer J Lerner <jl@example.invalid> 1789030800 +0000

the first import
```

`Repo` takes a path and is a context manager, which matters more than it looks: the object store holds open file handles for pack files, and a long-running process that opens repositories without closing them runs out of descriptors.

`head()` returns the object id of HEAD as a forty-byte ASCII string — bytes, not text, and the same convention runs through the whole library. Every id, every reference name, every path and every commit message is bytes, for exactly the reason the previous lesson gave: these things are not text until somebody decides what encoding they are in.

`get_refs()` is the whole reference namespace as a dictionary, with no distinction between a loose file and a packed entry. `r[sha]` looks an object up by id and gives you a typed object back, and here the commit's fields are the lines of the commit object with the parsing done: `tree` and `parents` as ids, `author` as the raw byte string, `author_time` as a Unix timestamp, `author_timezone` as an offset in seconds.

Compare with `git cat-file -p HEAD` underneath. The same seven fields in the same order, because there is only one commit object and both programs are reading it.

## Walking a tree

```console runnable
$ cat tools/walk-tree.py
"""Walk a tree object, and read a blob out of it."""

import sys

from dulwich.repo import Repo

with Repo(sys.argv[1]) as r:
    tree = r[r[r.head()].tree]
    for entry in tree.items():
        print("%s %-12s %s" % (oct(entry.mode)[2:], entry.path.decode(), entry.sha.decode()))

    mode, sha = tree[b"core.txt"]
    print()
    print("core.txt is blob", sha.decode())
    print("its bytes:", repr(r[sha].data))
    print("objects in the store:", len(list(r.object_store)))

$ python3 tools/walk-tree.py work
100644 core.txt     fbbee861521bd5355538b096fa3998541cd33909
40000 docs         e958723d91d4d067ace5d4b9538d767a2bc25e6a

core.txt is blob fbbee861521bd5355538b096fa3998541cd33909
its bytes: b'alpha\nbeta\n'
objects in the store: 5

$ git -C work ls-tree HEAD; git -C work cat-file blob HEAD:core.txt
100644 blob fbbee861521bd5355538b096fa3998541cd33909	core.txt
040000 tree e958723d91d4d067ace5d4b9538d767a2bc25e6a	docs
alpha
beta
```

A tree's entries are name, mode and object id, and `tree.items()` gives them in Git's sort order. The modes print as octal with `oct()`, and `git ls-tree` shows the same numbers with a leading zero on the directory — the first of the small formatting differences this lesson collects.

Indexing a tree by name gives `(mode, sha)`, and looking that id up in the repository gives the blob, whose `data` is the file's bytes exactly as committed. No working tree is involved; this is the committed content, which is why a library can read a repository that has no checkout at all.

`len(list(r.object_store))` is every object the repository holds, loose and packed together: five, for two commits' worth of content. [[git-internals]] is where the four object types are taken apart; this is the same model with a Python API in front of it.

## Writing a commit by hand

```console runnable
$ cat tools/write-commit.py
"""Write a blob, a tree and a commit by hand, and move the branch."""

import sys

from dulwich.objects import Blob, Commit, Tree
from dulwich.repo import Repo

WHEN = 1789117200          # a fixed timestamp, so the ids below are yours too
WHO = b"J Lerner <jl@example.invalid>"

with Repo(sys.argv[1]) as r:
    blob = Blob.from_string(b"alpha\nbeta\ngamma\n")
    r.object_store.add_object(blob)
    print("blob  ", blob.id.decode())

    tree = Tree()
    for entry in r[r[r.head()].tree].items():
        tree.add(entry.path, entry.mode, entry.sha)
    tree.add(b"core.txt", 0o100644, blob.id)
    r.object_store.add_object(tree)
    print("tree  ", tree.id.decode())

    commit = Commit()
    commit.tree = tree.id
    commit.parents = [r.head()]
    commit.author = commit.committer = WHO
    commit.author_time = commit.commit_time = WHEN
    commit.author_timezone = commit.commit_timezone = 0
    commit.encoding = b"UTF-8"
    commit.message = b"a commit written by a library\n"
    r.object_store.add_object(commit)
    print("commit", commit.id.decode())

    r.refs[b"refs/heads/main"] = commit.id
    print("refs/heads/main now points at", r.refs[b"refs/heads/main"].decode()[:12])

$ python3 tools/write-commit.py work
blob   85c30401ce288f253613cb07ee32e62128089caa
tree   7f30b47094e413643db1cb610bc3a497ea9b731a
commit 528a97dba6221748b87572fb9cec8c795c2ee300
refs/heads/main now points at 528a97dba622

$ git -C work log --oneline
528a97d a commit written by a library
13aa216 the first import

$ git -C work cat-file -p HEAD
tree 7f30b47094e413643db1cb610bc3a497ea9b731a
parent 13aa2163a74dc3c1219fb0d0cffed07fc0b01ce3
author J Lerner <jl@example.invalid> 1789117200 +0000
committer J Lerner <jl@example.invalid> 1789117200 +0000
encoding UTF-8

a commit written by a library

$ git -C work fsck; print "fsck $?"
fsck 0
```

Three objects and one reference assignment, which is all a commit is.

The blob is the new file content. `add_object` writes it into the store and the id comes back, and it is the same id Git would compute, because the id is a hash of the content with its header and there is nothing to disagree about.

The tree is copied from the old one entry by entry, with `core.txt` replaced. A tree is immutable, so there is no editing — a changed directory is a new tree object, and a changed file deep in a hierarchy means a new tree for every directory above it.

The commit carries the tree, the parent, the author and committer as byte strings, two timestamps and two timezone offsets. The timestamp is pinned so the ids are reproducible. Then `r.refs[b"refs/heads/main"] = commit.id` moves the branch, which is a one-line write to a file.

Git reads all of it without complaint: the log shows the new commit, `cat-file -p` shows the fields including the `encoding` header the script set, and `git fsck` exits 0 with nothing to say. The object format is a format, not an implementation detail.

## What a library does not do for you

```console runnable
$ git -C work status --short
M  core.txt

$ git -C work diff --stat HEAD
 core.txt | 1 -
 1 file changed, 1 deletion(-)

$ git -C work reset -q --hard HEAD; git -C work status --short | wc -l; cat work/core.txt
0
alpha
beta
gamma
```

And here is the bill. `git status` reports `core.txt` as staged-modified, which is confusing until you see what happened: the branch moved to a commit whose tree has the new content, but the index and the working tree still hold the old. Git is comparing three things, two of which the script never touched.

That is not a Dulwich bug. Writing objects and moving a reference is one job; maintaining the index and the working tree is a different one, and `porcelain.commit` does the second as well. The low-level API is deliberately only the first, because the whole point of using it on a bare repository is that there is nothing else to maintain.

`git reset --hard HEAD` brings the index and the working tree into line with the branch, and the file on disk is the new content — the content that has been in the object store since the first line of the script.

The rule to carry away: anything that writes to a repository with a working tree has to say what it did to the index, and anything that does not say has not done it.

## Does it run the hooks?

```console runnable
$ cat tools/pre-commit
#!/bin/sh
# A hook that always refuses, so that both Git and the library have to
# decide what to do about it.
echo "the pre-commit hook refuses" >&2
exit 1

$ cp tools/pre-commit work/.git/hooks/pre-commit

$ printf "delta\n" >> work/core.txt; git -C work add core.txt; git -C work commit -m "a commit git tries to make"; print "git $?"
the pre-commit hook refuses
git 1

$ cat tools/try-hook.py
"""Ask Dulwich to commit in a repository whose pre-commit hook refuses."""

import sys

from dulwich import porcelain

try:
    oid = porcelain.commit(
        sys.argv[1],
        message=b"a commit the hook should stop",
        author=b"J Lerner <jl@example.invalid>",
        committer=b"J Lerner <jl@example.invalid>",
    )
    print("dulwich committed", oid.decode()[:12])
except Exception as exc:
    print("dulwich raised", type(exc).__name__ + ":", exc)

$ python3 tools/try-hook.py work
the pre-commit hook refuses
dulwich raised CommitError: Hook pre-commit exited with non-zero status 1

$ rm -f work/.git/hooks/pre-commit; git -C work reset -q --hard HEAD
```

This is the question to ask of every Git library, and the answer changes between versions, so ask it of the version you have rather than the one in the blog post.

The hook here refuses everything. Git runs it, reports what it printed, and exits 1 with no commit made. Then the same repository, the same hook, and `porcelain.commit`: Dulwich runs it too, and turns the refusal into a `CommitError` naming the hook and its status.

That is worth knowing in both directions. If you were relying on a library to bypass a hook, it does not. If you were worried that a library would quietly skip your `pre-commit` checks, this one does not do that either. [[hooks-and-policy]] is where the hooks themselves are written; the point here is that running them is a library's decision, and a decision you have to verify.

## Fetching, and what a fetch leaves alone

```console runnable
$ cat tools/fetch-from.py
"""Fetch from a local bare repository, and see what fetching does not do."""

import os
import sys

from dulwich import porcelain
from dulwich.porcelain import NoneStream
from dulwich.repo import Repo

repo_path, remote_path = sys.argv[1], sys.argv[2]

with Repo(repo_path) as r:
    print("origin/main before:", r.refs[b"refs/remotes/origin/main"].decode()[:12])

    try:
        porcelain.fetch(r, "origin", errstream=NoneStream())
    except Exception as exc:
        print("by remote name:    ", type(exc).__name__ + ":", str(exc).splitlines()[0])

    result = porcelain.fetch(r, os.path.abspath(remote_path), errstream=NoneStream())
    for name, sha in sorted(result.refs.items()):
        print("the remote offers  ", name.decode(), sha.decode()[:12])

    wanted = result.refs[b"refs/heads/main"]
    print("object in the store:", wanted in r.object_store)
    print("origin/main after: ", r.refs[b"refs/remotes/origin/main"].decode()[:12])

    r.refs[b"refs/remotes/origin/main"] = wanted
    print("origin/main set to:", r.refs[b"refs/remotes/origin/main"].decode()[:12])

$ python3 tools/fetch-from.py work origin.git
origin/main before: 13aa2163a74d
by remote name:     NotGitRepository: No git repository was found at ../origin.git
the remote offers   HEAD c3600935e807
the remote offers   refs/heads/main c3600935e807
object in the store: True
origin/main after:  13aa2163a74d
origin/main set to: c3600935e807

$ git -C work log --oneline origin/main
c360093 a commit from upstream
13aa216 the first import

$ git -C work rev-parse origin/main HEAD
c3600935e80709e77572fbb6a870851c006a722a
528a97dba6221748b87572fb9cec8c795c2ee300
```

Three findings in one program.

The first is a trap. `porcelain.fetch(r, "origin")` resolves the remote's configured URL, which is the relative path `../origin.git`, and then opens it relative to the *process's* working directory rather than the repository's. From anywhere but the repository's parent, that is the wrong directory and the error is `NotGitRepository`. Passing an absolute path works. A library that takes a repository as an argument has to be asked, every time, which directory its relative paths are relative to.

The second is that the fetch works: the result lists the refs the remote offered with their ids, and the objects for them are in the local store afterwards, which `wanted in r.object_store` confirms.

The third is the one that bites. `refs/remotes/origin/main` has not moved. Dulwich's fetch transfers objects and tells you what the remote has; updating your remote-tracking refs is left to you, because the library does not presume to know your refspec. One assignment does it, and then Git sees the upstream commit on `origin/main` exactly as if `git fetch` had run.

Git's own fetch does both halves, which is why the second half is easy to forget. [[remotes-and-collaboration]] has what Git's refspecs do here.

## Three differences worth writing down

```console runnable
$ cat tools/differences.py
"""Three places where Dulwich words the same answer differently."""

import sys

from dulwich import porcelain

repo = sys.argv[1]

print("porcelain.ls_tree:")
porcelain.ls_tree(repo, b"HEAD", outstream=sys.stdout)

print()
print("porcelain.describe: ", porcelain.describe(repo))
print("porcelain.rev_parse:", porcelain.rev_parse(repo, "HEAD"))
print("porcelain.status:   ", porcelain.status(repo))

$ python3 tools/differences.py work
porcelain.ls_tree:
100644 blob 85c30401ce288f253613cb07ee32e62128089caa	core.txt
40000 tree e958723d91d4d067ace5d4b9538d767a2bc25e6a	docs

porcelain.describe:  g528a97d
porcelain.rev_parse: b'528a97dba6221748b87572fb9cec8c795c2ee300'
porcelain.status:    GitStatus(staged={'add': [], 'delete': [], 'modify': []}, unstaged=[], untracked=[])

$ git -C work ls-tree HEAD; git -C work describe --always; git -C work status --short | wc -l
100644 blob 85c30401ce288f253613cb07ee32e62128089caa	core.txt
040000 tree e958723d91d4d067ace5d4b9538d767a2bc25e6a	docs
528a97d
0
```

None of these is a bug, and all three will break a test that compares output literally.

`porcelain.ls_tree` prints a directory's mode as `40000` where `git ls-tree` prints `040000`. Both are the same number; Git pads to six digits.

`porcelain.describe` returns `g528a97d` where `git describe --always` returns `528a97d`. The `g` prefix belongs on the tail of a `v1.0-3-g528a97d`, and Dulwich emits it even when there is no tag to put in front of it.

`porcelain.status` returns a structure rather than text — a `GitStatus` with staged, unstaged and untracked parts — which is better than parsing, and a different shape from everything in the previous lesson.

The general rule: a reimplementation agrees with Git about the data, because the data is a format, and differs about the presentation, because presentation is a choice. Compare ids, not strings.

## What the library's own documentation says

```console runnable
$ python3 tools/read-docs.py
=== porcelain.fetch
Fetch objects from a remote server.

Args:
  repo: Path to the repository
  remote_location: String identifying a remote server
  outstream: Output stream (defaults to stdout)
  errstream: Error stream (defaults to stderr)
  message: Reflog message (defaults to b"fetch: from <remote_name>")
  depth: Depth to fetch at
  prune: Prune remote removed refs
  prune_tags: Prune remote removed tags

=== porcelain.commit
Create a new commit.

Args:
  repo: Path to repository
  message: Optional commit message (string/bytes or callable that takes
    (repo, commit) and returns bytes)
  author: Optional author name and email
  author_timestamp: Author timestamp (defaults to commit timestamp)
  author_timezone: Author timestamp timezone
  committer: Optional committer name and email
  commit_timestamp: Commit timestamp (defaults to now)
  commit_timezone: Commit timestamp timezone

=== Repo.get_refs
Get dictionary with all refs.

Returns: A ``dict`` mapping ref names to SHA1s
```

Dulwich has no manual pages; its documentation is docstrings, and reading them is part of using it.

`porcelain.fetch` lists nine parameters, and the two worth noticing are `errstream`, because the fetch writes progress there and a library call that scribbles on standard error is a surprise in a server, and `prune`, because it defaults to off.

`porcelain.commit` takes the author, the committer and both timestamps with their timezones explicitly, which is what let the earlier script produce a reproducible id.

`Repo.get_refs` is three lines and worth quoting exactly because of what it does not say: it returns every reference with no filtering, no ordering guarantee and no distinction between loose and packed.

The next lesson steps back from Python and compares what libgit2, JGit and go-git reimplement, which is the question you actually have to answer before choosing one.

```task
id: dul-read-the-store
title: Read a repository without Git
goal: |
  `~/lab/embedding-git/reading` holds `origin.git`, `tools` and `work`.

  Using Dulwich from Python — not the `git` command — read four facts out of `work` and write each to a file in the lab directory:

  - `head.txt`: the full object id of HEAD;
  - `tree.txt`: the full object id of the tree that commit points at;
  - `entries.txt`: how many entries that tree has;
  - `blob.txt`: the bytes of `core.txt` as committed, printed as a Python `repr`.
hints:
  - '`python3 -c` takes a whole program as one argument, and `tools/inspect-repo.py` shows the imports you need.'
  - '`Repo("work").head()` is bytes; `.decode()` turns it into something you can print.'
  - 'A commit object has a `tree` attribute, and a tree has `items()`.'
  - 'Indexing a tree by a name gives a pair of mode and id, and looking that id up gives the blob.'
checks:
  - name: The commit
    run: "cd /home/learner/lab/embedding-git/reading && cat head.txt"
    expect: "13aa2163a74dc3c1219fb0d0cffed07fc0b01ce3"
  - name: Its tree
    run: "cd /home/learner/lab/embedding-git/reading && cat tree.txt"
    expect: "37359062f7d33f34b32f8e8ee1b50bda24238acc"
  - name: Two entries, one of them a directory
    run: "cd /home/learner/lab/embedding-git/reading && cat entries.txt"
    expect: "2"
  - name: And the committed bytes
    run: "cd /home/learner/lab/embedding-git/reading && cat blob.txt"
    expect: "b'alpha\\nbeta\\n'"
setup: |
  DULWICH_DIR=/home/learner/lab/embedding-git/reading
  @include shared/dulwich-start.sh
solution: |
  D=/home/learner/lab/embedding-git/reading
  cd $D
  python3 - <<'PY'
  from dulwich.repo import Repo

  D = "/home/learner/lab/embedding-git/reading"
  with Repo(D + "/work") as r:
      head = r.head()
      commit = r[head]
      tree = r[commit.tree]
      open(D + "/head.txt", "w").write(head.decode() + "\n")
      open(D + "/tree.txt", "w").write(commit.tree.decode() + "\n")
      open(D + "/entries.txt", "w").write(str(len(list(tree.items()))) + "\n")
      mode, sha = tree[b"core.txt"]
      open(D + "/blob.txt", "w").write(repr(r[sha].data) + "\n")
  PY
```

```task
id: dul-write-a-commit
title: Write a commit with the object API
goal: |
  `~/lab/embedding-git/writing` holds the same lab.

  In `work`, use Dulwich to add a blob holding the three lines `alpha`, `beta` and `gamma`, build a tree that is the current one with `core.txt` replaced by it, and commit it on top of HEAD with both timestamps set to `1789117200`, both timezones to `0`, the author and committer `J Lerner <jl@example.invalid>`, the encoding `UTF-8` and the message `a commit written by a library` followed by a newline. Then move `refs/heads/main` to it.

  Afterwards use Git to record four things in the lab directory:

  - `subject.txt`: the subject of the newest commit;
  - `id.txt`: its full object id;
  - `fsck.txt`: the exit status of `git fsck`;
  - `dirty.txt`: the short status of the repository, before you repair anything.
hints:
  - '`tools/write-commit.py` does exactly this job; reading it is allowed and faster than guessing.'
  - 'A tree is immutable, so build a new one and copy the entries you are keeping.'
  - 'Moving a branch is an assignment into `r.refs`.'
  - 'The index and the working tree are not updated by any of this, which is what the last file records.'
checks:
  - name: The library wrote a commit
    run: "cd /home/learner/lab/embedding-git/writing && cat subject.txt"
    expect: "a commit written by a library"
  - name: With the id the pinned timestamp gives it
    run: "cd /home/learner/lab/embedding-git/writing && cat id.txt"
    expect: "528a97dba6221748b87572fb9cec8c795c2ee300"
  - name: And Git finds nothing wrong with it
    run: "cd /home/learner/lab/embedding-git/writing && cat fsck.txt"
    expect: "0"
  - name: The index was left behind
    run: "cd /home/learner/lab/embedding-git/writing && cat dirty.txt"
    expect: "M  core.txt"
setup: |
  DULWICH_DIR=/home/learner/lab/embedding-git/writing
  @include shared/dulwich-start.sh
solution: |
  D=/home/learner/lab/embedding-git/writing
  cd $D
  python3 tools/write-commit.py work > /dev/null
  git -C work log -1 --format="%s" > $D/subject.txt
  git -C work rev-parse HEAD > $D/id.txt
  git -C work fsck > /dev/null 2>&1
  echo $? > $D/fsck.txt
  git -C work status --short > $D/dirty.txt
```

```task
id: dul-hooks-run
title: Find out whether the library runs hooks
goal: |
  `~/lab/embedding-git/hooked` holds the same lab, and `tools/pre-commit` is a hook that always refuses.

  Install it into `work`, stage a change, and let both Git and Dulwich try to commit. Write four files in the lab directory:

  - `gitstatus.txt`: the exit status of the `git commit` attempt;
  - `gitsaid.txt`: the line the hook printed during that attempt;
  - `dulwich.txt`: the name of the exception class Dulwich raised, on its own;
  - `commits.txt`: how many commits the branch has afterwards.
hints:
  - 'A hook lives in `.git/hooks` and has to be executable; the supplied one already is.'
  - 'The hook writes to standard error.'
  - '`tools/try-hook.py` prints the exception class and its message separated by a colon.'
  - 'If both of them refused, the count has not changed.'
checks:
  - name: Git refused
    run: "cd /home/learner/lab/embedding-git/hooked && cat gitstatus.txt"
    expect: "1"
  - name: And said why
    run: "cd /home/learner/lab/embedding-git/hooked && cat gitsaid.txt"
    expect: "the pre-commit hook refuses"
  - name: The library refused too
    run: "cd /home/learner/lab/embedding-git/hooked && cat dulwich.txt"
    expect: "CommitError"
  - name: Nothing was committed
    run: "cd /home/learner/lab/embedding-git/hooked && cat commits.txt"
    expect: "1"
setup: |
  DULWICH_DIR=/home/learner/lab/embedding-git/hooked
  @include shared/dulwich-start.sh
solution: |
  H=/home/learner/lab/embedding-git/hooked
  cd $H
  cp tools/pre-commit work/.git/hooks/pre-commit
  printf 'delta\n' >> work/core.txt
  git -C work add core.txt
  git -C work commit -m "a commit git tries to make" > /dev/null 2> $H/gitsaid.txt
  echo $? > $H/gitstatus.txt
  python3 tools/try-hook.py work 2>/dev/null | sed -n 's/^dulwich raised \([A-Za-z]*\):.*/\1/p' > $H/dulwich.txt
  git -C work log --oneline | wc -l | tr -d ' ' > $H/commits.txt
```

```task
id: dul-fetch-and-refs
title: Fetch, then do the half the library left you
goal: |
  `~/lab/embedding-git/fetching` holds the same lab, and `origin.git` is one commit ahead of `work`.

  Fetch from the bare repository with Dulwich, giving it an absolute path, and then finish the job by hand. Write four files in the lab directory:

  - `offered.txt`: the full object id the remote offers for `refs/heads/main`;
  - `before.txt`: what `git rev-parse origin/main` reports immediately after the fetch, before you change anything;
  - `after.txt`: what it reports once you have pointed `refs/remotes/origin/main` at the fetched commit;
  - `subject.txt`: the subject of the commit `origin/main` then names.
hints:
  - '`tools/fetch-from.py` does the whole sequence; it takes the repository and the remote path.'
  - 'A relative remote path is resolved against the process working directory, not the repository, so give an absolute one.'
  - 'A fetch transfers objects and reports refs; it does not update your remote-tracking branches.'
  - 'Setting a remote-tracking ref is one assignment into `r.refs`, or one `git update-ref`.'
checks:
  - name: What the remote has
    run: "cd /home/learner/lab/embedding-git/fetching && cat offered.txt"
    expect: "c3600935e80709e77572fbb6a870851c006a722a"
  - name: The fetch did not move it
    run: "cd /home/learner/lab/embedding-git/fetching && cat before.txt"
    expect: "13aa2163a74dc3c1219fb0d0cffed07fc0b01ce3"
  - name: And now it has
    run: "cd /home/learner/lab/embedding-git/fetching && cat after.txt"
    expect: "c3600935e80709e77572fbb6a870851c006a722a"
  - name: The commit that arrived
    run: "cd /home/learner/lab/embedding-git/fetching && cat subject.txt"
    expect: "a commit from upstream"
setup: |
  DULWICH_DIR=/home/learner/lab/embedding-git/fetching
  @include shared/dulwich-start.sh
solution: |
  F=/home/learner/lab/embedding-git/fetching
  cd $F
  python3 - <<'PY'
  import os
  from dulwich import porcelain
  from dulwich.porcelain import NoneStream
  from dulwich.repo import Repo

  F = "/home/learner/lab/embedding-git/fetching"
  with Repo(F + "/work") as r:
      result = porcelain.fetch(r, os.path.join(F, "origin.git"), errstream=NoneStream())
      wanted = result.refs[b"refs/heads/main"]
      open(F + "/offered.txt", "w").write(wanted.decode() + "\n")
      open(F + "/before.txt", "w").write(r.refs[b"refs/remotes/origin/main"].decode() + "\n")
      r.refs[b"refs/remotes/origin/main"] = wanted
  PY
  git -C work rev-parse origin/main > $F/after.txt
  git -C work log -1 --format="%s" origin/main > $F/subject.txt
```

```quiz
id: dul-index-untouched
question: "A script writes a blob, a tree and a commit with Dulwich's object API and points `refs/heads/main` at the commit. `git status` then reports a staged modification. What went wrong?"
options:
  - id: a
    text: "Nothing went wrong: the branch moved but the index and working tree were never updated, so Git is correctly reporting that the three disagree"
    correct: true
  - id: b
    text: "The commit is malformed, and Git is reporting the difference between what it can parse and what it cannot"
  - id: c
    text: "Dulwich wrote the objects loose while Git expects them packed, so the index cannot match"
  - id: d
    text: "The branch reference was written without a trailing newline, so Git is reading a different commit"
explanation: |
  `git status` compares three things: HEAD's tree, the index and the working tree. The script changed the first and nothing else, so all three disagreements it reports are real. `git fsck` passing is the proof that the objects themselves are fine. Which part of this a library does for you is the thing to check before choosing one: the low-level object API deliberately does not touch the index, because its main use is on bare repositories where there is no index to touch, while `porcelain.commit` stages and updates like Git would. `git reset --hard HEAD` brings the other two into line afterwards.
```

```quiz
id: dul-fetch-refs
question: "`porcelain.fetch` returns successfully and the fetched commit is in the object store, but `git log origin/main` still shows the old commit. Why?"
options:
  - id: a
    text: "A fetch transfers objects and reports which refs the remote has; updating your remote-tracking refs is a separate step the library leaves to the caller"
    correct: true
  - id: b
    text: "The refs did update, but Git caches `packed-refs` and needs `git pack-refs` before it can see them"
  - id: c
    text: "Dulwich writes remote-tracking refs under a different namespace, so they must be read as `refs/dulwich/origin/main`"
  - id: d
    text: "The objects arrived but the fetch was shallow, so Git refuses to move a ref onto a commit whose history is incomplete"
explanation: |
  Git's `git fetch` does two jobs at once — move objects, and apply the remote's refspec to your remote-tracking namespace — and doing both is so habitual that the second is invisible. Dulwich's `fetch` does the first and hands you the remote's refs in its result, because it has no opinion about your refspec. Updating `refs/remotes/origin/main` is then one assignment. This split is worth remembering generally: with a library, ask of every operation which of Git's side effects it includes, because a library author's idea of the operation is usually narrower and more honest than the command's.
```

```quiz
id: dul-compare-ids
question: "You are writing tests that compare a library's output with Git's. Which comparison is safe?"
options:
  - id: a
    text: "Object ids, because they are a property of the content; the text around them is each implementation's own choice"
    correct: true
  - id: b
    text: "Whole lines of tree listings, because the format is fixed by gitformat-pack and cannot vary"
  - id: c
    text: "The output of describe, because it is derived mechanically from the tags in the repository"
  - id: d
    text: "Status output, because porcelain formats are documented as stable for exactly this purpose"
explanation: |
  An object id is a hash of the object's bytes, so any correct implementation computes the same one, and a test that compares ids is testing the thing that matters. Everything else is presentation. In this lesson Dulwich prints a tree's directory mode as `40000` where Git pads it to `040000`, and returns `g528a97d` from describe where Git returns `528a97d`. Both are reasonable renderings of identical facts. Git's own porcelain formats are stable *for Git*, which is a promise to people parsing `git status`, not a specification other projects are bound by.
```

```quiz
id: dul-relative-remote
question: "A program calls `porcelain.fetch(repo, \"origin\")` and gets `NotGitRepository: No git repository was found at ../origin.git`. The repository's remote really is configured, and `git fetch` works from the same checkout. What is the difference?"
options:
  - id: a
    text: "The remote's URL is relative, and the library resolves it against the process's working directory rather than against the repository"
    correct: true
  - id: b
    text: "The library cannot read a remote out of `.git/config` at all, so the name was never resolved"
  - id: c
    text: "A relative remote URL is a Git extension that only `git fetch` implements"
  - id: d
    text: "The repository has no `refs/remotes/origin/HEAD`, which the library needs in order to resolve a remote by name"
explanation: |
  The name resolved fine — the error quotes the configured URL, `../origin.git`, so the library found it. What it then did was open that path relative to wherever the process happens to be, which is only right if the process is sitting in the repository's parent. Git resolves relative remote URLs against the repository. This class of bug is worth looking for in any library that takes a repository as an argument rather than requiring you to be inside it: relative paths in configuration, in `.gitmodules` and in `include.path` all have to be resolved against something, and a reimplementation can pick the wrong something. Passing an absolute path is the fix and the habit.
```
