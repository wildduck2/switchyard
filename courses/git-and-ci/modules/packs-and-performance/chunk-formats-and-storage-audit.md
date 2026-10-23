---
id: chunk-formats-and-storage-audit
title: "Chunk formats and storage audit"
summary: "Every acceleration file in this module has a documented binary layout, and the documentation ships with Git. This lesson reads the seven gitformat manual pages, then walks a packed store file by file with a small inspector that prints each header and chunk table, checking every length against the counts Git reports."
minutes: 90
objectives:
  - "Find the seven `gitformat-*` manual pages with `man -k` and open them through `git help format-<name>`"
  - "Quote the two rules that govern every chunk table: the (C+1) rows, and the four zero bytes at the end"
  - "Read a pack header with `od` and decode the signature, version and object count by hand"
  - "Recognise the pack index and reverse index signatures and find the object count in the fanout table"
  - "Print a commit-graph's chunk table and account for every chunk length against the commit count"
  - "Do the same for a multi-pack-index, including its pack-name and offset chunks"
  - "Read the staging area's own header and watch its entry count follow `git add`"
  - "Run the three verifiers over one store and record their exit statuses"
  - "Decide which of these files can be deleted and rebuilt, and which cannot"
sources:
  - title: "gitformat-chunk(5)"
    url: https://git-scm.com/docs/gitformat-chunk
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
  - title: "gitformat-commit-graph(5)"
    url: https://git-scm.com/docs/gitformat-commit-graph
  - title: "gitformat-index(5)"
    url: https://git-scm.com/docs/gitformat-index
resources:
  - title: "git-verify-pack(1)"
    url: https://git-scm.com/docs/git-verify-pack
    kind: reference
    note: "The verifier for a pack and its index."
  - title: "gitformat-loose(5)"
    url: https://git-scm.com/docs/gitformat-loose
    kind: reference
    note: "The one object format in the store that is not covered here."
---

## Seven formats, documented on the machine

Everything this module has built — packs, indexes, reverse indexes, commit-graphs, multi-pack-indexes — is a binary file with a published layout, and the layouts are installed next to Git itself.

```console runnable
$ man -k gitformat
gitformat-bundle (5) - The bundle file format
gitformat-chunk (5)  - Chunk-based file formats
gitformat-commit-graph (5) - Git commit-graph format
gitformat-index (5)  - Git index format
gitformat-loose (5)  - Git loose object format
gitformat-pack (5)   - Git pack format
gitformat-signature (5) - Git cryptographic signature formats

$ git help -g | grep format; print "status $?"
status 1

$ MANPAGER=cat MANWIDTH=80 git help format-chunk | grep -B1 -A1 "rows of 12 bytes"
       The chunk-based region starts with a table of contents describing where
       each chunk starts and ends. This consists of (C+1) rows of 12 bytes
       each, where C is the number of chunks. Consider the following table:

$ MANPAGER=cat MANWIDTH=80 git help format-chunk | grep -A2 "final entry in the table"
       The final entry in the table of contents must be four zero bytes. This
       confirms that the table of contents is ending and provides the offset
       for the end of the chunk-based data.
```

Seven manual pages in section 5, found with `man -k` rather than with `git help -g`: they are file-format pages, not concept guides, which is why the grep over the guide list comes back empty with a status of 1. The names all begin with `gitformat-`, and `git help` adds that prefix for you — `git help format-chunk` opens `gitformat-chunk(5)`.

Two sentences from that page govern every chunk-based file below. The table of contents is `(C+1)` rows of twelve bytes, where C is the number of chunks: four bytes of chunk ID and eight bytes of offset. And the final row's ID is four zero bytes, which both ends the table and gives the offset where the chunk data stops — so the last chunk's length is computable like all the others.

## The store under audit

```console runnable
$ git count-objects -v
count: 0
size: 0
in-pack: 69
packs: 2
size-pack: 9
prune-packable: 0
garbage: 0
size-garbage: 0

$ ls .git/objects/pack
multi-pack-index
pack-9105f734ad274f4917ac6188532fac997a696d2f.idx
pack-9105f734ad274f4917ac6188532fac997a696d2f.pack
pack-9105f734ad274f4917ac6188532fac997a696d2f.rev
pack-926c173f67c6f6736152369eb5f597da5ae5431f.idx
pack-926c173f67c6f6736152369eb5f597da5ae5431f.pack
pack-926c173f67c6f6736152369eb5f597da5ae5431f.rev

$ ls .git/objects/info
commit-graph
```

Sixty-nine objects in two packs, each pack with an index and a reverse index, a commit-graph in `objects/info`, and a multi-pack-index in `objects/pack`. Eight binary files, five formats. Beside the repository sits `chunk-audit.sh`, the inspector this lesson reads them with.

## A pack starts with four letters

```console runnable
$ P=$(ls .git/objects/pack/*.pack | head -1)

$ od -A d -t x1 -N 12 "$P"
0000000 50 41 43 4b 00 00 00 02 00 00 00 21
0000012

$ sh ../chunk-audit.sh "$P"
format:  pack
version: 2
objects: 33

$ MANPAGER=cat MANWIDTH=80 git help format-pack | grep "signature is"
                   The signature is: {'P', 'A', 'C', 'K'}
               The signature is: {'M', 'I', 'D', 'X'}
```

Twelve bytes of header, and `od -t x1` is enough to read all of it: `50 41 43 4b` is `PACK` in ASCII, `00 00 00 02` is the version, and `00 00 00 21` is the object count — hexadecimal 21, so thirty-three objects. The inspector prints the same three facts, and the manual page confirms both signatures you will meet in `gitformat-pack(5)`: one for a pack, one for the multi-pack-index that indexes several.

Nothing here required Git. A header this simple is the reason a corrupted pack can be identified by its first four bytes even when no Git command will touch it.

## The index and the reverse index beside it

```console runnable
$ I="${P%.pack}.idx"

$ od -A d -t x1 -N 8 "$I"
0000000 ff 74 4f 63 00 00 00 02
0000008

$ sh ../chunk-audit.sh "$I"
format:  pack index
version: 2
objects: 33

$ git show-index < "$I" | wc -l
33

$ R="${P%.pack}.rev"; sh ../chunk-audit.sh "$R"
format:  reverse index
version: 1
hash:    1

$ wc -c < "$R"
184
```

The pack index's signature is not letters: `ff 74 4f 63` is the four bytes `\377tOc`, chosen because it cannot be mistaken for the version-1 index format that had no signature at all. Version two follows.

The object count is not in the header — it is the last slot of the fanout table. The fanout is 256 four-byte counts, one per leading byte of the object name, each holding the number of objects whose first byte is less than or equal to that value. So the 256th entry is the total, which the inspector reads at byte 1028: eight bytes of header plus 255 four-byte slots. Thirty-three, the same number `git show-index` counts and the same number the pack header declares.

The reverse index is the smallest file in the store. `RIDX`, version one, hash version one, and then four bytes per object giving pack order for each index position. A hundred and eighty-four bytes for thirty-three objects: twelve of header, a hundred and thirty-two of data, and two twenty-byte checksums — one for the pack it belongs to, one for itself.

## A chunk table instead of a fixed layout

The commit-graph and the multi-pack-index both have more to store than a fixed header can describe, and both allow new sections to be added without breaking old readers. That is what the chunk format is for, and reading one is twelve bytes of arithmetic per chunk. Here is how the inspector does it:

```sh
be() { od -An -tu"$2" -N"$2" -j "$1" --endian=big "$f" | tr -d ' '; }
hex() { od -An -tx1 -N4 "$f" | tr -d ' \n'; }
text() { dd if="$f" bs=1 skip="$1" count=4 2>/dev/null; }

table() {               # the chunk table: (C+1) rows of twelve bytes
  row="$1"; n="$2"; i=0
  printf '%-6s %8s %8s\n' chunk offset length
  while [ "$i" -lt "$n" ]; do
    printf '%-6s %8d %8d\n' "$(text "$row")" "$(be $((row + 4)) 8)" \
      "$(( $(be $((row + 16)) 8) - $(be $((row + 4)) 8) ))"
    row=$((row + 12)); i=$((i + 1))
  done
  printf '%-6s %8d\n' end "$(be $((row + 4)) 8)"
}
```

`be` reads a big-endian number of a given width at a given offset, `text` reads four bytes as characters, and `table` walks the rows: each chunk's length is the next row's offset minus its own. The `case` that follows switches on the first four bytes and knows six signatures, which is why the same script can read a pack, an index, a reverse index, a commit-graph, a multi-pack-index or the staging area.

```console runnable
$ sh ../chunk-audit.sh .git/objects/info/commit-graph
format:  commit-graph
version: 1
hash:    1
chunks:  6
chunk    offset   length
OIDF         92     1024
OIDL       1116      400
CDAT       1516      720
GDA2       2236       80
BIDX       2316       80
BDAT       2396       61
end        2457

$ git rev-list --count HEAD
20

$ git commit-graph verify; print "status $?"
status 0

$ MANPAGER=cat MANWIDTH=80 git help format-commit-graph | grep -A1 "1-byte number (C)"
           1-byte number (C) of "chunks"
```

Six chunks, and every length accounts for itself against twenty commits:

- `OIDF` is 1024 bytes: the same 256-slot fanout the pack index uses.
- `OIDL` is 400: twenty commit IDs at twenty bytes each.
- `CDAT` is 720: thirty-six bytes per commit — the root tree, two parent positions, the committer date and the generation number.
- `GDA2` is 80: four bytes per commit of generation data, the corrected commit dates that make ancestry questions cheap.
- `BIDX` is 80: four bytes per commit, the index into the Bloom data.
- `BDAT` is 61: the Bloom filters themselves, written because the graph was built with `--changed-paths`.

The table ends at 2457, and the file is 2477 bytes — twenty bytes more, the trailing hash over everything before it. Delete `BIDX` and `BDAT` from the picture and the file still works, with one fewer acceleration; that is the whole point of a chunk format.

## The same table over two packs

```console runnable
$ sh ../chunk-audit.sh .git/objects/pack/multi-pack-index
format:  multi-pack-index
version: 1
hash:    1
chunks:  4
packs:   2
chunk    offset   length
PNAM         72      100
OIDF        172     1024
OIDL       1196     1380
OOFF       2576      552
end        3128

$ git cat-file --batch-all-objects --batch-check | wc -l
69

$ git multi-pack-index verify; print "status $?"
status 0
```

Four chunks, two packs, and the arithmetic again:

- `PNAM` is 100 bytes: two pack names at fifty bytes each, which is `pack-`, forty hexadecimal characters, `.idx` and a terminating zero.
- `OIDF` is 1024: the fanout, as everywhere.
- `OIDL` is 1380: sixty-nine object IDs at twenty bytes — and sixty-nine is exactly what the store reports.
- `OOFF` is 552: eight bytes per object, a pack number and an offset into it.

Eight bytes per object rather than four, because an offset must reach anywhere in a pack of any size; packs larger than two gigabytes push their offsets into a further `LOFF` chunk that this file does not need. The file ends at 3128 with the same twenty-byte trailer.

## The oldest format in the repository

```console runnable
$ sh ../chunk-audit.sh .git/index
format:  index
version: 2
entries: 3

$ git ls-files | wc -l
3

$ printf "spare\n" > spare.md; git add spare.md; sh ../chunk-audit.sh .git/index
format:  index
version: 2
entries: 4

$ git rm --cached -q spare.md; rm spare.md; sh ../chunk-audit.sh .git/index
format:  index
version: 2
entries: 3

$ MANPAGER=cat MANWIDTH=80 git help format-index | grep -B1 dircache
               4-byte signature:
                 The signature is { 'D', 'I', 'R', 'C' } (stands for "dircache")
```

`DIRC`, for dircache, version two, three entries — and the entry count is not a cache of anything. It is the staging area, so it follows what you stage: four entries after a `git add`, three again when the file is removed from the index. The layout is the subject of [[index-and-tree-plumbing]]; what matters here is that it is the one file in this lesson you cannot delete and rebuild from the objects, because it holds the state of your next commit.

## The audit

```console runnable
$ for g in .git/objects/pack/*.idx; do git verify-pack "$g" >/dev/null 2>&1; print "verify-pack status $?"; done
verify-pack status 0
verify-pack status 0

$ git commit-graph verify >/dev/null 2>&1; print "commit-graph status $?"
commit-graph status 0

$ git multi-pack-index verify >/dev/null 2>&1; print "multi-pack-index status $?"
multi-pack-index status 0

$ git fsck --connectivity-only >/dev/null 2>&1; print "fsck status $?"
fsck status 0

$ wc -c .git/objects/pack/* .git/objects/info/commit-graph .git/index | sed "s|.git/objects/pack/||"
 3148 multi-pack-index
 1996 pack-9105f734ad274f4917ac6188532fac997a696d2f.idx
 2840 pack-9105f734ad274f4917ac6188532fac997a696d2f.pack
  184 pack-9105f734ad274f4917ac6188532fac997a696d2f.rev
 2080 pack-926c173f67c6f6736152369eb5f597da5ae5431f.idx
 2928 pack-926c173f67c6f6736152369eb5f597da5ae5431f.pack
  196 pack-926c173f67c6f6736152369eb5f597da5ae5431f.rev
 2477 .git/objects/info/commit-graph
  300 .git/index
16149 total
```

Four verifiers, four zeroes, and a byte tally of every file the store keeps. That is the whole audit, and it is worth knowing by hand because each answer tells you something different: `git verify-pack` reads a pack against its index, `git commit-graph verify` and `git multi-pack-index verify` check a cache against the objects it claims to describe, and `git fsck --connectivity-only` ignores all of them and walks the real graph.

When one of the caches fails, the fix is to delete the file and write it again — the commit-graph, the multi-pack-index, the reverse indexes and the bitmaps are all derived, and none of them holds anything the packs do not. When a pack fails, nothing in this lesson will save you, and the recovery belongs to [[maintenance-and-integrity]] and to whatever copy of the repository you still have.

## Practice

```task
id: audit-read-the-headers
title: Read four headers by hand
goal: |
  Work in `~/lab/packs-and-performance/headers/yard`, with the inspector at `../chunk-audit.sh`.

  Read the headers of the store's files and write four files in the directory above the yard:

  - `../pack.txt`: the inspector's output for the first `.pack` file in `.git/objects/pack`, as `ls` sorts them;
  - `../idx.txt`: its output for that pack's `.idx` file;
  - `../rev.txt`: its output for that pack's `.rev` file;
  - `../both.txt`: the object counts the two `.idx` headers report, one per line, smallest first.
hints:
  - 'Capture the path first - `P=$(ls .git/objects/pack/*.pack | head -1)` - and derive the others with `${P%.pack}.idx`.'
  - 'The inspector takes one file and prints three or four lines.'
  - '`sort -n` orders the two counts.'
checks:
  - name: The pack header
    run: "cd /home/learner/lab/packs-and-performance/headers && cat pack.txt"
    expect: |
      format:  pack
      version: 2
      objects: 33
  - name: The index beside it
    run: "cd /home/learner/lab/packs-and-performance/headers && cat idx.txt"
    expect: |
      format:  pack index
      version: 2
      objects: 33
  - name: And the reverse index
    run: "cd /home/learner/lab/packs-and-performance/headers && cat rev.txt"
    expect: |
      format:  reverse index
      version: 1
      hash:    1
  - name: Both packs accounted for
    run: "cd /home/learner/lab/packs-and-performance/headers && cat both.txt"
    expect: |
      33
      36
setup: |
  AUDIT_DIR=/home/learner/lab/packs-and-performance/headers
  @include shared/audit-start.sh
solution: |
  cd ~/lab/packs-and-performance/headers/yard
  P=$(ls .git/objects/pack/*.pack | head -1)
  sh ../chunk-audit.sh "$P" > ../pack.txt
  sh ../chunk-audit.sh "${P%.pack}.idx" > ../idx.txt
  sh ../chunk-audit.sh "${P%.pack}.rev" > ../rev.txt
  for i in .git/objects/pack/*.idx; do sh ../chunk-audit.sh "$i" | sed -n 's/^objects: //p'; done | sort -n > ../both.txt
  cat ../pack.txt ../idx.txt ../rev.txt ../both.txt
```

```task
id: audit-the-chunk-table
title: Account for every commit-graph chunk
goal: |
  Work in `~/lab/packs-and-performance/chunks/yard`, with the inspector at `../chunk-audit.sh`.

  Print the commit-graph's chunk table and check its lengths against the history. Write four files in the directory above the yard:

  - `../chunks.txt`: the number of chunks the header reports;
  - `../labels.txt`: the chunk IDs in table order, space separated, on one line;
  - `../percommit.txt`: the `OIDL` chunk's length divided by the number of commits;
  - `../trailer.txt`: the file's size in bytes minus the table's end offset.
hints:
  - 'Save the inspector output once and read it four times.'
  - 'The chunk rows are the lines whose first field is upper case; the header row and the end row are not.'
  - '`git rev-list --count HEAD` counts the commits.'
checks:
  - name: Six chunks
    run: "cd /home/learner/lab/packs-and-performance/chunks && cat chunks.txt"
    expect: "6"
  - name: In table order
    run: "cd /home/learner/lab/packs-and-performance/chunks && cat labels.txt"
    expect: "OIDF OIDL CDAT GDA2 BIDX BDAT"
  - name: One object name per commit
    run: "cd /home/learner/lab/packs-and-performance/chunks && cat percommit.txt"
    expect: "20"
  - name: And a hash at the end
    run: "cd /home/learner/lab/packs-and-performance/chunks && cat trailer.txt"
    expect: "20"
setup: |
  AUDIT_DIR=/home/learner/lab/packs-and-performance/chunks
  @include shared/audit-start.sh
solution: |
  cd ~/lab/packs-and-performance/chunks/yard
  G=.git/objects/info/commit-graph
  sh ../chunk-audit.sh "$G" > ../table.txt
  sed -n 's/^chunks:  //p' ../table.txt > ../chunks.txt
  grep -E '^[A-Z]' ../table.txt | awk '{print $1}' | tr '\n' ' ' | sed 's/ *$//' > ../labels.txt
  echo "" >> ../labels.txt
  OIDL=$(awk '/^OIDL/ {print $3}' ../table.txt)
  N=$(git rev-list --count HEAD)
  echo $((OIDL / N)) > ../percommit.txt
  END=$(awk '/^end/ {print $2}' ../table.txt)
  SIZE=$(wc -c < "$G")
  echo $((SIZE - END)) > ../trailer.txt
  cat ../chunks.txt ../labels.txt ../percommit.txt ../trailer.txt
```

```task
id: audit-cross-check-the-midx
title: Cross-check the multi-pack-index
goal: |
  Work in `~/lab/packs-and-performance/cross/yard`, with the inspector at `../chunk-audit.sh`.

  Print the multi-pack-index's chunk table and check it against what the store reports. Write four files in the directory above the yard:

  - `../packs.txt`: the number of packs the header reports;
  - `../names.txt`: the `PNAM` chunk's length divided by the number of packs;
  - `../objects.txt`: the `OIDL` chunk's length divided by twenty, the size of an object name;
  - `../store.txt`: the `in-pack:` line of `git count-objects -v`.
hints:
  - 'A pack name in `PNAM` is `pack-`, forty hexadecimal characters, `.idx` and a terminating zero byte.'
  - 'The `OIDL` length over twenty should equal the object count the store reports.'
  - '`grep in-pack` picks the one line out of `git count-objects -v`.'
checks:
  - name: Two packs indexed
    run: "cd /home/learner/lab/packs-and-performance/cross && cat packs.txt"
    expect: "2"
  - name: Fifty bytes per pack name
    run: "cd /home/learner/lab/packs-and-performance/cross && cat names.txt"
    expect: "50"
  - name: Sixty-nine object names
    run: "cd /home/learner/lab/packs-and-performance/cross && cat objects.txt"
    expect: "69"
  - name: Which is what the store says
    run: "cd /home/learner/lab/packs-and-performance/cross && cat store.txt"
    expect: "in-pack: 69"
setup: |
  AUDIT_DIR=/home/learner/lab/packs-and-performance/cross
  @include shared/audit-start.sh
solution: |
  cd ~/lab/packs-and-performance/cross/yard
  sh ../chunk-audit.sh .git/objects/pack/multi-pack-index > ../table.txt
  sed -n 's/^packs:   //p' ../table.txt > ../packs.txt
  P=$(cat ../packs.txt)
  PNAM=$(awk '/^PNAM/ {print $3}' ../table.txt)
  echo $((PNAM / P)) > ../names.txt
  OIDL=$(awk '/^OIDL/ {print $3}' ../table.txt)
  echo $((OIDL / 20)) > ../objects.txt
  git count-objects -v | grep in-pack > ../store.txt
  cat ../packs.txt ../names.txt ../objects.txt ../store.txt
```

```task
id: audit-verify-the-store
title: Verify everything, and tally the formats
goal: |
  Work in `~/lab/packs-and-performance/verify/yard`, with the inspector at `../chunk-audit.sh`.

  Run every verifier the store has and summarise what it holds. Write four files in the directory above the yard:

  - `../status.txt`: five exit statuses, one per line - `git verify-pack` on each `.idx` in `ls` order, then `git commit-graph verify`, then `git multi-pack-index verify`, then `git fsck --connectivity-only`;
  - `../kinds.txt`: a tally of the formats the inspector finds across `.git/objects/pack` and `.git/objects/info`, as the count then the format name, sorted, with no leading spaces;
  - `../refuse.txt`: the inspector's output for `ledger.md`;
  - `../refusestatus.txt`: the exit status of that run.
hints:
  - 'Send each verifier output to `/dev/null` and record only `$?`.'
  - 'The inspector prints the format on a line beginning `format:`; `sed -n "s/^format:  //p"` leaves the name alone.'
  - 'A file that is not one of the six formats is reported as unknown, and the inspector exits 1.'
checks:
  - name: Everything verifies
    run: "cd /home/learner/lab/packs-and-performance/verify && cat status.txt"
    expect: |
      0
      0
      0
      0
      0
  - name: Five formats, eight files
    run: "cd /home/learner/lab/packs-and-performance/verify && cat kinds.txt"
    expect: |
      1 commit-graph
      1 multi-pack-index
      2 pack
      2 pack index
      2 reverse index
  - name: Prose is not a format
    run: "cd /home/learner/lab/packs-and-performance/verify && cat refuse.txt"
    expect: "format:  unknown (first four bytes 54686520)"
  - name: And it says so with its status
    run: "cd /home/learner/lab/packs-and-performance/verify && cat refusestatus.txt"
    expect: "1"
setup: |
  AUDIT_DIR=/home/learner/lab/packs-and-performance/verify
  @include shared/audit-start.sh
solution: |
  cd ~/lab/packs-and-performance/verify/yard
  rm -f ../status.txt
  for i in .git/objects/pack/*.idx; do
    git verify-pack "$i" > /dev/null 2>&1
    echo $? >> ../status.txt
  done
  git commit-graph verify > /dev/null 2>&1; echo $? >> ../status.txt
  git multi-pack-index verify > /dev/null 2>&1; echo $? >> ../status.txt
  git fsck --connectivity-only > /dev/null 2>&1; echo $? >> ../status.txt
  for f in .git/objects/pack/* .git/objects/info/*; do
    sh ../chunk-audit.sh "$f" | sed -n 's/^format:  //p'
  done | sort | uniq -c | sed 's/^ *//' > ../kinds.txt
  sh ../chunk-audit.sh ledger.md > ../refuse.txt
  echo $? > ../refusestatus.txt
  cat ../status.txt ../kinds.txt ../refuse.txt ../refusestatus.txt
```

## Check yourself

```quiz
id: audit-find-the-pages
question: "`git help -g | grep format` prints nothing. How do you find the file-format documentation?"
options:
  - id: a
    text: "They are manual pages in section 5: `man -k gitformat` lists them, and `git help format-<name>` opens one"
    correct: true
  - id: b
    text: "They are only on the web; a local Git install ships command pages alone"
  - id: c
    text: "`git help -a` lists them, under the plumbing commands"
  - id: d
    text: "They are in `.git/info/formats`, written when the repository is created"
explanation: |
  The seven `gitformat-*` pages are installed with Git as section 5 (file format) manual pages. `git help -g` lists concept guides, which these are not, so the grep comes back empty with status 1. `man -k gitformat` finds all seven, and `git help format-chunk` works because `git help` adds the `gitformat-` prefix for you.
```

```quiz
id: audit-last-chunk-length
question: "A chunk table has six chunk rows. How long is the sixth chunk?"
options:
  - id: a
    text: "The seventh row's offset minus the sixth's — the final row has a zero ID and exists to supply that offset"
    correct: true
  - id: b
    text: "The file size minus the sixth row's offset"
  - id: c
    text: "It is in a length field beside the offset in each row"
  - id: d
    text: "Unknown; the last chunk must be read until the data stops making sense"
explanation: |
  Every row is four bytes of ID and eight bytes of offset, with no length field, so a chunk's length is always the next row's offset minus its own. That is why the table has `(C+1)` rows: the final row's four zero bytes end the table and its offset marks where the chunk data stops. The file size would give the wrong answer, because the trailing hash — twenty bytes for SHA-1 — comes after the chunks.
```

```quiz
id: audit-oidl-arithmetic
question: "A multi-pack-index's `OIDL` chunk is 1380 bytes in a SHA-1 repository. What does that tell you?"
options:
  - id: a
    text: "It indexes sixty-nine objects, because the chunk is one twenty-byte object name per object"
    correct: true
  - id: b
    text: "It indexes 1380 objects, one byte each"
  - id: c
    text: "It covers sixty-nine packs, one name per pack"
  - id: d
    text: "Nothing: `OIDL` is a lookup table whose size depends on the fanout, not on the object count"
explanation: |
  `OIDL` is the object ID list: every object the index covers, in lexicographic order, at the repository's hash length. 1380 divided by 20 is 69, which is exactly the `in-pack` count the store reports. The fanout chunk `OIDF` is the one with a fixed size — 256 slots of four bytes, 1024 bytes, whatever the object count.
```

```quiz
id: audit-which-files-are-derived
question: "An audit reports that `git commit-graph verify` fails while `git fsck --connectivity-only` passes. What is the repair?"
options:
  - id: a
    text: "Delete the commit-graph and write it again — it is derived from the objects and holds nothing of its own"
    correct: true
  - id: b
    text: "Restore the repository from a backup; a failed verify means object loss"
  - id: c
    text: "Run `git fsck --strict`, which rebuilds the graph as a side effect"
  - id: d
    text: "Edit the damaged chunk in place with the offsets the chunk table gives"
explanation: |
  The commit-graph, the multi-pack-index, the reverse indexes and the bitmaps are caches: every fact in them is recoverable from the packs, which is why a clean `fsck` next to a failing cache verify means nothing has been lost. Deleting the file and writing it again is the whole repair. The staging area and the packs themselves are the files that hold something unique.
```
