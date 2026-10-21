---
id: fast-import-and-export
title: "Fast import and export"
summary: "Every importer in the last lesson ends up speaking one language: a plain-text stream of commands that `git fast-import` turns into objects and refs. This lesson reads a hand-written stream line by line, feeds it in with `--date-format=raw --export-marks`, checks the trees and the parentage it produced, exports the result back out with `git fast-export --all`, proves the round trip keeps every object id, and watches fast-import refuse a stream that names a mark nobody declared."
minutes: 100
objectives:
  - "Read a fast-import stream: `blob`, `mark`, `data`, `commit`, `from`, `M`, `D` and `tag`"
  - "Tell the exact-byte-count form of `data` from the delimited form, and say which one a real frontend uses"
  - "Run `git fast-import --date-format=raw --export-marks=<file>` and read every line of its statistics block"
  - "Check an import with `git for-each-ref`, `git log --graph`, `git ls-tree`, `git cat-file -p` and `git fsck`"
  - "Explain why the working tree is empty and `HEAD` is wrong after importing into a non-bare repository, and fix both"
  - "Read a marks file, and say what a mark is and is not"
  - "Export with `git fast-export --all --export-marks`, and compare the stream a frontend writes with a hand-written one"
  - "Prove a round trip preserved every object id, and read fast-import's refusal when a stream is broken"
sources:
  - title: "git-fast-import(1)"
    url: https://git-scm.com/docs/git-fast-import
  - title: "git-fast-export(1)"
    url: https://git-scm.com/docs/git-fast-export
  - title: "Pro Git, Migrating to Git"
    url: https://git-scm.com/book/en/v2/Git-and-Other-Systems-Migrating-to-Git
  - title: "git-cat-file(1)"
    url: https://git-scm.com/docs/git-cat-file
resources:
  - title: "git-fsck(1)"
    url: https://git-scm.com/docs/git-fsck
    kind: reference
    note: "The check to run on anything a stream produced before you publish it."
  - title: "gitformat-pack(5)"
    url: https://git-scm.com/docs/gitformat-pack
    kind: reference
    note: "What fast-import writes while it reads: the pack whose statistics it reports at the end."
  - title: "git-filter-repo"
    url: https://github.com/newren/git-filter-repo
    kind: reference
    note: "A frontend and a backend at once: it reads an export stream, edits it, and feeds it back in."
---

## A stream is a text file

An import stream is not a binary format and not an archive. It is a sequence of commands in plain text, read from start to finish, and the whole of this lesson's history is 64 lines of it.

```console runnable
$ ls
odd.fi
yard.fi

$ wc -l yard.fi; wc -c yard.fi
64 yard.fi
1116 yard.fi

$ cat yard.fi
blob
mark :1
data 8
entry 1

blob
mark :2
data <<EOT
entry 2
EOT

commit refs/heads/main
mark :10
author J Lerner <jl@example.invalid> 1785747600 +0000
committer J Lerner <jl@example.invalid> 1785747600 +0000
data <<EOT
yard: the first entry
EOT
M 100644 :1 entry1.md

commit refs/heads/main
mark :11
author P Mehra <pm@example.invalid> 1785920400 +0000
committer P Mehra <pm@example.invalid> 1785920400 +0000
data <<EOT
yard: a second entry and a script
EOT
from :10
M 100644 :2 entry2.md
M 100755 inline run.sh
data <<EOT
#!/bin/sh
printf "the yard\n"
EOT

commit refs/heads/rota
mark :12
author P Mehra <pm@example.invalid> 1786006800 +0000
committer P Mehra <pm@example.invalid> 1786006800 +0000
data <<EOT
rota: start the rota
EOT
from :10
M 100644 inline rota.md
data <<EOT
the rota
EOT

commit refs/heads/main
mark :13
author J Lerner <jl@example.invalid> 1786093200 +0000
committer J Lerner <jl@example.invalid> 1786093200 +0000
data <<EOT
yard: retire the first entry
EOT
from :11
D entry1.md

tag v1
from :11
tagger J Lerner <jl@example.invalid> 1786179600 +0000
data <<EOT
v1, cut at the second entry
EOT

$ grep -c "^commit " yard.fi; grep -c "^mark " yard.fi; grep -c "^data " yard.fi; grep -c "^data <<" yard.fi
4
6
9
8
```

Read it command by command, because every one of them appears in the streams the rest of this module produces.

- `blob` announces file content with no name and no place in a tree yet. `mark :1` gives that blob a handle for the rest of the stream — a mark is a label of the form `:N`, chosen by whoever writes the stream, and it means nothing outside this one run.
- `data 8` is the exact-byte-count form: the next 8 bytes are the content. `entry 1` is seven characters and the newline makes eight, and the newline that ends the `data` line itself is not counted.
- `data <<EOT` is the delimited form: read until a line that is exactly `EOT`. It is what makes a stream writable by hand, and the manual is blunt about when to use it — more on that at the end of the lesson.
- `commit refs/heads/main` starts a commit **and names the ref it will update**. There is no separate command to create a branch: a branch exists because a commit command named it.
- `author` and `committer` carry a name, an address in angle brackets, and a date. `1785747600 +0000` is the raw format: seconds since the epoch, a space, and the offset from UTC.
- The `data` after the committer line is the commit message.
- `from :10` sets the parent. The first commit has no `from`, so it is a root commit; the `rota` commit has `from :10` and therefore starts a branch from the first commit rather than continuing the second.
- `M 100644 :1 entry1.md` puts a file in the tree: `M` for modify-or-add, then the mode, then the content — either a mark, or the word `inline` followed by its own `data` command, as `run.sh` and `rota.md` use here. `M 100755` is how an executable file is written.
- `D entry1.md` removes a path from the tree of the commit being built.
- `tag v1` creates an annotated tag: `from :11` names the object it points at, `tagger` is an identity and a date exactly like a committer line, and the `data` is the tag message.

The counts at the end of the block are worth keeping: four `commit` commands, six marks, nine `data` commands of which eight are delimited. Those numbers are the first thing to compare against the repository once the stream has been read.

## Feeding it in

```console runnable
$ git init -q yard

$ git -C yard fast-import --date-format=raw --export-marks=../marks.txt < yard.fi; print "status $?"
fast-import statistics:
---------------------------------------------------------------------
Alloc'd objects:       5000
Total objects:           13 (         0 duplicates                  )
      blobs  :            4 (         0 duplicates          0 deltas of          1 attempts)
      trees  :            4 (         0 duplicates          3 deltas of          3 attempts)
      commits:            4 (         0 duplicates          0 deltas of          0 attempts)
      tags   :            1 (         0 duplicates          0 deltas of          0 attempts)
Total branches:           2 (         2 loads     )
      marks:           1024 (         6 unique    )
      atoms:              4
Memory total:          2493 KiB
       pools:          2141 KiB
     objects:           351 KiB
---------------------------------------------------------------------
pack_report: getpagesize()            =       4096
pack_report: core.packedGitWindowSize = 1073741824
pack_report: core.packedGitLimit      = 35184372088832
pack_report: pack_used_ctr            =          2
pack_report: pack_mmap_calls          =          1
pack_report: pack_open_windows        =          0 /          1
pack_report: pack_mapped              =          0 /        538
---------------------------------------------------------------------

status 0
```

`git init -q yard` makes an empty repository, and `git -C yard fast-import` runs the import inside it. Two details in that command line matter. The redirection `< yard.fi` is done by the shell in the current directory, before Git changes anywhere, so it reads the stream from the lab directory; `--export-marks=../marks.txt` is interpreted by fast-import **after** `-C` has moved it into `yard`, which is why the path goes back up one level to put the marks file beside the stream.

Then comes the statistics block, which fast-import prints on the error stream when it finishes. It is worth reading once in full.

- `Alloc'd objects: 5000` is the size of its internal object table, allocated in blocks as it goes; it is not a count of what was imported.
- `Total objects: 13` is, and the four lines under it break it down: 4 blobs, 4 trees, 4 commits, 1 tag. Four blobs for `entry1.md`, `entry2.md`, `run.sh` and `rota.md`; four trees because each of the four commits has a different root tree; four commits and the one annotated tag. The `duplicates` column counts content that was sent twice and stored once, and the `deltas` columns say how many objects were stored as differences against another — three of the four trees here.
- `Total branches: 2` with `2 loads` counts the refs the stream wrote through `commit` commands, and how many times fast-import had to read an existing branch tip to continue it.
- `marks: 1024 (6 unique)` is the same shape as the first line: a table allocated in blocks of 1024, holding our six marks.
- `Memory total`, `pools` and `objects` are its own allocation, and the `pack_report` lines below the rule are bookkeeping about the pack file it wrote while reading: the page size, the configured window and limit for memory-mapping packs, and how many times it mapped one.

The exit status is 0, and `--quiet` turns the whole block off when a script is doing the reading. The import wrote one pack and the two refs the stream named; nothing else in the repository has been touched, which the next block is about.

## What arrived

```console runnable
$ git -C yard for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
585fea3 refs/heads/main commit
57b949a refs/heads/rota commit
fdbff83 refs/tags/v1 tag

$ git -C yard log --all --graph --format="%h %p %an %ad %s" --date=short
* 585fea3 8e173b2 J Lerner 2026-08-07 yard: retire the first entry
* 8e173b2 aa696c6 P Mehra 2026-08-05 yard: a second entry and a script
| * 57b949a aa696c6 P Mehra 2026-08-06 rota: start the rota
|/
* aa696c6  J Lerner 2026-08-03 yard: the first entry

$ git -C yard ls-tree main
100644 blob d7c1631d13a25481f0d60444095b53bb5fdd5b2f	entry2.md
100755 blob 5f8d6c5086e7e1ba684710462e2587ad51cfdf38	run.sh

$ git -C yard ls-tree rota
100644 blob 170f9ce535f16eb23f5c0dbd04bca6e8e35db3e2	entry1.md
100644 blob 4ec0d1dcf8f4649a63018cca9ac1f184b43c3463	rota.md

$ git -C yard cat-file -p main
tree 0b12274c1f53cbe73a6ec3dda8a27722f059ff1e
parent 8e173b20d4cf6afa7e30cb60a06abac6dc0d9abd
author J Lerner <jl@example.invalid> 1786093200 +0000
committer J Lerner <jl@example.invalid> 1786093200 +0000

yard: retire the first entry

$ git -C yard cat-file -p v1
object 8e173b20d4cf6afa7e30cb60a06abac6dc0d9abd
type commit
tag v1
tagger J Lerner <jl@example.invalid> 1786179600 +0000

v1, cut at the second entry

$ git -C yard fsck --full; print "status $?"
status 0
```

`git for-each-ref` lists three refs and their object types: `refs/heads/main` and `refs/heads/rota` are commits, `refs/tags/v1` is a `tag` object, because the stream's `tag` command creates an annotated tag rather than a ref pointing straight at a commit.

`git log --all --graph` with `%p` for the parents prints the shape the `from` lines asked for. The newest commit has one parent, `8e173b2`; that commit's parent is `aa696c6`; `57b949a` on the other line of the graph also has `aa696c6` as its parent, which is the `from :10` in the `rota` commit; and the root commit's parent column is empty. Parentage is the part of an import that is easiest to get wrong and hardest to notice later, so check it with `%p` rather than by looking at a graph drawing.

The two `ls-tree` outputs show the file commands took effect. On `main`, `entry1.md` is gone — that is the `D` command in the last commit — and `run.sh` has mode `100755` from `M 100755 inline run.sh`. On `rota`, which branched before any of that, `entry1.md` is still there beside `rota.md`. If this were a real conversion you would compare these listings against the old system's file list at the matching revision; see [[index-and-tree-plumbing]] for the other things `ls-tree` can tell you.

`git cat-file -p main` prints the commit object exactly as it is stored: a tree id, one parent, the author and committer lines with the epoch seconds and offset from the stream, a blank line and the message. Nothing was reformatted on the way in — the author line in the object is the author line from the stream. `git cat-file -p v1` does the same for the tag object: the commit it points at, the type, the tag name, the tagger and the message. Finally `git fsck --full` prints nothing and exits 0, so every object the import wrote is well formed and reachable from a ref.

## The repository has no HEAD you asked for

```console runnable
$ git -C yard symbolic-ref HEAD
refs/heads/master

$ git -C yard status
On branch master

No commits yet

nothing to commit (create/copy files and use "git add" to track)

$ git -C yard symbolic-ref HEAD refs/heads/main

$ git -C yard status --short
D  entry2.md
D  run.sh

$ git -C yard reset --hard
HEAD is now at 585fea3 yard: retire the first entry

$ ls yard
entry2.md
run.sh

$ git -C yard status --short; print "clean $?"
clean 0
```

This is the trap that follows every first import into a non-bare repository, and it looks like a failure when it is not one.

`git symbolic-ref HEAD` shows `refs/heads/master`: `git init` pointed `HEAD` at its default branch name, and the stream never created a branch by that name. So `git status` reports being on branch `master` with no commits yet and nothing to commit, while `for-each-ref` has just listed three refs full of history. The working tree is empty for the same reason — fast-import writes objects and refs and does not touch the index or the files on disk.

The fix is two commands. `git symbolic-ref HEAD refs/heads/main` points `HEAD` at a branch that exists, and now `git status --short` shows two staged deletions, `D entry2.md` and `D run.sh`: the index is still empty, so against the newly reachable `HEAD` every file in the commit looks deleted. `git reset --hard` resets the index and the working tree to `HEAD`, prints the commit it landed on, and after it `ls` shows the two files and `git status --short` prints nothing.

The habit that avoids all of this: import into a bare repository, which has no index and no working tree to be confused by, and clone from it afterwards. A conversion produces something to publish, not something to work in.

## Marks

```console runnable
$ cat marks.txt
:1 170f9ce535f16eb23f5c0dbd04bca6e8e35db3e2
:2 d7c1631d13a25481f0d60444095b53bb5fdd5b2f
:10 aa696c69362f3e83e2f610f0515bd96629feaa92
:11 8e173b20d4cf6afa7e30cb60a06abac6dc0d9abd
:12 57b949a0189cc92a73c1d2cb7c401cf31c5b3846
:13 585fea3ce237938bcc6e532ddeb509dda8bede3f

$ git -C yard rev-parse main~1
8e173b20d4cf6afa7e30cb60a06abac6dc0d9abd

$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^       --export-marks=<file>/,+7p"
       --export-marks=<file>
           Dumps the internal marks table to <file> when complete. Marks are
           written one per line as :markid SHA-1. Frontends can use this file
           to validate imports after they have been completed, or to save the
           marks table across incremental runs. As <file> is only opened and
           truncated at checkpoint (or completion) the same path can also be
           safely given to --import-marks.
```

The marks file is one line per mark: the mark as written in the stream, a space, and the object id fast-import gave it. Blobs are in there as well as commits — `:1` and `:2` are the two blobs, `:10` to `:13` the four commits — and the one spot check in the block shows why that matters: `:11` is `8e173b20…`, and `git rev-parse main~1` resolves to the same id, so the second commit in the stream is the commit before the tip. That is how you check an import at the level of individual objects instead of counting.

The manual gives the two uses, and both are about doing this at scale. A frontend can read the marks file after the run to validate what it produced, which is exactly the spot check above done for every commit; and it can keep the file between runs, so an **incremental** conversion loads yesterday's marks with `--import-marks`, refers to commits it already sent by their old marks, and sends only what is new. Note the sentence about truncation: the file is only opened and truncated at completion or at a `checkpoint`, so the same path can be given to both options.

What a mark is not is an identity. It has no meaning outside the stream that declared it, two different streams for the same history can number the same commit differently, and nothing in the repository records them.

## Exporting

```console runnable
$ git -C yard fast-export --all --export-marks=../exp.marks > again.fi; print "status $?"
status 0

$ wc -l again.fi; wc -c again.fi
64 again.fi
1090 again.fi

$ sed -n "1,10p" again.fi
blob
mark :1
data 8
entry 1

reset refs/heads/rota
commit refs/heads/rota
mark :2
author J Lerner <jl@example.invalid> 1785747600 +0000
committer J Lerner <jl@example.invalid> 1785747600 +0000

$ sed -n "50,64p" again.fi
commit refs/heads/main
mark :8
author J Lerner <jl@example.invalid> 1786093200 +0000
committer J Lerner <jl@example.invalid> 1786093200 +0000
data 29
yard: retire the first entry
from :7
D entry1.md

tag v1
from :7
tagger J Lerner <jl@example.invalid> 1786179600 +0000
data 28
v1, cut at the second entry


$ grep "^data [0-9]" again.fi | wc -l; grep "^data <<" again.fi | wc -l
9
0

$ cat exp.marks
:8 585fea3ce237938bcc6e532ddeb509dda8bede3f
:7 8e173b20d4cf6afa7e30cb60a06abac6dc0d9abd
:2 aa696c69362f3e83e2f610f0515bd96629feaa92
:4 57b949a0189cc92a73c1d2cb7c401cf31c5b3846

$ MANWIDTH=78 git help fast-export 2>/dev/null | col -bx | sed -n "/^       --export-marks=<file>/,+8p"
       --export-marks=<file>
           Dumps the internal marks table to <file> when complete. Marks are
           written one per line as :markid SHA-1. Only marks for revisions
           are dumped; marks for blobs are ignored. Backends can use this
           file to validate imports after they have been completed, or to
           save the marks table across incremental runs. As <file> is only
           opened and truncated at completion, the same path can also be
           safely given to --import-marks. The file will not be written if no
           new object has been marked/exported.
```

`git fast-export` writes the same language it reads. Here it runs with `-C yard` and `--all`, which means every ref, and its own `--export-marks`; the redirect puts the stream in the lab directory next to the one we hand-wrote.

The two streams are the same length, 64 lines, and the exported one is 26 bytes shorter. The first ten lines look familiar — `blob`, `mark :1`, `data 8`, the content — and the difference shows up in the counts: nine `data` commands with a byte count and none with a delimiter. That is the manual's advice for production frontends followed by Git's own, and it is why `data 22` and `data 34` appear in the body of the export where our hand-written stream said `data <<EOT`.

Two things in the exported stream surprise people. The mark numbers are not the ones we wrote: the export numbers its own marks from 1 in the order it walks the history, so the commit we called `:11` is `:7` here. And one commit command names `refs/tags/v1` rather than a branch, because fast-export walks refs in turn and emits each commit under the ref it reached it through; the `tag v1` command at the end of the stream then replaces that ref with the annotated tag object. It looks wrong and is harmless, which the next block proves.

The export's marks file is four lines where the import's was six, and its manual passage says why: only marks for revisions are dumped, and marks for blobs are ignored. The numbers are its own, the ids are the same commits, and the last sentence is the one to remember for incremental exports — the file is not written at all if nothing new was exported.

## The round trip

```console runnable
$ git init -q back

$ git -C back fast-import --quiet < again.fi; print "status $?"
status 0

$ git -C back for-each-ref --format="%(objectname) %(refname)" > back.txt; git -C yard for-each-ref --format="%(objectname) %(refname)" > orig.txt; diff orig.txt back.txt && print identical
identical

$ git -C back log --all --oneline
585fea3 yard: retire the first entry
57b949a rota: start the rota
8e173b2 yard: a second entry and a script
aa696c6 yard: the first entry

$ git -C back fsck --full; print "status $?"
status 0
```

A second empty repository, the exported stream fed into it with `--quiet`, and then the only comparison that settles the question: `git for-each-ref` on both, written to two files and run through `diff`, which prints nothing and lets `print identical` run.

Identical means identical object ids, not merely the same shape. A commit's id is the hash of its bytes — the tree id, the parent ids, the author and committer lines down to the second and the offset, and the message — so if any of those had been altered on the way out or back in, every id from that commit forward would differ and `diff` would print the lot. Four commits with the same ids as the original, the same tag object, and `git fsck --full` quiet on the new repository as well.

This is the strongest check in the module, and it costs two commands. Any tool that claims to rewrite nothing — a filter run with no filters, a stream copied through a program of your own, a backup and restore — can be held to it: export, re-import, compare the ref lists. [[maintenance-and-integrity]] has the companion check for a repository you did not just build.

## When the stream is wrong

```console runnable
$ diff yard.fi odd.fi; print "status $?"
29c29
< M 100644 :2 entry2.md
---
> M 100644 :99 entry2.md
status 1

$ git init -q odd

$ git -C odd fast-import --quiet < odd.fi; print "status $?"
fatal: mark :99 not declared
fast-import: dumping crash report to .git/fast_import_crash_2130368
status 128

$ git -C odd for-each-ref | wc -l
0

$ ls odd/.git | grep crash
fast_import_crash_2130368

$ sed -n "/^Most Recent Commands/,+8p" odd/.git/fast_import_crash_*
Most Recent Commands Before Crash
---------------------------------
  blob
  mark :1
  data 8
  blob
  mark :2
  data <<EOT
  commit refs/heads/main

$ git init -q early

$ git -C early fast-import --quiet --done < yard.fi; print "status $?"
fatal: stream ends early
fast-import: dumping crash report to .git/fast_import_crash_2130376
status 128

$ git init -q wrong

$ git -C wrong fast-import --quiet --date-format=now < yard.fi; print "status $?"
fatal: date in ident must be 'now': J Lerner <jl@example.invalid> 1785747600 +0000
fast-import: dumping crash report to .git/fast_import_crash_2130379
status 128

$ git init -q lax

$ git -C lax fast-import --quiet --date-format=rfc2822 < yard.fi; print "status $?"
status 0

$ git -C lax log -1 --format="%h %ad" --date=iso main; git -C yard log -1 --format="%h %ad" --date=iso main
585fea3 2026-08-07 09:00:00 +0000
585fea3 2026-08-07 09:00:00 +0000
```

`odd.fi` differs from `yard.fi` by one line, which `diff` prints and then exits 1 as it does whenever two files differ: the second commit asks for `:99`, a mark nobody declared.

fast-import stops with `fatal: mark :99 not declared`, writes a crash report into the repository and exits 128. Three things to notice. The report's file name ends in the process id, so yours will be a different number; `git for-each-ref | wc -l` prints `0`, because fast-import updates refs at the end and a stream that dies has updated none, which is what makes a failed import safe to retry; and the report itself lists the commands it had read before the crash, which is the quickest way to find your place in a stream of a few million lines.

The other three runs are the failure modes worth rehearsing before a real conversion.

- `--done` tells fast-import to insist on an explicit `done` command at the end of the stream. Our stream has none, so it stops with `fatal: stream ends early` rather than importing a truncated history and calling it a success. If your frontend can emit `done`, pass this option: a frontend that crashes half way through otherwise produces a repository that looks complete.
- `--date-format=now` refuses the author line outright — the date in an identity must be the word `now` under that format — and nothing is imported.
- `--date-format=rfc2822` accepts the same stream, exits 0, and produces the same tip commit with the same date. The date parser read the epoch seconds happily. So a mismatched date format is **not** guaranteed to be an error: check the dates in the imported history against the inventory, as the previous lesson did, rather than trusting the flag you passed.

## The manual on data and dates

```console runnable
$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^   data$/,+6p"
   data
       Supplies raw data (for use as blob/file content, commit messages, or
       annotated tag messages) to fast-import. Data can be supplied using an
       exact byte count or delimited with a terminating line. Real frontends
       intended for production-quality conversions should always use the
       exact byte count format, as it is more robust and performs better. The
       delimited format is intended primarily for testing fast-import.

$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^       Delimited format$/,+7p"
       Delimited format
           A delimiter string is used to mark the end of the data.
           fast-import will compute the length by searching for the
           delimiter. This format is primarily useful for testing and is not
           recommended for real data.

                       'data' SP '<<' <delim> LF
                       <raw> LF

$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^       raw$/,+4p"
       raw
           This is the Git native format and is <time> SP <offutc>. It is
           also fast-import's default format, if --date-format was not
           specified.


$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^       --done$/,+5p"
       --done
           Terminate with error if there is no done command at the end of the
           stream. This option might be useful for detecting errors that
           cause the frontend to terminate before it has started to write a
           stream.
```

Four passages worth having read before you write a stream of your own.

The first says what `data` is for — blob content, commit messages and tag messages — and then draws the line this lesson has been standing on: real frontends intended for production-quality conversions should always use the exact byte count format, as it is more robust and performs better, and the delimited format is intended primarily for testing. A byte count cannot be fooled by content that happens to contain the delimiter, and the reader does not have to search for anything. Our stream is hand-written to be read by a person, which is the one case where the delimited form earns its place; `git fast-export` counts bytes, and so should anything you generate.

The second gives the delimited form's grammar. The third says that raw is the Git native format and fast-import's default when `--date-format` is not specified, which is why passing `--date-format=raw` changes nothing here and is still worth writing down: it states the contract between the frontend and the importer in the command line, where the next person will read it.

The fourth is `--done`, and the sentence after the one shown explains the case it protects against — a frontend that terminates before it has finished writing.

The stream is now something you can read, write, feed in and check. The next lesson uses that to fix the three things an import gets wrong most often: the authors, the branch names and the tags — [[git-internals]] is the lesson to revisit if the object types in the statistics block still feel abstract, and [[packs-and-performance]] is where the pack those objects went into is taken apart.

```task
id: fie-feed-the-stream
title: Feed the stream in and count what it made
goal: |
  `~/lab/migration-and-history-repair/feed` holds two streams and no repository: `yard.fi`, the hand-written one, and `odd.fi`, which you can ignore here.

  Create an empty repository called `yard` in the lab directory, import `yard.fi` into it with the raw date format, and have the import write its marks table to `marks.txt` beside the stream rather than inside the repository. Then write three files in the lab directory:

  - `count.txt`: the number of commits reachable from all of the new repository's refs;
  - `refs.txt`: the full name of every ref it has, one per line;
  - `tip.txt`: the full object id of the branch the stream's last commit updated.

  Leave `yard` in place for the last check.
hints:
  - '`git init -q yard` then `git -C yard fast-import …` runs the import inside the new repository, while the shell still redirects the stream from the lab directory.'
  - 'Because `-C` moves Git into `yard`, a marks path that should land beside the stream has to climb back out of it.'
  - '`git for-each-ref --format="%(refname)"` prints full ref names, already sorted.'
  - 'The last `commit` command in the stream names the ref it updates; read it from the stream if you are not sure which branch to resolve.'
checks:
  - name: Four commits arrived
    run: "cd /home/learner/lab/migration-and-history-repair/feed && cat count.txt"
    expect: "4"
  - name: With the refs the stream named
    run: "cd /home/learner/lab/migration-and-history-repair/feed && cat refs.txt | xargs"
    expect: "refs/heads/main refs/heads/rota refs/tags/v1"
  - name: And the tip is where the stream left it
    run: "cd /home/learner/lab/migration-and-history-repair/feed && cat tip.txt"
    expect: "585fea3ce237938bcc6e532ddeb509dda8bede3f"
  - name: The tag arrived as a tag object
    run: "cd /home/learner/lab/migration-and-history-repair/feed && git -C yard cat-file -t v1"
    expect: "tag"
setup: |
  STREAM_DIR=/home/learner/lab/migration-and-history-repair/feed
  @include shared/stream-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/feed
  git init -q yard
  git -C yard fast-import --quiet --date-format=raw --export-marks=../marks.txt < yard.fi
  git -C yard rev-list --count --all > count.txt
  git -C yard for-each-ref --format='%(refname)' > refs.txt
  git -C yard rev-parse main > tip.txt
```

```task
id: fie-parentage
title: Check the parentage and the trees
goal: |
  `~/lab/migration-and-history-repair/parent` holds the same two streams. Import `yard.fi` into a repository called `yard` in the lab directory, then check the shape it produced rather than its contents.

  Write three files in the lab directory:

  - `parents.txt`: one line per commit in the whole repository, the abbreviated commit id followed by its abbreviated parent ids, sorted;
  - `root.txt`: the full object id of the one commit that has no parent;
  - `mode.txt`: the mode of `run.sh` on the `main` branch.

  Leave `yard` in place for the last check.
hints:
  - '`%h` and `%p` are the abbreviated commit and its parents; `git log --all` walks every ref.'
  - 'Sort the lines so the file does not depend on the order `git log` happens to pick.'
  - '`git rev-list --max-parents=0 --all` finds root commits.'
  - '`git ls-tree <branch> <path>` prints the mode in its first field.'
checks:
  - name: Every parent link is the one the stream asked for
    run: "cd /home/learner/lab/migration-and-history-repair/parent && cat parents.txt | xargs"
    expect: "57b949a aa696c6 585fea3 8e173b2 8e173b2 aa696c6 aa696c6"
  - name: There is exactly one root commit
    run: "cd /home/learner/lab/migration-and-history-repair/parent && cat root.txt"
    expect: "aa696c69362f3e83e2f610f0515bd96629feaa92"
  - name: The executable mode survived
    run: "cd /home/learner/lab/migration-and-history-repair/parent && cat mode.txt"
    expect: "100755"
  - name: And the delete took the file out of the tip
    run: "cd /home/learner/lab/migration-and-history-repair/parent && git -C yard ls-tree --name-only main | xargs"
    expect: "entry2.md run.sh"
setup: |
  STREAM_DIR=/home/learner/lab/migration-and-history-repair/parent
  @include shared/stream-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/parent
  git init -q yard
  git -C yard fast-import --quiet < yard.fi
  git -C yard log --all --format='%h %p' | sort > parents.txt
  git -C yard rev-list --max-parents=0 --all > root.txt
  git -C yard ls-tree main run.sh | cut -d' ' -f1 > mode.txt
```

```task
id: fie-export-and-back
title: Export, import again, and prove nothing moved
goal: |
  `~/lab/migration-and-history-repair/again` holds the same two streams. Import `yard.fi` into a repository called `yard`, export everything in it to a stream called `again.fi` in the lab directory with its marks in `exp.marks` beside the stream, then import that stream into a second repository called `back`.

  Write three files in the lab directory:

  - `same.txt`: the single word `identical` if the two repositories have exactly the same object ids for exactly the same refs, or `different` if they do not;
  - `nmarks.txt`: the number of lines in the export's marks file;
  - `counted.txt`: how many `data` commands in `again.fi` use the exact byte count form.

  Leave `back` in place for the last check.
hints:
  - '`git fast-export --all` exports every ref; the redirect that catches its output runs in the lab directory.'
  - 'Compare the two repositories by writing `%(objectname) %(refname)` for each and running the files through `diff`.'
  - 'A `data` command with a byte count starts with `data` and a digit; one with a delimiter does not.'
  - 'Count lines with `wc -l`, and remember that a count of zero still has to be printed, so prefer a pipeline that cannot fail on no match.'
checks:
  - name: The round trip changed nothing
    run: "cd /home/learner/lab/migration-and-history-repair/again && cat same.txt"
    expect: "identical"
  - name: The export marked only the revisions
    run: "cd /home/learner/lab/migration-and-history-repair/again && cat nmarks.txt"
    expect: "4"
  - name: And counted every byte it wrote
    run: "cd /home/learner/lab/migration-and-history-repair/again && cat counted.txt"
    expect: "9"
  - name: The second repository has the original tip
    run: "cd /home/learner/lab/migration-and-history-repair/again && git -C back rev-parse main"
    expect: "585fea3ce237938bcc6e532ddeb509dda8bede3f"
setup: |
  STREAM_DIR=/home/learner/lab/migration-and-history-repair/again
  @include shared/stream-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/again
  git init -q yard
  git -C yard fast-import --quiet < yard.fi
  git -C yard fast-export --all --export-marks=../exp.marks > again.fi
  git init -q back
  git -C back fast-import --quiet < again.fi
  git -C yard for-each-ref --format='%(objectname) %(refname)' > orig.txt
  git -C back for-each-ref --format='%(objectname) %(refname)' > new.txt
  if diff -q orig.txt new.txt > /dev/null; then
    printf 'identical\n' > same.txt
  else
    printf 'different\n' > same.txt
  fi
  wc -l < exp.marks > nmarks.txt
  grep '^data [0-9]' again.fi | wc -l > counted.txt
```

```task
id: fie-refuse-the-stream
title: Watch a broken stream fail safely
goal: |
  `~/lab/migration-and-history-repair/refuse` holds the same two streams. `odd.fi` is `yard.fi` with one mark reference changed to a mark that is never declared.

  Import `odd.fi` into a new repository called `odd` in the lab directory, let it fail, and write four files in the lab directory:

  - `status.txt`: the exit status of the import;
  - `error.txt`: the fatal message it printed, exactly as printed, and nothing else;
  - `refs.txt`: the number of refs the repository has afterwards;
  - `crash.txt`: the number of crash reports the run left in the repository's `.git` directory.
hints:
  - 'Record the status immediately after the import, while `$?` still belongs to it.'
  - 'Both the fatal message and the crash-report line go to the error stream, so redirect it to a file and pick the line you want out of it.'
  - 'The crash report names itself after the process id, so count the reports by their common prefix instead of their full name.'
  - 'Refs are updated at the end of an import, which tells you what to expect from the count.'
checks:
  - name: The import failed
    run: "cd /home/learner/lab/migration-and-history-repair/refuse && cat status.txt"
    expect: "128"
  - name: And said exactly why
    run: "cd /home/learner/lab/migration-and-history-repair/refuse && cat error.txt"
    expect: "fatal: mark :99 not declared"
  - name: Nothing was published
    run: "cd /home/learner/lab/migration-and-history-repair/refuse && cat refs.txt"
    expect: "0"
  - name: But a crash report was left behind
    run: "cd /home/learner/lab/migration-and-history-repair/refuse && cat crash.txt"
    expect: "1"
setup: |
  STREAM_DIR=/home/learner/lab/migration-and-history-repair/refuse
  @include shared/stream-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/refuse
  git init -q odd
  git -C odd fast-import --quiet < odd.fi 2> err.txt
  printf '%s\n' "$?" > status.txt
  grep '^fatal: ' err.txt > error.txt
  git -C odd for-each-ref | wc -l > refs.txt
  ls odd/.git | grep -c '^fast_import_crash_' > crash.txt
```

```quiz
id: fie-counted-or-delimited
question: "The hand-written stream uses `data <<EOT` eight times out of nine; the stream `git fast-export` produced uses a byte count nine times out of nine. What does the manual say about the two forms?"
options:
  - id: a
    text: "Real frontends intended for production conversions should always use the exact byte count, which is more robust and performs better; the delimited form is intended primarily for testing"
    correct: true
  - id: b
    text: "The two are equivalent, and the delimited form is preferred because it survives content with unusual byte counts"
  - id: c
    text: "The byte count form is older and kept only for compatibility with streams written before delimiters existed"
  - id: d
    text: "The delimited form is required whenever the content contains a newline, which is why hand-written streams use it"
explanation: |
  A count tells the reader exactly how many bytes to take, so nothing in the content can be mistaken for the end of the data and no searching is needed; a delimiter has to be scanned for and can in principle appear in the content. The delimited form exists so that a stream can be written and read by a person, which is the one case this lesson is in. Anything generated — by a conversion tool, by a script of yours — should count its bytes, as Git's own exporter does.
```

```quiz
id: fie-head-after-import
question: "A stream imports cleanly into a freshly initialised repository: `git for-each-ref` lists `main`, `rota` and `v1`. But `git status` says it is on branch `master` with no commits yet, and the directory is empty. What happened?"
options:
  - id: a
    text: "fast-import writes objects and the refs the stream names, and touches neither `HEAD` nor the index — `HEAD` still points at the branch name `git init` chose, which the stream never created"
    correct: true
  - id: b
    text: "The import silently failed and the refs it reports come from the stream file rather than the repository"
  - id: c
    text: "The branches are there but unborn until the first `git commit`, which is what the status message means"
  - id: d
    text: "`git status` needs a `git fsck` first to notice refs that were written by a tool other than commit"
explanation: |
  Nothing is wrong with the import. `git init` pointed `HEAD` at its default branch name, the stream created `main` and `rota` instead, and fast-import never updates `HEAD` or the working tree. Point `HEAD` at a branch that exists with `git symbolic-ref HEAD refs/heads/main` and the staged deletions appear — the index is empty against a `HEAD` that now has files — then `git reset --hard` fills in the index and the working tree. The habit that avoids the confusion entirely is to import into a bare repository and clone from it.
```

```quiz
id: fie-what-a-mark-is
question: "The import's marks file maps `:11` to the second commit; the export's maps that same commit to `:7`, and has four lines where the import's had six. What is a mark?"
options:
  - id: a
    text: "A handle for an object within one stream, chosen by whoever writes it — not an identity, not stored in the repository, and renumbered freely by the next tool"
    correct: true
  - id: b
    text: "A short name for a commit that Git records alongside the object id, which is why two tools disagree about it"
  - id: c
    text: "A sequence number for the order commits were created in, which the export recomputes from the dates"
  - id: d
    text: "An abbreviation of the object id, with the colon marking how many characters were kept"
explanation: |
  Marks exist so that later commands in the same stream can refer to objects earlier commands produced, before any object id is known. Nothing about them survives into the repository. The two files differ in length as well as numbering because the exporter dumps marks only for revisions and ignores blobs, while the importer's table held both blobs and commits. Their real use is incremental work: a run can load the previous run's marks with `--import-marks`, refer to what it already sent, and emit only what is new.
```

```quiz
id: fie-date-format-mismatch
question: "`--date-format=now` refuses the stream outright, while `--date-format=rfc2822` accepts it and produces a tip commit with the same id and the same date as the raw import. What should a conversion plan take from that?"
options:
  - id: a
    text: "A mismatched date format is not guaranteed to be an error, so the dates in the imported history have to be checked against the inventory rather than inferred from the flag that was passed"
    correct: true
  - id: b
    text: "The three date formats are interchangeable, so the option can be left off any stream"
  - id: c
    text: "rfc2822 is the safest format to pass, because it accepts everything the other two do"
  - id: d
    text: "The identical object ids prove the option is ignored unless the stream contains a `feature date-format` command"
explanation: |
  The `now` format demands the literal word, so the epoch seconds in the stream are rejected and nothing is imported — a loud, safe failure. The rfc2822 parser accepted the epoch seconds and produced identical ids, which is a quiet success that happens to be right here and might not be elsewhere. Raw is fast-import's default anyway; passing `--date-format=raw` records the contract in the command line for the next reader, and the actual verification is the one from the previous lesson, comparing dates in `git log` against the old system's inventory.
```
