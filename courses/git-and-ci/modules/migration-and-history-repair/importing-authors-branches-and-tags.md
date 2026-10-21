---
id: importing-authors-branches-and-tags
title: "Importing authors, branches and tags"
summary: "An export from the old system, two maps agreed with the team that is leaving, and a converter that turns one into a `git fast-import` stream. This lesson reads the converter line by line, runs it, imports the result into a bare repository, and verifies the three things a conversion gets wrong most often — the identities, the branch names and the tags — with `git for-each-ref` and `git log --format`. Then it runs the same conversion without the author map, to measure what fixing identities later would cost."
minutes: 105
objectives:
  - "Read a foreign export's record format and the maps that go with it"
  - "Check a foreign branch name against `git check-ref-format` before the conversion, not during it"
  - "Follow a converter that emits `commit`, `mark`, `author`, `committer`, `data`, `from`, `M … inline` and `tag`"
  - "Convert an ISO timestamp into fast-import's raw date format, and count a data payload's bytes correctly"
  - "Import a generated stream into a bare repository with `--done`, and check it with `git fsck`"
  - "Verify mapped identities with `git log --format`, keeping author and committer apart"
  - "Verify an annotated tag's type, tagger and date with `git for-each-ref`"
  - "Show that an unmapped identity changes every commit id, and explain why that makes mapping a before-the-import decision"
sources:
  - title: "git-fast-import(1)"
    url: https://git-scm.com/docs/git-fast-import
  - title: "git-check-ref-format(1)"
    url: https://git-scm.com/docs/git-check-ref-format
  - title: "git-for-each-ref(1)"
    url: https://git-scm.com/docs/git-for-each-ref
  - title: "Pro Git, Migrating to Git"
    url: https://git-scm.com/book/en/v2/Git-and-Other-Systems-Migrating-to-Git
resources:
  - title: "git-log(1), pretty formats"
    url: https://git-scm.com/docs/git-log#_pretty_formats
    kind: reference
    note: "Where `%an`, `%ae`, `%cn` and `%ce` are defined, and the rest of the placeholders a verification pass uses."
  - title: "gitglossary(7)"
    url: https://git-scm.com/docs/gitglossary
    kind: reference
    note: "The words this lesson leans on: ref, branch, tag object, commit-ish."
  - title: "git-mailmap(5)"
    url: https://git-scm.com/docs/gitmailmap
    kind: reference
    note: "The other way to correct identities — a mapping applied at display time rather than written into the objects."
---

## What the old system sent

```console runnable
$ ls
authors.map
branches.map
convert.py
export.txt

$ cat export.txt
# the yard, exported from the old system: one record per change, ended by a lone dot
change 101
user jl
date 2026-08-03T09:00:00Z
branch trunk
file 100644 entry1.md entry 1
log the first entry
.
change 103
user pm
date 2026-08-05T09:00:00Z
branch trunk
file 100644 entry2.md entry 2
file 100644 entry1.md entry 1, revised
log a second entry, and a revision of the first
.
change 104
user pm
date 2026-08-06T09:00:00Z
branch rel 1.0
base 103
file 100644 notes.md the release notes
log start the release line
.
change 105
user jl
date 2026-08-07T09:00:00Z
branch trunk
file 100755 run.sh printf "the yard"
drop entry1.md
log a script, and the first entry retired
.
tag v1
on 103
user jl
date 2026-08-08T09:00:00Z
log the first release, cut at change 103
.

$ cat authors.map
# userid = name and address, agreed with the team that is leaving
jl = J Lerner <jl@example.invalid>
pm = P Mehra <pm@example.invalid>

$ cat branches.map
# the old branch name = the ref it becomes; rel 1.0 cannot keep its spelling
trunk = refs/heads/main
rel 1.0 = refs/heads/release-1.0

$ git check-ref-format "refs/heads/rel 1.0"; print "status $?"
status 1

$ git check-ref-format "refs/heads/release-1.0"; print "status $?"
status 0
```

Four files. The export is a flat record format, which is what most old systems can be persuaded to produce even when nothing speaks Git: a key, a space, and the rest of the line as its value, with a lone dot ending each record. Lines beginning with a hash are comments.

The keys are the whole interface between the two systems, so read them once carefully.

- `change` is the old system's number for the change, and later records refer to it by that number.
- `user` is a userid, not a name and not an address.
- `date` is an ISO timestamp in UTC.
- `branch` is the old system's branch name, which here is `trunk` for three changes and `rel 1.0` for one.
- `base` appears only on change 104 and says which change the new branch starts from.
- `file` carries the mode, the path and then the content, all on one line; this export has only small text files, which is what makes the toy format possible.
- `drop` removes a path, and change 105 has one.
- `log` is the message.
- The last record has no `change` at all: `tag`, `on`, `user`, `date` and `log` describe an annotated tag on change 103.

`authors.map` and `branches.map` are the two agreements made before any tool runs, in the same `key = value` form. The author map is the one from the previous lesson's plan. The branch map exists because of the two commands at the end of the block: `git check-ref-format` takes a candidate ref name and says nothing at all, exiting 0 if Git would accept it and 1 if it would not. `refs/heads/rel 1.0` exits 1 — a ref name may not contain a space — and `refs/heads/release-1.0` exits 0.

That check belongs in the plan, not in the import. A conversion that discovers an illegal name half way through either stops with everything half-written, or quietly mangles the name, and the second is worse. Run every foreign branch and tag name through `git check-ref-format` first, decide the new spelling with the people who use it, and write the decisions in a map like this one. [[refs-and-storage]] has the rest of what a ref name has to satisfy.

## The converter

```console runnable
$ wc -l convert.py
108 convert.py

$ sed -n "1,9p" convert.py
"""Turn the old system's export into a git fast-import stream on standard output.

usage: convert.py <export> <authors.map> <branches.map>
"""
import sys
from datetime import datetime, timezone

CONVERTER = "Import <import@example.invalid>"


$ sed -n "11,36p" convert.py
def load_map(path):
    """Read a file of 'key = value' lines, ignoring blanks and comments."""
    out = {}
    for line in open(path):
        line = line.strip()
        if line and not line.startswith("#"):
            key, value = line.split("=", 1)
            out[key.strip()] = value.strip()
    return out


def records(path):
    """Yield one record at a time as a list of (key, value) pairs."""
    rec = []
    for line in open(path):
        line = line.rstrip("\n")
        if line == ".":
            if rec:
                yield rec
            rec = []
        elif line and not line.startswith("#"):
            key, _, value = line.partition(" ")
            rec.append((key, value))
    if rec:
        yield rec


$ sed -n "38,52p" convert.py
def raw_date(text):
    """2026-08-03T09:00:00Z becomes fast-import's raw format: epoch and offset."""
    when = datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    return "%d +0000" % int(when.timestamp())


def data(text):
    """Emit a data command in the exact byte count form the manual asks for.

    The payload ends with a newline, as a message and a text file both should,
    and the count covers it. The LF that ends the data line itself does not count.
    """
    payload = text + "\n"
    sys.stdout.write("data %d\n%s" % (len(payload.encode()), payload))


$ sed -n "54,72p" convert.py
def main(export, authors_path, branches_path):
    authors = load_map(authors_path)
    branches = load_map(branches_path)
    marks = {}
    tips = {}
    mark = 0
    unmapped = 0

    for rec in records(export):
        field = {}
        for key, value in rec:
            field.setdefault(key, []).append(value)

        user = field["user"][0]
        who = authors.get(user)
        if who is None:
            who = "%s <%s@invalid>" % (user, user)
            unmapped += 1
        when = raw_date(field["date"][0])

$ sed -n "74,79p" convert.py
        if "tag" in field:
            print("tag %s" % field["tag"][0])
            print("from :%d" % marks[field["on"][0]])
            print("tagger %s %s" % (who, when))
            data(field["log"][0])
            continue

$ sed -n "81,102p" convert.py
        old = field["branch"][0]
        ref = branches.get(old)
        if ref is None:
            sys.exit("no mapping for branch: %s" % old)
        mark += 1
        print("commit %s" % ref)
        print("mark :%d" % mark)
        print("author %s %s" % (who, when))
        print("committer %s %s" % (CONVERTER, when))
        data(field["log"][0])
        if "base" in field:
            print("from :%d" % marks[field["base"][0]])
        elif ref in tips:
            print("from :%d" % tips[ref])
        for spec in field.get("file", []):
            mode, path, content = spec.split(" ", 2)
            print("M %s inline %s" % (mode, path))
            data(content)
        for path in field.get("drop", []):
            print("D %s" % path)
        marks[field["change"][0]] = mark
        tips[ref] = mark

$ sed -n "104,105p" convert.py
    print("done")
    sys.stderr.write("converted %d changes, %d unmapped identities\n" % (len(marks), unmapped))
```

A hundred and eight lines, and nothing clever in them. Take it in the order the capture prints it.

The docstring names the three arguments. `CONVERTER` is the identity that will go on the committer line of every commit: the conversion itself is an act performed by somebody at a time, and recording it there keeps the author line free for the real author. The two imports it needs are `sys` and `datetime`.

`load_map` reads a map file into a dictionary, strips blanks and comments, and splits each line on the first equals sign. Both maps use the same syntax, so one function reads both — which is also a hint that any other mapping a conversion needs, such as a tag-name map, should use it too.

`records` is a generator that yields one record at a time as a list of key-value pairs. It splits each line on the first space with `partition`, so a value may contain spaces — the file content and the log messages do. Note what it does **not** do: it does not reorder, it does not skip anything it fails to understand, and the lone dot is the only record separator. A parser that silently ignores a key it has not seen before will silently drop data; this one keeps every pair and lets the code below decide.

`raw_date` converts an ISO timestamp to fast-import's raw date format from the previous lesson: epoch seconds, a space, and the offset from UTC. The timestamps in the export are in UTC, so the offset is `+0000`; an export carrying local times with offsets would need those offsets preserved here rather than normalised away, because the offset is part of what Git stores.

`data` is the one function that has to be exactly right. It appends a newline to the payload — a message and a text file should both end with one — and then writes `data` with the **byte** count of that payload. Counting bytes rather than characters is the reason for the `encode`: one non-ASCII character in a name or a message is several bytes, and a count that is off by one derails the rest of the stream. The newline that ends the `data` command line itself is not part of the count, as the manual says.

`main` sets up the two maps and three pieces of bookkeeping: `marks` maps an old change number to the mark we gave it, `tips` remembers the last mark on each ref so an ordinary commit can find its parent, and `mark` is the counter. `unmapped` counts identities the author map did not cover.

Then, for each record: the userid is looked up, and if the map has no entry the converter builds one that is obviously synthetic — the userid, and the userid again at the domain `invalid` — and counts it. That fallback is a deliberate choice. A conversion that invents a plausible address hides the problem; one that invents an impossible address makes it greppable, and the count on the error stream makes it countable.

A record with a `tag` key emits the four lines the manual's grammar asks for: the tag name, `from` with the mark of the change it is on, a `tagger` line built like a committer line, and the message. That is what makes it an **annotated** tag rather than a ref pointing straight at a commit, which matters for the reasons [[signing-and-releases]] sets out.

Everything else is a commit. The branch name is looked up in the branch map and the converter **exits** if there is no entry — loudly, before writing a stream that would create a ref nobody agreed to. Then the commit command names the mapped ref, the mark is allocated, the author line carries the mapped identity and the original date, and the committer line carries the conversion's own identity with the same date. The parent comes from `base` when the record has one and from the branch's remembered tip otherwise, so a branch continues itself and a new branch starts where the export says. Each `file` becomes `M <mode> inline <path>` followed by its own `data`, each `drop` becomes `D <path>`, and the two bookkeeping lines at the end record the mark for both the change number and the ref.

Finally the stream ends with `done`, and a one-line summary goes to the error stream where it will not get mixed into the stream itself.

## Running it

```console runnable
$ python3 convert.py export.txt authors.map branches.map > yard.fi; print "status $?"
converted 4 changes, 0 unmapped identities
status 0

$ wc -l yard.fi
49 yard.fi

$ cat yard.fi
commit refs/heads/main
mark :1
author J Lerner <jl@example.invalid> 1785747600 +0000
committer Import <import@example.invalid> 1785747600 +0000
data 16
the first entry
M 100644 inline entry1.md
data 8
entry 1
commit refs/heads/main
mark :2
author P Mehra <pm@example.invalid> 1785920400 +0000
committer Import <import@example.invalid> 1785920400 +0000
data 44
a second entry, and a revision of the first
from :1
M 100644 inline entry2.md
data 8
entry 2
M 100644 inline entry1.md
data 17
entry 1, revised
commit refs/heads/release-1.0
mark :3
author P Mehra <pm@example.invalid> 1786006800 +0000
committer Import <import@example.invalid> 1786006800 +0000
data 23
start the release line
from :2
M 100644 inline notes.md
data 18
the release notes
commit refs/heads/main
mark :4
author J Lerner <jl@example.invalid> 1786093200 +0000
committer Import <import@example.invalid> 1786093200 +0000
data 38
a script, and the first entry retired
from :2
M 100755 inline run.sh
data 18
printf "the yard"
D entry1.md
tag v1
from :2
tagger J Lerner <jl@example.invalid> 1786179600 +0000
data 37
the first release, cut at change 103
done

$ grep "^commit " yard.fi | wc -l; grep "^data [0-9]" yard.fi | wc -l; grep "^data <<" yard.fi | wc -l
4
10
0
```

The summary says four changes and no unmapped identities, and the stream is 49 lines. Read it against the export it came from.

The first commit has no `from`, because `trunk` had no tip yet — it is the root commit. The second has `from :1`. The third names `refs/heads/release-1.0`, the name the map chose, and its `from :2` comes from the `base 103` line in the export rather than from the branch's tip, which is exactly the branch point the old system recorded. The fourth continues `main` from `:2` as well, so the history forks: that is the same shape as the export, where change 105 followed 103 on trunk while 104 went off to the release line. `M 100755 inline run.sh` carries the executable mode, `D entry1.md` carries the drop, and the tag block at the end points at `:2` because the export said the tag is on change 103.

The counts show ten `data` commands, every one of them with a byte count and none delimited: this converter follows the manual's advice for production frontends, which the hand-written stream in the previous lesson deliberately did not.

## Importing it

```console runnable
$ git init -q --bare yard.git

$ git -C yard.git fast-import --quiet --done < yard.fi; print "status $?"
status 0

$ git -C yard.git for-each-ref --format="%(objectname:short) %(refname) %(objecttype)"
e742952 refs/heads/main commit
5437f85 refs/heads/release-1.0 commit
e11b0ee refs/tags/v1 tag

$ git -C yard.git fsck --full; print "status $?"
status 0
```

A bare repository this time, which is the habit the previous lesson ended on: there is no working tree to be confused by and no `HEAD` pointing at a branch that does not exist. `--done` pairs with the `done` the converter emits, so a stream that was cut short — a converter that crashed, a disk that filled — fails instead of importing a partial history.

Three refs: two branches and a tag object. `git fsck --full` is quiet and exits 0. At this point the import is finished and nothing about it has been checked.

## Checking the three things that go wrong

```console runnable
$ git -C yard.git log --all --graph --format="%h %p %an <%ae> %ad %s" --date=short
* e742952 2c99971 J Lerner <jl@example.invalid> 2026-08-07 a script, and the first entry retired
| * 5437f85 2c99971 P Mehra <pm@example.invalid> 2026-08-06 start the release line
|/
* 2c99971 a9e50a0 P Mehra <pm@example.invalid> 2026-08-05 a second entry, and a revision of the first
* a9e50a0  J Lerner <jl@example.invalid> 2026-08-03 the first entry

$ git -C yard.git log --all --format="%h %cn <%ce>"
e742952 Import <import@example.invalid>
5437f85 Import <import@example.invalid>
2c99971 Import <import@example.invalid>
a9e50a0 Import <import@example.invalid>

$ git -C yard.git log --all --format="%an <%ae>" | sort -u
J Lerner <jl@example.invalid>
P Mehra <pm@example.invalid>

$ grep -v "^#" authors.map | cut -d= -f2- | sed "s/^ //" | sort
J Lerner <jl@example.invalid>
P Mehra <pm@example.invalid>

$ git -C yard.git ls-tree main
100644 blob d7c1631d13a25481f0d60444095b53bb5fdd5b2f	entry2.md
100755 blob b334f5bc2ee6f449e2d100aab5235e0cd3205682	run.sh

$ git -C yard.git ls-tree release-1.0
100644 blob d3466ea45312c6d9179abadf065dd6a8a66d4411	entry1.md
100644 blob d7c1631d13a25481f0d60444095b53bb5fdd5b2f	entry2.md
100644 blob 54543d6c058485405acd03a3242d45cd2e482bed	notes.md

$ git -C yard.git for-each-ref --format="%(refname:short) %(objecttype) %(taggername) %(taggeremail) %(taggerdate:iso)" refs/tags
v1 tag J Lerner <jl@example.invalid> 2026-08-08 09:00:00 +0000

$ git -C yard.git cat-file -p v1
object 2c99971ff06fdcbc6c10b510cfcd53f850b5746c
type commit
tag v1
tagger J Lerner <jl@example.invalid> 1786179600 +0000

the first release, cut at change 103
```

This is the verification pass the plan calls for, and it is four commands.

The graph prints each commit with its parents, its author identity and date, and its subject. The two lines of development are there, the branch point is the second commit, and the dates are the ones from the export — 2026-08-03, 05, 06 and 07. The author names are the mapped ones.

The second command prints the committer of every commit, and all four say `Import <import@example.invalid>`. Author and committer are separate fields and a conversion uses both: the author is the person the old system recorded, the committer is the conversion. Checking them separately catches the two opposite mistakes — a converter that puts the operator in the author field throws the old authorship away, and one that puts the old author in the committer field claims the old team performed a conversion they have never heard of.

The third and fourth commands are the identity check proper: the distinct author identities in the repository, and the right-hand side of the author map, both sorted. Two lines each, the same two lines. That is a set comparison you can automate — if the first list contains anything the second does not, there is an identity in the history that nobody agreed to.

Then the trees. `main` has `entry2.md` and `run.sh` at mode `100755`, and `entry1.md` is gone because of the `D`; `release-1.0` has `entry1.md`, `entry2.md` and its own `notes.md`, because it branched from change 103 and so never saw the drop. Finally the tag: `git for-each-ref` reports `v1` with object type `tag`, the tagger's name and address, and `%(taggerdate:iso)` showing 2026-08-08 09:00:00 +0000 — the date from the export, not the date of the conversion. `git cat-file -p v1` prints the tag object itself, pointing at the second commit, which is change 103.

Type, tagger, date, target: four fields, and a conversion can get each of them wrong on its own. A lightweight tag has none of them.

## What an unmapped run costs

```console runnable
$ python3 convert.py export.txt /dev/null branches.map > raw.fi; print "status $?"
converted 4 changes, 5 unmapped identities
status 0

$ diff yard.fi raw.fi | head -12; print "status ${pipestatus[1]}"
3c3
< author J Lerner <jl@example.invalid> 1785747600 +0000
---
> author jl <jl@invalid> 1785747600 +0000
12c12
< author P Mehra <pm@example.invalid> 1785920400 +0000
---
> author pm <pm@invalid> 1785920400 +0000
25c25
< author P Mehra <pm@example.invalid> 1786006800 +0000
---
> author pm <pm@invalid> 1786006800 +0000
status 1

$ git init -q --bare raw.git

$ git -C raw.git fast-import --quiet --done < raw.fi; print "status $?"
status 0

$ git -C raw.git log --all --format="%an <%ae>" | sort -u
jl <jl@invalid>
pm <pm@invalid>

$ git -C raw.git log --all --format="%ae" | grep -c "@invalid$"
4

$ git -C raw.git rev-parse main; git -C yard.git rev-parse main
e3e0627a11e35ce744597ed3c7fbd580fdccc07c
e7429524b0fdd5802efcdb7db9f9ac1a5c818527

$ git -C raw.git log --all --oneline; git -C yard.git log --all --oneline
e3e0627 a script, and the first entry retired
7186ec5 start the release line
6496aad a second entry, and a revision of the first
8cfc051 the first entry
e742952 a script, and the first entry retired
5437f85 start the release line
2c99971 a second entry, and a revision of the first
a9e50a0 the first entry
```

The same converter, the same export, and `/dev/null` in place of the author map. An empty map is a legal map, so the run succeeds; it reports five unmapped identities — four commits and the tag — and writes a stream that differs from the first only in its author and tagger lines. That is what `diff` shows: the first twelve lines of its output are three hunks, each one an author line, with nothing else changed. The status comes from `pipestatus` because the pipeline ends in `head`, and `diff` exiting 1 means it found differences, which here is the point rather than a failure.

Then the result. The imported history has `jl <jl@invalid>` and `pm <pm@invalid>` where the mapped one had real names; four author addresses end in `@invalid`, which is the greppable marker the fallback was designed to leave. And the tip commit has a different object id: `e3e0627a…` against `e7429524…`. So does every other commit in it — the subjects are identical and not one id matches.

That is the whole argument for doing the author map before the import. A commit id is the hash of the commit's bytes, and the author line is part of those bytes, so correcting an identity after the fact is not an edit to a field: it rewrites the commit, and every commit after it, and every tag that pointed at any of them. If the repository has already been cloned by the team, you are then coordinating a rewrite instead of running a conversion, which is the subject of the rest of this module and of [[rewriting-history]]. Decide the map first; it costs an afternoon of asking people what their address is.

## The manual on tags, file modes and ref names

```console runnable
$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^   tag$/,+10p"
   tag
       Creates an annotated tag referring to a specific commit. To create
       lightweight (non-annotated) tags see the reset command below.

                   'tag' SP <name> LF
                   mark?
                   'from' SP <commit-ish> LF
                   original-oid?
                   'tagger' (SP <name>)? SP LT <email> GT SP <when> LF
                   data


$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^       filemodify$/,+25p"
       filemodify

           Included in a commit command to add a new file or change the
           content of an existing file. This command has two different means
           of specifying the content of the file.

           External data format
               The data content for the file was already supplied by a prior
               blob command. The frontend just needs to connect it.

                           'M' SP <mode> SP <dataref> SP <path> LF

               Here usually <dataref> must be either a mark reference
               (:<idnum>) set by a prior blob command, or a full 40-byte
               SHA-1 of an existing Git blob object. If <mode> is 040000 then
               <dataref> must be the full 40-byte SHA-1 of an existing Git
               tree object or a mark reference set with --import-marks.

           Inline data format
               The data content for the file has not been supplied yet. The
               frontend wants to supply it as part of this modify command.

                           'M' SP <mode> SP 'inline' SP <path> LF
                           data

               See below for a detailed description of the data command.

$ MANWIDTH=78 git help fast-import 2>/dev/null | col -bx | sed -n "/^           In both formats <mode> is the type/,+18p"
           In both formats <mode> is the type of file entry, specified in
           octal. Git only supports the following modes:

           o   100644 or 644: A normal (not-executable) file. The majority of
               files in most projects use this mode. If in doubt, this is
               what you want.

           o   100755 or 755: A normal, but executable, file.

           o   120000: A symlink, the content of the file will be the link
               target.

           o   160000: A gitlink, SHA-1 of the object refers to a commit in
               another repository. Git links can only be specified either by
               SHA or through a commit mark. They are used to implement
               submodules.

           o   040000: A subdirectory. Subdirectories can only be specified
               by SHA or through a tree mark set with --import-marks.

$ MANWIDTH=78 git help check-ref-format 2>/dev/null | col -bx | sed -n "/^        3. They cannot have two consecutive dots/,+9p"
        3. They cannot have two consecutive dots .. anywhere.

        4. They cannot have ASCII control characters (i.e. bytes whose values
           are lower than \040, or \177 DEL), space, tilde ~, caret ^, or
           colon : anywhere.

        5. They cannot have question-mark ?, asterisk *, or open bracket [
           anywhere. See the --refspec-pattern option below for an exception
           to this rule.
```

Three passages worth reading before writing a converter of your own.

The `tag` command's grammar confirms what the converter emits and names the alternative: for a lightweight tag, use `reset` instead, which simply points a ref at a commit. The optional `mark` line lets a later command refer to the tag object itself, and `original-oid` lets a frontend record the identity the object had in the old system — useful when a conversion is re-run and has to be compared with its predecessor.

The `filemodify` passage gives the two ways to supply content. The external form, `M <mode> <dataref> <path>`, points at a mark set by an earlier `blob` command or at an existing object id; the inline form, which this converter uses, carries the content in the commit itself. Prefer the external form when the same content appears in many commits — a blob sent once can be referenced by every commit that contains it — and the inline form when the content is read once and thrown away, as here.

Then the modes, and this is the list that bounds every migration: `100644` for a file, `100755` for an executable file, `120000` for a symlink whose content is the link target, `160000` for a gitlink pointing at a commit in another repository, and `040000` for a subdirectory. Git supports those and nothing else. Whatever else the old system attached to a path is not arriving, which is the line in the migration plan the previous lesson insisted on.

The last passage is three of the rules for ref names — no two consecutive dots, no control characters, no space, tilde, caret or colon, no question mark, asterisk or open bracket. Those are the ones foreign branch names break most often, and the reason the branch map exists.

A conversion is now three artifacts and one command: the export, the two maps, the converter, and the stream it writes. What the next lesson adds is the ability to change a repository that has **already** been converted — because some of these decisions always turn out to be wrong, and the tool for that is not a converter but a history rewriter.

```task
id: iab-convert-and-import
title: Convert the export and import it
goal: |
  `~/lab/migration-and-history-repair/ship` holds the handover: `export.txt`, the two maps, and `convert.py`, which reads the export, the author map and the branch map in that order and writes a fast-import stream on standard output.

  Run the converter with both maps, keeping its one-line summary — which it writes to the error stream — in `summary.txt`, and the stream in `yard.fi`. Import the stream into a **bare** repository called `yard.git`, with the option that makes a stream which stops early a failure.

  Then write two more files in the lab directory:

  - `refs.txt`: the full name of every ref the import created, one per line;
  - `tip.txt`: the full object id of `main`.

  Leave `yard.git` in place for the last check.
hints:
  - 'Redirect standard output to the stream file and the error stream to the summary file in the same command.'
  - '`git init --bare` makes the repository, and `git -C yard.git fast-import` runs the import inside it while the shell redirect still reads the stream from the lab directory.'
  - 'The option that pairs with the `done` command at the end of the stream is `--done`.'
  - '`git for-each-ref --format="%(refname)"` prints full ref names, already sorted.'
checks:
  - name: The converter reported a clean run
    run: "cd /home/learner/lab/migration-and-history-repair/ship && cat summary.txt"
    expect: "converted 4 changes, 0 unmapped identities"
  - name: Both branches and the tag arrived
    run: "cd /home/learner/lab/migration-and-history-repair/ship && cat refs.txt | xargs"
    expect: "refs/heads/main refs/heads/release-1.0 refs/tags/v1"
  - name: The tip is the commit the conversion defines
    run: "cd /home/learner/lab/migration-and-history-repair/ship && cat tip.txt"
    expect: "e7429524b0fdd5802efcdb7db9f9ac1a5c818527"
  - name: The drop took effect and the script kept its name
    run: "cd /home/learner/lab/migration-and-history-repair/ship && git -C yard.git ls-tree --name-only main | xargs"
    expect: "entry2.md run.sh"
setup: |
  CONVERT_DIR=/home/learner/lab/migration-and-history-repair/ship
  @include shared/convert-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/ship
  python3 convert.py export.txt authors.map branches.map > yard.fi 2> summary.txt
  git init -q --bare yard.git
  git -C yard.git fast-import --quiet --done < yard.fi
  git -C yard.git for-each-ref --format='%(refname)' > refs.txt
  git -C yard.git rev-parse main > tip.txt
```

```task
id: iab-mapped-authors
title: Prove the identities are the mapped ones
goal: |
  `~/lab/migration-and-history-repair/people` holds the same handover. Convert the export with both maps and import it into a bare repository called `yard.git`, then check who the history says did the work.

  Write three files in the lab directory:

  - `authors.txt`: every distinct author of a commit, as name and address together, sorted, one per line;
  - `committers.txt`: every distinct committer, in the same form;
  - `order.txt`: the author name of each commit on `main`, newest first, one per line.

  Leave `yard.git` in place for the last check.
hints:
  - '`%an` and `%ae` are the author name and address; the committer has `%cn` and `%ce`.'
  - '`git log --all` walks every ref, which is what a whole-repository identity check needs.'
  - '`sort -u` collapses the duplicates, and the right-hand side of the author map is what the result should equal.'
  - 'For the third file, `git log main` already walks newest first, so no sorting is wanted there.'
checks:
  - name: The authors are the mapped identities
    run: "cd /home/learner/lab/migration-and-history-repair/people && cat authors.txt | xargs"
    expect: "J Lerner <jl@example.invalid> P Mehra <pm@example.invalid>"
  - name: And the conversion signed the commits as the committer
    run: "cd /home/learner/lab/migration-and-history-repair/people && cat committers.txt"
    expect: "Import <import@example.invalid>"
  - name: Each commit kept its own author
    run: "cd /home/learner/lab/migration-and-history-repair/people && cat order.txt | xargs"
    expect: "J Lerner P Mehra J Lerner"
  - name: Including the one the release line branched from
    run: "cd /home/learner/lab/migration-and-history-repair/people && git -C yard.git show -s --format=%an main~1"
    expect: "P Mehra"
setup: |
  CONVERT_DIR=/home/learner/lab/migration-and-history-repair/people
  @include shared/convert-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/people
  python3 convert.py export.txt authors.map branches.map > yard.fi
  git init -q --bare yard.git
  git -C yard.git fast-import --quiet --done < yard.fi
  git -C yard.git log --all --format='%an <%ae>' | sort -u > authors.txt
  git -C yard.git log --all --format='%cn <%ce>' | sort -u > committers.txt
  git -C yard.git log main --format='%an' > order.txt
```

```task
id: iab-tags-and-branches
title: Check the tag and the renamed branch
goal: |
  `~/lab/migration-and-history-repair/label` holds the same handover. Convert the export with both maps and import it into a bare repository called `yard.git`, then look at what the conversion did with the tag and with the branch that could not keep its name.

  Write three files in the lab directory:

  - `tag.txt`: one line for the tag, giving its short ref name, its object type, the tagger's name and the tagger's address, in that order, separated by single spaces;
  - `tagdate.txt`: the tagger date in ISO form, and nothing else;
  - `legal.txt`: the exit status `git check-ref-format` gives the old branch name `refs/heads/rel 1.0`.

  Leave `yard.git` in place for the last check.
hints:
  - '`git for-each-ref` can print all four tag fields at once; `%(refname:short)`, `%(objecttype)`, `%(taggername)` and `%(taggeremail)` are the placeholders, and limiting it to `refs/tags` keeps the branches out.'
  - 'The address placeholder supplies its own angle brackets, so do not add another pair.'
  - '`%(taggerdate:iso)` is the date in ISO form, and a second `for-each-ref` is the simplest way to get it on its own.'
  - '`git check-ref-format` prints nothing at all, so the status is the whole answer; record `$?` on the very next line, before any other command replaces it.'
checks:
  - name: The tag is an annotated tag with its tagger intact
    run: "cd /home/learner/lab/migration-and-history-repair/label && cat tag.txt"
    expect: "v1 tag J Lerner <jl@example.invalid>"
  - name: And it kept the old system's date
    run: "cd /home/learner/lab/migration-and-history-repair/label && cat tagdate.txt"
    expect: "2026-08-08 09:00:00 +0000"
  - name: The old branch name is not a legal ref
    run: "cd /home/learner/lab/migration-and-history-repair/label && cat legal.txt"
    expect: "1"
  - name: The tag points at the change the export named
    run: "cd /home/learner/lab/migration-and-history-repair/label && git -C yard.git rev-parse \"v1^{commit}\""
    expect: "2c99971ff06fdcbc6c10b510cfcd53f850b5746c"
setup: |
  CONVERT_DIR=/home/learner/lab/migration-and-history-repair/label
  @include shared/convert-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/label
  python3 convert.py export.txt authors.map branches.map > yard.fi
  git init -q --bare yard.git
  git -C yard.git fast-import --quiet --done < yard.fi
  git -C yard.git for-each-ref --format='%(refname:short) %(objecttype) %(taggername) %(taggeremail)' refs/tags > tag.txt
  git -C yard.git for-each-ref --format='%(taggerdate:iso)' refs/tags > tagdate.txt
  git check-ref-format "refs/heads/rel 1.0"
  printf '%s\n' "$?" > legal.txt
```

```task
id: iab-unmapped-costs
title: Measure what an unmapped run costs
goal: |
  `~/lab/migration-and-history-repair/plain` holds the same handover. Convert the export twice: once with `authors.map`, into `yard.fi`, and once with an empty author map, into `raw.fi`. An empty file is a legal map, and `/dev/null` is the one already on the machine. Import each stream into its own bare repository, `yard.git` and `raw.git`.

  Then write three files in the lab directory:

  - `unmapped.txt`: the number of unmapped identities the second run reported, as a bare number;
  - `addresses.txt`: every distinct author of a commit in `raw.git`, as name and address together, sorted, one per line;
  - `same.txt`: the single word `identical` if the two repositories give `main` the same object id, or `different` if they do not.

  Leave `raw.git` in place for the last check.
hints:
  - 'The summary goes to the error stream, so catch it in a file and cut the number out of the line with `sed`.'
  - 'The fallback identity the converter builds is the userid twice: once as the name and once at the domain `invalid`.'
  - 'Compare the two tips with `git rev-parse` in each repository and an `if` on the two values.'
  - 'Both conversions read the same export, so the messages and dates are the same in both repositories; only the identities differ.'
checks:
  - name: Every identity in the export went unmapped
    run: "cd /home/learner/lab/migration-and-history-repair/plain && cat unmapped.txt"
    expect: "5"
  - name: And the fallback addresses say so plainly
    run: "cd /home/learner/lab/migration-and-history-repair/plain && cat addresses.txt | xargs"
    expect: "jl <jl@invalid> pm <pm@invalid>"
  - name: One unmapped field moved every object id
    run: "cd /home/learner/lab/migration-and-history-repair/plain && cat same.txt"
    expect: "different"
  - name: Although the commit itself is the same work
    run: "cd /home/learner/lab/migration-and-history-repair/plain && git -C raw.git log -1 --format=%s main"
    expect: "a script, and the first entry retired"
setup: |
  CONVERT_DIR=/home/learner/lab/migration-and-history-repair/plain
  @include shared/convert-start.sh
solution: |
  cd ~/lab/migration-and-history-repair/plain
  python3 convert.py export.txt authors.map branches.map > yard.fi 2> mapped.err
  python3 convert.py export.txt /dev/null branches.map > raw.fi 2> raw.err
  git init -q --bare yard.git
  git -C yard.git fast-import --quiet --done < yard.fi
  git init -q --bare raw.git
  git -C raw.git fast-import --quiet --done < raw.fi
  sed 's/.*changes, //; s/ unmapped.*//' raw.err > unmapped.txt
  git -C raw.git log --all --format='%an <%ae>' | sort -u > addresses.txt
  if [ "$(git -C yard.git rev-parse main)" = "$(git -C raw.git rev-parse main)" ]; then
    printf 'identical\n' > same.txt
  else
    printf 'different\n' > same.txt
  fi
```

```quiz
id: iab-why-the-branch-map
question: "`git check-ref-format \"refs/heads/rel 1.0\"` prints nothing and exits 1, while `refs/heads/release-1.0` exits 0. Why does a conversion run that check before it writes a single object?"
options:
  - id: a
    text: "A ref name may not contain a space, so the old name cannot survive; the replacement is a decision for the people who use the branch, and it belongs in a map agreed before the import rather than in a tool's guess half way through one"
    correct: true
  - id: b
    text: "The check warms Git's ref cache so that the import can create refs faster"
  - id: c
    text: "fast-import would accept the name and create the branch, so the check exists only to produce a warning for the log"
  - id: d
    text: "The check converts the name into a legal one, and its exit status says whether a conversion was needed"
explanation: |
  `git check-ref-format` is a validator and nothing else: it prints nothing, and its exit status is the whole answer. Space is one of the characters rule 4 forbids anywhere in a ref name, along with control characters, tilde, caret and colon. Finding that out before the conversion turns it into a question for the team that is leaving — is this branch `release-1.0`, or something else they would rather call it — and the answer goes in `branches.map`. Finding it out during the conversion leaves you with a half-written import and a decision to make in a hurry.
```

```quiz
id: iab-author-vs-committer
question: "In the converted repository every commit has a different author but the same committer, `Import <import@example.invalid>`. Is that right, and why?"
options:
  - id: a
    text: "Yes: the author is the person the old system recorded, and the committer is the conversion that created these objects — two separate fields for two separate facts"
    correct: true
  - id: b
    text: "No: both fields should carry the mapped identity, and a differing committer means the author map was applied to only one of them"
  - id: c
    text: "Yes, but only because fast-import cannot set a per-commit committer; a real conversion would make them match"
  - id: d
    text: "No: the committer should be the person running the import, under their own account, so that the history records who was at the keyboard"
explanation: |
  A commit records two identities with two dates, and a conversion is the clearest case for them being different. The author is a fact about the old history and has to be preserved exactly; the committer is a fact about these objects, which were made today by a conversion. Checking the two separately catches the two opposite mistakes — putting the operator in the author field throws the old authorship away, and putting the old author in the committer field claims the departing team performed an import they have never heard of. The committer identity can be any identity the conversion agrees on; what matters is that it is the conversion's, and that it is the same on every commit so the import is recognisable later.
```

```quiz
id: iab-unmapped-ids
question: "The unmapped run produces commits with the same messages, the same trees and the same dates as the mapped one, and yet not a single object id matches. What does that tell a migration plan?"
options:
  - id: a
    text: "The author line is part of the bytes a commit's id is the hash of, so correcting identities after an import is not a field edit — it rewrites every commit from the first changed one onwards, and every tag and branch that pointed at them"
    correct: true
  - id: b
    text: "The ids differ because the two imports ran at different times, and re-running the mapped conversion would reproduce the unmapped ids"
  - id: c
    text: "Object ids are allocated in sequence by each repository, so two repositories never agree on them regardless of content"
  - id: d
    text: "Only the commit ids differ; the tree and blob ids are the same, which means an identity fix touches nothing that anybody has cloned"
explanation: |
  A commit object is a short text — the tree, the parents, the author line, the committer line and the message — and its id is the hash of that text. Change one address in it and the commit is a different object, which makes its child a different object, all the way to the tip. Trees and blobs are untouched, which is exactly why the content looks identical, but every ref anybody has fetched now names an object that is about to be replaced. Deciding the author map before the import costs an afternoon of asking people for their address; deciding it afterwards costs a coordinated rewrite of a repository other people have already cloned.
```

```quiz
id: iab-counting-the-payload
question: "The converter's `data` helper appends a newline to the text, counts the bytes of the result with `len(payload.encode())`, and writes that count. Why bytes rather than characters, and why is the newline at the end of the `data` line itself not counted?"
options:
  - id: a
    text: "The count is a byte count, so one non-ASCII character in a name or message would make a character count too small and leave the reader parsing content as commands; the LF after the count is the command line's own terminator, which is syntax rather than payload"
    correct: true
  - id: b
    text: "Characters and bytes are the same here, and the LF is excluded only so that the count matches what `wc -c` reports for the file"
  - id: c
    text: "fast-import re-encodes the payload itself, so the count is advisory and any value within a few bytes is accepted"
  - id: d
    text: "The count must exclude every newline in the payload, which is why the helper adds one and then leaves it out of the total"
explanation: |
  The reader takes exactly as many bytes as the count says and then expects the next command. A count that is one too small leaves a stray byte where a command should be and the import fails, or worse, succeeds strangely; a count that is too large swallows the next command. Python's `len` on a string counts characters, so an accented letter in an author's name or a message would be counted once and written as two bytes — hence the `encode`. The trailing newline the helper adds is part of the content, as any text file's last line should be, and the count covers it. The LF that ends `data 16` is punctuation in the stream's grammar, not content, which is why the manual excludes it.
```
