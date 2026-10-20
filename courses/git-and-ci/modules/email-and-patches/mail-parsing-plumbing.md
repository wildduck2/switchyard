---
id: mail-parsing-plumbing
title: "Mail parsing plumbing"
summary: "Underneath git am are three small programs: git mailsplit cuts a mailbox into one file per message, git mailinfo pulls the author, the subject and the body out of a message and leaves the diff in a second file, and git stripspace tidies a commit message. This lesson runs all three by hand, rescues a patch from under a scissors line in a reply, and rebuilds one of git am's commits from the pieces."
minutes: 65
objectives:
  - "Cut a mailbox into numbered files with git mailsplit, and control the numbering with -d and -f"
  - "Split a message into its header information, its body and its diff with git mailinfo"
  - "Keep or drop the subject prefix with -k, and add the message id with -m"
  - "Cut a reply at its scissors line with git mailinfo --scissors"
  - "Tidy a commit message with git stripspace, with and without --strip-comments"
  - "Rebuild a commit by hand from mailinfo's pieces, and compare it with what git am makes"
sources:
  - title: "git-mailsplit(1)"
    url: https://git-scm.com/docs/git-mailsplit
  - title: "git-mailinfo(1)"
    url: https://git-scm.com/docs/git-mailinfo
  - title: "git-stripspace(1)"
    url: https://git-scm.com/docs/git-stripspace
resources:
  - title: "git-am(1)"
    url: https://git-scm.com/docs/git-am
    kind: reference
    note: "The program these three are the inside of."
  - title: "git-commit(1), --author"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt---authorltauthorgt
    kind: reference
    note: "Takes a name and address in one string, which is how the rebuilt commit keeps its author."
  - title: "RFC 5322, Internet Message Format"
    url: https://www.rfc-editor.org/rfc/rfc5322
    kind: spec
    note: "The headers git mailinfo is reading."
---

## The three programs inside git am

`git am` is a shell of a program around three small ones. It splits the mailbox into messages with `git mailsplit`, pulls each message apart with `git mailinfo`, and applies the diff with `git apply`. Every one of them can be run by hand, and running them by hand is the only way to deal with mail that is nearly but not quite a patch — a reply with a patch quoted inside it, a message with an editor's comment lines left in, a mailbox where one message needs different treatment from the rest.

These are plumbing commands: they read from files and standard input, write to files and standard output, and say nothing they do not have to.

## What the lab holds

```console runnable
$ pwd
/home/learner/lab/email-and-patches/parsing/book

$ ls -1 ../supplied
noisy.mbox
reply.mbox
series.mbox

$ wc -l ../supplied/series.mbox ../supplied/reply.mbox ../supplied/noisy.mbox
  45 ../supplied/series.mbox
  31 ../supplied/reply.mbox
  29 ../supplied/noisy.mbox
 105 total

$ grep -c "^From [0-9a-f]" ../supplied/series.mbox
2

$ head -8 ../supplied/reply.mbox
From night@yard.example Mon Sep 28 07:00:00 2026
From: Night Baker <night@yard.example>
Date: Mon, 28 Sep 2026 09:30:00 +0000
Subject: Re: [PATCH] Note the cold store
Message-ID: <reply-7@yard.example>

Thanks for writing it up. One change, then I am happy.
```

A repository the patches apply to, and three mailboxes: two ordinary formatted patches, a reply with a patch hidden below a scissors line, and a patch whose message still has the commit template's comment lines in it.

## Cutting a mailbox into messages

```console runnable
$ mkdir ../mail

$ git mailsplit -o../mail ../supplied/series.mbox
2

$ ls -1 ../mail
0001
0002

$ head -5 ../mail/0001
From 0e1d1726f900436a549340e64678a9955cd76426 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Mon, 21 Sep 2026 07:00:00 +0000
Subject: [PATCH 1/2] Add the stall list


$ mkdir ../mail2

$ git mailsplit -d6 -o../mail2 ../supplied/series.mbox
2

$ ls -1 ../mail2
000001
000002

$ git mailsplit -f2 -o../mail2 ../supplied/series.mbox
2

$ ls -1 ../mail2
000001
000002
0003
0004

$ rm -rf ../mail2
```

`git mailsplit` writes one file per message and prints how many it wrote. The flag is `-o<directory>`, with no space before the directory, and the directory has to exist already.

The names are numbers with four digits by default. `-d` chooses how many digits, and `-f` says how many numbers to skip, so a second mailbox can be split into the same directory and carry on where the first left off — which is exactly what `git am` does when it is given several mailboxes at once.

Each file is a whole message, headers and all: the same bytes that were in the mailbox, minus the `From ` line that separated them.

## Taking a message apart

```console runnable
$ git mailinfo ../mail/0002.msg ../mail/0002.patch < ../mail/0002
Author: Night Baker
Email: night@yard.example
Subject: Add the cheese stall
Date: Tue, 22 Sep 2026 07:00:00 +0000


$ cat ../mail/0002.msg
The cheesemonger asked for a corner near the door.

Signed-off-by: Night Baker <night@yard.example>

$ head -6 ../mail/0002.patch
---
 stalls.md | 1 +
 1 file changed, 1 insertion(+)

diff --git a/stalls.md b/stalls.md
index 246281c..680dcea 100644
```

`git mailinfo` takes two file names and a message on standard input, and splits it three ways:

- to standard output, four lines of header information: `Author`, `Email`, `Subject` and `Date`;
- to the first file, the commit message body, with the subject and the diff removed;
- to the second file, everything from the three dashes down — the part `git apply` can read.

The subject has already been cleaned up: `[PATCH 2/2]` is gone, and so is any `Re:`. The body keeps the sign-off, because a sign-off is part of the message.

## Keeping what it strips

```console runnable
$ git mailinfo -k /dev/null /dev/null < ../mail/0002
Author: Night Baker
Email: night@yard.example
Subject: [PATCH 2/2] Add the cheese stall
Date: Tue, 22 Sep 2026 07:00:00 +0000


$ git mailinfo -m ../mail/msgid.msg /dev/null < ../supplied/reply.mbox
Author: Night Baker
Email: night@yard.example
Subject: Note the cold store
Date: Mon, 28 Sep 2026 09:30:00 +0000


$ cat ../mail/msgid.msg
Thanks for writing it up. One change, then I am happy.

> The cold store is checked at ten.

The fitter says half past ten, so here is the patch I would send.

-- >8 --
Subject: [PATCH] Check the cold store at half past ten

The fitter asked for it in writing.
Message-ID: <reply-7@yard.example>
```

`-k` keeps the subject exactly as it arrived, brackets and all, for the rare case where the prefix means something to the project. `-m` adds the mail's `Message-ID` to the bottom of the body, which is how a project keeps a link from the commit back to the discussion it came from.

## A patch hidden in a reply

```console runnable
$ git mailinfo ../mail/reply.msg ../mail/reply.patch < ../supplied/reply.mbox
Author: Night Baker
Email: night@yard.example
Subject: Note the cold store
Date: Mon, 28 Sep 2026 09:30:00 +0000


$ cat ../mail/reply.msg
Thanks for writing it up. One change, then I am happy.

> The cold store is checked at ten.

The fitter says half past ten, so here is the patch I would send.

-- >8 --
Subject: [PATCH] Check the cold store at half past ten

The fitter asked for it in writing.

$ git mailinfo --scissors ../mail/reply.msg ../mail/reply.patch < ../supplied/reply.mbox
Author: Night Baker
Email: night@yard.example
Subject: Check the cold store at half past ten
Date: Mon, 28 Sep 2026 09:30:00 +0000


$ cat ../mail/reply.msg
The fitter asked for it in writing.

$ head -4 ../mail/reply.patch
---
 oven.md | 1 +
 1 file changed, 1 insertion(+)
```

The reply is not a patch: it is a human answer with a patch below a scissors line, `-- >8 --`, which is the convention for "cut here". Run as it stands, `git mailinfo` takes the subject from the mail header — `Re:` removed — and hands back the whole human answer as the commit message, scissors and all. Committing that would be wrong twice over.

`--scissors` throws away everything above the line, and then everything changes: the subject comes from the `Subject:` line below the scissors, the body is the part that belongs to the patch, and the diff is the patch that was quoted. That is the flag to reach for whenever somebody sends a patch inside a conversation; `git am --scissors` passes it down, and `mailinfo.scissors` turns it on for a repository.

## Tidying a message

```console runnable
$ git mailinfo ../mail/noisy.msg ../mail/noisy.patch < ../supplied/noisy.mbox
Author: Day Baker
Email: day@yard.example
Subject: Say when the compost goes
Date: Tue, 29 Sep 2026 07:00:00 +0000


$ cat -A ../mail/noisy.msg
# Please enter the commit message for your changes. Lines starting$
# with '#' will be ignored, and an empty message aborts the commit.$
Say when the compost goes, so the collectors do not wait.   $
$
$
   $
# On branch board$
Signed-off-by: Day Baker <day@yard.example>$

$ git stripspace --strip-comments < ../mail/noisy.msg
Say when the compost goes, so the collectors do not wait.

Signed-off-by: Day Baker <day@yard.example>

$ git stripspace --strip-comments < ../mail/noisy.msg | cat -A
Say when the compost goes, so the collectors do not wait.$
$
Signed-off-by: Day Baker <day@yard.example>$

$ git stripspace < ../mail/noisy.msg | cat -A
# Please enter the commit message for your changes. Lines starting$
# with '#' will be ignored, and an empty message aborts the commit.$
Say when the compost goes, so the collectors do not wait.$
$
# On branch board$
Signed-off-by: Day Baker <day@yard.example>$

$ git stripspace --strip-comments < ../mail/noisy.msg > ../mail/noisy.clean
```

This message came out of an editor with the commit template's comment lines still in it, a line with trailing spaces, a run of blank lines and a line that is only spaces.

`git stripspace` with no options removes trailing whitespace, collapses runs of blank lines into one, and drops blank lines at the start and end. It leaves comment lines alone. `--strip-comments` also removes every line that begins with `#`, which is what `git commit` does to your message before storing it.

`cat -A` is how to see the difference: `$` marks the end of each line, so a line that is nothing but spaces is visible rather than imaginary.

## Rebuilding a commit by hand

```console runnable
$ git mailinfo ../mail/0001.msg ../mail/0001.patch < ../mail/0001 > ../mail/0001.info

$ cat ../mail/0001.info
Author: Day Baker
Email: day@yard.example
Subject: Add the stall list
Date: Mon, 21 Sep 2026 07:00:00 +0000


$ A=$(sed -n "s/^Author: //p" ../mail/0001.info)

$ E=$(sed -n "s/^Email: //p" ../mail/0001.info)

$ D=$(sed -n "s/^Date: //p" ../mail/0001.info)

$ S=$(sed -n "s/^Subject: //p" ../mail/0001.info)

$ print -r -- "$A / $E / $D / $S"
Day Baker / day@yard.example / Mon, 21 Sep 2026 07:00:00 +0000 / Add the stall list

$ git apply --index ../mail/0001.patch

$ git status --short
A  stalls.md

$ { print -r -- "$S"; print; cat ../mail/0001.msg } | GIT_AUTHOR_DATE="$D" git commit -q --author="$A <$E>" -F -

$ git log -1 --format='%an %ae %ad %s' --date=iso
Day Baker day@yard.example 2026-09-21 07:00:00 +0000 Add the stall list

$ git log --oneline --no-decorate -2
bfda85a Add the stall list
48ba3fd Start the yard book
```

This is `git am`, written out:

1. `git mailinfo` splits the message into header information, body and diff, with the four header lines captured in a file.
2. Four `sed` expressions pull the author's name, address, date and subject out of that file.
3. `git apply --index` applies the diff to the working tree and the index together.
4. The commit message is the subject, a blank line, and the body, piped in with `-F -`; `--author` sets the name and address; `GIT_AUTHOR_DATE` sets the author date.

The result is a commit with somebody else's name and date on it, made by you.

## The same thing, the short way

```console runnable
$ git reset -q --hard HEAD~1

$ git am ../supplied/series.mbox
Applying: Add the stall list
Applying: Add the cheese stall

$ git log -2 --format='%an %ae %ad %s' --date=iso
Night Baker night@yard.example 2026-09-22 07:00:00 +0000 Add the cheese stall
Day Baker day@yard.example 2026-09-21 07:00:00 +0000 Add the stall list

$ git reset -q --hard HEAD~2

$ git status --short
```

`git am` on the same mailbox produces the same two commits with the same authors, addresses and author dates. The only thing that cannot match is the committer timestamp, which is the moment each command ran.

Knowing the long way is worth it for the mail that the short way refuses: a message with headers Git cannot read, a patch somebody pasted without a subject, a mailbox where one message has to be fixed before it can be applied. Split it, look at the pieces, fix the piece that is wrong, and commit it yourself.

## Where things ended up

```console runnable
$ ls -1 ../mail
0001
0001.info
0001.msg
0001.patch
0002
0002.msg
0002.patch
msgid.msg
noisy.clean
noisy.msg
noisy.patch
reply.msg
reply.patch

$ git log --oneline --no-decorate
48ba3fd Start the yard book

$ git status --short
```

The repository is back to its single commit and the pieces are all still in the `mail` directory, which is a reasonable way to keep a series you are working through: the messages, the bodies, the patches and the notes you made about them, all beside each other.

The next lesson sends patches to a mail server running on this machine. The plumbing that applies the diff itself, `git apply`, was the module's first lesson, and the commit objects these pieces end up in are [[git-internals]].

## The whole loop

1. `git mailsplit -o<dir> <mbox>` writes one numbered file per message and prints the count; the directory must exist.
2. `-d<n>` sets the number of digits, `-f<n>` skips that many numbers so a second mailbox continues the series.
3. `git mailinfo <msg> <patch> < <message>` prints `Author`, `Email`, `Subject` and `Date`, writes the body to the first file and the diff to the second.
4. `-k` keeps the subject prefix, `-m` appends the message id to the body.
5. `--scissors` cuts everything above a `-- >8 --` line, which rescues a patch sent inside a reply.
6. `git stripspace` trims trailing whitespace and collapses blank runs; `--strip-comments` also drops lines starting with `#`.
7. A commit can be rebuilt by hand with `git apply --index`, `git commit --author=… -F -` and `GIT_AUTHOR_DATE`, which is what `git am` does for you.

```quiz
id: parse-mailsplit-o
question: "`git mailsplit -o ../mail ../supplied/series.mbox` fails with `fatal: unknown option: -o`. Why?"
options:
  - text: "The directory has to be attached to the flag, as -o../mail"
    correct: true
  - "mailsplit only reads from standard input"
  - "The mailbox has to be in Maildir format"
  - "The directory does not exist yet"
explain: "It is one of the older plumbing commands, and its argument is part of the flag."
```

```quiz
id: parse-mailinfo-outputs
question: "`git mailinfo body.txt patch.txt < 0002` has just run. What is in `patch.txt`?"
options:
  - text: "Everything from the three dashes down: the diffstat and the diff"
    correct: true
  - "The whole message, headers included"
  - "Only the commit message"
  - "Nothing; mailinfo writes the diff to standard output"
explain: "The body goes in the first file, the diff in the second, and the four header lines go to standard output."
```

```quiz
id: parse-scissors
question: "Somebody replies to a thread with a patch pasted below a `-- >8 --` line. Without `--scissors`, what does `git mailinfo` give you as the commit message?"
options:
  - text: "The whole reply, including the quoted text and the scissors line"
    correct: true
  - "Nothing, because the message has no diff above the scissors"
  - "Only the text below the scissors"
  - "It refuses the message and exits non-zero"
explain: "The scissors line means nothing until you ask for it. `--scissors`, or `mailinfo.scissors`, makes the cut."
```

```quiz
id: parse-stripspace-comments
question: "A message has a line of only spaces, two blank lines in a row and three `#` lines. Which command leaves the `#` lines in place but removes the rest?"
options:
  - text: "git stripspace, with no options"
    correct: true
  - "git stripspace --strip-comments"
  - "git stripspace --comment-lines"
  - "git mailinfo -k"
explain: "Plain `stripspace` is about whitespace only; `--strip-comments` is what removes the comment lines."
```

```task
id: parse-split-the-mailbox
title: Cut the mailbox up
goal: |
  Split `supplied/series.mbox` into a directory called `pieces` in the lab folder, so that the two messages are written as `000011` and `000012` — six digits, starting at eleven.
hints:
  - 'The output directory is part of the flag, and it has to exist first.'
  - 'One flag sets how many digits the names have.'
  - 'Another skips the first so many numbers, so the first file written is the one after them.'
setup: |
  MAIL_DIR=/home/learner/lab/email-and-patches/parse-split
  @include shared/mail-start.sh
checks:
  - name: Two messages, named as asked
    run: ls -1 /home/learner/lab/email-and-patches/parse-split/pieces
    expect: |
      000011
      000012
  - name: Each file is a whole message
    run: "head -1 /home/learner/lab/email-and-patches/parse-split/pieces/000012 && grep -c '^Subject: \\[PATCH 2/2\\] Add the cheese stall$' /home/learner/lab/email-and-patches/parse-split/pieces/000012"
    expect: |
      From 828b09564a614aabc31f5a940c64c73af2d4deac Mon Sep 17 00:00:00 2001
      1
solution: |
  cd ~/lab/email-and-patches/parse-split
  mkdir pieces
  git mailsplit -d6 -f10 -opieces supplied/series.mbox
  ls -1 pieces
```

```task
id: parse-pull-the-pieces-apart
title: Pull a message apart
goal: |
  Take the second message of `supplied/series.mbox` and, in the lab folder, write:

  `author.txt` — one line, the author's name and address in the form `Name <address>`, taken from the mail rather than typed out.

  `body.txt` — the commit message body, without the subject line and without the diff.

  `patch.txt` — the diff, ready for `git apply`.
hints:
  - 'Split the mailbox first; mailinfo reads one message on standard input.'
  - 'mailinfo takes the two file names as arguments and prints the header information.'
  - 'sed can pull a value out of a line that starts with a known label.'
setup: |
  MAIL_DIR=/home/learner/lab/email-and-patches/parse-pieces
  @include shared/mail-start.sh
checks:
  - name: The author came out of the mail
    run: cat /home/learner/lab/email-and-patches/parse-pieces/author.txt
    expect: |
      Night Baker <night@yard.example>
  - name: The body is the message without the subject
    run: cat /home/learner/lab/email-and-patches/parse-pieces/body.txt
    expect: |
      The cheesemonger asked for a corner near the door.

      Signed-off-by: Night Baker <night@yard.example>
  - name: The patch is the diff on its own
    run: "cd /home/learner/lab/email-and-patches/parse-pieces && head -1 patch.txt && grep -c '^+Stall 3: cheese$' patch.txt"
    expect: |
      ---
      1
solution: |
  cd ~/lab/email-and-patches/parse-pieces
  mkdir -p split
  git mailsplit -osplit supplied/series.mbox
  git mailinfo body.txt patch.txt < split/0002 > info.txt
  cat info.txt
  N=$(sed -n 's/^Author: //p' info.txt)
  M=$(sed -n 's/^Email: //p' info.txt)
  printf '%s <%s>\n' "$N" "$M" > author.txt
  cat author.txt
```

```task
id: parse-rescue-the-patch
title: Rescue a patch from a reply
goal: |
  `supplied/reply.mbox` is a reply with a patch below its scissors line.

  Apply that patch to `book` and commit it, with the subject, body, author and author date the mail gives below the scissors — not the subject of the reply, and not your own name or the date today.
hints:
  - 'One flag makes mailinfo cut everything above the scissors line.'
  - 'git apply --index puts the change in the working tree and the index at once.'
  - 'git commit takes --author, reads a message from -F -, and reads the author date from an environment variable.'
setup: |
  MAIL_DIR=/home/learner/lab/email-and-patches/parse-rescue
  @include shared/mail-start.sh
checks:
  - name: The line from the rescued patch is in the file
    run: tail -1 /home/learner/lab/email-and-patches/parse-rescue/book/oven.md
    expect: |
      The cold store is checked at half past ten.
  - name: The commit carries the subject, body, author and date from below the scissors
    run: cd /home/learner/lab/email-and-patches/parse-rescue/book && git log -1 --format='%an %ad %s' --date=short && git log -1 --format=%b | head -1 && git status --porcelain | wc -l
    expect: |
      Night Baker 2026-09-28 Check the cold store at half past ten
      The fitter asked for it in writing.
      0
solution: |
  cd ~/lab/email-and-patches/parse-rescue
  git mailinfo --scissors body.txt patch.txt < supplied/reply.mbox > info.txt
  cat info.txt
  N=$(sed -n 's/^Author: //p' info.txt)
  M=$(sed -n 's/^Email: //p' info.txt)
  D=$(sed -n 's/^Date: //p' info.txt)
  S=$(sed -n 's/^Subject: //p' info.txt)
  cd book
  git apply --index ../patch.txt
  { printf '%s\n\n' "$S"; cat ../body.txt; } | GIT_AUTHOR_DATE="$D" git commit -q --author="$N <$M>" -F -
  git log -1 --format='%an %ad %s' --date=short
```

```task
id: parse-tidy-the-message
title: Tidy a message that came from an editor
goal: |
  Take the message out of `supplied/noisy.mbox` and write it to `clean.txt` in the lab folder with the editor's comment lines gone, the trailing spaces gone, the run of blank lines collapsed to one and no blank line at the end.

  Leave the sign-off where it is.
hints:
  - 'mailinfo gives you the body; the tidying is a second command.'
  - 'One option of git stripspace removes lines that start with a hash.'
  - 'git stripspace reads standard input and writes standard output.'
setup: |
  MAIL_DIR=/home/learner/lab/email-and-patches/parse-tidy
  @include shared/mail-start.sh
checks:
  - name: The message is tidy
    run: cat -A /home/learner/lab/email-and-patches/parse-tidy/clean.txt
    expect: |
      Say when the compost goes, so the collectors do not wait.$
      $
      Signed-off-by: Day Baker <day@yard.example>$
  - name: No comment line survived
    run: grep -c '^#' /home/learner/lab/email-and-patches/parse-tidy/clean.txt
    expect: |
      0
solution: |
  cd ~/lab/email-and-patches/parse-tidy
  git mailinfo body.txt patch.txt < supplied/noisy.mbox
  cat -A body.txt
  git stripspace --strip-comments < body.txt > clean.txt
  cat -A clean.txt
```
