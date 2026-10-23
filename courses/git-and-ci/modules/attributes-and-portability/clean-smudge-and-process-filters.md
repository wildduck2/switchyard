---
id: clean-smudge-and-process-filters
title: "Clean, smudge and process filters"
summary: "A filter is a program Git runs over a file's contents on the way into the object database and on the way back out, so that what is stored and what you edit can be two different things. This lesson installs one, proves the conversion round-trips with git hash-object, finds out what happens when a filter fails, and reads a long-running process filter that speaks the protocol Git LFS uses."
minutes: 80
objectives:
  - "Say which direction `clean` and `smudge` run in, and which one must be reversible"
  - "Configure `filter.<name>.clean` and `filter.<name>.smudge`, and point a path at them"
  - "Prove a conversion with `git hash-object --path`, `git rev-parse :<path>` and `--no-filters`"
  - "Apply a new filter to content that is already committed, with `git add --renormalize`"
  - "Predict what Git does when a filter fails, with and without `filter.<name>.required`"
  - "Read a long-running `filter.<name>.process`, and describe the pkt-line conversation"
  - "Say why a filter is a last resort rather than a first one"
sources:
  - title: "gitattributes(5), filter"
    url: https://git-scm.com/docs/gitattributes#_filter
  - title: "gitattributes(5), long-running filter process"
    url: https://git-scm.com/docs/gitattributes#_long_running_filter_process
  - title: "git-hash-object(1)"
    url: https://git-scm.com/docs/git-hash-object
resources:
  - title: "git-config(1), filter.<driver>.required"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-filterltdrivergtrequired
    kind: reference
    note: "One boolean that decides whether a broken filter is an error or a silent change of content."
  - title: "gitprotocol-common(5), pkt-line format"
    url: https://git-scm.com/docs/protocol-common#_pkt_line_format
    kind: reference
    note: "The framing the process filter uses, which is the same one Git uses to talk to a server."
  - title: "Git LFS"
    url: https://git-lfs.com/
    kind: tool
    note: "The best-known process filter: pointers in the repository, the real bytes somewhere else."
---

## Two directions

Everything so far in this module has changed how Git *reads* a file. A filter changes what Git *stores*.

There are two halves, named for the direction they run in.

**clean** runs on the way in, from the working tree to the object database. Whatever it writes is what gets hashed and stored.

**smudge** runs on the way out, from the object database to the working tree. Whatever it writes is the file you edit.

They must agree. If `clean(smudge(stored))` is not exactly `stored`, then every checkout produces a file that Git immediately considers modified, and the repository is permanently dirty. That is the one hard rule, and it is why a filter is harder to get right than it looks.

```console runnable
$ git log --oneline
9ffa80c Start the yard book

$ ls ~/lab/attributes-and-portability/filters/tools
broken.sh
spaces.py
stamp-process.py
stamp.py

$ cat yard.md
# The yard book

Built from: $Yard$

The yard opens at five.
The gate is locked at nine.

$ cat -A rules.txt
^IKeep the gate shut.$
^ISweep the yard on Thursday.$
^IEmpty the bins on Friday.$
```

Four programs in the lab's `tools` folder, and a repository that uses none of them yet. `yard.md` has a keyword in it, and `rules.txt` is indented with tabs.

```console runnable
$ cat ~/lab/attributes-and-portability/filters/tools/stamp.py
#!/usr/bin/env python3
"""Collapse or expand the $Yard$ keyword. Usage: stamp.py clean|smudge

A filter reads the file on standard input and writes it on standard output.
clean runs on the way into the object database and expands nothing: it replaces
whatever is between the dollar signs with nothing at all, so that the stored
file is the same whoever commits it. smudge runs on the way out into the
working tree and fills the keyword in.

The pair has to round-trip: clean(smudge(x)) must equal x for every x the
repository stores, or Git will report the file as modified the moment it is
checked out.
"""
import re
import sys

mode = sys.argv[1]
text = sys.stdin.read()
if mode == "clean":
    sys.stdout.write(re.sub(r"\$Yard:[^$]*\$", "$Yard$", text))
elif mode == "smudge":
    sys.stdout.write(text.replace("$Yard$", "$Yard: the yard book, 2026 edition $"))
else:
    sys.stderr.write("stamp.py: expected clean or smudge, got %s\n" % mode)
    sys.exit(2)
```

This is the whole of the first filter: read standard input, write standard output. `clean` empties the keyword, `smudge` fills it in. Nothing else is involved — no arguments identifying the file, no access to the repository, just bytes in and bytes out.

## Installing it

```console runnable
$ git config set --local filter.stamp.clean "python3 ~/lab/attributes-and-portability/filters/tools/stamp.py clean"

$ git config set --local filter.stamp.smudge "python3 ~/lab/attributes-and-portability/filters/tools/stamp.py smudge"

$ printf "yard.md filter=stamp\n" > .gitattributes

$ git check-attr filter -- yard.md rules.txt
yard.md: filter: stamp
rules.txt: filter: unspecified
```

The same two halves as every other driver in this module: `filter.stamp.clean` and `filter.stamp.smudge` in the config say what the filter is, and `yard.md filter=stamp` in `.gitattributes` says which paths use it. A clone that has the attribute but not the config simply gets no filtering, which is the design — nobody else's commit can make your machine run a program.

```console runnable
$ rm yard.md

$ git checkout -- yard.md

$ cat yard.md
# The yard book

Built from: $Yard: the yard book, 2026 edition $

The yard opens at five.
The gate is locked at nine.

$ git show :yard.md
# The yard book

Built from: $Yard$

The yard opens at five.
The gate is locked at nine.

$ git status --short
?? .gitattributes
```

Delete the file, check it out again, and the working tree has the expanded keyword. `git show :yard.md` reads the index — the stored side — and it has the collapsed one. Two different contents for one path, which is the entire point.

And `git status` says nothing. The file on disk does not match the file in the index byte for byte, but Git never compares them that way: it runs `clean` over the working-tree file first, which collapses the keyword back, and then they match.

```quiz
id: filter-direction
question: "Which half of a filter decides what ends up in a commit?"
options:
  - text: "clean, which runs on the way from the working tree into the object database"
    correct: true
  - "smudge, because it runs last"
  - "Both, in sequence"
  - "Neither; filters only affect what you see"
explain: "smudge only ever affects the working copy. What is committed is whatever clean produced."
```

## Proving the round trip

```console runnable
$ git hash-object --path=yard.md yard.md
d0028b7ae82c07781518aca3a6aebcffa0417213

$ git rev-parse :yard.md
d0028b7ae82c07781518aca3a6aebcffa0417213

$ git hash-object --no-filters yard.md
9237108831bbf77df489b09eb1f06ac064c11772
```

Three ways of asking what the file hashes to, and the answers settle it.

`git hash-object --path=yard.md yard.md` computes the hash a file **would** have if it were added, running the filters that the given path's attributes ask for. `--path` is what tells Git which attributes apply; without it the file is hashed as though it had none.

`git rev-parse :yard.md` prints what is actually in the index.

Those two are equal, which means the conversion round-trips: the smudged file on disk cleans back to exactly the stored content.

`git hash-object --no-filters yard.md` is the third, and it is different — that is the hash the file on disk would have if nobody converted anything. A filter pair that is wrong shows up here as the first two disagreeing, and that single comparison is the test to run before trusting a filter with a repository.

```console runnable
$ sed -i "s/opens at five/opens at half past four/" yard.md

$ git diff
diff --git a/yard.md b/yard.md
index d0028b7..3c98bd2 100644
--- a/yard.md
+++ b/yard.md
@@ -2,5 +2,5 @@
 
 Built from: $Yard$
 
-The yard opens at five.
+The yard opens at half past four.
 The gate is locked at nine.

$ git add yard.md

$ git show :yard.md
# The yard book

Built from: $Yard$

The yard opens at half past four.
The gate is locked at nine.

$ git restore --staged yard.md

$ git checkout -- yard.md
```

An ordinary edit behaves ordinarily. The diff is in terms of the stored content — note that the keyword line shows collapsed, because the diff compares cleaned content — and the commit records what `clean` produced.

## A filter that only goes one way

```console runnable
$ git config set --local filter.spaces.clean "python3 ~/lab/attributes-and-portability/filters/tools/spaces.py"

$ printf "yard.md filter=stamp\nrules.txt filter=spaces\n" > .gitattributes

$ git add --renormalize rules.txt

$ git show :rules.txt | cat -A
    Keep the gate shut.$
    Sweep the yard on Thursday.$
    Empty the bins on Friday.$

$ cat -A rules.txt
^IKeep the gate shut.$
^ISweep the yard on Thursday.$
^IEmpty the bins on Friday.$

$ git status --short
M  rules.txt
?? .gitattributes

$ git restore --staged rules.txt
```

`filter.spaces.clean` with no smudge half. Git runs what is configured and skips what is not, so this is a conversion that happens on the way in and never comes back.

The stored file has spaces, the working tree still has tabs, and `git status` reports `rules.txt` as staged — because for a one-way filter, cleaning the working-tree file genuinely does produce something different from the committed version, and that difference is real.

`git add --renormalize` is the same command as in the line-endings lesson, and for the same reason: the rules changed, and the content already in the index has to be put through the new conversion.

A one-way filter is a reasonable thing to want — enforce a formatting rule, strip trailing whitespace, sort a list — but be clear about the consequence. Everyone's working tree now differs from the repository in a way Git will never show them. A pre-commit hook that rejects unformatted content is usually the kinder design.

## When a filter is not there

```console runnable
$ git config set --local filter.fragile.clean "~/lab/attributes-and-portability/filters/tools/broken.sh"

$ printf "yard.md filter=stamp\nnotes.txt filter=fragile\n" > .gitattributes

$ printf "a note\n" > notes.txt

$ git add notes.txt
broken.sh: this filter is not available on this machine
error: external filter '~/lab/attributes-and-portability/filters/tools/broken.sh' failed 1
error: external filter '~/lab/attributes-and-portability/filters/tools/broken.sh' failed

$ git show :notes.txt
a note
```

The filter failed, Git printed its complaint, and then **stored the file unfiltered**. The exit status of `git add` was zero.

That is the default, and it is deliberate: a filter is often a convenience, and somebody who has not installed it should still be able to clone, build and commit. It is also a trap, because a filter that is meant to protect something is not protecting anything on a machine where it is missing.

```console runnable
$ git config set --local filter.fragile.required true

$ printf "a second note\n" >> notes.txt

$ git add notes.txt
broken.sh: this filter is not available on this machine
error: external filter '~/lab/attributes-and-portability/filters/tools/broken.sh' failed 1
error: external filter '~/lab/attributes-and-portability/filters/tools/broken.sh' failed
fatal: notes.txt: clean filter 'fragile' failed

$ git config unset --local filter.fragile.required

$ git rm --cached -q -f notes.txt

$ rm notes.txt

$ printf "yard.md filter=stamp\n" > .gitattributes

$ git status --short
?? .gitattributes
```

`filter.<name>.required = true` reverses that. A failure is now fatal: the file is not staged, the command exits non-zero, and the message names the filter. Every filter whose conversion matters — anything where the unfiltered content would be wrong rather than merely unconverted — should set it.

Note how it has to be cleaned up. While `required` is set and the filter is broken, ordinary commands that need to clean that path fail too, which is correct and extremely inconvenient. Unset the config, then remove the path.

```quiz
id: filter-required
question: "A repository uses a clean filter, and a new contributor has not installed the program it runs. What happens when they commit, by default?"
options:
  - text: "Git prints an error and commits the unfiltered content"
    correct: true
  - "The commit is rejected"
  - "The file is skipped and the commit succeeds without it"
  - "Git downloads the filter"
explain: "Set `filter.<name>.required = true` if the unfiltered content would be wrong rather than merely unconverted."
```

## One process instead of one per file

Starting a program per file is fine for a repository with ten filtered files and ruinous for one with ten thousand. A **process filter** is started once and stays running, and Git talks to it over a pipe.

```console runnable
$ head -19 ~/lab/attributes-and-portability/filters/tools/stamp-process.py
#!/usr/bin/env python3
"""The stamp filter again, as a long-running process filter.

Git starts one of these per repository and talks to it over its standard input
and output for the life of the command, instead of starting a new program for
every file. The wire format is the pkt-line: four hexadecimal digits giving the
length of the packet including those four digits, then the payload. The length
0000 is a flush, which ends a list.

The conversation is a handshake, then a capability exchange, then one exchange
per file: a few key=value lines, a flush, the content in packets, a flush; and
back, a status line, a flush, the converted content, a flush, and one more
flush for the final status.
"""
import re
import sys

stdin = sys.stdin.buffer
stdout = sys.stdout.buffer
```

```console runnable
$ sed -n 20,49p ~/lab/attributes-and-portability/filters/tools/stamp-process.py


def read_packet():
    """One packet: None for a flush, otherwise its payload as bytes."""
    header = stdin.read(4)
    if len(header) < 4:
        sys.exit(0)
    length = int(header, 16)
    if length == 0:
        return None
    return stdin.read(length - 4)


def read_list():
    """Every packet up to the next flush."""
    items = []
    while True:
        packet = read_packet()
        if packet is None:
            return items
        items.append(packet)


def write_packet(payload):
    stdout.write(b"%04x" % (len(payload) + 4) + payload)


def flush():
    stdout.write(b"0000")
    stdout.flush()
```

The framing is the pkt-line: four hexadecimal digits giving the length of the packet including those four digits, then that many bytes less four. `0000` is a flush, which means *end of list*. The same framing carries everything Git says to a server over the wire, so this is a format worth recognising.

```console runnable
$ tail -n +50 ~/lab/attributes-and-portability/filters/tools/stamp-process.py


# the handshake: Git says who it is and which version it speaks, and so do we
welcome = read_list()
if b"git-filter-client\n" not in welcome:
    sys.exit("stamp-process.py: not a filter handshake")
write_packet(b"git-filter-server\n")
write_packet(b"version=2\n")
flush()

# the capabilities Git offers, and the two we answer to
read_list()
write_packet(b"capability=clean\n")
write_packet(b"capability=smudge\n")
flush()

while True:
    headers = {}
    for item in read_list():
        key, _, value = item.decode().rstrip("\n").partition("=")
        headers[key] = value
    if not headers:
        break
    content = b"".join(read_list())

    if headers.get("command") == "clean":
        result = re.sub(rb"\$Yard:[^$]*\$", b"$Yard$", content)
    else:
        result = content.replace(b"$Yard$", b"$Yard: the yard book, 2026 edition $")

    write_packet(b"status=success\n")
    flush()
    if result:
        write_packet(result)
    flush()
    flush()
```

The conversation has three parts. A handshake, where both sides name themselves and agree a version. A capability exchange, where Git offers what it might ask for and the filter answers with what it can do. And then one exchange per file, for as long as the command lasts: a few `key=value` lines and a flush, the content and a flush; then back, a status and a flush, the converted content and a flush, and one more flush to confirm the status.

```console runnable
$ git config unset --local filter.stamp.clean

$ git config unset --local filter.stamp.smudge

$ git config set --local filter.stamp.process "python3 ~/lab/attributes-and-portability/filters/tools/stamp-process.py"

$ rm yard.md && git checkout -- yard.md

$ cat yard.md
# The yard book

Built from: $Yard: the yard book, 2026 edition $

The yard opens at five.
The gate is locked at nine.

$ git show :yard.md
# The yard book

Built from: $Yard$

The yard opens at five.
The gate is locked at nine.

$ git status --short
?? .gitattributes

$ GIT_TRACE=1 git checkout -- yard.md 2>&1 | grep run_command
10:50:23.035264 run-command.c:673       trace: run_command: 'python3 ~/lab/attributes-and-portability/filters/tools/stamp-process.py'
10:50:23.041727 run-command.c:53        trace: run_command: running exit handler for pid 1746434
```

`filter.stamp.process` replaces both `clean` and `smudge` — the `command=` line in each request says which one is wanted — and the behaviour is identical from the outside. The trace shows the program being started once; a `clean` and a `smudge` filter would have been started once each, per file.

The timestamp and the process number in that trace are from this run and will be different on yours.

This is how Git LFS works. Its process filter replaces a large file's content with a small pointer on the way in, and fetches the real bytes from a server on the way out, for as many files as a command touches, over one connection.

## Where that leaves the lab

```console runnable
$ rm -f .gitattributes

$ git checkout -- .

$ git status --short

$ git config list --local --name-only | grep filter
filter.spaces.clean
filter.fragile.clean
filter.stamp.process
```

The attributes file is gone and the working tree is back to the committed content. The three filter configurations are still there and do nothing, because no path asks for them.

What to take away. `clean` runs on the way in and decides what is stored; `smudge` runs on the way out and decides what you edit; `clean(smudge(x))` must equal `x`. `git hash-object --path` against `git rev-parse :<path>` is the test that it does. A failing filter is ignored unless `filter.<name>.required` is set. And `filter.<name>.process` is the same job over one long-lived pipe, which is what makes Git LFS practical.

A filter is powerful and expensive, and it hides the difference between what you see and what you ship. Reach for an attribute, a hook or a build step first; reach for a filter when the content genuinely has to be two different things.

What a blob actually is, and why changing it changes its name, is [[git-internals]]; the filter that keeps large files out of the repository altogether is [[monorepo-operations]].

## Practice

```task
id: filter-install-and-prove
title: Install a filter and prove it round-trips
goal: |
  In the lab's `book`, set up the stamp filter from `tools/stamp.py` for `yard.md`: a clean half, a smudge half, and the attribute that points the path at them. Do not commit anything.

  Check the file out again so the smudge half runs, then write `../worktree.txt` with the file as it is on disk and `../stored.txt` with the file as the index holds it.

  Finally write `../hashes.txt` with three lines: the hash `yard.md` would be stored under with its filters applied, the hash the index actually holds, and the hash the file on disk would have with no filters at all.
hints:
  - 'The two config keys are `filter.<name>.clean` and `filter.<name>.smudge`, and `stamp.py` takes `clean` or `smudge` as its argument.'
  - '`git show :yard.md` reads the index; `git checkout -- yard.md` after deleting the file runs the smudge half.'
  - 'The three commands are `git hash-object --path=`, `git rev-parse :`, and `git hash-object --no-filters`.'
setup: |
  FILTER_DIR=/home/learner/lab/attributes-and-portability/stamping
  @include shared/filter-start.sh
checks:
  - name: The working tree has the keyword filled in
    run: "cat /home/learner/lab/attributes-and-portability/stamping/worktree.txt"
    expect: |
      # The yard book

      Built from: $Yard: the yard book, 2026 edition $

      The yard opens at five.
      The gate is locked at nine.
  - name: And the index has it collapsed
    run: "cat /home/learner/lab/attributes-and-portability/stamping/stored.txt"
    expect: |
      # The yard book

      Built from: $Yard$

      The yard opens at five.
      The gate is locked at nine.
  - name: The first two hashes agree, so the conversion round-trips
    run: "cat /home/learner/lab/attributes-and-portability/stamping/hashes.txt"
    expect: |
      d0028b7ae82c07781518aca3a6aebcffa0417213
      d0028b7ae82c07781518aca3a6aebcffa0417213
      9237108831bbf77df489b09eb1f06ac064c11772
solution: |
  cd ~/lab/attributes-and-portability/stamping/book
  git config set --local filter.stamp.clean 'python3 ~/lab/attributes-and-portability/stamping/tools/stamp.py clean'
  git config set --local filter.stamp.smudge 'python3 ~/lab/attributes-and-portability/stamping/tools/stamp.py smudge'
  printf 'yard.md filter=stamp\n' > .gitattributes
  rm yard.md
  git checkout -- yard.md
  cat yard.md > ../worktree.txt
  git show :yard.md > ../stored.txt
  git hash-object --path=yard.md yard.md > ../hashes.txt
  git rev-parse :yard.md >> ../hashes.txt
  git hash-object --no-filters yard.md >> ../hashes.txt
  cat ../hashes.txt
```

```task
id: filter-one-way-only
title: Convert on the way in only
goal: |
  In the lab's `book`, set up `tools/spaces.py` as a clean filter with no smudge half, point `rules.txt` at it, and apply it to the content that is already committed without editing the file.

  Write `../stored.txt` with the stored version of `rules.txt` shown so that tabs are visible, and `../worktree.txt` with the version on disk shown the same way. Then write `../state.txt` with what `git status --short` says about `rules.txt` alone.
hints:
  - 'There is only one config key to set here; a filter with no smudge half is a filter Git runs in one direction.'
  - 'The `git add` option that converts what is already in the index is `--renormalize`.'
  - '`cat -A` prints a tab as `^I`, and `git show :rules.txt` can be piped into it.'
setup: |
  FILTER_DIR=/home/learner/lab/attributes-and-portability/oneway
  @include shared/filter-start.sh
checks:
  - name: What is stored has spaces
    run: "sed 's/^/> /' /home/learner/lab/attributes-and-portability/oneway/stored.txt"
    expect: |
      >     Keep the gate shut.$
      >     Sweep the yard on Thursday.$
      >     Empty the bins on Friday.$
  - name: What is on disk still has tabs
    run: "cat /home/learner/lab/attributes-and-portability/oneway/worktree.txt"
    expect: |
      ^IKeep the gate shut.$
      ^ISweep the yard on Thursday.$
      ^IEmpty the bins on Friday.$
  - name: And Git sees a staged change, because the conversion is one way
    run: "cat /home/learner/lab/attributes-and-portability/oneway/state.txt"
    expect: |
      M  rules.txt
solution: |
  cd ~/lab/attributes-and-portability/oneway/book
  git config set --local filter.spaces.clean 'python3 ~/lab/attributes-and-portability/oneway/tools/spaces.py'
  printf 'rules.txt filter=spaces\n' > .gitattributes
  git add --renormalize rules.txt
  git show :rules.txt | cat -A > ../stored.txt
  cat -A rules.txt > ../worktree.txt
  git status --short -- rules.txt > ../state.txt
  cat ../stored.txt ../worktree.txt ../state.txt
```

```task
id: filter-insist-on-it
title: Insist that the filter is there
goal: |
  In the lab's `book`, point `notes.txt` at a filter whose clean half is `tools/broken.sh`, which fails on purpose. Create `notes.txt` holding the single line `a note`, and stage it.

  Write `../ignored.txt` with the stored content of `notes.txt`, which should be the line you wrote, unfiltered.

  Then make the filter required, append a second line `a second note` to the file, and stage it again. Write `../refused.txt` with the last line of what that attempt printed, standard error included, followed by its exit status in the form `exit 128`.
hints:
  - 'The key that turns a failing filter from a warning into an error is `filter.<name>.required`.'
  - 'A file that has not changed is not re-staged, so the second line is what makes Git run the filter again.'
  - '`tail -1` keeps the last line, and `$?` holds the exit status of the command that just finished.'
setup: |
  FILTER_DIR=/home/learner/lab/attributes-and-portability/insist
  @include shared/filter-start.sh
checks:
  - name: By default the unfiltered content is stored
    run: "cat /home/learner/lab/attributes-and-portability/insist/ignored.txt"
    expect: |
      a note
  - name: Once required, the same failure is fatal
    run: "cat /home/learner/lab/attributes-and-portability/insist/refused.txt"
    expect: |
      fatal: notes.txt: clean filter 'fragile' failed
      exit 128
  - name: And the second line never reached the index
    run: "cat /home/learner/lab/attributes-and-portability/insist/refused.txt > /dev/null; git -C /home/learner/lab/attributes-and-portability/insist/book show :notes.txt"
    expect: |
      a note
solution: |
  cd ~/lab/attributes-and-portability/insist/book
  git config set --local filter.fragile.clean '~/lab/attributes-and-portability/insist/tools/broken.sh'
  printf 'notes.txt filter=fragile\n' > .gitattributes
  printf 'a note\n' > notes.txt
  git add notes.txt
  git show :notes.txt > ../ignored.txt
  git config set --local filter.fragile.required true
  printf 'a second note\n' >> notes.txt
  git add notes.txt > ../attempt.txt 2>&1
  printf 'exit %s\n' $? > ../code.txt
  tail -1 ../attempt.txt > ../refused.txt
  cat ../code.txt >> ../refused.txt
  cat ../refused.txt
```

```task
id: filter-one-long-running-process
title: Swap in the long-running filter
goal: |
  In the lab's `book`, set up the process filter in `tools/stamp-process.py` for `yard.md` — one config key, not two — and check the file out again.

  Write `../worktree.txt` with the file on disk and `../stored.txt` with the file as the index holds it, and confirm the two halves still agree by writing `../clean.txt` with what `git status --short` reports for `yard.md` alone, which should be nothing at all.
hints:
  - 'The key is `filter.<name>.process`, and it replaces both halves at once.'
  - 'Deleting the file and checking it out again is what makes the smudge direction run.'
  - 'An empty file is the right answer for the third one; a redirect of a command that prints nothing makes it.'
setup: |
  FILTER_DIR=/home/learner/lab/attributes-and-portability/longrunning
  @include shared/filter-start.sh
checks:
  - name: The process filter expanded the keyword on checkout
    run: "cat /home/learner/lab/attributes-and-portability/longrunning/worktree.txt"
    expect: |
      # The yard book

      Built from: $Yard: the yard book, 2026 edition $

      The yard opens at five.
      The gate is locked at nine.
  - name: And the index is unchanged
    run: "cat /home/learner/lab/attributes-and-portability/longrunning/stored.txt"
    expect: |
      # The yard book

      Built from: $Yard$

      The yard opens at five.
      The gate is locked at nine.
  - name: Git sees no modification, so the two directions agree
    run: "cat /home/learner/lab/attributes-and-portability/longrunning/worktree.txt > /dev/null; wc -l < /home/learner/lab/attributes-and-portability/longrunning/clean.txt"
    expect: |
      0
solution: |
  cd ~/lab/attributes-and-portability/longrunning/book
  git config set --local filter.stamp.process 'python3 ~/lab/attributes-and-portability/longrunning/tools/stamp-process.py'
  printf 'yard.md filter=stamp\n' > .gitattributes
  rm yard.md
  git checkout -- yard.md
  cat yard.md > ../worktree.txt
  git show :yard.md > ../stored.txt
  git status --short -- yard.md > ../clean.txt
  cat ../worktree.txt ../stored.txt ../clean.txt
```
