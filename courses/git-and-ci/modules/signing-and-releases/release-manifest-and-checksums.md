---
id: release-manifest-and-checksums
title: "Release manifests and checksums"
summary: "A release is a file somebody downloads, and a tag is a name inside a repository. Nothing automatically ties the two together. This lesson builds the file out of the tag with `git archive`, shapes it with attributes, writes down exactly which commit it came from, and then proves the whole set has not been touched."
minutes: 85
objectives:
  - "Build a source archive from a tag with `git archive`, in each format it offers"
  - "Keep files out of a release with `export-ignore`, and stamp the commit into one with `export-subst`"
  - "Read the commit back out of an archive with `git get-tar-commit-id`"
  - "See that `git archive` is byte-for-byte reproducible"
  - "Write a manifest tying the release name to a commit and a tree"
  - "Record and check a release with `sha256sum` and `sha256sum -c`"
  - "Verify the tag the release was built from"
sources:
  - title: "git-archive(1)"
    url: https://git-scm.com/docs/git-archive
  - title: "gitattributes(5), export-ignore and export-subst"
    url: https://git-scm.com/docs/gitattributes#_creating_an_archive
  - title: "git-get-tar-commit-id(1)"
    url: https://git-scm.com/docs/git-get-tar-commit-id
resources:
  - title: "git-archive(1), ATTRIBUTES"
    url: https://git-scm.com/docs/git-archive#_attributes
    kind: reference
    note: "Every attribute that changes what comes out of an archive, including the filter form."
  - title: "sha256sum(1)"
    url: https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html
    kind: reference
    note: "The checksum file format, and what --check and --quiet report."
---

## A tag is not a download

Tagging a commit `v1.0.0` names it inside the repository. It does not produce anything anyone can download, and most people consuming a release never clone at all — they fetch a tarball, unpack it, and build.

So a release has two halves that have to agree. There is the tag, which is in Git and can be signed, and there is the file, which is not in Git and cannot be. Tying them together is a matter of building the file *from* the tag, writing down which commit that was, and publishing checksums so that the file somebody downloaded is provably the file that was built.

The lab is a small project with two signed releases.

```console runnable
$ cd ~/lab/signing-and-releases/release/book

$ git log --oneline --decorate
995f683 (HEAD -> main, tag: v1.0.0) build: keep the docs out of archives
6478a60 (tag: v0.9.0) yard: start the book

$ find . -path ./.git -prune -o -type f -print | sort
./.gitattributes
./README.md
./VERSION
./docs/building.md
./src/yard.py

$ cat VERSION
commit: $Format:%H$
built:  $Format:%cI$

$ cat .gitattributes
docs/ export-ignore
VERSION export-subst
```

Two tags, two commits. `VERSION` holds two placeholders that look like nothing special, and `.gitattributes` — added in the second commit, so `v0.9.0` does not have it — says what to do with them.

## Building the file

```console runnable
$ git archive --list
tar
tgz
tar.gz
zip
```

Four names, three formats: `tgz` and `tar.gz` are the same thing. There is no plain `gz`, because the archive has to be a single stream of files before it can be compressed.

```console runnable
$ mkdir -p ../dist

$ git archive --format=tar --prefix=yard-0.9.0/ -o ../dist/yard-0.9.0.tar v0.9.0

$ tar -tvf ../dist/yard-0.9.0.tar
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-0.9.0/
-rw-rw-r-- root/root        52 2026-09-20 07:00 yard-0.9.0/README.md
-rw-rw-r-- root/root        41 2026-09-20 07:00 yard-0.9.0/VERSION
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-0.9.0/docs/
-rw-rw-r-- root/root        30 2026-09-20 07:00 yard-0.9.0/docs/building.md
drwxrwxr-x root/root         0 2026-09-20 07:00 yard-0.9.0/src/
-rw-rw-r-- root/root        26 2026-09-20 07:00 yard-0.9.0/src/yard.py
```

`--prefix` is the directory everything is unpacked into, and the trailing slash is required. Without it the tar would unpack its files straight into the current directory, which is the kind of thing that gets a project talked about.

Three details in that listing matter. The owner is `root/root` on every entry — `git archive` never records the account that built it, so nothing local leaks into the file. The timestamp on every entry is the commit's own date, not the time the archive was made. And `docs/` is in there, because `v0.9.0` predates the attributes file.

```console runnable
$ git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar v1.0.0

$ tar -tvf ../dist/yard-1.0.0.tar
drwxrwxr-x root/root         0 2026-09-21 07:00 yard-1.0.0/
-rw-rw-r-- root/root        41 2026-09-21 07:00 yard-1.0.0/.gitattributes
-rw-rw-r-- root/root        52 2026-09-21 07:00 yard-1.0.0/README.md
-rw-rw-r-- root/root        78 2026-09-21 07:00 yard-1.0.0/VERSION
drwxrwxr-x root/root         0 2026-09-21 07:00 yard-1.0.0/src/
-rw-rw-r-- root/root        26 2026-09-21 07:00 yard-1.0.0/src/yard.py
```

The same command against the later tag, and `docs/` is gone. Nothing was deleted from the repository; the file is still there in the working tree and in the commit. It is simply not in releases.

## Shaping the archive

```console runnable
$ tar -xOf ../dist/yard-0.9.0.tar yard-0.9.0/VERSION
commit: $Format:%H$
built:  $Format:%cI$

$ tar -xOf ../dist/yard-1.0.0.tar yard-1.0.0/VERSION
commit: 995f683b50dc1b173d72be1ae656f0f202840377
built:  2026-09-21T07:00:00Z

$ git rev-parse v1.0.0^{commit}
995f683b50dc1b173d72be1ae656f0f202840377
```

`export-ignore` keeps a path out of archives. It is the attribute for everything a user of the release does not need: internal documentation, the continuous-integration configuration, test fixtures the size of a small country.

`export-subst` does the opposite — it fills something in. A file carrying that attribute is run through the same placeholder expansion `git log --format` uses, so `$Format:%H$` becomes the commit the archive was made from and `$Format:%cI$` becomes its date. In `v0.9.0`, without the attribute, the placeholders come out exactly as written.

That is what makes an unpacked tarball able to say where it came from. There is no `.git` directory inside it and no way to ask Git anything, so the answer has to be baked in at build time. [[attributes-and-portability]] covers the attribute system in full.

```console runnable
$ git get-tar-commit-id < ../dist/yard-1.0.0.tar
995f683b50dc1b173d72be1ae656f0f202840377

$ git get-tar-commit-id < ../dist/yard-0.9.0.tar
6478a606e47856da33a3d22b8a4af76ac735c96b
```

A tar made by `git archive` also carries the commit in its header, whether or not anything in the tree says so, and `git get-tar-commit-id` reads it back. A zip carries it as the archive comment, which is the stray hash `unzip` prints before the listing.

So a tarball that arrives with no provenance at all can still be asked which commit it is, as long as it was built this way.

## The same bytes every time

```console runnable
$ sha256sum ../dist/yard-1.0.0.tar
19e7fad6b147355d178125cc1ffd05fef954873e96a5223a33132ed2761c7311  ../dist/yard-1.0.0.tar

$ git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/again.tar v1.0.0

$ sha256sum ../dist/again.tar
19e7fad6b147355d178125cc1ffd05fef954873e96a5223a33132ed2761c7311  ../dist/again.tar

$ rm ../dist/again.tar
```

Built twice, identical. Everything that would normally vary — the build time, the user, the file ordering, the compression settings — is either taken from the commit or fixed.

This is the property the rest of the lesson rests on. If the archive were not reproducible, a checksum would only prove that a particular file had not changed since someone computed it. Because it is, the checksum proves something much stronger: anybody with the repository can rebuild the file and get the same answer, so the published checksum is checkable by a stranger with no trust in whoever published it.

```console runnable
$ git archive --format=tar.gz --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar.gz v1.0.0

$ git archive --format=zip --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.zip v1.0.0

$ unzip -l ../dist/yard-1.0.0.zip
Archive:  ../dist/yard-1.0.0.zip
995f683b50dc1b173d72be1ae656f0f202840377
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  2026-09-21 07:00   yard-1.0.0/
       41  2026-09-21 07:00   yard-1.0.0/.gitattributes
       52  2026-09-21 07:00   yard-1.0.0/README.md
       78  2026-09-21 07:00   yard-1.0.0/VERSION
        0  2026-09-21 07:00   yard-1.0.0/src/
       26  2026-09-21 07:00   yard-1.0.0/src/yard.py
---------                     -------
      197                     6 files

$ ls ../dist
yard-0.9.0.tar
yard-1.0.0.tar
yard-1.0.0.tar.gz
yard-1.0.0.zip
```

The zip listing shows the commit id as the archive comment, and the same timestamps and sizes. `git archive` writes to standard output when `-o` is left off, which is how it is usually used in a pipeline.

Note that `-o` is resolved relative to the repository when `-C` is used, not to the shell's directory — redirecting the output with `>` avoids having to think about it.

```console runnable
$ git archive --format=tar --prefix=yard-src/ v1.0.0:src | tar -tf -
yard-src/
yard-src/yard.py
```

A revision followed by a colon and a path archives that subtree instead of the whole thing, with the prefix applied as usual. Useful when a repository holds several things and a release is only one of them.

## Writing down what it is

An archive plus a checksum says *this file has not changed*. It does not say what the file is. A manifest does.

```console runnable
$ printf "name: yard\nversion: %s\ncommit: %s\ntree: %s\n" "$(git describe --tags v1.0.0)" "$(git rev-parse v1.0.0^{commit})" "$(git rev-parse v1.0.0^{tree})" > ../dist/MANIFEST

$ cat ../dist/MANIFEST
name: yard
version: v1.0.0
commit: 995f683b50dc1b173d72be1ae656f0f202840377
tree: 144d31c44799df558aabefeb57638bad10cd9954
```

Four lines, and the last two are the ones that matter. The commit is the exact history the archive was built from. The tree is the content that commit points at — two different commits with the same tree produce byte-identical archives, so the tree is the stronger statement about what is actually inside.

`git describe --tags` gives the version. Here it is just `v1.0.0`, because the tag is on the tip; on a later build it would read something like `v1.0.0-7-gabc1234`, which names the release the build came after and how far past it the build is.

## Checksums

```console runnable
$ cd ../dist

$ sha256sum MANIFEST yard-1.0.0.tar yard-1.0.0.tar.gz yard-1.0.0.zip > SHA256SUMS

$ cat SHA256SUMS
c0cb58adaa29342d9a18636086f298002a437008b15c5dc306bf0ce57c1d3ba5  MANIFEST
19e7fad6b147355d178125cc1ffd05fef954873e96a5223a33132ed2761c7311  yard-1.0.0.tar
f32953624a14d24d7bc786bff34ce20d5fe327a9334e86143554b0a48c77fa98  yard-1.0.0.tar.gz
f4b38410690fb87379bc5a7cf2131a0b83371894965c8893d179b3fcaf829099  yard-1.0.0.zip

$ sha256sum -c SHA256SUMS
MANIFEST: OK
yard-1.0.0.tar: OK
yard-1.0.0.tar.gz: OK
yard-1.0.0.zip: OK
```

The format is one line per file: the hash, two spaces, and the name. `sha256sum -c` reads it back, recomputes each file and prints a verdict per line.

The manifest is in the list too. A manifest nobody can check is decoration; including it means the commit and tree it names are covered by the same signature chain as the archives.

```console runnable
$ printf "x" >> yard-1.0.0.zip

$ sha256sum -c SHA256SUMS
MANIFEST: OK
yard-1.0.0.tar: OK
yard-1.0.0.tar.gz: OK
yard-1.0.0.zip: FAILED
sha256sum: WARNING: 1 computed checksum did NOT match

$ sha256sum -c --quiet SHA256SUMS
yard-1.0.0.zip: FAILED
sha256sum: WARNING: 1 computed checksum did NOT match

$ git -C ../book archive --format=zip --prefix=yard-1.0.0/ v1.0.0 > yard-1.0.0.zip

$ sha256sum -c --quiet SHA256SUMS; echo "status $?"
status 0
```

One byte appended to the zip, and the line changes to `FAILED`, a warning goes to the error stream, and the exit status is 1. `--quiet` prints only the failures, which is the form to use in a script: silence means everything matched.

Rebuilding the zip from the tag restores it exactly, and the check passes again with no output at all. That is reproducibility doing its job — the damaged file was not repaired, it was regenerated, and the regeneration matched a checksum computed before the damage.

## The other half

```console runnable
$ git -C ../book verify-tag v1.0.0
Good "git" signature for day@yard.example with ED25519 key SHA256:Ucts9FhGNe3g0HZd5kaP8lJ7/5izg2XdsiU8NTIgfsU

$ git -C ../book cat-file -p v1.0.0 | head -5
object 995f683b50dc1b173d72be1ae656f0f202840377
type commit
tag v1.0.0
tagger Day Baker <day@yard.example> 1789977600 +0000
```

The checksums prove the files have not changed since they were listed. They say nothing about who listed them. The signature on the tag is what closes that gap: it was made by a key, over the exact commit the manifest names, and it can be checked by anyone with the allowed signers file.

Put together, the chain runs: a signed tag names a commit; the manifest names the same commit and tree; the archives are reproducible from that commit; and the checksums cover both the archives and the manifest. Breaking any link in that chain is visible.

What is still missing is a signature over the checksum file itself, so that the list cannot be replaced wholesale along with the files. In practice that is done exactly as the tag was — `ssh-keygen -Y sign` over `SHA256SUMS`, published beside it — and the verification is the mirror image of `git verify-tag`.

## Where everything ended up

```console runnable
$ ls
MANIFEST
SHA256SUMS
yard-0.9.0.tar
yard-1.0.0.tar
yard-1.0.0.tar.gz
yard-1.0.0.zip

$ cat MANIFEST
name: yard
version: v1.0.0
commit: 995f683b50dc1b173d72be1ae656f0f202840377
tree: 144d31c44799df558aabefeb57638bad10cd9954

$ wc -l SHA256SUMS
4 SHA256SUMS
```

A release directory holding three archives, a manifest and a list of checksums, built entirely from two commands and a tag, with nothing in it that depends on which machine built it. Publishing it is somebody else's problem; [[hosted-project-workflows]] is where release pages and their attachments live.

## Practice

```task
id: release-build-an-archive
title: Build a release tarball
goal: |
  In the lab, make a folder called `dist` next to `book`, and build a tar archive of the `v1.0.0` tag into `../dist/yard-1.0.0.tar`, unpacking into a directory called `yard-1.0.0`.

  Write the archive's listing, long form, into `../listing.txt`, and the commit id recorded in the tar header into `../commitid.txt`.
hints:
  - '`git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar v1.0.0` is the whole command, and the trailing slash on the prefix is required.'
  - '`tar -tvf ../dist/yard-1.0.0.tar > ../listing.txt` is the long listing.'
  - '`git get-tar-commit-id < ../dist/yard-1.0.0.tar > ../commitid.txt` reads the header.'
setup: |
  RELA_DIR=/home/learner/lab/signing-and-releases/archiving
  @include shared/release-archive-start.sh
checks:
  - name: The source file is in the archive, under the prefix
    run: "grep -o 'yard-1.0.0/src/yard.py' /home/learner/lab/signing-and-releases/archiving/listing.txt"
    expect: "yard-1.0.0/src/yard.py"
  - name: Nothing is owned by the account that built it
    run: "grep -c 'root/root' /home/learner/lab/signing-and-releases/archiving/listing.txt"
    expect: "6"
  - name: The tar header names the tagged commit
    run: "cd /home/learner/lab/signing-and-releases/archiving/book && test \"$(cat ../commitid.txt)\" = \"$(git rev-parse v1.0.0^{commit})\" && echo same"
    expect: "same"
  - name: And rebuilding it gives the same bytes
    run: "cd /home/learner/lab/signing-and-releases/archiving/book && git archive --format=tar --prefix=yard-1.0.0/ v1.0.0 | cmp -s - ../dist/yard-1.0.0.tar && echo identical"
    expect: "identical"
solution: |
  cd ~/lab/signing-and-releases/archiving/book
  mkdir -p ../dist
  git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar v1.0.0
  tar -tvf ../dist/yard-1.0.0.tar > ../listing.txt
  git get-tar-commit-id < ../dist/yard-1.0.0.tar > ../commitid.txt
  cat ../listing.txt ../commitid.txt
```

```task
id: release-shape-the-archive
title: See what the attributes did
goal: |
  In the lab, make a `dist` folder and build a tar of each tag: `v0.9.0`, which has no attributes file, and `v1.0.0`, which has one.

  Write the listing of the older archive into `../old.txt` and of the newer one into `../new.txt`.

  Then write the `VERSION` file as it appears inside each archive into `../oldversion.txt` and `../newversion.txt`.
hints:
  - 'Use `--prefix=yard-0.9.0/` and `--prefix=yard-1.0.0/` so the two unpack into different directories.'
  - '`tar -tf` is enough for the listings here.'
  - '`tar -xOf ../dist/yard-1.0.0.tar yard-1.0.0/VERSION` prints one file from an archive to standard output without unpacking anything.'
setup: |
  RELA_DIR=/home/learner/lab/signing-and-releases/attributes
  @include shared/release-archive-start.sh
checks:
  - name: The older archive still carries the documentation
    run: "grep -c 'docs/building.md' /home/learner/lab/signing-and-releases/attributes/old.txt"
    expect: "1"
  - name: export-ignore kept it out of the newer one
    run: "grep -c 'docs/building.md' /home/learner/lab/signing-and-releases/attributes/new.txt || true"
    expect: "0"
  - name: Without the attribute the placeholder is left alone
    run: "head -1 /home/learner/lab/signing-and-releases/attributes/oldversion.txt"
    expect: "commit: $Format:%H$"
  - name: And with it the real commit is stamped in
    run: "cd /home/learner/lab/signing-and-releases/attributes/book && test \"$(head -1 ../newversion.txt)\" = \"commit: $(git rev-parse v1.0.0^{commit})\" && echo filled"
    expect: "filled"
solution: |
  cd ~/lab/signing-and-releases/attributes/book
  mkdir -p ../dist
  git archive --format=tar --prefix=yard-0.9.0/ -o ../dist/yard-0.9.0.tar v0.9.0
  git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar v1.0.0
  tar -tf ../dist/yard-0.9.0.tar > ../old.txt
  tar -tf ../dist/yard-1.0.0.tar > ../new.txt
  tar -xOf ../dist/yard-0.9.0.tar yard-0.9.0/VERSION > ../oldversion.txt
  tar -xOf ../dist/yard-1.0.0.tar yard-1.0.0/VERSION > ../newversion.txt
  cat ../old.txt ../new.txt ../oldversion.txt ../newversion.txt
```

```task
id: release-write-a-manifest
title: Write the manifest
goal: |
  In the lab, make a `dist` folder and write a file `../dist/MANIFEST` with exactly four lines, in this order:

  ```
  name: yard
  version: <what git describe --tags says about v1.0.0>
  commit: <the commit v1.0.0 points at>
  tree: <that commit's tree>
  ```
hints:
  - '`git rev-parse v1.0.0^{commit}` and `git rev-parse v1.0.0^{tree}` peel the tag to each one.'
  - '`git describe --tags v1.0.0` gives the version string.'
  - 'One `printf` with four `%s` placeholders and four command substitutions writes the whole file.'
setup: |
  RELA_DIR=/home/learner/lab/signing-and-releases/manifesting
  @include shared/release-archive-start.sh
checks:
  - name: It names the release
    run: "sed -n '1,2p' /home/learner/lab/signing-and-releases/manifesting/dist/MANIFEST"
    expect: |
      name: yard
      version: v1.0.0
  - name: The commit line matches the tag
    run: "cd /home/learner/lab/signing-and-releases/manifesting/book && test \"$(sed -n '3p' ../dist/MANIFEST)\" = \"commit: $(git rev-parse v1.0.0^{commit})\" && echo ok"
    expect: "ok"
  - name: The tree line matches it too
    run: "cd /home/learner/lab/signing-and-releases/manifesting/book && test \"$(sed -n '4p' ../dist/MANIFEST)\" = \"tree: $(git rev-parse v1.0.0^{tree})\" && echo ok"
    expect: "ok"
  - name: And there is nothing else in the file
    run: "wc -l < /home/learner/lab/signing-and-releases/manifesting/dist/MANIFEST"
    expect: "4"
solution: |
  cd ~/lab/signing-and-releases/manifesting/book
  mkdir -p ../dist
  printf "name: yard\nversion: %s\ncommit: %s\ntree: %s\n" "$(git describe --tags v1.0.0)" "$(git rev-parse v1.0.0^{commit})" "$(git rev-parse v1.0.0^{tree})" > ../dist/MANIFEST
  cat ../dist/MANIFEST
```

```task
id: release-check-the-checksums
title: Record, break and restore
goal: |
  In the lab, make a `dist` folder and build three archives of `v1.0.0` into it, all unpacking into `yard-1.0.0`: a tar, a tar.gz and a zip.

  Record their checksums in `../dist/SHA256SUMS`, naming the files in that order, and write the result of checking them into `../ok.txt`.

  Then append the single character `x` to the zip, check again quietly and write that result, with its exit status on a line of its own reading `status <n>`, into `../broken.txt`.

  Finally rebuild the zip from the tag, check quietly once more, and write that result and its status the same way into `../fixed.txt`.
hints:
  - 'Run `sha256sum` from inside `dist`, so the names in the file have no directory in front of them.'
  - '`printf "x" >> yard-1.0.0.zip` is the damage.'
  - '`sha256sum -c --quiet SHA256SUMS > ../broken.txt 2>&1` then `echo "status $?" >> ../broken.txt`.'
  - 'Rebuild with `git -C ../book archive --format=zip --prefix=yard-1.0.0/ v1.0.0 > yard-1.0.0.zip`, redirecting rather than using `-o`.'
setup: |
  RELA_DIR=/home/learner/lab/signing-and-releases/checking
  @include shared/release-archive-start.sh
checks:
  - name: Three files were recorded
    run: "grep -c . /home/learner/lab/signing-and-releases/checking/dist/SHA256SUMS"
    expect: "3"
  - name: They all matched to begin with
    run: "grep -c ': OK' /home/learner/lab/signing-and-releases/checking/ok.txt"
    expect: "3"
  - name: The damaged zip was caught, and the status said so
    run: "cat /home/learner/lab/signing-and-releases/checking/broken.txt"
    expect: |
      yard-1.0.0.zip: FAILED
      sha256sum: WARNING: 1 computed checksum did NOT match
      status 1
  - name: And rebuilding it from the tag matched the old checksum exactly
    run: "cat /home/learner/lab/signing-and-releases/checking/fixed.txt"
    expect: "status 0"
solution: |
  cd ~/lab/signing-and-releases/checking/book
  mkdir -p ../dist
  git archive --format=tar --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar v1.0.0
  git archive --format=tar.gz --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.tar.gz v1.0.0
  git archive --format=zip --prefix=yard-1.0.0/ -o ../dist/yard-1.0.0.zip v1.0.0
  cd ../dist
  sha256sum yard-1.0.0.tar yard-1.0.0.tar.gz yard-1.0.0.zip > SHA256SUMS
  sha256sum -c SHA256SUMS > ../ok.txt 2>&1
  printf "x" >> yard-1.0.0.zip
  sha256sum -c --quiet SHA256SUMS > ../broken.txt 2>&1
  echo "status $?" >> ../broken.txt
  git -C ../book archive --format=zip --prefix=yard-1.0.0/ v1.0.0 > yard-1.0.0.zip
  sha256sum -c --quiet SHA256SUMS > ../fixed.txt 2>&1
  echo "status $?" >> ../fixed.txt
  cat ../ok.txt ../broken.txt ../fixed.txt
```

## Check yourself

```quiz
id: release-reproducible
question: "Why is `git archive` byte-for-byte reproducible from the same tag?"
options:
  - id: a
    text: "Because Git caches the archive after the first build."
  - id: b
    text: "Because everything that would normally vary — timestamps, owner, file order — is taken from the commit or fixed, rather than from the machine."
    correct: true
  - id: c
    text: "Because the tag is signed."
  - id: d
    text: "It is not; only the uncompressed tar is reproducible."
explanation: "Entries carry the commit's date and a fixed `root/root` owner, the order comes from the tree, and the compression settings are fixed, so the tar and the tar.gz both come out identical every time. That is what makes a published checksum checkable by a stranger: they can rebuild the file and get the same hash."
```

```quiz
id: release-export-subst
question: "A tarball unpacks with no `.git` directory. How can the file `VERSION` inside it name the commit it was built from?"
options:
  - id: a
    text: "The build script wrote it afterwards."
  - id: b
    text: "`VERSION` carries the `export-subst` attribute, so `git archive` expanded `$Format:%H$` into the commit as the archive was written."
    correct: true
  - id: c
    text: "Git stores a hidden copy of the commit in every archive entry."
  - id: d
    text: "It cannot; the placeholder stays literal."
explanation: "`export-subst` runs the file through the same placeholder expansion `git log --format` uses, at archive time. The companion attribute is `export-ignore`, which keeps a path out of the archive entirely. In the tag made before the attributes file existed, the same placeholders come out exactly as typed."
```

```quiz
id: release-get-tar-commit-id
question: "A tar arrives with no manifest and no documentation. What does `git get-tar-commit-id < file.tar` tell you?"
options:
  - id: a
    text: "Nothing, unless the tar was signed."
  - id: b
    text: "The commit the archive was built from, which `git archive` records in the tar header."
    correct: true
  - id: c
    text: "The checksum of the archive."
  - id: d
    text: "The tag name."
explanation: "`git archive` writes the commit into the tar's header and into a zip's archive comment, independently of anything in the tree. It gives you the commit, not the tag — a commit can carry several tags or none — and it only works for archives Git produced."
```

```quiz
id: release-what-sums-prove
question: "A release publishes `SHA256SUMS` beside its archives, and `sha256sum -c` passes. What has that proved?"
options:
  - id: a
    text: "That the archives came from the project's maintainers."
  - id: b
    text: "That the archives match the list — and nothing about who wrote the list."
    correct: true
  - id: c
    text: "That the tag they were built from is signed."
  - id: d
    text: "That the archives are reproducible."
explanation: "Anyone who replaces the archives can replace the list with them. The checksums close the gap between the file and the list; a signature over the tag, and over the checksum file itself, is what closes the gap between the list and a person. Reproducibility is the third leg: it lets a stranger rebuild the archive and compare, without trusting either."
```
