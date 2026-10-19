---
id: mailmap-and-contributors
title: Canonical contributor identities
summary: "Three people can appear as seven contributors: a shell with the wrong name, a laptop with a local address, a web editor with a no-reply address. A .mailmap maps every identity onto its real one for every command that reports a name, without rewriting a single commit. Learn its four forms, check them with git check-mailmap, know which spellings always honour it, and count authors, committers and co-authors separately."
minutes: 40
objectives:
  - Read a contributor count with git shortlog -sne and explain why the same person appears more than once
  - "Write all four .mailmap forms, and say which one each kind of duplicate needs"
  - "Resolve an identity without touching history using git check-mailmap and --stdin"
  - "Distinguish %an from %aN, and know that --use-mailmap, --no-use-mailmap and log.mailmap reach only the default format"
  - "Count with --group=author, --group=committer and --group=trailer:Co-authored-by, and add two groups together"
  - "Point Git at a mailmap under another name with mailmap.file, or at a blob with mailmap.blob"
  - Commit the mailmap so everyone gets the same answer, including a bare repository with no working tree
sources:
  - title: "gitmailmap"
    url: https://git-scm.com/docs/gitmailmap
  - title: "git-shortlog"
    url: https://git-scm.com/docs/git-shortlog
  - title: "git-check-mailmap"
    url: https://git-scm.com/docs/git-check-mailmap
  - title: "git-config"
    url: https://git-scm.com/docs/git-config
resources:
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
    kind: reference
    note: "The placeholder table, where every lower-case name has an upper-case twin that honours the mailmap."
  - title: "Pro Git, 5.3 Maintaining a Project"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Maintaining-a-Project
    kind: book
    note: "Where git shortlog fits in a release: the contributor list that goes into the announcement."
---

## Three people, seven identities

Nobody sets out to have four identities. It happens anyway: a shell where `user.name` was never set properly, a laptop whose email address is local, a commit made through a web editor that substitutes a no-reply address, a patch applied by somebody else.

Build a history with exactly those accidents in it. Three people wrote these nine commits.

```console runnable
$ mkdir -p ~/lab/inspecting-history/contributors

$ cd ~/lab/inspecting-history/contributors

$ git init -b main -q

$ printf 'sourdough 12\nrye 8\n' > orders.txt

$ git add orders.txt

$ GIT_AUTHOR_DATE='2026-09-10T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-10T09:00:00+00:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Record the order sheet'

$ printf 'olive 3\n' >> orders.txt

$ GIT_AUTHOR_DATE='2026-09-11T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-11T09:00:00+00:00' git -c user.name=hillside -c user.email=bakery@localhost commit -q -a -m 'Add the olive loaf'

$ printf 'sourdough,3.20\n' > prices.csv

$ git add prices.csv

$ GIT_AUTHOR_DATE='2026-09-12T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-12T09:00:00+00:00' git -c user.name='Day Baker' -c user.email=day@example.com commit -q -a -m 'Price the morning bakes'

$ printf 'rye,2.80\n' >> prices.csv

$ GIT_AUTHOR_DATE='2026-09-13T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-13T09:00:00+00:00' git -c user.name=Day -c user.email=day@example.com commit -q -a -m 'Fix the rye price'

$ printf 'spelt,3.90\n' >> prices.csv

$ GIT_AUTHOR_DATE='2026-09-14T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-14T09:00:00+00:00' git -c user.name=day.baker -c user.email=day@users.noreply.example.com commit -q -a -m 'Add the spelt row'

$ printf 'Deliveries start at six\n' > notes.md

$ git add notes.md

$ GIT_AUTHOR_DATE='2026-09-15T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-15T09:00:00+00:00' git -c user.name='Night Baker' -c user.email=night@example.com commit -q -a -m 'Note the evening deliveries'

$ printf 'The late run leaves at eight\n' >> notes.md

$ GIT_AUTHOR_DATE='2026-09-16T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-16T09:00:00+00:00' git -c user.name='N. Baker' -c user.email=night@example.com commit -q -a -m 'Correct the delivery time'

$ printf 'focaccia 4\n' >> orders.txt

$ GIT_AUTHOR_DATE='2026-09-17T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-17T09:00:00+00:00' GIT_AUTHOR_NAME='Day Baker' GIT_AUTHOR_EMAIL=day@example.com git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -a -m 'Apply the patch from the day shift'

$ printf 'Returns are counted on arrival\n' >> notes.md

$ GIT_AUTHOR_DATE='2026-09-18T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-18T09:00:00+00:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -a -m 'Rewrite the notes together' -m 'Co-authored-by: Night Baker <night@example.com>'

$ git log --format='%h %an <%ae>' HEAD
cb81fc6 Hillside Bakery <bakery@example.com>
20cedb6 Day Baker <day@example.com>
18798a8 N. Baker <night@example.com>
f9a40a5 Night Baker <night@example.com>
5407f37 day.baker <day@users.noreply.example.com>
9e2dd93 Day <day@example.com>
00fa319 Day Baker <day@example.com>
17aa2a0 hillside <bakery@localhost>
2fded1c Hillside Bakery <bakery@example.com>
```

Read the author column: `Hillside Bakery` and `hillside`, `Day Baker` and `Day` and `day.baker`, `Night Baker` and `N. Baker`. Seven identities for three people, and one commit — *Apply the patch from the day shift* — whose author and committer are different people.

## What the count says before anything is fixed

```console runnable
$ git shortlog -sne HEAD
     2	Day Baker <day@example.com>
     2	Hillside Bakery <bakery@example.com>
     1	Day <day@example.com>
     1	N. Baker <night@example.com>
     1	Night Baker <night@example.com>
     1	day.baker <day@users.noreply.example.com>
     1	hillside <bakery@localhost>

$ git shortlog -sn HEAD
     2	Day Baker
     2	Hillside Bakery
     1	Day
     1	N. Baker
     1	Night Baker
     1	day.baker
     1	hillside

$ git shortlog -sne HEAD | wc -l
7

$ git shortlog -ne HEAD
Day Baker <day@example.com> (2):
      Price the morning bakes
      Apply the patch from the day shift

Hillside Bakery <bakery@example.com> (2):
      Record the order sheet
      Rewrite the notes together

Day <day@example.com> (1):
      Fix the rye price

N. Baker <night@example.com> (1):
      Correct the delivery time

Night Baker <night@example.com> (1):
      Note the evening deliveries

day.baker <day@users.noreply.example.com> (1):
      Add the spelt row

hillside <bakery@localhost> (1):
      Add the olive loaf
```

`git shortlog` is `git log` arranged by person: it groups commits by author and prints the subject of each one, which is exactly what a release announcement needs. The three options that turn it into a count are `-s` for summary (counts only, no subjects), `-n` to sort by that count instead of alphabetically, and `-e` to show the email address alongside the name.

Seven rows for three people. Worse, the rows are wrong in two different ways: `Day` and `Day Baker` share an email address and differ in name, while `hillside` and `Hillside Bakery` differ in both. Each kind needs a different line in the mailmap.

One warning about `git shortlog` before going on: with no revision argument it reads **standard input**, expecting the output of `git log`. In a terminal that looks like a hang, and in a script it silently reports nothing. Always pass a revision — `HEAD` here — or pipe `git log` into it on purpose.

## The first form: a name for an address

A mailmap is a plain text file called `.mailmap` in the root of the repository. Its simplest line is a name followed by an email address in angle brackets, and it means *every commit with this address was written by this person*.

```console runnable
$ printf '# Three people, seven identities.\nDay Baker <day@example.com>\nNight Baker <night@example.com>\n' > .mailmap

$ cat .mailmap
# Three people, seven identities.
Day Baker <day@example.com>
Night Baker <night@example.com>

$ git check-mailmap 'Day <day@example.com>'
Day Baker <day@example.com>

$ git check-mailmap 'N. Baker <night@example.com>'
Night Baker <night@example.com>

$ git check-mailmap 'Day Baker <day@users.noreply.example.com>'
Day Baker <day@users.noreply.example.com>

$ git shortlog -sne HEAD
     3	Day Baker <day@example.com>
     2	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>
     1	day.baker <day@users.noreply.example.com>
     1	hillside <bakery@localhost>
```

Two lines, two duplicates gone: `Day` became `Day Baker`, so that row counts three; `N. Baker` became `Night Baker`, so that row counts two. `#` starts a comment, which is worth using — a mailmap is read by people more often than it is edited.

`git check-mailmap` answers the question one identity at a time, which is how you test a line without re-reading a whole count. The third run is the control: `day.baker <day@users.noreply.example.com>` comes back unchanged, because nothing in the file mentions that address yet. An identity with no rule is echoed back exactly as given, never dropped.

## Mapping one address to another

The remaining two duplicates use a different email address, so a name-only line cannot reach them.

```console runnable
$ printf '# Three people, seven identities.\nDay Baker <day@example.com>\nNight Baker <night@example.com>\n<bakery@example.com> <bakery@localhost>\n' > .mailmap

$ git shortlog -sne HEAD
     3	Day Baker <day@example.com>
     2	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>
     1	day.baker <day@users.noreply.example.com>
     1	hillside <bakery@example.com>

$ git check-mailmap 'hillside <bakery@localhost>'
hillside <bakery@example.com>

$ printf '# Three people, seven identities.\nDay Baker <day@example.com>\nNight Baker <night@example.com>\nHillside Bakery <bakery@example.com> <bakery@localhost>\n' > .mailmap

$ git shortlog -sne HEAD
     3	Day Baker <day@example.com>
     3	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>
     1	day.baker <day@users.noreply.example.com>

$ git check-mailmap 'hillside <bakery@localhost>'
Hillside Bakery <bakery@example.com>

$ printf '# Three people, seven identities.\nDay Baker <day@example.com>\nNight Baker <night@example.com>\nHillside Bakery <bakery@example.com> <bakery@localhost>\nDay Baker <day@example.com> <day@users.noreply.example.com>\n' > .mailmap

$ git shortlog -sne HEAD
     4	Day Baker <day@example.com>
     3	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>

$ cat .mailmap
# Three people, seven identities.
Day Baker <day@example.com>
Night Baker <night@example.com>
Hillside Bakery <bakery@example.com> <bakery@localhost>
Day Baker <day@example.com> <day@users.noreply.example.com>
```

Three versions of the same file, and the middle one is the trap worth meeting once.

- `<bakery@example.com> <bakery@localhost>` is the **second form**: an email address for an email address. It rewrites the address and **keeps the name the commit recorded**, so the row becomes `hillside <bakery@example.com>` and still counts separately. `git check-mailmap` says the same thing more plainly.
- `Hillside Bakery <bakery@example.com> <bakery@localhost>` is the **third form**: a name and an address for an address. It rewrites both, the rows merge, and the count is three.
- One more line in the same form folds in the no-reply address, and the whole history resolves to three people: 4, 3 and 2.

There is a **fourth form**, `Proper Name <proper@email> Commit Name <commit@email>`, which matches on the recorded name *and* the recorded address. It exists for the case the third form cannot express: one address used by more than one person, such as a shared build account or a pair-programming machine, where the name is the only thing that tells them apart.

Matching ignores case on both parts, and the file is read top to bottom with the first matching rule winning.

## Asking the mailmap directly

```console runnable
$ printf 'hillside <bakery@localhost>\nDay <day@example.com>\nday.baker <day@users.noreply.example.com>\nN. Baker <night@example.com>\nnobody <nobody@example.com>\n' | git check-mailmap --stdin
Hillside Bakery <bakery@example.com>
Day Baker <day@example.com>
Day Baker <day@example.com>
Night Baker <night@example.com>
nobody <nobody@example.com>

$ git check-mailmap 'HILLSIDE <BAKERY@LOCALHOST>'
Hillside Bakery <bakery@example.com>

$ git check-mailmap bakery@localhost
Hillside Bakery <bakery@example.com>
```

`--stdin` reads one identity per line and writes the canonical form of each, in order, which makes `git check-mailmap` usable as a filter in a script: hand it a list of identities from anywhere — a sign-off list, a CODEOWNERS file, a spreadsheet — and compare the output against the names you expect. The run above ends with `nobody <nobody@example.com>`, unchanged, because an identity with no rule is passed through.

The last two runs show two conveniences. Matching is case-insensitive, so an address shouted in capitals still resolves. And an argument with no angle brackets at all is treated as an email address, which saves quoting when you only have the address.

Nothing here changes a commit. A mailmap is a display rule, read at the moment a command prints a name, and the bytes in the commit object stay exactly as they were.

## Which commands use it, and which spellings always do

```console runnable
$ git log --format='%an <%ae>' HEAD | sort -u
Day <day@example.com>
Day Baker <day@example.com>
Hillside Bakery <bakery@example.com>
N. Baker <night@example.com>
Night Baker <night@example.com>
day.baker <day@users.noreply.example.com>
hillside <bakery@localhost>

$ git log --format='%aN <%aE>' HEAD | sort -u
Day Baker <day@example.com>
Hillside Bakery <bakery@example.com>
Night Baker <night@example.com>

$ git log --no-use-mailmap --format='%aN <%aE>' HEAD | sort -u
Day Baker <day@example.com>
Hillside Bakery <bakery@example.com>
Night Baker <night@example.com>

$ git log --format='%cN <%cE>' HEAD | sort -u
Day Baker <day@example.com>
Hillside Bakery <bakery@example.com>
Night Baker <night@example.com>

$ git log -1 ':/Add the olive'
commit 17aa2a003caec4fff54aba88d9f2ca5fc3aa9073
Author: Hillside Bakery <bakery@example.com>
Date:   Fri Sep 11 09:00:00 2026 +0000

    Add the olive loaf

$ git log -1 --no-use-mailmap ':/Add the olive'
commit 17aa2a003caec4fff54aba88d9f2ca5fc3aa9073
Author: hillside <bakery@localhost>
Date:   Fri Sep 11 09:00:00 2026 +0000

    Add the olive loaf

$ git config set log.mailmap false

$ git log -1 ':/Add the olive'
commit 17aa2a003caec4fff54aba88d9f2ca5fc3aa9073
Author: hillside <bakery@localhost>
Date:   Fri Sep 11 09:00:00 2026 +0000

    Add the olive loaf

$ git log -1 --use-mailmap ':/Add the olive'
commit 17aa2a003caec4fff54aba88d9f2ca5fc3aa9073
Author: Hillside Bakery <bakery@example.com>
Date:   Fri Sep 11 09:00:00 2026 +0000

    Add the olive loaf

$ git log -1 --use-mailmap --format='%an <%ae>' ':/Add the olive'
hillside <bakery@localhost>

$ git config unset log.mailmap
```

The `--format` placeholders come in pairs, and the difference is precisely the mailmap: `%an` and `%ae` are the author name and address **as recorded**, `%aN` and `%aE` are the same fields **after the mailmap**. Seven against three. `%cN` and `%cE` do it for the committer.

The default `git log` output honours the mailmap too, because `log.mailmap` defaults to true — the olive loaf commit is shown as `Hillside Bakery <bakery@example.com>` although it was recorded as `hillside <bakery@localhost>`. `--no-use-mailmap` on the command line, or `log.mailmap=false` in the configuration, turns that off and shows what is really in the commit, and `--use-mailmap` turns it back on for one command when the configuration has it off.

Those two options reach exactly one thing: the author line of the format Git chooses for you. They do not reach the placeholders. `%aN` keeps mapping under `--no-use-mailmap`, and the last command above is the other half of the proof — `--use-mailmap` on the command line, and `%an` still prints `hillside <bakery@localhost>`. The upper-case spelling means *canonical* by definition and the lower-case one means *recorded*, and no option or configuration key changes either.

That makes `%aN` and `%aE` the right spelling for a script. A report written with them cannot be changed by somebody's configuration; the same report written with `%an` has no mailmap at all, and the default `git log` format has whatever the local setting says.

## Counting by committer, and by trailer

```console runnable
$ git shortlog -sn --group=author HEAD
     4	Day Baker
     3	Hillside Bakery
     2	Night Baker

$ git shortlog -sn --group=committer HEAD
     4	Hillside Bakery
     3	Day Baker
     2	Night Baker

$ git shortlog -sn --group=trailer:Co-authored-by HEAD
     1	Night Baker

$ git shortlog -sn --group=author --group=trailer:Co-authored-by HEAD
     4	Day Baker
     3	Hillside Bakery
     3	Night Baker
```

`--group` says what to count. `author` is the default and gives the four, three, two from before. `committer` answers a different question and gives a different answer: *Apply the patch from the day shift* was written by the day shift and committed by the bakery, so it moves one from one column to the other.

`trailer:Co-authored-by` counts the trailer lines in commit messages instead of the header fields, which is how work done in a pair is credited. One commit here carries the trailer, so Night Baker appears once. Trailer values go through the mailmap as well, so an alias in a trailer is resolved like any other identity.

`--group` can be repeated, and the counts add up: author plus co-author trailers gives Night Baker three — two commits of their own and one they helped with. That combination is the honest contributor count for a project that reviews work in pairs.

## A mailmap that is not called .mailmap

```console runnable
$ mv .mailmap names.map

$ git shortlog -sne HEAD | wc -l
7

$ git config set mailmap.file names.map

$ git shortlog -sne HEAD
     4	Day Baker <day@example.com>
     3	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>

$ git config unset mailmap.file

$ mv names.map .mailmap
```

`.mailmap` in the root of the repository is read automatically; renaming it makes the count jump back to seven. `mailmap.file` names another file to read, and the documentation is careful about the wording: it is an **augmenting** mailmap. The default `.mailmap` is loaded first, and this one on top, so the setting adds rules rather than replacing the file. A path makes sense when the rules are maintained somewhere else — a shared file in a sibling repository, or one assembled by a script.

## Committing it, and reading it from the commit

A mailmap that lives only on your machine fixes only your reports. Commit it.

```console runnable
$ git add .mailmap

$ GIT_AUTHOR_DATE='2026-09-19T09:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T09:00:00+00:00' git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Add a mailmap for the three of us'

$ git log --oneline -1
f741b39 Add a mailmap for the three of us

$ git blame notes.md
f9a40a5f (Night Baker     2026-09-15 09:00:00 +0000 1) Deliveries start at six
18798a88 (Night Baker     2026-09-16 09:00:00 +0000 2) The late run leaves at eight
cb81fc6a (Hillside Bakery 2026-09-18 09:00:00 +0000 3) Returns are counted on arrival

$ rm .mailmap

$ git blame notes.md
f9a40a5f (Night Baker     2026-09-15 09:00:00 +0000 1) Deliveries start at six
18798a88 (N. Baker        2026-09-16 09:00:00 +0000 2) The late run leaves at eight
cb81fc6a (Hillside Bakery 2026-09-18 09:00:00 +0000 3) Returns are counted on arrival

$ git shortlog -sne HEAD | wc -l
7

$ git -c mailmap.blob=HEAD:.mailmap blame notes.md
f9a40a5f (Night Baker     2026-09-15 09:00:00 +0000 1) Deliveries start at six
18798a88 (Night Baker     2026-09-16 09:00:00 +0000 2) The late run leaves at eight
cb81fc6a (Hillside Bakery 2026-09-18 09:00:00 +0000 3) Returns are counted on arrival

$ git -c mailmap.blob=HEAD:.mailmap shortlog -sne HEAD
     4	Day Baker <day@example.com>
     4	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>

$ git restore .mailmap

$ git shortlog -sne HEAD
     4	Day Baker <day@example.com>
     4	Hillside Bakery <bakery@example.com>
     2	Night Baker <night@example.com>
```

Committing it changes the count once more, to four and four and two, because the mailmap commit is itself a commit by Hillside Bakery.

`git blame` reads the mailmap too, and the middle line of `notes.md` is the proof: with the file present the line is credited to `Night Baker`, and with the file removed the same line reads `N. Baker`, the name that is actually in the commit. Blame has no option to turn the mailmap off — the file's presence is the switch — and the author column is padded to the widest name in the listing, which is why the two outputs line up differently.

`mailmap.blob` is the answer for anything without a working tree: it reads the mailmap out of a blob in the object database, `HEAD:.mailmap` here, and the count is right again even though the file on disk is gone. In a **bare** repository that is the default, so a server-side tool, a mirror or a hook gets the canonical names with no configuration at all — which is the real reason to commit the file rather than keep it to yourself.

```quiz
id: mailmap-second-form-keeps-name
question: A mailmap contains only `<bakery@example.com> <bakery@localhost>`, and git shortlog -sne still shows a row reading `hillside <bakery@example.com>`. Why?
options:
  - "Because the mailmap has to be committed before shortlog reads it"
  - text: "Because that form maps the address only, and keeps whatever name the commit recorded"
    correct: true
  - "Because the two addresses have to be listed in the other order"
  - "Because shortlog groups by name and ignores the mailmap entirely"
explain: "The two-field form rewrites the email address and leaves the name alone. Adding the proper name in front, `Hillside Bakery <bakery@example.com> <bakery@localhost>`, rewrites both and merges the rows."
```

```quiz
id: mailmap-aN-vs-an
question: Which of these reports contributor names that no local configuration can change?
options:
  - text: "git log --format='%aN <%aE>', because the upper-case placeholders are defined as the mailmapped fields"
    correct: true
  - "git log --format='%an <%ae>', because the lower-case placeholders read the commit directly"
  - "git log, because its default format honours log.mailmap"
  - "git log --use-mailmap --format='%an <%ae>', because the option overrides the configuration"
explain: "%aN and %aE always apply the mailmap, even with --no-use-mailmap; %an and %ae never do, even with --use-mailmap. The default format is the only thing those options reach, and it depends on log.mailmap, which somebody can set to false, so a script that must be canonical uses the upper-case spellings."
```

```quiz
id: mailmap-group-committer
question: One commit was written by the day shift and committed by the bakery. How do the two counts differ?
options:
  - "Both counts credit the author, because the committer is only a timestamp"
  - text: "--group=author credits the day shift and --group=committer credits the bakery, so the commit moves between the two reports"
    correct: true
  - "--group=committer refuses to count a commit whose author is somebody else"
  - "The commit is counted twice in each report"
explain: "A commit records an author and a committer, and they differ whenever somebody applies another person's work. shortlog counts whichever you ask for, and --group can be repeated to add groups together."
```

```quiz
id: mailmap-check-stdin
question: What is git check-mailmap --stdin for?
options:
  - "Rewriting the commits so the canonical identities are stored in them"
  - "Checking a .mailmap file for syntax errors before committing it"
  - text: "Resolving a list of identities through the mailmap, one per line, so a script can compare them against expected names"
    correct: true
  - "Printing every identity in the history and its canonical form"
explain: "It reads identities and prints their canonical forms, passing through anything with no rule. It touches no commits: a mailmap is a display rule, applied when a name is printed."
```

```quiz
id: mailmap-bare-blob
question: A server-side hook in a bare repository reports seven contributors where developers see three. What is the fix?
options:
  - "Add a working tree to the bare repository so .mailmap can be read"
  - text: "Commit the .mailmap: in a bare repository mailmap.blob defaults to HEAD:.mailmap, so the committed file is used automatically"
    correct: true
  - "Set mailmap.file to an absolute path on the server"
  - "Nothing: a bare repository cannot use a mailmap"
explain: "mailmap.blob reads the mailmap out of the object database, and in a bare repository it defaults to HEAD:.mailmap. An uncommitted mailmap helps nobody but its author."
```

```mistakes
- mistake: "Running git shortlog with no revision in a script."
  fix: "With no revision it reads standard input and waits. Pass HEAD, or pipe git log into it deliberately."
- mistake: "Rewriting history to correct a name or an address."
  fix: "A mailmap fixes every report without changing a commit, and without invalidating anybody's clone. Keep history rewriting for mistakes that are actually in the content."
- mistake: "Writing `<proper@email> <old@email>` and expecting the rows to merge."
  fix: "That form rewrites the address and keeps the recorded name. Put the proper name in front of the first address to rewrite both."
- mistake: "Reporting contributors with %an in a script."
  fix: "%an is the recorded name, mailmap or not. Use %aN and %aE, which apply the mailmap whatever the local configuration says."
- mistake: "Testing a new mailmap line by re-reading a whole shortlog."
  fix: "git check-mailmap 'Name <address>' answers for one identity, and --stdin answers for a list. An identity with no rule is echoed back unchanged."
- mistake: "Leaving .mailmap uncommitted."
  fix: "Then only your own reports are right. Commit it: a bare repository reads HEAD:.mailmap by default, so mirrors, hooks and server-side tools get the same answer."
- mistake: "Counting work done in a pair by reading commit messages by hand."
  fix: "git shortlog -sn --group=trailer:Co-authored-by counts the trailers, and repeating --group adds the trailer counts to the author counts."
- mistake: "Assuming a no-reply address belongs to somebody else."
  fix: "A commit made through a web editor records the no-reply address of the same person. Map it with the third form rather than counting a stranger."
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task prepares its own copy of the nine-commit history, with the same fixed dates and the same seven identities, so every count below is the one you will see.

```task
id: mailmap-write-the-file
title: Resolve seven identities to three
goal: |
  The button below creates `~/lab/inspecting-history/mailmap-write`: nine commits by three people under seven identities, and no mailmap.

  Write a `.mailmap` in the root of the repository that resolves every one of them, so that the canonical identities are exactly these three:

  - `Hillside Bakery <bakery@example.com>`
  - `Day Baker <day@example.com>`
  - `Night Baker <night@example.com>`

  Leave the file uncommitted, and do not change any commit.
setup: |
  MAILMAP_DIR=/home/learner/lab/inspecting-history/mailmap-write
  @include shared/mailmap-start.sh
hints:
  - 'Two duplicates share an address and differ only in name; two use a different address altogether.'
  - 'A name with one address fixes the name; a name with two addresses rewrites both fields.'
  - 'Check your work one identity at a time with git check-mailmap before counting.'
checks:
  - name: The history resolves to the three canonical identities
    run: cd /home/learner/lab/inspecting-history/mailmap-write && git log --format='%aN <%aE>' HEAD | sort -u
    expect: |
      Day Baker <day@example.com>
      Hillside Bakery <bakery@example.com>
      Night Baker <night@example.com>
  - name: Both aliased addresses resolve
    run: cd /home/learner/lab/inspecting-history/mailmap-write && git check-mailmap 'hillside <bakery@localhost>' && git check-mailmap 'day.baker <day@users.noreply.example.com>'
    expect: |
      Hillside Bakery <bakery@example.com>
      Day Baker <day@example.com>
  - name: The commits still carry the seven recorded identities
    run: cd /home/learner/lab/inspecting-history/mailmap-write && ls -1 .mailmap && git log --format='%an <%ae>' HEAD | sort -u | wc -l && git rev-list --count HEAD
    expect: |
      .mailmap
      7
      9
  - name: The mailmap is in the root and not committed
    run: cd /home/learner/lab/inspecting-history/mailmap-write && git status --short
    expect: |
      ?? .mailmap
solution: |
  cd /home/learner/lab/inspecting-history/mailmap-write
  printf 'Day Baker <day@example.com>\nNight Baker <night@example.com>\nHillside Bakery <bakery@example.com> <bakery@localhost>\nDay Baker <day@example.com> <day@users.noreply.example.com>\n' > .mailmap
  git check-mailmap 'hillside <bakery@localhost>'
  git check-mailmap 'day.baker <day@users.noreply.example.com>'
  git shortlog -sne HEAD
```

```task
id: mailmap-resolve-a-list
title: Resolve a list of identities through the mailmap
goal: |
  The repository at `~/lab/inspecting-history/mailmap-list` already has a committed mailmap.

  Write two files:

  - `canonical.txt` — every identity recorded in the history, resolved through the mailmap, sorted and with duplicates removed. Resolve them with the command that reads a list, not by reading the mailmap yourself.
  - `unknown.txt` — the result of resolving `nobody <nobody@example.com>`, which no rule mentions

  Do not commit anything.
setup: |
  MAILMAP_DIR=/home/learner/lab/inspecting-history/mailmap-list
  MAILMAP_SHAPE=mapped
  @include shared/mailmap-start.sh
hints:
  - 'The recorded identities are %an and %ae; the command that resolves a list is git check-mailmap --stdin.'
  - 'Pipe the identities straight in, one per line.'
  - 'An identity with no rule comes back exactly as it went in.'
checks:
  - name: canonical.txt holds the three real people
    run: cd /home/learner/lab/inspecting-history/mailmap-list && cat canonical.txt
    expect: |
      Day Baker <day@example.com>
      Hillside Bakery <bakery@example.com>
      Night Baker <night@example.com>
  - name: unknown.txt passes the unmapped identity through
    run: cd /home/learner/lab/inspecting-history/mailmap-list && cat unknown.txt
    expect: |
      nobody <nobody@example.com>
  - name: Both files exist and nothing was committed
    run: cd /home/learner/lab/inspecting-history/mailmap-list && ls -1 canonical.txt unknown.txt && git rev-list --count HEAD
    expect: |
      canonical.txt
      unknown.txt
      10
solution: |
  cd /home/learner/lab/inspecting-history/mailmap-list
  git log --format='%an <%ae>' HEAD | git check-mailmap --stdin | sort -u > canonical.txt
  git check-mailmap 'nobody <nobody@example.com>' > unknown.txt
  cat canonical.txt
  cat unknown.txt
```

```task
id: mailmap-four-counts
title: Count authors, committers and co-authors
goal: |
  The repository at `~/lab/inspecting-history/mailmap-counts` has a committed mailmap and ten commits, one of them applied by somebody other than its author and one with a `Co-authored-by` trailer.

  Write four count reports. In each file, one line per person, written as `<count> <name>` — so strip the leading spaces of the summary output and turn its tab into a single space:

  - `authors.txt` — counted by author
  - `committers.txt` — counted by committer
  - `coauthors.txt` — counted by the `Co-authored-by` trailer
  - `combined.txt` — authors and `Co-authored-by` trailers counted together

  Keep the order the summary gives you, and do not commit anything.
setup: |
  MAILMAP_DIR=/home/learner/lab/inspecting-history/mailmap-counts
  MAILMAP_SHAPE=mapped
  @include shared/mailmap-start.sh
hints:
  - 'The option that chooses what to count is --group, and its values here are author, committer and trailer:Co-authored-by.'
  - '--group can be given twice, and the counts add up.'
  - "sed 's/^ *//' removes the leading spaces and tr converts the tab."
checks:
  - name: authors.txt and committers.txt differ by the applied patch
    run: cd /home/learner/lab/inspecting-history/mailmap-counts && cat authors.txt && echo ---- && cat committers.txt
    expect: |
      4 Day Baker
      4 Hillside Bakery
      2 Night Baker
      ----
      5 Hillside Bakery
      3 Day Baker
      2 Night Baker
  - name: coauthors.txt and combined.txt credit the pair
    run: cd /home/learner/lab/inspecting-history/mailmap-counts && cat coauthors.txt && echo ---- && cat combined.txt
    expect: |
      1 Night Baker
      ----
      4 Day Baker
      4 Hillside Bakery
      3 Night Baker
  - name: The four files exist and nothing was committed
    run: cd /home/learner/lab/inspecting-history/mailmap-counts && ls -1 authors.txt coauthors.txt combined.txt committers.txt && git rev-list --count HEAD
    expect: |
      authors.txt
      coauthors.txt
      combined.txt
      committers.txt
      10
solution: |
  cd /home/learner/lab/inspecting-history/mailmap-counts
  git shortlog -sn --group=author HEAD | sed 's/^ *//' | tr '\t' ' ' > authors.txt
  git shortlog -sn --group=committer HEAD | sed 's/^ *//' | tr '\t' ' ' > committers.txt
  git shortlog -sn --group=trailer:Co-authored-by HEAD | sed 's/^ *//' | tr '\t' ' ' > coauthors.txt
  git shortlog -sn --group=author --group=trailer:Co-authored-by HEAD | sed 's/^ *//' | tr '\t' ' ' > combined.txt
  cat authors.txt
  cat committers.txt
  cat coauthors.txt
  cat combined.txt
```

```task
id: mailmap-share-it
title: Make a repository with no working tree agree with you
goal: |
  In `~/lab/inspecting-history/mailmap-share` there are nine commits, seven identities and no mailmap.

  Do the whole job:

  - write the `.mailmap` that resolves the seven identities to the three real people
  - commit it, with the message `Add a mailmap for the three of us`
  - make a bare mirror of the repository at `~/lab/inspecting-history/mailmap-share-mirror.git`
  - write `mirror-count.txt` in the working repository: one line, the number of contributors the **mirror** reports

  The mirror has no working tree, so getting the right number there is the point of the exercise.
setup: |
  MAILMAP_DIR=/home/learner/lab/inspecting-history/mailmap-share
  @include shared/mailmap-start.sh
hints:
  - 'The forms you need are a name with one address, and a name with two.'
  - 'git clone --bare <source> <destination> makes a mirror with no working tree.'
  - 'Count the rows of a summary listing with wc -l, and remember to give shortlog a revision.'
checks:
  - name: The mirror is bare and reports three contributors
    run: cd /home/learner/lab/inspecting-history/mailmap-share && git -C ../mailmap-share-mirror.git rev-parse --is-bare-repository && git -C ../mailmap-share-mirror.git shortlog -sne HEAD | sed 's/^ *//' | tr '\t' ' '
    expect: |
      true
      4 Day Baker <day@example.com>
      4 Hillside Bakery <bakery@example.com>
      2 Night Baker <night@example.com>
  - name: mirror-count.txt records the number
    run: cd /home/learner/lab/inspecting-history/mailmap-share && cat mirror-count.txt
    expect: |
      3
  - name: The mailmap is committed with the right message and the tree is clean
    run: cd /home/learner/lab/inspecting-history/mailmap-share && git log -1 --format='%s %aN' HEAD && git cat-file -e HEAD:.mailmap && git rev-list --count HEAD && git status --short --untracked-files=no
    expect: |
      Add a mailmap for the three of us Hillside Bakery
      10
solution: |
  cd /home/learner/lab/inspecting-history/mailmap-share
  printf 'Day Baker <day@example.com>\nNight Baker <night@example.com>\nHillside Bakery <bakery@example.com> <bakery@localhost>\nDay Baker <day@example.com> <day@users.noreply.example.com>\n' > .mailmap
  git add .mailmap
  git -c user.name='Hillside Bakery' -c user.email=bakery@example.com commit -q -m 'Add a mailmap for the three of us'
  git clone --bare -q . ../mailmap-share-mirror.git
  git -C ../mailmap-share-mirror.git shortlog -sne HEAD
  git -C ../mailmap-share-mirror.git shortlog -sne HEAD | wc -l > mirror-count.txt
  cat mirror-count.txt
```
