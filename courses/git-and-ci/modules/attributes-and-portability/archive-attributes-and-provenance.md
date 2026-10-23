---
id: archive-attributes-and-provenance
title: "Archive attributes and provenance"
summary: "A release is usually not a clone. It is a tarball, and `git archive` is what builds it: one commit, flattened into a directory tree, with the test suite left out and the version number written in. This lesson marks paths with export-ignore and export-subst, builds tar, zip and gzip archives from a tag, and reads the commit id back out of the finished file."
minutes: 70
objectives:
  - "Build an archive from any tree-ish with `git archive`, and say which formats are available"
  - "Place every file under a release directory with `--prefix`"
  - "Keep paths out of a release with `export-ignore`, and say which `.gitattributes` Git reads"
  - "Write the commit, the date and the tag into a file with `export-subst`"
  - "Recover the source commit with `git get-tar-commit-id`, and from a zip comment"
  - "Explain why two archives of the same tag are byte-for-byte identical"
  - "Add a file that is not in the commit with `--add-file` and `--add-virtual-file`"
sources:
  - title: "git-archive(1)"
    url: https://git-scm.com/docs/git-archive
  - title: "gitattributes(5), export-ignore"
    url: https://git-scm.com/docs/gitattributes#_export_ignore
  - title: "gitattributes(5), export-subst"
    url: https://git-scm.com/docs/gitattributes#_export_subst
resources:
  - title: "git-get-tar-commit-id(1)"
    url: https://git-scm.com/docs/git-get-tar-commit-id
    kind: reference
    note: "One command with no options, which reads the commit id out of the header git archive wrote."
  - title: "git-log(1), pretty formats"
    url: https://git-scm.com/docs/git-log#_pretty_formats
    kind: reference
    note: "The placeholder list export-subst draws on, including the describe family."
  - title: "Reproducible Builds"
    url: https://reproducible-builds.org/
    kind: article
    note: "Why an archive that is the same bytes every time is worth more than one that merely has the same contents."
---

## A release is not a clone

Someone who wants to *work* on the yard book clones it. Someone who wants to *use* version 1.0 wants a folder of files, named after the version, without the test suite and without a `.git` directory. That second thing is an archive, and Git builds it:

```console runnable
$ cd ~/lab/attributes-and-portability/archives

$ ls -F
book/
out/

$ cd book

$ git ls-files
notes/internal.md
release.txt
tests/gate.sh
tests/oven.sh
yard.md

$ git log --oneline --decorate
91fc989 (HEAD -> main, tag: v1.0) Start the yard book

$ cat release.txt
This file is stamped when the release is built.

commit: $Format:%H$
short:  $Format:%h$
built:  $Format:%cI$
tag:    $Format:%(describe:tags)$

$ git check-attr export-ignore export-subst -- tests/gate.sh release.txt
tests/gate.sh: export-ignore: unspecified
tests/gate.sh: export-subst: unspecified
release.txt: export-ignore: unspecified
release.txt: export-subst: unspecified
```

Three kinds of file sit in that repository. `yard.md` belongs in a release. `tests/` and `notes/` do not: one is the workshop, the other is nobody's business. And `release.txt` is a file whose contents are deliberately wrong at rest — the `$Format:...$` markers in it are ordinary text that Git fills in only when it builds an archive. The last command confirms the starting point: neither of the two attributes this lesson is about is set on anything.

## Every file, by default

```console runnable
$ git archive --list
tar
tgz
tar.gz
zip

$ git archive --format=tar HEAD | tar -tf -
notes/
notes/internal.md
release.txt
tests/
tests/gate.sh
tests/oven.sh
yard.md
```

`git archive --list` names the formats this Git can write. `tar` and `zip` are built in; `tgz` and `tar.gz` are the same tar run through gzip, and you can add your own, which comes up at the end of the lesson.

The archive itself is built from a tree-ish — a commit, a tag, a branch, or a tree. Here it is `HEAD`, and the result holds everything in that commit, including the directories themselves as entries. Nothing in the archive comes from the working tree: uncommitted edits, untracked files and ignored files are all invisible to it. An archive is a picture of a commit, not of your folder.

## A prefix, so it unpacks into one directory

An archive that unpacks its files straight into the current directory is a nuisance. `--prefix` puts everything under a directory of your choosing:

```console runnable
$ git archive --format=tar --prefix=yard-1.0/ -o ../out/yard-1.0.tar v1.0

$ tar -tvf ../out/yard-1.0.tar
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-1.0/
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-1.0/notes/
-rw-rw-r-- root/root        80 2026-09-20 07:00 yard-1.0/notes/internal.md
-rw-rw-r-- root/root       144 2026-09-20 07:00 yard-1.0/release.txt
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-1.0/tests/
-rw-rw-r-- root/root        71 2026-09-20 07:00 yard-1.0/tests/gate.sh
-rw-rw-r-- root/root        82 2026-09-20 07:00 yard-1.0/tests/oven.sh
-rw-rw-r-- root/root        86 2026-09-20 07:00 yard-1.0/yard.md
```

The trailing slash matters: `--prefix` is glued to the front of each path with no separator added, so `--prefix=yard-1.0` without the slash would produce `yard-1.0release.txt`.

The long listing is worth reading. Every entry is owned by `root/root`, because an archive has no idea who will unpack it, and every modification time is `2026-09-20 07:00` — the committer date of the commit being archived. Git does not stamp archives with the time you built them. That is what makes the next-to-last section of this lesson possible.

Note also `v1.0` rather than `HEAD`. Releases are built from tags, and the whole point of a tag is that the same command a year from now produces the same bytes.

## Leaving things out

The `export-ignore` attribute marks a path as not belonging in an archive:

```console runnable
$ printf "%s\n" "tests/ export-ignore" "notes/ export-ignore" > .gitattributes

$ cat .gitattributes
tests/ export-ignore
notes/ export-ignore

$ git archive --format=tar HEAD | tar -tf -
notes/
notes/internal.md
release.txt
tests/
tests/gate.sh
tests/oven.sh
yard.md
```

Nothing happened. The attributes file says what it should say, the paths match, and `tests/` is still in the archive.

This is the single most surprising thing about `git archive`, and it follows from what an archive is. Git is archiving a *commit*, so it reads the `.gitattributes` from that commit too. The file that was just written is in the working tree, and the working tree is not part of the picture.

## Or asking it to look at your working tree

```console runnable
$ git archive --worktree-attributes --format=tar HEAD | tar -tf -
release.txt
yard.md
```

`--worktree-attributes` is the escape hatch: it tells Git to read `.gitattributes` from the working tree as well, and now the same command on the same commit produces a different archive. It is useful while you are getting the rules right, and it is a bad habit in a release script, because it makes the output depend on an uncommitted file.

```quiz
id: archive-attrs-source
question: "You add `tests/ export-ignore` to `.gitattributes` and run `git archive HEAD` without committing. What is in the archive?"
options:
  - text: "Everything, including `tests/`, because Git read the attributes from the commit"
    correct: true
  - "Everything except `tests/`, because `.gitattributes` is read from disk"
  - "Nothing, because the attributes file is invalid"
  - "Everything except `tests/`, but only for the tar format"
explain: "`git archive` reads attributes from the tree it is archiving. `--worktree-attributes` is what makes it also read the file on disk."
```

## Committing the rules

```console runnable
$ git add .gitattributes

$ git commit -q -m "Keep the tests and the notes out of the release"

$ git archive --format=tar HEAD | tar -tf -
.gitattributes
release.txt
yard.md

$ printf "%s\n" "tests/ export-ignore" "notes/ export-ignore" ".gitattributes export-ignore" > .gitattributes

$ git commit -q -a -m "Keep the attributes file out too"

$ git archive --format=tar HEAD | tar -tf -
release.txt
yard.md
```

The first archive is the one the release wants, with one wart: `.gitattributes` itself. A file whose whole job is to tell Git how to build the repository has no reason to be in a tarball of the finished thing, so it is conventional to mark it `export-ignore` as well, which the second half does. The attribute applies to the file that carries it, and Git has already read the file by the time it decides.

`export-ignore` only ever affects archives. The tests are still cloned, still checked out, still in the history. Only this one command is told to skip them.

## Writing the version into the files

The other half of the pair goes the other way: `export-subst` tells Git to *change* a file's contents on the way into the archive.

```console runnable
$ printf "%s\n" "tests/ export-ignore" "notes/ export-ignore" ".gitattributes export-ignore" "release.txt export-subst" > .gitattributes

$ git commit -q -a -m "Stamp the release file"

$ git tag -a v1.1 -m "The second release"

$ git archive --format=tar --prefix=yard-1.1/ -o ../out/yard-1.1.tar v1.1

$ tar -xOf ../out/yard-1.1.tar yard-1.1/release.txt
This file is stamped when the release is built.

commit: bba9e3342c4181e5c92ca616d9015fc24b27ca28
short:  bba9e33
built:  2026-10-20T11:01:05Z
tag:    v1.1
```

`release.txt` arrives in the archive with every marker filled in. The rule is narrow and specific: in a file marked `export-subst`, Git finds every `$Format:` … `$` sequence and replaces it with the result of expanding what is between them as a `git log --pretty=format:` placeholder. So `%H` is the full commit, `%h` the abbreviated one, `%cI` the committer date in ISO 8601, and `%(describe:tags)` the output of `git describe --tags`, which here is exactly the tag being archived.

That last one is the useful one. A tarball that knows which tag it was built from can be traced back to a commit by anyone who unpacks it, with no network and no Git.

## And leaving the working copy alone

```console runnable
$ cat release.txt
This file is stamped when the release is built.

commit: $Format:%H$
short:  $Format:%h$
built:  $Format:%cI$
tag:    $Format:%(describe:tags)$

$ git show v1.1:release.txt
This file is stamped when the release is built.

commit: $Format:%H$
short:  $Format:%h$
built:  $Format:%cI$
tag:    $Format:%(describe:tags)$
```

Neither the file on disk nor the file in the commit has changed — only the copy that went into the archive. This is the opposite of a smudge filter: nothing is expanded on checkout, so there is no keyword to collapse again on the way back in, and no chance of committing a stale version string. The markers are inert everywhere except in the archive.

```quiz
id: archive-subst-scope
question: "After marking a file `export-subst` and committing, what does `git show HEAD:release.txt` print?"
options:
  - text: "The raw `$Format:%H$` markers, unexpanded"
    correct: true
  - "The expanded commit id, because the attribute is now committed"
  - "An error, because the file is marked for substitution"
  - "The markers, but with the short hash only"
explain: "Substitution happens while writing an archive and nowhere else. The stored blob never changes."
```

## When Git does not recognise a placeholder

```console runnable
$ printf '%s\n' 'bogus:    $Format:%zz$' 'describe: $Format:%(describe)$' > bogus.txt

$ cat bogus.txt
bogus:    $Format:%zz$
describe: $Format:%(describe)$

$ printf "%s\n" "bogus.txt export-subst" >> .gitattributes

$ git add bogus.txt .gitattributes

$ git commit -q -m "A placeholder Git does not know"

$ git archive --format=tar HEAD | tar -xOf - bogus.txt
bogus:    %zz
describe: v1.1-1-gc8ef664
```

Two things to notice. `%zz` is not a placeholder Git knows, so it is left as it stands — but the `$Format:` and the closing `$` around it are gone, because Git consumed the wrapper before deciding it could not expand the inside. An unknown placeholder therefore fails quietly and leaves something that looks almost right, which is a good reason to unpack a release archive once and read the stamped file.

And `%(describe)` ran `git describe` against a commit that is one past the tag, so it answered `v1.1-1-g` and a short hash rather than a clean tag name. The lesson for a release script is the same as before: archive the tag, not `HEAD`.

## Which commit was this built from?

Even without a stamped file, the answer is in the archive. `git archive` writes the commit id into the tar stream as a pax extended header, and one small command reads it back:

```console runnable
$ git get-tar-commit-id < ../out/yard-1.1.tar
bba9e3342c4181e5c92ca616d9015fc24b27ca28

$ git rev-parse "v1.1^{commit}"
bba9e3342c4181e5c92ca616d9015fc24b27ca28

$ git archive --format=zip --prefix=yard-1.1/ -o ../out/yard-1.1.zip v1.1

$ unzip -z ../out/yard-1.1.zip
Archive:  ../out/yard-1.1.zip
bba9e3342c4181e5c92ca616d9015fc24b27ca28
```

`git get-tar-commit-id` has no options and takes the tar on standard input. It prints the commit the archive was built from, which is the same commit `v1.1` resolves to.

The zip format carries the same information in a different place: zip files have an archive-level comment field, and Git puts the commit id there, which `unzip -z` prints.

## Compression

```console runnable
$ git archive --prefix=yard-1.1/ -o ../out/yard-1.1.tar.gz v1.1

$ ls -l ../out
total 32
-rw-r--r-- 1 learner learner 10240 Oct 20 11:01 yard-1.0.tar
-rw-r--r-- 1 learner learner 10240 Oct 20 11:01 yard-1.1.tar
-rw-r--r-- 1 learner learner   402 Oct 20 11:01 yard-1.1.tar.gz
-rw-r--r-- 1 learner learner   634 Oct 20 11:01 yard-1.1.zip

$ git get-tar-commit-id < ../out/yard-1.1.tar.gz
fatal: git get-tar-commit-id: EOF before reading tar header: No such file or directory

$ gunzip -c ../out/yard-1.1.tar.gz | git get-tar-commit-id
bba9e3342c4181e5c92ca616d9015fc24b27ca28
```

Passing `-o` with a name ending in `.tar.gz` picks the format from the extension, so `--format` can be left out. The listing shows what compression buys on a repository this small: ten kilobytes of tar becomes four hundred bytes, because most of a small tar file is padding.

`git get-tar-commit-id` then fails, and its message is honest about why — it tried to read a tar header and found compressed bytes instead. It does not decompress. Piping the archive through `gunzip -c` first gives it what it expects.

## The same bytes every time

```console runnable
$ git archive --format=tar --prefix=yard-1.1/ -o ../out/again.tar v1.1

$ sha256sum ../out/yard-1.1.tar ../out/again.tar
a7b92a943283518250cfa4052041e1375cc17ea38a99a1203f85d6b03eb2d4d3  ../out/yard-1.1.tar
a7b92a943283518250cfa4052041e1375cc17ea38a99a1203f85d6b03eb2d4d3  ../out/again.tar

$ git archive --format=tar --mtime=2026-01-01T00:00:00Z --prefix=yard-1.1/ v1.1 | tar -tvf -
drwxrwxr-x root/root         0 2026-01-01 00:00 yard-1.1/
-rw-rw-r-- root/root       156 2026-01-01 00:00 yard-1.1/release.txt
-rw-rw-r-- root/root        86 2026-01-01 00:00 yard-1.1/yard.md
```

Two archives of the same tag, built one after the other, have the same SHA-256. Nothing in the file depends on when it was built, who built it, or what their umask was: the modification times come from the commit, the ownership is fixed at `root/root`, and the file modes come from the index. A release tarball is therefore something you can rebuild and compare, rather than something you have to store forever because it can never be made again.

`--mtime` overrides the timestamp when you want a fixed epoch rather than the commit date. It changes the bytes, so pick one and keep it.

```quiz
id: archive-reproducible
question: "Why do two runs of `git archive --format=tar v1.1` produce identical bytes?"
options:
  - text: "Timestamps come from the commit and ownership is fixed, so nothing in the output depends on the moment it ran"
    correct: true
  - "Git caches the archive after the first run"
  - "They do not; tar records the current time for each entry"
  - "Only with `--mtime` given explicitly"
explain: "The committer date becomes every entry's mtime, the owner is always `root/root`, and the order comes from the tree. `--mtime` only changes which fixed timestamp is used."
```

## Adding what is not in the commit

Sometimes a release needs a file the repository does not contain: a build stamp, a licence chosen at package time, a generated manifest.

```console runnable
$ printf "%s\n" "Built in the yard, by hand." > ../out/BUILT.txt

$ git archive --format=tar --prefix=yard-1.1/ --add-file=../out/BUILT.txt --add-virtual-file=STAMP:"release 1.1" v1.1 | tar -tf -
yard-1.1/
yard-1.1/release.txt
yard-1.1/yard.md
yard-1.1/BUILT.txt
STAMP

$ git archive --format=tar --remote=. v1.1 | tar -tf -
release.txt
yard.md
```

`--add-file` takes an existing file and puts it in the archive under the last `--prefix` given before it, using the basename only. `--add-virtual-file` takes the contents on the command line instead, and the manual is explicit that `--prefix` does not apply to it, because you give the whole path yourself — which is why `STAMP` landed at the top of the archive and `BUILT.txt` did not.

The last command is a different trick: `--remote` asks another repository for the archive instead of building it locally. The other repository runs `git upload-archive` and streams the result back, so this works over SSH against a server you cannot clone quickly, and the attributes that apply are the ones in *its* commit.

## Where that leaves the lab

```console runnable
$ cd ..

$ ls -l out
total 48
-rw-r--r-- 1 learner learner    28 Oct 20 11:01 BUILT.txt
-rw-r--r-- 1 learner learner 10240 Oct 20 11:01 again.tar
-rw-r--r-- 1 learner learner 10240 Oct 20 11:01 yard-1.0.tar
-rw-r--r-- 1 learner learner 10240 Oct 20 11:01 yard-1.1.tar
-rw-r--r-- 1 learner learner   402 Oct 20 11:01 yard-1.1.tar.gz
-rw-r--r-- 1 learner learner   634 Oct 20 11:01 yard-1.1.zip

$ cd book

$ git log --oneline --decorate
c8ef664 (HEAD -> main) A placeholder Git does not know
bba9e33 (tag: v1.1) Stamp the release file
a0023e7 Keep the attributes file out too
1f2136a Keep the tests and the notes out of the release
91fc989 (tag: v1.0) Start the yard book

$ cat .gitattributes
tests/ export-ignore
notes/ export-ignore
.gitattributes export-ignore
release.txt export-subst
bogus.txt export-subst
```

Six files in `out`, five commits and two tags in the repository, and a `.gitattributes` that is itself kept out of everything it builds.

What to take away. `git archive <tree-ish>` turns a commit into a tarball; `--prefix=name/` gives it a root directory; `export-ignore` keeps paths out and `export-subst` writes the version in; both are read from the commit being archived unless you pass `--worktree-attributes`. `git get-tar-commit-id` reads the provenance back out of a tar, and `unzip -z` out of a zip. Build releases from tags, and the same command will produce the same bytes for as long as the tag exists.

Signing the tag that a release is built from, so the provenance means something to someone who did not build it, is [[signing-and-releases]]; wiring this command into a pipeline that publishes the result is [[delivery]].

## Practice

```task
id: archive-keep-the-workshop-out
title: Build a release without the workshop in it
goal: |
  In the lab's `book`, arrange that `tests/`, `notes/` and `.gitattributes` itself never appear in an archive, and commit that arrangement.

  Then build `../out/release.tar` from `HEAD`, with every file under a `yard/` directory, and write the archive's list of entries to `../listing.txt`.
hints:
  - 'The attribute is `export-ignore`, and a directory is matched by a pattern ending in a slash.'
  - 'Git reads the attributes from the commit it is archiving, so nothing happens until you commit the file.'
  - '`git archive --format=tar --prefix=yard/ -o ../out/release.tar HEAD`, then `tar -tf` the result.'
setup: |
  ARCHIVE_DIR=/home/learner/lab/attributes-and-portability/releasing
  @include shared/archive-start.sh
checks:
  - name: The archive holds the release and nothing else
    run: "cat /home/learner/lab/attributes-and-portability/releasing/listing.txt"
    expect: |
      yard/
      yard/release.txt
      yard/yard.md
  - name: The rules are committed, not just written
    run: "cd /home/learner/lab/attributes-and-portability/releasing/book && git show HEAD:.gitattributes | grep -c export-ignore"
    expect: "3"
  - name: And the archive really is on disk
    run: "cd /home/learner/lab/attributes-and-portability/releasing && tar -tf out/release.tar | wc -l"
    expect: "3"
solution: |
  cd ~/lab/attributes-and-portability/releasing/book
  printf '%s\n' 'tests/ export-ignore' 'notes/ export-ignore' '.gitattributes export-ignore' > .gitattributes
  git add .gitattributes
  git commit -q -m 'Keep the workshop out of the release'
  git archive --format=tar --prefix=yard/ -o ../out/release.tar HEAD
  tar -tf ../out/release.tar > ../listing.txt
  cat ../listing.txt
```

```task
id: archive-stamp-the-build
title: Stamp the release with the tag it came from
goal: |
  In the lab's `book`, mark `release.txt` so that Git fills in its `$Format:...$` markers when it builds an archive, commit that, and tag the result `v2.0` with an annotated tag.

  Build `../out/yard-2.0.tar` from the tag, with every file under a `yard-2.0/` directory, and write the stamped `release.txt` out of the archive into `../stamped.txt`.
hints:
  - 'The attribute is `export-subst`, and it goes on the file whose contents should be rewritten.'
  - 'An annotated tag is `git tag -a v2.0 -m ...`, and `%(describe:tags)` only reads tags that already exist when the archive is built.'
  - '`tar -xOf <archive> <path>` writes one member to standard output.'
setup: |
  ARCHIVE_DIR=/home/learner/lab/attributes-and-portability/tagging
  @include shared/archive-start.sh
checks:
  - name: The markers were filled in
    run: "grep -c 'Format:' /home/learner/lab/attributes-and-portability/tagging/stamped.txt; wc -l < /home/learner/lab/attributes-and-portability/tagging/stamped.txt"
    expect: |
      0
      6
  - name: The tag line names the release
    run: "sed -n 's/^tag: *//p' /home/learner/lab/attributes-and-portability/tagging/stamped.txt"
    expect: "v2.0"
  - name: The commit line is the commit the tag points at
    run: "cd /home/learner/lab/attributes-and-portability/tagging/book && git rev-parse 'v2.0^{commit}' > ../tagged.txt && sed -n 's/^commit: *//p' ../stamped.txt > ../found.txt && cmp -s ../tagged.txt ../found.txt && echo 'the stamp names the tagged commit'"
    expect: "the stamp names the tagged commit"
solution: |
  cd ~/lab/attributes-and-portability/tagging/book
  printf '%s\n' 'release.txt export-subst' > .gitattributes
  git add .gitattributes
  git commit -q -m 'Stamp the release file'
  git tag -a v2.0 -m 'The second release'
  git archive --format=tar --prefix=yard-2.0/ -o ../out/yard-2.0.tar v2.0
  tar -xOf ../out/yard-2.0.tar yard-2.0/release.txt > ../stamped.txt
  cat ../stamped.txt
```

```task
id: archive-prove-where-attributes-come-from
title: Prove where the attributes come from
goal: |
  In the lab's `book`, write a `.gitattributes` that marks `tests/` and `notes/` as `export-ignore`, and do not commit it.

  Write `../before.txt` with the entries of an archive of `HEAD` built the ordinary way, and `../after.txt` with the entries of an archive of the same commit built so that Git reads the attributes file you just wrote.
hints:
  - 'Both are `git archive --format=tar HEAD`; only one of them has an extra option.'
  - 'The option is `--worktree-attributes`, and it goes before the tree-ish.'
  - 'Leave the attributes file untracked: the whole point is that one archive ignores it.'
setup: |
  ARCHIVE_DIR=/home/learner/lab/attributes-and-portability/sourcing
  @include shared/archive-start.sh
checks:
  - name: The ordinary archive holds everything
    run: "cat /home/learner/lab/attributes-and-portability/sourcing/before.txt"
    expect: |
      notes/
      notes/internal.md
      release.txt
      tests/
      tests/gate.sh
      tests/oven.sh
      yard.md
  - name: The other one obeys the file on disk
    run: "cat /home/learner/lab/attributes-and-portability/sourcing/after.txt"
    expect: |
      release.txt
      yard.md
  - name: And the attributes file was never committed
    run: "cd /home/learner/lab/attributes-and-portability/sourcing/book && git status --short"
    expect: "?? .gitattributes"
solution: |
  cd ~/lab/attributes-and-portability/sourcing/book
  printf '%s\n' 'tests/ export-ignore' 'notes/ export-ignore' > .gitattributes
  git archive --format=tar HEAD | tar -tf - > ../before.txt
  git archive --worktree-attributes --format=tar HEAD | tar -tf - > ../after.txt
  cat ../before.txt ../after.txt
```

```task
id: archive-recover-the-commit
title: Recover the commit from a compressed archive
goal: |
  In the lab's `book`, build `../out/yard-1.0.tar.gz` from the `v1.0` tag, with every file under a `yard-1.0/` directory, letting the file name decide the format rather than passing one.

  Then recover the commit the archive was built from and write it to `../origin.txt`.
hints:
  - '`git archive -o <name>.tar.gz --prefix=yard-1.0/ v1.0` picks the format from the extension.'
  - '`git get-tar-commit-id` reads a tar on standard input and does not decompress anything.'
  - 'Put `gunzip -c` in front of it.'
setup: |
  ARCHIVE_DIR=/home/learner/lab/attributes-and-portability/recovering
  @include shared/archive-start.sh
checks:
  - name: The archive is gzipped tar with the right prefix
    run: "cd /home/learner/lab/attributes-and-portability/recovering && tar -tzf out/yard-1.0.tar.gz | sort"
    expect: |
      yard-1.0/
      yard-1.0/notes/
      yard-1.0/notes/internal.md
      yard-1.0/release.txt
      yard-1.0/tests/
      yard-1.0/tests/gate.sh
      yard-1.0/tests/oven.sh
      yard-1.0/yard.md
  - name: The recovered id is the commit the tag points at
    run: "cd /home/learner/lab/attributes-and-portability/recovering/book && git rev-parse 'v1.0^{commit}' > ../tagged.txt && cmp -s ../tagged.txt ../origin.txt && echo 'the archive names the tagged commit'"
    expect: "the archive names the tagged commit"
  - name: And it came out of the archive, not out of git log
    run: "cd /home/learner/lab/attributes-and-portability/recovering && gunzip -c out/yard-1.0.tar.gz | git get-tar-commit-id"
    match: "[0-9a-f]{40}"
solution: |
  cd ~/lab/attributes-and-portability/recovering/book
  git archive --prefix=yard-1.0/ -o ../out/yard-1.0.tar.gz v1.0
  gunzip -c ../out/yard-1.0.tar.gz | git get-tar-commit-id > ../origin.txt
  cat ../origin.txt
```
