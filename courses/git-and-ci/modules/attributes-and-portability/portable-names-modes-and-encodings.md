---
id: portable-names-modes-and-encodings
title: "Names, modes and encodings"
summary: "A repository has to mean the same thing on three operating systems that disagree about permissions, symbolic links, letter case, accented characters and what a file name may contain. This lesson reads what the index actually records, promotes a script with `git update-index --chmod=+x`, finds the names that will not survive a checkout elsewhere, and stores a UTF-16 file as UTF-8."
minutes: 75
objectives:
  - "Read `git ls-files --stage` and name the four modes Git can record"
  - "Change the executable bit in the index with `git update-index --chmod`, and see it in `git diff --summary`"
  - "Say what `core.fileMode` turns off, and when that is the right answer"
  - "Predict what a checkout does on a machine with `core.symlinks` set to false"
  - "Find case collisions, reserved names and forbidden characters before someone else does"
  - "Explain how Git prints a non-ASCII path, and what `core.quotePath` changes"
  - "Store a UTF-16 working file as UTF-8 with `working-tree-encoding`, and say why a BOM is demanded"
sources:
  - title: "git-update-index(1)"
    url: https://git-scm.com/docs/git-update-index
  - title: "gitattributes(5), working-tree-encoding"
    url: https://git-scm.com/docs/gitattributes#_working_tree_encoding
  - title: "git-config(1), core.fileMode"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-corefileMode
resources:
  - title: "git-config(1), core.ignoreCase"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreignoreCase
    kind: reference
    note: "Set for you when Git detects a case-insensitive filesystem, and worth understanding before you change it."
  - title: "git-config(1), core.precomposeUnicode"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreprecomposeUnicode
    kind: reference
    note: "The macOS setting that decides whether a decomposed name is converted back on the way into Git."
  - title: "git-ls-files(1)"
    url: https://git-scm.com/docs/git-ls-files
    kind: reference
    note: "The command that shows the index as it is, including stage numbers, modes and line endings."
---

## What a commit actually records

A commit does not store a file's owner, its group, its access time, or most of its permission bits. It stores a name, a blob, and a mode — and the mode has only a handful of legal values.

```console runnable
$ cd ~/lab/attributes-and-portability/portable/book

$ ls -l
total 12
lrwxrwxrwx 1 learner learner  7 Oct 20 11:11 latest.md -> yard.md
-rw-r--r-- 1 learner learner 75 Oct 20 11:11 oven.sh
-rw-r--r-- 1 learner learner 75 Oct 20 11:11 sweep.sh
-rw-r--r-- 1 learner learner 86 Oct 20 11:11 yard.md

$ git log --oneline
8508b8e Start the yard book

$ git ls-files --stage
120000 ee4337de64c636311229d480a385ec559f5884a4 0	latest.md
100644 1e1df99f96a1416e8558565cb139a0cac648ac2e 0	oven.sh
100644 744154eb01d3789277cca4122fbe2653f4c94446 0	sweep.sh
100644 06e529325062e9f61b1ba252bf383a525a3683fb 0	yard.md
```

Three entries, three different left-hand columns already. `git ls-files --stage` prints the mode, the blob, the stage number, and the path. The stage number is `0` for every entry here, which means *not in conflict*; the other stage numbers belong to a merge and are a subject of their own.

## Four modes, and no others

```console runnable
$ git ls-tree HEAD
120000 blob ee4337de64c636311229d480a385ec559f5884a4	latest.md
100644 blob 1e1df99f96a1416e8558565cb139a0cac648ac2e	oven.sh
100644 blob 744154eb01d3789277cca4122fbe2653f4c94446	sweep.sh
100644 blob 06e529325062e9f61b1ba252bf383a525a3683fb	yard.md

$ git cat-file -p :latest.md
yard.md

$ git cat-file -s :latest.md
7
```

`git ls-tree` shows the same modes in the commit rather than the index. There are four of them in all of Git:

- `100644` — an ordinary file.
- `100755` — an ordinary file that is executable.
- `120000` — a symbolic link. The blob's contents are the link target, which is why `latest.md` holds seven bytes that spell `yard.md`.
- `160000` — a commit, which is how a submodule is recorded, and which belongs to [[submodules-and-vendoring]].

That is the whole list. A file is readable or it is not recorded at all; group and other permissions, the setuid bit and the sticky bit are not represented, so there is no way to commit them and no way for a checkout to restore them.

## Making a script a program

The executable bit is the only permission Git keeps, and it can be changed in the index without touching the file on disk:

```console runnable
$ git update-index --chmod=+x sweep.sh

$ git ls-files --stage sweep.sh
100755 744154eb01d3789277cca4122fbe2653f4c94446 0	sweep.sh

$ ls -l sweep.sh
-rw-r--r-- 1 learner learner 75 Oct 20 11:11 sweep.sh

$ git status --short
MM sweep.sh

$ git diff --cached --summary
 mode change 100644 => 100755 sweep.sh
```

`git update-index --chmod=+x` edits the index entry directly. The blob is untouched — the hash in the second column has not changed, because the contents have not changed. Only the mode has.

`git status --short` prints two columns: the left one is the index against the last commit, the right one the working tree against the index. `MM` says both disagree, which is exactly right: the index now says the file is a program, the last commit says it is not, and the file on disk is still mode 644.

## Agreeing with the filesystem again

```console runnable
$ chmod +x sweep.sh

$ git status --short
M  sweep.sh

$ git commit -q -m "The sweep script is a program"

$ git show --summary HEAD
commit 668080f780e58bfee90dbd2f40056d412c330da0
Author: Day Baker <day@yard.example>
Date:   Tue Oct 20 11:11:12 2026 +0000

    The sweep script is a program

 mode change 100644 => 100755 sweep.sh

$ git diff --stat HEAD~1 HEAD
 sweep.sh | 0
 1 file changed, 0 insertions(+), 0 deletions(-)

$ git diff --summary HEAD~1 HEAD
 mode change 100644 => 100755 sweep.sh
```

A `chmod` on disk settles the second column, and the commit records the change on its own, with no content in it at all.

`git diff --stat` is blind to this: it counts added and removed lines, and there are none, so it reports a file changed by nothing. `--summary` is the option that prints mode changes, creations, deletions and renames, which is why release notes and review tools ask for both.

```quiz
id: names-mode-list
question: "Which of these can a Git commit record about a file?"
options:
  - text: "Whether it is executable"
    correct: true
  - "Its owner and group"
  - "Its read permission for other users"
  - "Its last access time"
explain: "The modes are `100644`, `100755`, `120000` and `160000`. Everything else about a file's permissions is the filesystem's business."
```

## Filesystems that have no opinion

```console runnable
$ chmod -x sweep.sh

$ git status --short
 M sweep.sh

$ git diff --summary
 mode change 100755 => 100644 sweep.sh

$ git -c core.fileMode=false status --short

$ chmod +x sweep.sh

$ git status --short
```

Some filesystems report every file as executable, or none; a checkout over a Windows share, or a repository on a FAT volume, will produce a working tree where the bit tells you nothing. `core.fileMode false` tells Git to stop comparing it, so `git status` goes quiet and the index keeps whatever mode it already had.

Git sets this for you when it detects such a filesystem at `git init` or `git clone`. Setting it by hand to silence a noisy `git status` is usually the wrong fix, because it also stops Git noticing the day a script really does lose its bit. `git update-index --chmod` still works with it off: the index is Git's own record, not the filesystem's.

## A machine without symbolic links

```console runnable
$ cd ..

$ git -c core.symlinks=false clone -q book nolinks

$ ls -l nolinks/latest.md
-rw-r--r-- 1 learner learner 7 Oct 20 11:11 nolinks/latest.md

$ cat nolinks/latest.md
yard.md

$ git -C nolinks status --short
 T latest.md

$ git -C nolinks config set --local core.symlinks false

$ git -C nolinks status --short

$ cd book
```

Cloning with `core.symlinks=false` writes a plain file whose contents are the link target, which is the only thing Git can do on a filesystem that cannot make links. The clone is still correct — the blob is the same seven bytes — but `git status` now reports a type change, because this Git was told to disable links for one command and did not record that decision.

That is the difference between the flag and the setting. A real Windows clone without the privilege to create links writes `core.symlinks = false` into its own config, and from then on Git knows not to expect links, which is what the second half of the block shows. A repository full of symbolic links is portable only as far as that setting carries it.

```quiz
id: names-symlink-checkout
question: "A repository with a symbolic link is cloned on a machine where `core.symlinks` is false. What is on disk?"
options:
  - text: "A regular file containing the link target as text"
    correct: true
  - "Nothing; the path is skipped"
  - "A copy of the file the link pointed at"
  - "A link, because Git always creates one"
explain: "The blob of a `120000` entry is the target path. Without symlink support Git writes that blob out as an ordinary file."
```

## Two names that differ only in case

```console runnable
$ printf "%s\n" "The other yard, behind the sheds." > Yard.md

$ git add Yard.md

$ git commit -q -m "A second yard"

$ git ls-files
Yard.md
latest.md
oven.sh
sweep.sh
yard.md

$ git ls-files | tr "A-Z" "a-z" | sort | uniq -d
yard.md
```

Linux has no difficulty with `yard.md` and `Yard.md` in one directory. macOS and Windows, with their usual settings, do: one of the two will overwrite the other on checkout, and `git status` will then report a modification nobody made.

Git cannot fix this after the fact, so the useful move is to detect it. The last command folds every tracked path to lower case and prints the duplicates — one short pipeline that belongs in any repository with contributors on more than one operating system.

`core.ignoreCase` is the related setting. Git sets it to true when it detects a case-insensitive filesystem, and it changes how Git compares paths rather than how it stores them: with it on, `git add YARD.MD` will update the entry for `yard.md` instead of adding a second one. It does not make a repository that already contains both safe to check out.

## Two spellings of one word

```console runnable
$ printf "%s\n" "The cafe by the gate." > café.md

$ printf "%s\n" "The same cafe, spelled another way." > "$(printf "cafe\314\201.md")"

$ ls -1
Yard.md
café.md
café.md
latest.md
oven.sh
sweep.sh
yard.md

$ git add -A

$ git ls-files
Yard.md
"cafe\314\201.md"
"caf\303\251.md"
latest.md
oven.sh
sweep.sh
yard.md

$ git -c core.quotePath=false ls-files
Yard.md
café.md
café.md
latest.md
oven.sh
sweep.sh
yard.md

$ git commit -q -m "Two spellings of one word"
```

Those two files have names that look identical and are not. One holds the single code point for `é`; the other holds a plain `e` followed by a combining acute accent. Unix filesystems store the bytes they are given, so both names exist side by side.

Git prints a path with non-ASCII bytes by quoting it and escaping each byte in octal, which is how the difference becomes visible: `caf\303\251.md` against `cafe\314\201.md`. Setting `core.quotePath` to false prints the bytes as they are, which is friendlier to read and useless for telling these two apart.

macOS is the reason this matters. Its filesystem hands back decomposed names, so a file created there arrives in Git spelled the second way unless `core.precomposeUnicode` is on — which it is by default on macOS, precisely so that the composed spelling is what gets committed. A repository that already contains both spellings has the same problem as a case collision, and the same cure: find it and rename one.

## Names a filesystem will refuse

```console runnable
$ printf "%s\n" "the roster printer" > aux.txt

$ printf "%s\n" "nothing to see" > nul

$ printf "%s\n" "a name with a colon in it" > "a:b.md"

$ printf "%s\n" "a name that ends in a dot" > "notes."

$ git add -A

$ git ls-files
Yard.md
a:b.md
aux.txt
"cafe\314\201.md"
"caf\303\251.md"
latest.md
notes.
nul
oven.sh
sweep.sh
yard.md

$ git ls-files | grep -E '[<>:|?*]|[. ]$'
a:b.md
notes.

$ git ls-files | grep -E -i '^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$)'
aux.txt
nul
```

All four of those are legal on Linux and none of them can be checked out on Windows. `aux` and `nul` are device names, reserved with or without an extension, and the rest of the family is `con`, `prn`, `com1` through `com9` and `lpt1` through `lpt9`. A colon is forbidden outright, along with the other characters in that first pattern. And a name may not end in a space or a dot.

The two pipelines are worth keeping. Neither is clever: one looks for forbidden characters and trailing spaces or dots, the other for the reserved device names, and both read the index rather than the working tree, so they find what is committed rather than what happens to be lying around.

Git has one protection of its own here, and it is about safety rather than portability: `core.protectNTFS` and `core.protectHFS`, both on by default where they apply, make Git refuse to check out any path that a filesystem might fold into something inside `.git`. That is a defence against a hostile repository, not a tidiness check, and it cannot be relied on to keep ordinary names portable.

```quiz
id: names-detect-first
question: "Why detect case collisions and reserved names rather than rely on Git to prevent them?"
options:
  - text: "Git records the bytes it is given; the refusal happens later, on the machine that cannot check them out"
    correct: true
  - "Git prevents them already, so the check is only for old repositories"
  - "Because `core.protectNTFS` only works on Windows servers"
  - "Because the names are legal everywhere once committed"
explain: "Nothing stops the commit on Linux. The failure surfaces for whoever clones it on a filesystem with different rules."
```

## A working file that is not UTF-8

Some tools insist on UTF-16: a spreadsheet export, a Windows configuration file, an editor nobody will change. Committing that as it stands costs you every diff and every merge, because UTF-16 is full of zero bytes and Git treats it as binary. The `working-tree-encoding` attribute converts on the way past:

```console runnable
$ iconv -f UTF-8 -t UTF-16 yard.md > ledger.md

$ file ledger.md
ledger.md: Unicode text, UTF-16, little-endian text

$ od -c ledger.md | head -3
0000000 377 376   T  \0   h  \0   e  \0      \0   y  \0   a  \0   r  \0
0000020   d  \0      \0   o  \0   p  \0   e  \0   n  \0   s  \0      \0
0000040   a  \0   t  \0      \0   f  \0   i  \0   v  \0   e  \0   .  \0

$ printf "%s\n" "ledger.md working-tree-encoding=UTF-16" > .gitattributes

$ git add .gitattributes ledger.md

$ git ls-files --eol ledger.md yard.md latest.md
i/      w/      attr/                 	latest.md
i/lf    w/-text attr/                 	ledger.md
i/lf    w/lf    attr/                 	yard.md

$ git cat-file -p :ledger.md
The yard opens at five.
The gate is locked at nine.
The compost goes out on Thursday.

$ git cat-file -s :ledger.md
86

$ git diff --cached --stat -- ledger.md
 ledger.md | 3 +++
 1 file changed, 3 insertions(+)
```

`iconv` makes the UTF-16 file, and `od` confirms what it looks like: a two-byte order mark, then every ASCII character followed by a zero byte. The attribute then tells Git that the *working tree* holds UTF-16 and the repository should hold UTF-8.

The result is the point of the whole exercise. `git cat-file -p` on the staged blob prints ordinary readable text; `git ls-files --eol` reports the working copy as `-text`, meaning binary on disk, while the index side is plain `lf`; and `git diff --cached --stat` counts three added lines rather than one unreadable blob. The stored size is the UTF-8 length, not the UTF-16 one.

This is a clean filter in all but name, and it carries the same warning: everyone who checks out that file gets UTF-16, and anyone whose Git is too old to know the attribute gets UTF-8 and a corrupted document.

## When the conversion cannot be trusted

```console runnable
$ printf "%s\n" "ledger.md working-tree-encoding=UTF-16" "wide.md working-tree-encoding=UTF-32" > .gitattributes

$ iconv -f UTF-8 -t UTF-32LE yard.md > wide.md

$ git add wide.md
hint: The file 'wide.md' is missing a byte order mark (BOM). Please use UTF-32BE or UTF-32LE (depending on the byte order) as working-tree-encoding.
fatal: BOM is required in 'wide.md' if encoded as UTF-32

$ iconv -f UTF-8 -t UTF-32 yard.md > wide.md

$ git add wide.md

$ git ls-files --stage wide.md
100644 06e529325062e9f61b1ba252bf383a525a3683fb 0	wide.md

$ git cat-file -s :wide.md
86
```

Git refuses the file. UTF-32 without a byte order mark is ambiguous — big endian and little endian are both valid readings of the same bytes — so Git will not guess, and it says which two spellings of the attribute remove the ambiguity. Converting again with an encoding that writes the mark makes the add succeed.

Then look at the last two commands. The blob Git stored for the UTF-32 file is the same hash as `yard.md`, byte for byte, because all three files say the same thing once they are UTF-8. That is the test that the round trip is real rather than hopeful.

## Where that leaves the lab

```console runnable
$ git add -A

$ git commit -q -m "Two files that are wider than they look"

$ git status --short

$ git ls-files --stage
100644 b440aa238b4e2eb34def6fd2abc3b71dd8d5634e 0	.gitattributes
100644 2acde8b77ed8514b2854a3c6fbabfc6aa0ac517f 0	Yard.md
100644 726fdd682b717ab297c0c6cf843a5a42eaf73dd2 0	a:b.md
100644 190e27939c1b386b31f597522909752dc1cb3ff5 0	aux.txt
100644 97fefe35e5b6642b98e992fd2c259ad1f6116567 0	"cafe\314\201.md"
100644 0d51d6afa643b9526a2f544cba4300b0679ad5df 0	"caf\303\251.md"
120000 ee4337de64c636311229d480a385ec559f5884a4 0	latest.md
100644 06e529325062e9f61b1ba252bf383a525a3683fb 0	ledger.md
100644 e753d8fa997172a5bfc713b720c0a47d92ab249f 0	notes.
100644 f5c3c46a5580500971d08df6ae095fa1f6594631 0	nul
100644 1e1df99f96a1416e8558565cb139a0cac648ac2e 0	oven.sh
100755 744154eb01d3789277cca4122fbe2653f4c94446 0	sweep.sh
100644 06e529325062e9f61b1ba252bf383a525a3683fb 0	wide.md
100644 06e529325062e9f61b1ba252bf383a525a3683fb 0	yard.md

$ cat .gitattributes
ledger.md working-tree-encoding=UTF-16
wide.md working-tree-encoding=UTF-32
```

Fourteen entries: one executable, one symbolic link, two spellings of one word, four names that will not survive a Windows checkout, and two files that are UTF-8 in the repository and something else on disk.

What to take away. The index records a name, a blob and one of four modes, and `git ls-files --stage` shows all three. `git update-index --chmod` changes the executable bit without touching the file, and `git diff --summary` is what prints the change. Case, Unicode normalization and reserved names are filesystem rules Git does not enforce, so check for them yourself. And `working-tree-encoding` lets a file be UTF-16 on disk and UTF-8 in the repository, provided the conversion is reversible.

The modes, the stage numbers and the index format they live in are [[index-and-tree-plumbing]]; the fourth mode, `160000`, is [[submodules-and-vendoring]].

## Practice

```task
id: names-make-it-a-program
title: Make a script a program without touching the file
goal: |
  In the lab's `book`, record `sweep.sh` as executable in the index, without changing the file's permissions on disk, and commit that.

  Then write `../report.txt` with two lines: the mode the index now holds for `sweep.sh`, and the first ten characters of the file's long listing.
hints:
  - 'The command is `git update-index --chmod=+x`, and it changes the index entry only.'
  - '`git ls-files --stage sweep.sh` prints the mode first; `cut -d" " -f1` keeps it.'
  - '`ls -l sweep.sh | cut -c1-10` is the permission column on its own.'
setup: |
  NAMES_DIR=/home/learner/lab/attributes-and-portability/program
  @include shared/names-start.sh
checks:
  - name: The index says program, the filesystem says otherwise
    run: "cat /home/learner/lab/attributes-and-portability/program/report.txt"
    expect: |
      100755
      -rw-r--r--
  - name: And the commit records the mode change
    run: "cd /home/learner/lab/attributes-and-portability/program/book && git show --summary HEAD | tail -1"
    expect: " mode change 100644 => 100755 sweep.sh"
  - name: With the same blob before and after, because only the mode changed
    run: "cd /home/learner/lab/attributes-and-portability/program/book && git rev-parse HEAD:sweep.sh HEAD~1:sweep.sh"
    expect: |
      744154eb01d3789277cca4122fbe2653f4c94446
      744154eb01d3789277cca4122fbe2653f4c94446
solution: |
  cd ~/lab/attributes-and-portability/program/book
  git update-index --chmod=+x sweep.sh
  git commit -q -m 'The sweep script is a program'
  git ls-files --stage sweep.sh | cut -d' ' -f1 > ../report.txt
  ls -l sweep.sh | cut -c1-10 >> ../report.txt
  cat ../report.txt
```

```task
id: names-read-the-link
title: Read a symbolic link out of the index
goal: |
  In the lab's `book`, find out what Git records for `latest.md` without using `ls` or `readlink`. Write `../link.txt` with three lines: the mode in the index, the size of the stored blob, and the blob's contents.

  Then clone `book` into `../nolinks` with symbolic links turned off for that one command, and write `../nolink.txt` with the first ten characters of the long listing of `nolinks/latest.md`, and `../state.txt` with what `git status --short` says in the clone.
hints:
  - '`git ls-files --stage`, `git cat-file -s` and `git cat-file -p` answer the three questions, and `:latest.md` names the index copy.'
  - 'The clone is `git -c core.symlinks=false clone -q book ../nolinks` from inside `book`.'
  - '`git -C ../nolinks status --short` reports on the clone without changing directory.'
setup: |
  NAMES_DIR=/home/learner/lab/attributes-and-portability/linking
  @include shared/names-start.sh
checks:
  - name: The index holds a link mode, seven bytes, and a path
    run: "cat /home/learner/lab/attributes-and-portability/linking/link.txt"
    expect: |
      120000
      7
      yard.md
  - name: The clone wrote a plain file
    run: "cat /home/learner/lab/attributes-and-portability/linking/nolink.txt"
    expect: "-rw-r--r--"
  - name: And Git calls that a type change
    run: "cat /home/learner/lab/attributes-and-portability/linking/state.txt"
    expect: " T latest.md"
solution: |
  cd ~/lab/attributes-and-portability/linking/book
  git ls-files --stage latest.md | cut -d' ' -f1 > ../link.txt
  git cat-file -s :latest.md >> ../link.txt
  git cat-file -p :latest.md >> ../link.txt
  git -c core.symlinks=false clone -q . ../nolinks
  ls -l ../nolinks/latest.md | cut -c1-10 > ../nolink.txt
  git -C ../nolinks status --short > ../state.txt
  cat ../link.txt ../nolink.txt ../state.txt
```

```task
id: names-find-the-unportable
title: Find the names that will not travel
goal: |
  In the lab's `book`, add four files and commit them: `Oven.sh` holding the line `# A second oven.`, `aux.txt` holding `the roster printer`, `a:b.md` holding `a colon`, and `notes.` holding `a trailing dot`.

  Then write three reports from the index, not from the working tree: `../collisions.txt` with any tracked path that collides with another when case is ignored, `../reserved.txt` with any path that is a reserved Windows device name, and `../badchars.txt` with any path that holds a forbidden character or ends in a space or a dot.
hints:
  - 'Every report starts with `git ls-files`, so all three read the index.'
  - 'Collisions: fold to lower case with `tr`, `sort`, then `uniq -d`.'
  - 'The two patterns are `[<>:|?*]|[. ]$` for characters and `^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$)` for device names, the second one matched without regard to case.'
setup: |
  NAMES_DIR=/home/learner/lab/attributes-and-portability/collisions
  @include shared/names-start.sh
checks:
  - name: The case collision is found
    run: "cat /home/learner/lab/attributes-and-portability/collisions/collisions.txt"
    expect: "oven.sh"
  - name: The reserved name is found
    run: "cat /home/learner/lab/attributes-and-portability/collisions/reserved.txt"
    expect: "aux.txt"
  - name: And so are the two names no filesystem will keep
    run: "cat /home/learner/lab/attributes-and-portability/collisions/badchars.txt"
    expect: |
      a:b.md
      notes.
solution: |
  cd ~/lab/attributes-and-portability/collisions/book
  printf '%s\n' '# A second oven.' > Oven.sh
  printf '%s\n' 'the roster printer' > aux.txt
  printf '%s\n' 'a colon' > 'a:b.md'
  printf '%s\n' 'a trailing dot' > 'notes.'
  git add -A
  git commit -q -m 'Four names from elsewhere'
  git ls-files | tr 'A-Z' 'a-z' | sort | uniq -d > ../collisions.txt
  git ls-files | grep -E -i '^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$)' > ../reserved.txt
  git ls-files | grep -E '[<>:|?*]|[. ]$' > ../badchars.txt
  cat ../collisions.txt ../reserved.txt ../badchars.txt
```

```task
id: names-store-it-as-utf8
title: Keep UTF-16 on disk and UTF-8 in the repository
goal: |
  In the lab's `book`, make `ledger.md` by converting `yard.md` to UTF-16, then arrange that Git stores it as UTF-8, and stage it along with the attributes file.

  Write `../stored.txt` with the staged contents of `ledger.md` as Git holds them, `../hashes.txt` with the blob names of the staged `ledger.md` and the staged `yard.md`, one per line in that order, and `../bom.txt` with the first two bytes of the file on disk in hexadecimal.
hints:
  - '`iconv -f UTF-8 -t UTF-16 yard.md > ledger.md` makes the file; the attribute is `working-tree-encoding=UTF-16`.'
  - '`git cat-file -p :ledger.md` prints the staged contents, and `git rev-parse :ledger.md :yard.md` prints both blob names.'
  - '`head -c 2 ledger.md | od -An -tx1` prints the byte order mark.'
setup: |
  NAMES_DIR=/home/learner/lab/attributes-and-portability/encoding
  @include shared/names-start.sh
checks:
  - name: Git stored readable text
    run: "cat /home/learner/lab/attributes-and-portability/encoding/stored.txt"
    expect: |
      The yard opens at five.
      The gate is locked at nine.
      The compost goes out on Thursday.
  - name: The two blobs are the same blob
    run: "cat /home/learner/lab/attributes-and-portability/encoding/hashes.txt"
    expect: |
      06e529325062e9f61b1ba252bf383a525a3683fb
      06e529325062e9f61b1ba252bf383a525a3683fb
  - name: And the file on disk still starts with a byte order mark
    run: "cat /home/learner/lab/attributes-and-portability/encoding/bom.txt"
    expect: "ff fe"
solution: |
  cd ~/lab/attributes-and-portability/encoding/book
  iconv -f UTF-8 -t UTF-16 yard.md > ledger.md
  printf '%s\n' 'ledger.md working-tree-encoding=UTF-16' > .gitattributes
  git add .gitattributes ledger.md
  git cat-file -p :ledger.md > ../stored.txt
  git rev-parse :ledger.md :yard.md > ../hashes.txt
  head -c 2 ledger.md | od -An -tx1 > ../bom.txt
  cat ../stored.txt ../hashes.txt ../bom.txt
```
