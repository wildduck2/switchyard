---
id: command-line-git-from-code
title: "Command-line Git from an application"
summary: "The Git command line is a stable, documented, fully featured API, and calling it from a program is a respectable architecture rather than a shortcut — most of the tools you use do exactly this. It has six rules, and this lesson sets each one against a real repository through a Python harness you can read: no shell, bytes rather than text, an explicit repository, an explicit environment, an exit status that is read rather than assumed, and a subprocess that can be cancelled. The awkward file names in the fixture are there on purpose."
minutes: 110
objectives:
  - "Call Git as a list of arguments with `subprocess`, and say what a shell would have done to the same arguments"
  - "Point a subprocess at a repository with `git -C` rather than by changing directory"
  - "Parse `git status --porcelain=v2 -z` record by record, including the two records a rename produces"
  - "Run one long-lived `git cat-file --batch` and read its header-and-body protocol by byte count"
  - "Distinguish Git's exit statuses 0, 1 and 128, and read the ones that are an answer rather than an error"
  - "Handle file names as bytes, and know when Git quotes them and when it does not"
  - "Set `GIT_TERMINAL_PROMPT`, `GIT_OPTIONAL_LOCKS` and `GIT_PAGER` for a process with no terminal, and cancel one that hangs"
sources:
  - title: "git(1): -C and environment variables"
    url: https://git-scm.com/docs/git
  - title: "git-cat-file(1): --batch"
    url: https://git-scm.com/docs/git-cat-file
  - title: "git-status(1): porcelain format version 2"
    url: https://git-scm.com/docs/git-status
resources:
  - title: "Python subprocess"
    url: https://docs.python.org/3/library/subprocess.html
    kind: reference
    note: "run, Popen, timeouts and why the list form is the one to use."
  - title: "PEP 383: non-decodable bytes in file names"
    url: https://peps.python.org/pep-0383/
    kind: reference
    note: "What os.fsdecode does with a file name that is not valid UTF-8."
---

## The fixture, and why its names are awkward

```console runnable
$ ls; ls tools
tools
work
gitcall.py
guard.py
names.py
noshell.py
objects.py
show-status.py

$ git -C work log --oneline
47038d8 two awkward names
b9703be the first import

$ git -C work ls-files
a $HOME file.txt
"caf\303\251.txt"
core.txt
docs/notes.md

$ python3 -VV
Python 3.14.4 (main, Aug 20 2026, 10:41:58) [GCC 15.2.0]
```

A repository with two commits and four tracked files, two of which are deliberately difficult: one has a space and a dollar sign in its name, and one is not ASCII. Both are legal everywhere Git runs, both appear in real repositories, and both break naive code.

Notice `git ls-files` already doing something a program has to cope with. The accented name comes back as `"caf\303\251.txt"` — quoted, with the bytes written as octal escapes — while the name with a space does not. That is a Git convention, not a Python one, and the lesson comes back to it.

The `tools` directory holds the harness this lesson is built from. Every one of its files is short enough to read in full, and the lesson prints each before running it.

## The harness

```console runnable
$ cat tools/gitcall.py
"""Calling Git from an application, with the rules made explicit.

No shell. Bytes, not text. An explicit repository. An explicit
environment. An exit status that is read rather than assumed.
"""

import os
import subprocess

GIT = "/usr/bin/git"


def environment():
    """The environment a Git subprocess should get, and no more."""
    env = dict(os.environ)
    env["GIT_TERMINAL_PROMPT"] = "0"   # never stop to ask a human for a password
    env["GIT_OPTIONAL_LOCKS"] = "0"    # do not write the index just to read it
    env["GIT_PAGER"] = "cat"           # there is no terminal to page to
    env["LC_ALL"] = "C"                # messages in one language, whatever the host
    return env


def git(repo, *args, stdin=None, timeout=30):
    """Run one Git command. Returns (status, stdout, stderr), all bytes."""
    done = subprocess.run(
        [GIT, "-C", repo, "--no-pager", *args],
        input=stdin,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=environment(),
        timeout=timeout,
    )
    return done.returncode, done.stdout, done.stderr


def records(data):
    """Split the output of a -z command into its records."""
    parts = data.split(b"\0")
    if parts and parts[-1] == b"":
        parts.pop()
    return parts
```

Six decisions, and the whole lesson is a defence of them.

`[GIT, "-C", repo, ...]` is a list. Nothing anywhere builds a command string, so nothing anywhere has to think about quoting.

`-C repo` names the repository per call, rather than changing the process's working directory. A server handling two requests at once has one working directory and two repositories, and `os.chdir` is a global variable with a nicer name.

`--no-pager` and `GIT_PAGER=cat` say the same thing twice because they cover different cases: the flag covers the commands Git pages by default, and the variable covers anything that consults the environment later.

`GIT_TERMINAL_PROMPT=0` is the one that stops a background process from hanging for ever. Without it, a fetch that needs a password waits for a human who is not there. [[configuration-and-credentials]] is where that prompt comes from.

`GIT_OPTIONAL_LOCKS=0` is further down this lesson; it stops a read from taking a write lock.

`stdout=PIPE` without `text=True` returns bytes, and that is deliberate. Git's output is bytes, file names are bytes, and the decision about how to turn them into text belongs where someone knows what the bytes mean.

## No shell, ever

```console runnable
$ cat tools/noshell.py
"""The same question asked twice: through a shell, and without one."""

import subprocess
import sys

from gitcall import GIT, environment, git

repo = sys.argv[1]
name = "a $HOME file.txt"

print("the path we are asking about:", name)

line = GIT + " -C " + repo + " log --oneline -- " + name
print()
print("through a shell:", line)
done = subprocess.run(line, shell=True, stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE, env=environment())
print("  status", done.returncode)
print("  stdout", done.stdout)
print("  stderr", done.stderr.decode().splitlines()[0])

print()
print("as a list of arguments, no shell:")
status, out, err = git(repo, "log", "--oneline", "--", name)
print("  status", status)
print("  stdout", out)

$ cd tools; python3 noshell.py ../work
the path we are asking about: a $HOME file.txt

through a shell: /usr/bin/git -C ../work log --oneline -- a $HOME file.txt
  status 128
  stdout b''
  stderr fatal: /home/learner: '/home/learner' is outside repository at '/home/learner/lab/embedding-git/subprocess/work'

as a list of arguments, no shell:
  status 0
  stdout b'47038d8 two awkward names\n'
```

The same question twice, with the only difference being who parses the arguments.

Through a shell, `$HOME` is a variable to expand and the spaces are word separators, so the path `a $HOME file.txt` becomes three arguments, one of which is `/home/learner`. Git reports the one thing it can see from where it stands: a path outside the repository. The status is 128 and nothing useful happened.

As a list, every element arrives at Git exactly as written, spaces, dollar sign and all, and the commit that touched that file comes back.

The lesson is not about `$HOME`. It is that a shell is a second parser between you and the program, with its own ideas about `$`, `*`, `"`, `;` and whitespace, and no amount of escaping makes that parser go away. Passing a list removes it. In Python that means never `shell=True`; in other languages it means the variant of the spawn call that takes an argument vector.

## Parsing status properly

```console runnable
$ cat show-status.py
"""Read git status --porcelain=v2 -z the way a program should."""

import sys

from gitcall import git, records

status, out, err = git(sys.argv[1], "status", "--porcelain=v2", "-z")
if status != 0:
    sys.exit("git status failed (%d): %s" % (status, err.decode()))

fields = records(out)
i = 0
while i < len(fields):
    rec = fields[i]
    kind = rec[:1]
    if kind == b"2":
        # A rename or a copy. Its original path is the record that follows.
        path = rec.split(b" ", 9)[-1]
        i += 1
        origin = fields[i]
        print("renamed  ", path.decode(), "<-", origin.decode())
    elif kind == b"1":
        print("changed  ", rec.split(b" ", 8)[-1].decode(), "   code", rec[2:4].decode())
    elif kind == b"?":
        print("untracked", rec[2:].decode())
    elif kind == b"u":
        print("unmerged ", rec.split(b" ", 10)[-1].decode())
    i += 1

$ cd ../work; git mv core.txt renamed.txt; printf "a second note\n" >> docs/notes.md; git add docs/notes.md; printf "scratch\n" > scratch.txt

$ git status --porcelain=v2 -z | tr "\0" "\n"
1 M. N... 100644 100644 100644 8d545417cdc45c47ca1eca393e748303cdef7532 147d30c0a3090557c43918f31f1c5a9f069a15c6 docs/notes.md
2 R. N... 100644 100644 100644 85c30401ce288f253613cb07ee32e62128089caa 85c30401ce288f253613cb07ee32e62128089caa R100 renamed.txt
core.txt
? scratch.txt

$ git status --porcelain=v2 -z | tr "\0" "\n" | wc -l
4

$ cd ../tools; python3 show-status.py ../work
changed   docs/notes.md    code M.
renamed   renamed.txt <- core.txt
untracked scratch.txt
```

Version 2 of the porcelain format is the one to parse. It is explicitly documented as stable, every record starts with a character that says what it is, and `-z` terminates each record with a NUL so that no file name can be mistaken for a separator.

Look at the raw output first, with every NUL turned into a line break so the records can be counted. Three changes produce four records, because a rename is two: the record itself ends with the new path, and the old path follows as a record of its own. Code that counts records and calls the answer a number of files will report four changes to three files, and code that reads each record as an entry will take `core.txt` for a mysterious fourth one.

The parser handles that by advancing its own index when it sees a `2`. The other detail worth copying is how it finds the path: `split(b" ", 9)` keeps the path whole no matter how many spaces are in it, where splitting from the right would have found the last word instead.

`git status --porcelain` — version 1 — is a different format with a different rename syntax, and [[environments-and-editors]] reads both field by field.

## One process, many questions

```console runnable
$ cat objects.py
"""One long-lived git cat-file --batch, asked several questions."""

import subprocess
import sys

from gitcall import GIT, environment

repo, wanted = sys.argv[1], sys.argv[2:]

proc = subprocess.Popen(
    [GIT, "-C", repo, "cat-file", "--batch"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    env=environment(),
)
try:
    for name in wanted:
        proc.stdin.write(name.encode() + b"\n")
        proc.stdin.flush()
        header = proc.stdout.readline()
        if header.endswith(b" missing\n"):
            print(header.decode().rstrip())
            continue
        oid, kind, size = header.split()
        body = proc.stdout.read(int(size))
        proc.stdout.read(1)          # the newline Git writes after every body
        print(oid.decode()[:12], kind.decode(), size.decode(), repr(body[:32]))
finally:
    proc.stdin.close()
    print("batch exited with", proc.wait())

$ python3 objects.py ../work HEAD HEAD:docs/notes.md HEAD:docs nosuchthing
47038d868d13 commit 224 b'tree 6823e5dd53ef955047dd1c428ad'
8d545417cdc4 blob 24 b'# notes\n\nthe first note\n'
10fd020f39e2 tree 36 b'100644 notes.md\x00\x8dTT\x17\xcd\xc4\\G\xca\x1e\xca9>t\x83\x03'
nosuchthing missing
batch exited with 0

$ printf "HEAD\nHEAD:docs/notes.md\nnosuchthing\n" | git -C ../work cat-file --batch-check
47038d868d13602773b25fe7496205c5e3693dbd commit 224
8d545417cdc45c47ca1eca393e748303cdef7532 blob 24
nosuchthing missing
```

Starting a Git process costs a few milliseconds. Asking a thousand questions one at a time costs a few seconds, and that is how a repository browser becomes slow.

`git cat-file --batch` is the fix. It reads object names from standard input, one per line, and answers each one, staying alive between questions. The protocol is exact: a header line of id, type and size, then the body, then one newline that is not part of the body. Read the size, read that many bytes, read one more, repeat.

That final newline is the part everyone gets wrong, and the tree in the output shows why you cannot skip the counting: a tree's body is binary, contains NULs and raw object ids, and has no reliable line structure at all.

`--batch-check` is the lighter version. It prints the header and no body, which is what you want when the question is "does this exist and how big is it", and both forms answer `<name> missing` rather than failing when the object is not there.

## Three different kinds of failure

```console runnable
$ cat guard.py
"""Exit statuses, errors, and a subprocess that has to be cancelled."""

import subprocess
import sys

from gitcall import GIT, environment, git

repo = sys.argv[1]

status, out, err = git(repo, "cat-file", "-e", "HEAD^{commit}")
print("HEAD names a commit:", status == 0, "  status", status)

status, out, err = git(repo, "cat-file", "-e", "de" * 20)
print("that id names an object:", status == 0, "  status", status)

status, out, err = git(repo, "rev-parse", "--verify", "--quiet", "nosuchref")
print("rev-parse nosuchref: status", status, " stdout", out, " stderr", err)

status, out, err = git("/nonexistent", "status")
print("a repository that is not there: status", status)
print("   ", err.decode().strip())

proc = subprocess.Popen(
    [GIT, "-C", repo, "cat-file", "--batch"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    env=environment(),
)
try:
    proc.wait(timeout=1)
    print("the batch process exited by itself:", proc.returncode)
except subprocess.TimeoutExpired:
    proc.terminate()
    print("still waiting for a request after a second; terminated:", proc.wait())

$ python3 guard.py ../work
HEAD names a commit: True   status 0
that id names an object: False   status 1
rev-parse nosuchref: status 1  stdout b''  stderr b''
a repository that is not there: status 128
    fatal: cannot change to '/nonexistent': No such file or directory
still waiting for a request after a second; terminated: -15
```

Not every non-zero status is an error, and treating them alike is the most common bug in code that drives Git.

`git cat-file -e` returns 0 or 1 and prints nothing, because the exit status *is* the answer. So does `git rev-parse --verify --quiet`: status 1, empty standard output, empty standard error. There is nothing to log and nothing has gone wrong — the reference simply does not exist.

128 is the one that means a real failure. Here it is a repository that is not there, and standard error carries a sentence worth passing on to whoever asked. As a rule of thumb: 1 is usually an answer, 128 is usually Git refusing, and anything else deserves reading.

The last few lines are cancellation. A `--batch` process waits for its next request for ever, which is correct behaviour and fatal if the code that was going to send one has gone away. `wait(timeout=...)` gives it a deadline, `terminate()` sends it a signal, and the status comes back negative to say the process was signalled rather than exited. Every long-lived subprocess needs this, and it is the difference between a worker that recycles and a worker that accumulates Git processes until the machine stops.

## File names are bytes

```console runnable
$ cat names.py
"""File names are bytes. Three ways of getting them out of Git."""

import os
import sys

from gitcall import git, records

repo = sys.argv[1]

status, out, err = git(repo, "ls-files")
print("ls-files, one name per line, quoted wherever Git thinks it must:")
for line in out.splitlines():
    print("   ", line)

status, out, err = git(repo, "ls-files", "-z")
print()
print("ls-files -z, nothing quoted, and os.fsdecode for each name:")
for rec in records(out):
    print("   ", repr(rec), "->", os.fsdecode(rec))

status, out, err = git(repo, "-c", "core.quotePath=false", "ls-files")
print()
print("with core.quotePath=false, the accented name is not quoted either:")
for line in out.splitlines():
    print("   ", line)

$ python3 names.py ../work
ls-files, one name per line, quoted wherever Git thinks it must:
    b'a $HOME file.txt'
    b'"caf\\303\\251.txt"'
    b'docs/notes.md'
    b'renamed.txt'

ls-files -z, nothing quoted, and os.fsdecode for each name:
    b'a $HOME file.txt' -> a $HOME file.txt
    b'caf\xc3\xa9.txt' -> café.txt
    b'docs/notes.md' -> docs/notes.md
    b'renamed.txt' -> renamed.txt

with core.quotePath=false, the accented name is not quoted either:
    b'a $HOME file.txt'
    b'caf\xc3\xa9.txt'
    b'docs/notes.md'
    b'renamed.txt'
```

Three views of the same four names.

Plain `ls-files` quotes what Git calls unprintable: the accented name becomes a double-quoted string with each byte as an octal escape, which is a C string literal and has to be unescaped to be used. The name with a space is not quoted at all, so a program splitting that output on whitespace gets it wrong in the other direction.

`-z` removes the whole problem. No quoting, no escaping, no ambiguity, just the bytes between NULs. `os.fsdecode` turns those bytes into a Python string using the filesystem encoding with `surrogateescape`, which round-trips: a name that is not valid UTF-8 survives being decoded and encoded again, and can still be passed back to Git or opened on disk.

`core.quotePath=false` is the other half-measure. It stops the octal escaping, so non-ASCII names come out as their bytes, but names needing quotes for other reasons still get them. Use `-z` instead; it is the only form with no special cases. [[attributes-and-portability]] has more on what else differs between filesystems.

## Reading without writing

```console runnable
$ cd ../work; git reset -q --hard HEAD; rm -f scratch.txt; touch -d "2026-01-01 00:00:00" .git/index; stat -c "%y" .git/index
2026-01-01 00:00:00.000000000 +0000

$ BEFORE=$(stat -c %Y .git/index); git status > /dev/null; AFTER=$(stat -c %Y .git/index); if [ "$BEFORE" -ne "$AFTER" ]; then print "plain git status rewrote the index"; fi
plain git status rewrote the index

$ touch -d "2026-01-01 00:00:00" .git/index; BEFORE=$(stat -c %Y .git/index); GIT_OPTIONAL_LOCKS=0 git status > /dev/null; AFTER=$(stat -c %Y .git/index); if [ "$BEFORE" -eq "$AFTER" ]; then print "with GIT_OPTIONAL_LOCKS=0 the index was left alone"; fi
with GIT_OPTIONAL_LOCKS=0 the index was left alone
```

A detail that only matters once your program is one of several looking at the same repository.

`git status` refreshes the index as a side effect — it re-stats the working tree and writes what it learned back to `.git/index`, so that the next command is faster. That is a write, it takes `.git/index.lock`, and it happens on a command every editor, prompt and status bar runs constantly.

The timestamps are the proof. Pin the index's modification time to the start of the year, run a plain `git status`, and the time has moved. Pin it again, run the same command with `GIT_OPTIONAL_LOCKS=0`, and it has not.

Two things follow. A background process polling `git status` can block a human's commit with lock contention, and that is exactly what the variable exists to prevent. And a read-only tool must not assume it has write access to the repository at all — with the variable set, it does not need it.

## What the manual says

```console runnable
$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^       -C <path>$/,+6p"
       -C <path>
           Run as if git was started in <path> instead of the current working
           directory. When multiple -C options are given, each subsequent
           non-absolute -C <path> is interpreted relative to the preceding -C
           <path>. If <path> is present but empty, e.g.  -C "", then the
           current working directory is left unchanged.


$ MANWIDTH=78 git help git 2>/dev/null | col -bx | sed -n "/^       GIT_OPTIONAL_LOCKS$/,+6p"
       GIT_OPTIONAL_LOCKS
           If this Boolean environment variable is set to false, Git will
           complete any requested operation without performing any optional
           sub-operations that require taking a lock. For example, this will
           prevent git status from refreshing the index as a side effect.
           This is useful for processes running in the background which do
           not want to cause lock contention with other operations on the

$ MANWIDTH=78 git help cat-file 2>/dev/null | col -bx | sed -n "/^       If --batch or --batch-check/,+6p"
       If --batch or --batch-check is given, cat-file will read objects from
       stdin, one per line, and print information about them in the same
       order as they have been read. By default, the whole line is considered
       as an object, as if it were fed to git-rev-parse(1).

       When --batch-command is given, cat-file will read commands from stdin,
       one per line, and print information based on the command given. With

$ MANWIDTH=78 git help status 2>/dev/null | col -bx | sed -n "/^       -z$/,+3p"
       -z
           Terminate entries with NUL, instead of LF. This implies the
           --porcelain=v1 output format if no other format is given.
```

Four passages, one per rule.

`git(1)` on `-C` is more useful than it looks: repeated `-C` options compose, each relative one interpreted against the one before, and an empty one is a no-op. That makes it safe to pass a `-C` unconditionally.

`git(1)` on `GIT_OPTIONAL_LOCKS` names the exact case from the previous section — preventing `git status` from refreshing the index — and the exact reason: background processes that should not contend for locks.

`git-cat-file(1)` on `--batch` confirms the protocol: objects are read from standard input one per line and answered in the order they were read. The ordering guarantee is what makes a pipelined client possible.

And `git-status(1)` on `-z` is three lines with a trap in the last one: `-z` on its own implies the *version 1* porcelain format. If you want version 2, say `--porcelain=v2` as well, which is what the harness does.

The next lesson puts the subprocess down and uses a library instead, against the same repository, so that the differences are differences and not an accident of the fixture.

```task
id: emb-status-records
title: Count what a parser would have to read
goal: |
  `~/lab/embedding-git/records` holds `tools` and `work`, the same two-commit repository.

  In `work`, rename `core.txt` to `renamed.txt` with Git, append a line to `docs/notes.md` and stage it, and create an untracked `scratch.txt`. Then read `git status --porcelain=v2 -z` the way a program would. Write four files in the lab directory, not in the repository:

  - `records.txt`: how many NUL-terminated records the command produces;
  - `rename.txt`: the new path and the old path of the rename, in that order, separated by one space;
  - `code.txt`: the two-character staged-and-unstaged code of the changed file;
  - `untracked.txt`: the path of the untracked file.
hints:
  - 'Turning the NULs into newlines makes the records countable, but remember that the output ends with one.'
  - 'A rename is two records: the entry itself, then the old path on its own.'
  - 'The path of a `1` record is everything after the eighth space.'
  - 'The code is the second field of the record, and the untracked record is `?` and a space before the path.'
checks:
  - name: Four records, not three
    run: "cd /home/learner/lab/embedding-git/records && cat records.txt"
    expect: "4"
  - name: Both halves of the rename
    run: "cd /home/learner/lab/embedding-git/records && cat rename.txt"
    expect: "renamed.txt core.txt"
  - name: Staged, and nothing since
    run: "cd /home/learner/lab/embedding-git/records && cat code.txt"
    expect: "M."
  - name: And the one Git is not tracking
    run: "cd /home/learner/lab/embedding-git/records && cat untracked.txt"
    expect: "scratch.txt"
setup: |
  EMBED_DIR=/home/learner/lab/embedding-git/records
  @include shared/embed-start.sh
solution: |
  D=/home/learner/lab/embedding-git/records
  cd $D/work
  git mv core.txt renamed.txt
  printf 'a second note\n' >> docs/notes.md
  git add docs/notes.md
  printf 'scratch\n' > scratch.txt
  git status --porcelain=v2 -z | tr '\0' '\n' > $D/raw.txt
  wc -l < $D/raw.txt | tr -d ' ' > $D/records.txt
  LINE=$(grep -n '^2 ' $D/raw.txt | cut -d: -f1)
  NEW=$(sed -n "${LINE}p" $D/raw.txt | cut -d' ' -f10)
  OLD=$(sed -n "$((LINE + 1))p" $D/raw.txt)
  printf '%s %s\n' "$NEW" "$OLD" > $D/rename.txt
  grep '^1 ' $D/raw.txt | cut -d' ' -f2 > $D/code.txt
  grep '^? ' $D/raw.txt | cut -d' ' -f2 > $D/untracked.txt
  rm -f $D/raw.txt
```

```task
id: emb-batch-protocol
title: Read the batch protocol by hand
goal: |
  `~/lab/embedding-git/batch` holds the same lab.

  Ask `git cat-file` about three things without starting it three times, and record what its protocol says. Write four files in the lab directory:

  - `size.txt`: the size `--batch-check` reports for `HEAD:docs/notes.md`;
  - `type.txt`: the type it reports for `HEAD:docs`;
  - `missing.txt`: the whole line it prints for a name of `nosuchthing`;
  - `bytes.txt`: how many bytes `git cat-file blob HEAD:docs/notes.md` actually writes.
hints:
  - '`--batch-check` reads its requests from standard input, one per line, so one `printf` can ask for all three.'
  - 'Each answer is `<id> <type> <size>`, in the order the requests arrived.'
  - 'A name Git cannot resolve is answered rather than refused.'
  - '`wc -c` counts bytes, and the body Git writes is the object, with nothing added.'
checks:
  - name: The size in the header
    run: "cd /home/learner/lab/embedding-git/batch && cat size.txt"
    expect: "24"
  - name: A directory is a tree
    run: "cd /home/learner/lab/embedding-git/batch && cat type.txt"
    expect: "tree"
  - name: Answered, not refused
    run: "cd /home/learner/lab/embedding-git/batch && cat missing.txt"
    expect: "nosuchthing missing"
  - name: The body is exactly that many bytes
    run: "cd /home/learner/lab/embedding-git/batch && cat bytes.txt"
    expect: "24"
setup: |
  EMBED_DIR=/home/learner/lab/embedding-git/batch
  @include shared/embed-start.sh
solution: |
  D=/home/learner/lab/embedding-git/batch
  cd $D/work
  printf 'HEAD:docs/notes.md\nHEAD:docs\nnosuchthing\n' | git cat-file --batch-check > $D/answers.txt
  sed -n '1p' $D/answers.txt | cut -d' ' -f3 > $D/size.txt
  sed -n '2p' $D/answers.txt | cut -d' ' -f2 > $D/type.txt
  sed -n '3p' $D/answers.txt > $D/missing.txt
  git cat-file blob HEAD:docs/notes.md | wc -c | tr -d ' ' > $D/bytes.txt
  rm -f $D/answers.txt
```

```task
id: emb-exit-statuses
title: Tell an answer from a failure
goal: |
  `~/lab/embedding-git/statuses` holds the same lab.

  Three Git commands whose exit status is the point, and one that is a real failure. Write four files in the lab directory:

  - `commit.txt`: the status of asking whether `HEAD^{commit}` names an object that exists;
  - `absent.txt`: the status of asking the same about the object id `de` repeated twenty times;
  - `quiet.txt`: how many bytes a quiet verification of the reference `nosuchref` writes, counting both its output streams together;
  - `norepo.txt`: the status of running `git status` against `/nonexistent`.
hints:
  - 'The command that answers only with a status is `git cat-file`, with the option that means "does this exist".'
  - 'Checking the status of a command means capturing it before anything else overwrites it.'
  - '`git rev-parse --verify --quiet` is the quiet verification; redirect both streams into one counter.'
  - '`git -C` takes the repository as an argument, and a path that is not there is a different kind of failure from a reference that is not there.'
checks:
  - name: It exists
    run: "cd /home/learner/lab/embedding-git/statuses && cat commit.txt"
    expect: "0"
  - name: It does not, and that is an answer
    run: "cd /home/learner/lab/embedding-git/statuses && cat absent.txt"
    expect: "1"
  - name: Quiet really is quiet
    run: "cd /home/learner/lab/embedding-git/statuses && cat quiet.txt"
    expect: "0"
  - name: And this one is a failure
    run: "cd /home/learner/lab/embedding-git/statuses && cat norepo.txt"
    expect: "128"
setup: |
  EMBED_DIR=/home/learner/lab/embedding-git/statuses
  @include shared/embed-start.sh
solution: |
  D=/home/learner/lab/embedding-git/statuses
  cd $D/work
  git cat-file -e 'HEAD^{commit}'
  echo $? > $D/commit.txt
  git cat-file -e dededededededededededededededededededede 2>/dev/null
  echo $? > $D/absent.txt
  git rev-parse --verify --quiet nosuchref 2>&1 | wc -c | tr -d ' ' > $D/quiet.txt
  git -C /nonexistent status > /dev/null 2>&1
  echo $? > $D/norepo.txt
```

```task
id: emb-names-and-locks
title: Take the names as bytes, and read without writing
goal: |
  `~/lab/embedding-git/names` holds the same lab, whose four tracked files include one with a space and a dollar sign in its name and one that is not ASCII.

  Write four files in the lab directory:

  - `tracked.txt`: how many files Git is tracking;
  - `quoted.txt`: the line plain `git ls-files` prints for the accented name, exactly as Git prints it;
  - `raw.txt`: the same name as the NUL-terminated form gives it;
  - `locks.txt`: set the modification time of `.git/index` to `2026-01-01 00:00:00` first, so that a plain `git status` would certainly rewrite it; then the word `unchanged` if running `git status` with optional locks turned off leaves that time alone, and `rewritten` if it does not.
hints:
  - 'The accented name sorts second of the four.'
  - 'Git escapes bytes it thinks are unprintable, and the NUL-terminated form escapes nothing.'
  - '`stat -c %Y` prints a modification time as a number, which is easy to compare before and after.'
  - 'The environment variable that stops a read from taking a write lock is named in `git help git`.'
checks:
  - name: Four of them
    run: "cd /home/learner/lab/embedding-git/names && cat tracked.txt"
    expect: "4"
  - name: Quoted, byte by byte
    run: "cd /home/learner/lab/embedding-git/names && cat quoted.txt"
    expect: '"caf\303\251.txt"'
  - name: And the bytes themselves
    run: "cd /home/learner/lab/embedding-git/names && cat raw.txt"
    expect: "café.txt"
  - name: A read that did not write
    run: "cd /home/learner/lab/embedding-git/names && cat locks.txt"
    expect: "unchanged"
setup: |
  EMBED_DIR=/home/learner/lab/embedding-git/names
  @include shared/embed-start.sh
solution: |
  D=/home/learner/lab/embedding-git/names
  cd $D/work
  git ls-files | wc -l | tr -d ' ' > $D/tracked.txt
  git ls-files | sed -n '2p' > $D/quoted.txt
  git ls-files -z | tr '\0' '\n' | sed -n '2p' > $D/raw.txt
  touch -d "2026-01-01 00:00:00" .git/index
  BEFORE=$(stat -c %Y .git/index)
  GIT_OPTIONAL_LOCKS=0 git status > /dev/null
  AFTER=$(stat -c %Y .git/index)
  if [ "$BEFORE" -eq "$AFTER" ]; then
    echo unchanged > $D/locks.txt
  else
    echo rewritten > $D/locks.txt
  fi
```

```quiz
id: emb-why-no-shell
question: "Your code builds the string `git -C /srv/repo log -- \"$path\"` and runs it with a shell, carefully quoting `$path` first. What is still wrong?"
options:
  - id: a
    text: "The shell is a second parser you cannot escape your way out of; passing an argument list removes it, and then no quoting is needed at all"
    correct: true
  - id: b
    text: "Nothing, as long as the quoting handles spaces — those are the only characters a shell treats specially in an argument"
  - id: c
    text: "`-C` does not work when the command goes through a shell, so the repository has to be selected with `cd` instead"
  - id: d
    text: "The shell discards Git's exit status, so the status has to be captured separately"
explanation: |
  Quoting is a patch over the real problem, which is that two parsers are reading your arguments and only one of them is Git's. The shell has opinions about `$`, backticks, `*`, `?`, `;`, `&`, newlines, and whitespace, and the set of characters it cares about is a property of the shell rather than of your data. A file legitimately named with a dollar sign in it — which the fixture has — breaks the careful version in a way the author never tested. Passing a list of arguments to the spawn call, with no shell in between, means every element arrives at Git byte for byte. In Python that is `subprocess` without `shell=True`; everywhere else it is whichever call takes an argument vector.
```

```quiz
id: emb-rename-records
question: "Your parser splits `git status --porcelain=v2 -z` on NUL and treats each piece as one entry. A rename appears, and the file count is one too high. Why?"
options:
  - id: a
    text: "A rename is two records: the entry itself, ending with the new path, and then the old path as a record of its own"
    correct: true
  - id: b
    text: "The rename entry is terminated with two NULs, so the split produces an empty record that must be discarded"
  - id: c
    text: "Version 2 reports a rename as a deletion and an addition, and the parser counted both"
  - id: d
    text: "The old path is appended to the entry after a tab, and splitting on NUL leaves it attached"
explanation: |
  In version 2 a rename or copy entry — the ones beginning with `2` — is followed by a second NUL-terminated record holding the original path. The design is deliberate: both paths can contain any byte except NUL, so neither can be embedded in the other with a separator, and giving the old path its own record is the only unambiguous way. A parser has to recognise `2` and consume the next record itself. The tab-separated form in the question is real, but it belongs to version 1 without `-z`, where the entry reads `R  old -> new` and the arrow is just as unparseable as it looks.
```

```quiz
id: emb-exit-128
question: "Your wrapper logs every non-zero exit from Git as an error. Which call will fill the log with nothing worth reading?"
options:
  - id: a
    text: "`git cat-file -e <id>`, whose exit status is the answer — 1 simply means the object is not there"
    correct: true
  - id: b
    text: "`git -C /missing status`, which exits 128 because the path does not exist"
  - id: c
    text: "`git push`, which exits 1 when the remote rejects a non-fast-forward update"
  - id: d
    text: "`git commit`, which exits 1 when the message is empty"
explanation: |
  Some Git commands answer a yes-or-no question with their exit status and print nothing at all: `cat-file -e`, `merge-base --is-ancestor`, `diff --quiet`, `check-ignore -q`, and `rev-parse --verify --quiet`. For those, 1 is the answer `no`, with no message because there is nothing wrong. 128 is Git's status for refusing — a bad repository, a bad argument, a bad reference — and it almost always comes with a sentence on standard error that is worth logging and often worth showing the user. The habit to build is to decide, per command, what each status means, and the clue is whether the command prints anything when it fails.
```

```quiz
id: emb-optional-locks
question: "A dashboard polls `git status` on a shared checkout every few seconds. Developers start seeing `Unable to create '.git/index.lock': File exists`. What fixes it?"
options:
  - id: a
    text: "Set `GIT_OPTIONAL_LOCKS=0` for the dashboard, so its reads stop refreshing the index and stop taking the lock"
    correct: true
  - id: b
    text: "Give the dashboard a read-only checkout of its own, because `git status` cannot be made not to write"
  - id: c
    text: "Remove `.git/index.lock` from a cron job, since the file is only ever a leftover"
  - id: d
    text: "Run the dashboard's `git status` with `--porcelain`, which is the read-only output mode"
explanation: |
  `git status` refreshes the index as a side effect — it re-stats the working tree and saves what it learned, which makes the next command faster and which is a write that takes `.git/index.lock`. A process doing that every few seconds will sooner or later hold the lock at the moment a human runs `git add`. `GIT_OPTIONAL_LOCKS=0` tells Git to skip any sub-operation that would need a lock, which turns the status into a genuine read, at the cost of the caching it would have done. `--porcelain` changes the output format and nothing else. Deleting a lock file that a live process is holding is how two writers corrupt an index.
```
