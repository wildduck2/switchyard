---
id: sending-to-a-local-mail-sink
title: "Sending to a local mail sink"
summary: "git send-email is the program that turns a directory of formatted patches into mail. This lesson sends a three-patch series to an SMTP server running on the loopback address of this machine, reads the messages it caught, applies them as a maintainer would, and works through the parts that decide what the mail looks like: the recipients git adds by itself, the threading headers, the configuration that replaces the flags, and the hook that can refuse a patch before it leaves."
minutes: 70
objectives:
  - "Check a series with git send-email --dry-run before anything is sent"
  - "Read the recipients git adds from the From and Signed-off-by lines, and control them with --suppress-cc"
  - "Send a series to an SMTP server on 127.0.0.1 with --smtp-server and --smtp-server-port"
  - "Read the captured messages: the in-body From line, the threading headers and the line endings"
  - "Apply the captured mail with git am and compare the result with the branch it came from"
  - "Move the flags into sendemail.* configuration, and thread a reroll with --in-reply-to"
  - "Add a note with --annotate, and refuse a patch with a sendemail-validate hook"
sources:
  - title: "git-send-email(1)"
    url: https://git-scm.com/docs/git-send-email
  - title: "git-format-patch(1)"
    url: https://git-scm.com/docs/git-format-patch
  - title: "githooks(5), sendemail-validate"
    url: https://git-scm.com/docs/githooks#_sendemail_validate
resources:
  - title: "Pro Git, Contributing to a Project"
    url: https://git-scm.com/book/en/v2/Distributed-Git-Contributing-to-a-Project
    kind: book
    note: "The public project workflow this lesson is the sending half of."
  - title: "RFC 5321, Simple Mail Transfer Protocol"
    url: https://www.rfc-editor.org/rfc/rfc5321
    kind: spec
    note: "MAIL FROM, RCPT TO and DATA, which are the three commands the sink here understands."
  - title: "git-imap-send(1)"
    url: https://git-scm.com/docs/git-imap-send
    kind: reference
    note: "The other way out: it puts the series in an IMAP drafts folder instead of sending it."
---

## A series, and somewhere for it to go

`git format-patch` writes files. `git am` reads mail. `git send-email` is the piece in between: it takes the files, turns each one into a mail message, opens a connection to an SMTP server and hands them over. Everything a maintainer eventually sees — who the mail is from, who is copied, which message is a reply to which — is decided here, in the step between the two.

The difficulty with practising it is that sending mail usually means sending it somewhere. This lab does not. It comes with `sink.py`, an SMTP server small enough to read in one sitting, which binds to `127.0.0.1`, accepts whatever is offered to it, and writes each message to a file. Nothing leaves the machine, and the messages are ordinary files afterwards, which means the rest of the module's tools can be pointed at them.

```console runnable
$ pwd
/home/learner/lab/email-and-patches/sending/book

$ ls -1 ..
book
sink.py

$ head -9 ../sink.py
"""A tiny SMTP sink. Usage: python3 sink.py <port> <directory>

Accepts every message offered to it on 127.0.0.1, writes each one to
<directory>/NNNN.eml with Unix line endings, appends a line per message to
<directory>/envelope.log, and prints what it accepted. It speaks only the part
of SMTP that a client needs to deliver a message, and it never forwards
anything anywhere.
"""
import os

$ wc -l ../sink.py
92 ../sink.py

$ git log --oneline --no-decorate main..series
252c1e5 Open the yard earlier
828b095 Add the cheese stall
0e1d172 Add the stall list

$ git config get branch.series.description
Lay out the market stalls

The cheese stall needs a corner, and the opening time moves with it.
```

`book` is a repository with two branches. `main` has one commit, the start of the yard book. `series` has three more on top of it: a stall list, a cheese stall written by somebody else, and a change to the opening time. The three are the series to send.

`branch.series.description` is the branch description, set for you. `git format-patch --cover-letter` uses it, which saves writing a cover letter by hand in a lesson about sending rather than about writing.

`sink.py` is ninety-two lines of Python with no imports beyond `os`, `socket` and `sys`. It listens on a port you give it, answers `EHLO`, `MAIL FROM`, `RCPT TO` and `DATA`, writes every message it is given to `NNNN.eml` in a directory you give it, appends a line per message to `envelope.log`, and prints what it accepted. It is not a mail server in any useful sense — it has no queue, no delivery and no accounts — but it is enough for `git send-email` to talk to, and everything it catches stays on disk where you can read it.

## The cover letter git refuses to send

Start by formatting the series the way the last lesson did, with a cover letter, and ask `git send-email` what it would do.

```console runnable
$ git format-patch -q --cover-letter -o ../out main..series

$ ls -1 ../out
0000-cover-letter.patch
0001-Add-the-stall-list.patch
0002-Add-the-cheese-stall.patch
0003-Open-the-yard-earlier.patch

$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../out
../out/0000-cover-letter.patch
../out/0001-Add-the-stall-list.patch
../out/0002-Add-the-cheese-stall.patch
../out/0003-Open-the-yard-earlier.patch
Refusing to send because the patch
	../out/0000-cover-letter.patch
has the template subject '*** SUBJECT HERE ***'. Pass --force if you really want to send.

$ rm -rf ../out
```

`--dry-run` does everything except open the connection. Here it does not even get that far. `git format-patch --cover-letter` leaves `*** SUBJECT HERE ***` in the cover letter for you to replace, and `git send-email` refuses to send a message that still says it. The exit status is 25 and nothing has been sent.

This is worth meeting early because it is the one failure that catches people out on their first series, usually after the mail has already gone. `--force` sends it anyway, which is almost never what you want; the answer is to fill the subject in.

```console runnable
$ git format-patch -q --cover-letter --cover-from-description=auto -o ../out main..series

$ head -4 ../out/0000-cover-letter.patch
From 252c1e52426aba02692fc89ac83b29a95fff3d15 Mon Sep 17 00:00:00 2001
From: Day Baker <day@yard.example>
Date: Tue, 20 Oct 2026 08:42:38 +0000
Subject: [PATCH 0/3] Lay out the market stalls
```

`--cover-from-description=auto` takes the subject from the first line of the branch description, as the last lesson showed. Any way of getting a real subject into the file will do — an editor, `--compose`, `--cover-from-description` — and `git send-email` only cares that the placeholder is gone.

## What the dry run shows

```console runnable
$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../out | sed -n "1,20p"
../out/0000-cover-letter.patch
../out/0001-Add-the-stall-list.patch
../out/0002-Add-the-cheese-stall.patch
../out/0003-Open-the-yard-earlier.patch
(mbox) Adding cc: Day Baker <day@yard.example> from line 'From: Day Baker <day@yard.example>'
Dry-OK. Log says:
Server: 127.0.0.1
MAIL FROM:<day@yard.example>
RCPT TO:<maintainer@yard.example>
RCPT TO:<day@yard.example>
From: Day Baker <day@yard.example>
To: maintainer@yard.example
Cc: Day Baker <day@yard.example>
Subject: [PATCH 0/3] Lay out the market stalls
Date: Tue, 20 Oct 2026 08:42:35 +0000
Message-ID: <20261020084238.1019620-1-day@yard.example>
X-Mailer: git-send-email 2.53.0
MIME-Version: 1.0
Content-Transfer-Encoding: 8bit
```

The first four lines are the files, in the order they will be sent. Then, for each message, git prints the conversation it would hold with the server and the headers it would write:

`Server`, `MAIL FROM` and `RCPT TO` are the SMTP envelope — who the server is told the mail is from, and who it is told to deliver it to. There is one `RCPT TO` per recipient, and the envelope is not the same thing as the headers: a recipient can appear in the envelope without appearing in `To:` or `Cc:`, which is how `--bcc` works.

`From`, `To`, `Cc`, `Subject` and `Date` are the headers of the message itself. `Message-ID` is generated per message. `X-Mailer` records which program sent it. `Content-Transfer-Encoding: 8bit` is the default; `--transfer-encoding` changes it when a server needs something else.

The `Date` header is the time of the send, not the time of the commit. `git am` takes the author date from that header, so a series applied from mail carries the date it was posted, not the date it was written. The author's name and address survive, as the next sections show, but the date does not.

Notice also the line above the log: `Adding cc: Day Baker ... from line 'From: ...'`. Git has added a recipient nobody asked for. That is the next section.

## Who else gets a copy

```console runnable
$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../out/0002-Add-the-cheese-stall.patch | head -12
../out/0002-Add-the-cheese-stall.patch
(mbox) Adding cc: Night Baker <night@yard.example> from line 'From: Night Baker <night@yard.example>'
(body) Adding cc: Night Baker <night@yard.example> from line 'Signed-off-by: Night Baker <night@yard.example>'
Dry-OK. Log says:
Server: 127.0.0.1
MAIL FROM:<day@yard.example>
RCPT TO:<maintainer@yard.example>
RCPT TO:<night@yard.example>
From: Day Baker <day@yard.example>
To: maintainer@yard.example
Cc: Night Baker <night@yard.example>
Subject: [PATCH 2/3] Add the cheese stall

$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never --suppress-cc=sob ../out/0002-Add-the-cheese-stall.patch | grep -E "Adding cc|^Cc:"
(mbox) Adding cc: Night Baker <night@yard.example> from line 'From: Night Baker <night@yard.example>'
Cc: Night Baker <night@yard.example>

$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never --suppress-cc=author ../out/0002-Add-the-cheese-stall.patch | grep -E "Adding cc|^Cc:"
(body) Adding cc: Night Baker <night@yard.example> from line 'Signed-off-by: Night Baker <night@yard.example>'
Cc: Night Baker <night@yard.example>

$ git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never --suppress-cc=all ../out/0002-Add-the-cheese-stall.patch | grep -E "^(To|Cc|RCPT TO):"
RCPT TO:<maintainer@yard.example>
To: maintainer@yard.example
```

Git reads the patch for addresses and copies them in. Two rules are at work on the cheese patch, and git says which is which:

`(mbox)` means the address came from a header of the patch file. The cheese stall was written by Night Baker, so `format-patch` wrote `From: Night Baker <night@yard.example>` at the top of the file, and `git send-email` copies the author in. `sendemail.ccCmd` and `--cc-cmd` exist for projects that compute the list some other way; the kernel's `get_maintainer.pl` is the famous one.

`(body)` means the address came from a trailer in the commit message. The cheese commit has a `Signed-off-by:` line, so its signer is copied in too. This one is controlled by `sendemail.signedOffByCc`, which is on by default, and by `--no-signed-off-by-cc`.

`--suppress-cc` turns the rules off one at a time: `author` for the `From` header, `sob` for the sign-off trailers, `self` for your own address, `cc` for `Cc` headers already in the file, `bodycc` for `Cc` trailers in the message, `misc-by` for the other `-by` trailers, and `all` for every one of them. With `all` the only recipient left is the one you named on the command line.

Note that the message's own `From:` header is always your address, not the patch author's. `git send-email` is sending the mail, so it signs it, and the real author goes somewhere else. The captured messages below show where.

## Starting the sink

```console runnable
$ python3 ../sink.py 8025 ../inbox > ../sink.log 2>&1 &

$ SINK=$!

$ until grep -q "sink listening" ../sink.log 2>/dev/null; do sleep 0.1; done

$ cat ../sink.log
sink listening on 127.0.0.1:8025, writing to ../inbox
```

The sink runs in the background with its output going to a file, and `$SINK` holds its process id so it can be stopped later. The `until` loop is not decoration: the sink takes a moment to bind its port, and a send that starts before it is listening fails with a connection refused. Waiting for the line it prints is the readiness check — a fixed `sleep` would be a guess about how slow the machine is today.

`../inbox` does not exist yet. The sink makes it.

## Sending the series

```console runnable
$ git send-email --quiet --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../out
Sent [PATCH 0/3] Lay out the market stalls
Sent [PATCH 1/3] Add the stall list
Sent [PATCH 2/3] Add the cheese stall
Sent [PATCH 3/3] Open the yard earlier

$ cat ../sink.log
sink listening on 127.0.0.1:8025, writing to ../inbox
accepted 0001.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
accepted 0002.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
accepted 0003.eml from <day@yard.example> to <maintainer@yard.example> <night@yard.example>
accepted 0004.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>

$ ls -1 ../inbox
0001.eml
0002.eml
0003.eml
0004.eml
envelope.log

$ cat ../inbox/envelope.log
0001.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
0002.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
0003.eml from <day@yard.example> to <maintainer@yard.example> <night@yard.example>
0004.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
```

`--quiet` reduces each message to one `Sent` line. The sink's log is the other half of the picture: four messages accepted, with the envelope for each. The third one went to Night Baker as well as the maintainer, which is the `Cc` rule from two sections ago doing its work.

The files are numbered in the order they arrived, so `0001.eml` is the cover letter — `[PATCH 0/3]` — and the three patches are `0002` to `0004`. The numbering of the mailbox and the numbering of the series are one apart for the rest of this lesson, which is normal: a mail store numbers what it receives, and knows nothing about patch series.

`envelope.log` records what the SMTP conversation said, which is not the same as what the headers say. Keep both: when mail goes to the wrong person, the envelope is usually where the answer is.

## What arrived

```console runnable
$ head -14 ../inbox/0003.eml
From: Day Baker <day@yard.example>
To: maintainer@yard.example
Cc: Night Baker <night@yard.example>
Subject: [PATCH 2/3] Add the cheese stall
Date: Tue, 20 Oct 2026 08:42:37 +0000
Message-ID: <20261020084238.1019687-3-day@yard.example>
X-Mailer: git-send-email 2.53.0
In-Reply-To: <20261020084238.1019687-1-day@yard.example>
References: <20261020084238.1019687-1-day@yard.example>
MIME-Version: 1.0
Content-Transfer-Encoding: 8bit

From: Night Baker <night@yard.example>


$ sed -n "10,13p" ../inbox/0003.eml | cat -A
MIME-Version: 1.0$
Content-Transfer-Encoding: 8bit$
$
From: Night Baker <night@yard.example>$

$ grep "^Subject:" ../inbox/*.eml
../inbox/0001.eml:Subject: [PATCH 0/3] Lay out the market stalls
../inbox/0002.eml:Subject: [PATCH 1/3] Add the stall list
../inbox/0003.eml:Subject: [PATCH 2/3] Add the cheese stall
../inbox/0004.eml:Subject: [PATCH 3/3] Open the yard earlier
```

The headers are what the dry run promised. Below the blank line that ends them, the first line of the body is `From: Night Baker <night@yard.example>`.

This is the in-body `From` line, and it is how authorship survives a transport that insists the sender signs the mail. The header `From:` says who sent it; the first line of the body says who wrote it. `git mailinfo` — and so `git am` — prefers the in-body one when both are there, which is exactly what the last lesson showed when it pulled a message apart by hand.

`cat -A` prints a `$` at the end of each line and nothing else, which is the check worth doing on anything a mail program wrote. SMTP ends every line with a carriage return and a line feed; this sink strips the carriage returns as it writes, so the files on disk have Unix line endings and `git am` can read them without complaint. A sink that kept them would still work — git copes — but every `grep` for a line ending would need to allow for the extra byte.

## Applying what the sink caught

The messages are files now, so the maintainer's side of the workflow is the one from two lessons ago. Start a branch at `main` and apply them.

```console runnable
$ git switch -q -c review main

$ git am ../inbox/0001.eml
Patch is empty.
hint: When you have resolved this problem, run "git am --continue".
hint: If you prefer to skip this patch, run "git am --skip" instead.
hint: To record the empty patch as an empty commit, run "git am --allow-empty".
hint: To restore the original branch and stop patching, run "git am --abort".
hint: Disable this message with "git config set advice.mergeConflict false"

$ git am --abort

$ git am ../inbox/0002.eml ../inbox/0003.eml ../inbox/0004.eml
Applying: Add the stall list
Applying: Add the cheese stall
Applying: Open the yard earlier

$ git log --format='%an <%ae> %ad %s' --date=short -3
Day Baker <day@yard.example> 2026-10-20 Open the yard earlier
Night Baker <night@yard.example> 2026-10-20 Add the cheese stall
Day Baker <day@yard.example> 2026-10-20 Add the stall list

$ git log --format='%an <%ae> %ad %s' --date=short -3 series
Day Baker <day@yard.example> 2026-09-23 Open the yard earlier
Night Baker <night@yard.example> 2026-09-22 Add the cheese stall
Day Baker <day@yard.example> 2026-09-21 Add the stall list

$ git diff --stat series review

$ git rev-parse series^{tree} review^{tree}
8d127082962877ad9e73c6cd2e2cf82a35bfe616
8d127082962877ad9e73c6cd2e2cf82a35bfe616

$ git switch -q series
```

The cover letter is mail, not a patch: it has a diffstat and a shortlog but no diff, so `git am` stops with `Patch is empty.` and leaves a session open for you to decide what to do. `git am --abort` is the decision here — a cover letter is not meant to become a commit.

The three patches apply in one run. The authors are right: Night Baker wrote the cheese stall and kept it through `format-patch`, the SMTP conversation, the sink and `git am`. The dates are not: all three now say the day the mail was sent, because that is what the `Date` header said and that is what `git am` believed.

The trees are the proof that nothing else changed. `git diff --stat series review` prints nothing, and the two tree object names are the same forty characters. The commits are different objects — different committer dates make different commits — but the content they describe is identical. That is the whole guarantee of the patch workflow: what the maintainer builds is what the contributor had.

## Putting the flags in the configuration

Four flags on every send is three too many. All of them have configuration keys.

```console runnable
$ git config set --local sendemail.smtpServer 127.0.0.1

$ git config set --local sendemail.smtpServerPort 8025

$ git config set --local sendemail.to maintainer@yard.example

$ git config set --local sendemail.confirm never

$ git config list --local | grep sendemail
sendemail.smtpserver=127.0.0.1
sendemail.smtpserverport=8025
sendemail.to=maintainer@yard.example
sendemail.confirm=never

$ git send-email ../out/0001-Add-the-stall-list.patch
../out/0001-Add-the-stall-list.patch
(mbox) Adding cc: Day Baker <day@yard.example> from line 'From: Day Baker <day@yard.example>'
OK. Log says:
Server: 127.0.0.1
MAIL FROM:<day@yard.example>
RCPT TO:<maintainer@yard.example>
RCPT TO:<day@yard.example>
From: Day Baker <day@yard.example>
To: maintainer@yard.example
Cc: Day Baker <day@yard.example>
Subject: [PATCH 1/3] Add the stall list
Date: Tue, 20 Oct 2026 08:42:39 +0000
Message-ID: <20261020084239.1019730-1-day@yard.example>
X-Mailer: git-send-email 2.53.0
MIME-Version: 1.0
Content-Transfer-Encoding: 8bit

Result: 250 
```

`git config list --local` shows the keys in lower case because configuration names are case-insensitive except for the middle section; `sendemail.smtpServer` and `sendemail.smtpserver` are the same key. Writing them in camel case is the convention and makes them readable.

With those four set, `git send-email <file>` is the whole command. Without `--quiet` you get the full log per message, and the last line is the server's own reply — `Result: 250`, the SMTP code for "accepted". Anything other than a 250 there means the message did not arrive, and the line is the first place to look.

`sendemail.confirm` is worth understanding rather than just setting to `never`. Its default is `auto`, which stops and asks before sending whenever git has added a recipient you did not name, on the grounds that a surprise `Cc` to a mailing list is hard to take back. `never` is right here because nothing leaves the machine. On a real project, leave it alone. More of this kind of key, and where they come from, is in [[configuration-and-credentials]].

The other key worth knowing is `sendemail.smtpServer` pointing at a program rather than a host: if the value starts with a slash, git runs it as a sendmail-compatible command and writes the message to its standard input instead of opening a socket.

## Threading a reroll, and not threading at all

```console runnable
$ IRT=$(sed -n "s/^Message-ID: //p" ../inbox/0001.eml)

$ echo "$IRT"
<20261020084238.1019687-1-day@yard.example>

$ git format-patch -q -v2 -o ../v2 -1 series

$ git send-email --quiet --in-reply-to="$IRT" ../v2
Sent [PATCH v2] Open the yard earlier

$ grep -E "^(Subject|In-Reply-To|References):" ../inbox/0006.eml
Subject: [PATCH v2] Open the yard earlier
In-Reply-To: <20261020084238.1019687-1-day@yard.example>
References: <20261020084238.1019687-1-day@yard.example>

$ git send-email --quiet --no-thread ../out/0002-Add-the-cheese-stall.patch ../out/0003-Open-the-yard-earlier.patch
Sent [PATCH 2/3] Add the cheese stall
Sent [PATCH 3/3] Open the yard earlier

$ head -8 ../inbox/0008.eml
From: Day Baker <day@yard.example>
To: maintainer@yard.example
Cc: Day Baker <day@yard.example>
Subject: [PATCH 3/3] Open the yard earlier
Date: Tue, 20 Oct 2026 08:42:39 +0000
Message-ID: <20261020084239.1019759-2-day@yard.example>
X-Mailer: git-send-email 2.53.0
MIME-Version: 1.0
```

By default every message after the first in a run is sent as a reply to the first, which is what the `In-Reply-To` and `References` headers in the captured series said. That makes a series one thread in a mail reader.

A second round is a different run, so git has no idea the first one happened. `--in-reply-to` tells it: give it the message id of the thread you are answering, and the new patch arrives under the old discussion instead of starting its own. The id comes out of the message itself — there is nowhere else to get it — which is one reason to keep the mail you send.

`--no-thread` turns the chaining off and sends each message on its own. Some projects prefer it; mail readers that sort by subject do not need the headers, and readers that sort by thread will show a flat list. The captured message has no `In-Reply-To` at all.

## A note that is not part of the patch

```console runnable
$ GIT_EDITOR='sed -i "/^---$/a Not for the stable branch: it needs the new gate timer."' git send-email --quiet --annotate ../out/0003-Open-the-yard-earlier.patch
Sent [PATCH 3/3] Open the yard earlier

$ sed -n "11,16p" ../inbox/0009.eml
---
Not for the stable branch: it needs the new gate timer.
 yard.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

diff --git a/yard.md b/yard.md
```

`--annotate` opens each message in your editor before it is sent. Here the editor is a one-line `sed` command that inserts a line after the `---`, which is the only safe place to write in a formatted patch: everything below the three dashes and above the `diff --git` line is a comment area, carried by the mail and thrown away by `git am`.

That is where review notes belong — "this needs the gate timer first", "v3 only, do not take this on the stable branch" — because they inform the maintainer without becoming part of the commit message. Writing them anywhere else either changes the commit or breaks the patch.

`--compose` is the related flag: it opens an editor on a cover letter it generates for the run, instead of on each patch.

## A hook that refuses to send

```console runnable
$ cat > .git/hooks/sendemail-validate <<'EOF'
#!/bin/sh
if grep -q "^+.*TODO" "$1"; then
  echo "the yard does not take patches with a TODO in them" >&2
  exit 1
fi
EOF

$ chmod +x .git/hooks/sendemail-validate

$ printf "Stall 4: TODO\n" >> stalls.md

$ git commit -q -a -m "Hold a stall for later"

$ git format-patch -q -o ../todo -1

$ git send-email ../todo
../todo/0001-Hold-a-stall-for-later.patch
the yard does not take patches with a TODO in them
fatal: ../todo/0001-Hold-a-stall-for-later.patch: rejected by sendemail-validate hook
fatal: command 'git hook run --ignore-missing sendemail-validate -- <patch> <header>' died with exit code 1
warning: no patches were sent

$ git send-email --quiet --no-validate ../todo
Sent [PATCH] Hold a stall for later

$ git reset -q --hard HEAD~1
```

`git send-email` runs the `sendemail-validate` hook on every patch before it opens the connection, unless `--no-validate` is given. The hook gets the patch file as its first argument; a non-zero exit refuses the whole run. Nothing was sent — not even the patches that would have passed — which is deliberate: a series is sent whole or not at all.

A four-line hook is enough to stop the mistakes a project keeps making: a debugging line left in, a patch that touches a file nobody is allowed to touch, a subject without a prefix. The exit code from the refusal is 25, and `warning: no patches were sent` is the line to look for in a script. Hooks in general, and what else they can police, are [[hooks-and-policy]].

`--no-validate` is the override, and the fact that it exists is the point: the hook is a reminder, not a gate. The gate goes on the receiving side.

## Where things ended up

```console runnable
$ ls -1 ../inbox
0001.eml
0002.eml
0003.eml
0004.eml
0005.eml
0006.eml
0007.eml
0008.eml
0009.eml
0010.eml
envelope.log

$ tail -3 ../sink.log
accepted 0008.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
accepted 0009.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>
accepted 0010.eml from <day@yard.example> to <maintainer@yard.example> <day@yard.example>

$ kill $SINK

$ git branch --list
  main
  review
* series

$ git status --short
```

Ten messages in the inbox, the sink stopped, and three branches: `main` where it started, `series` with the three commits, and `review` with the same three rebuilt out of the mail.

Everything here was ordinary file and socket work on one machine. Swap `127.0.0.1` for a real server and add `--smtp-encryption=tls`, `--smtp-user` and a password from a credential helper, and the same command sends the same series to a mailing list. The parts worth remembering are the ones that are not about SMTP at all: the recipients git adds for you, the in-body `From` line that carries authorship, the `Date` header that does not carry the author date, and the comment area under the `---` where a note can be written without touching the commit.

```quiz
id: send-dry-run-refusal
question: "`git send-email --dry-run` exits 25 and says the cover letter has the template subject. What has been sent?"
options:
  - text: "Nothing, and nothing would have been sent without --dry-run either"
    correct: true
  - "The three patches, but not the cover letter"
  - "Nothing, but a real run would have sent the three patches"
  - "All four, because --dry-run only skips the connection"
explain: "The check happens before any message goes out, and it refuses the whole run. `--force` is the only way past it."
```

```quiz
id: send-cc-sources
question: "A patch written by somebody else carries their `Signed-off-by:` line. Which flag leaves the author copied in but drops the sign-off copy?"
options:
  - text: "--suppress-cc=sob"
    correct: true
  - "--suppress-cc=author"
  - "--suppress-cc=all"
  - "--no-cc"
explain: "`author` suppresses the `From` header rule, `sob` the sign-off trailer rule. Git labels them `(mbox)` and `(body)` as it adds them."
```

```quiz
id: send-in-body-from
question: "A message sent by one person carries a patch written by another. Where is the author's address?"
options:
  - text: "On the first line of the body, as an in-body From line"
    correct: true
  - "In the `From:` header, which git rewrites per patch"
  - "In the `Sender:` header"
  - "Nowhere; it is lost and `git am` asks for it"
explain: "The header `From:` is the sender, because the sender is the one holding the SMTP conversation. The author goes in the body, and `git mailinfo` prefers it."
```

```quiz
id: send-dates
question: "A series written in September is sent in October and applied with `git am`. What author date do the commits get?"
options:
  - text: "October, because git send-email writes the send time into the Date header"
    correct: true
  - "September, because format-patch wrote the author date into the file"
  - "October for the committer date, September for the author date"
  - "Whatever the maintainer's clock says at apply time"
explain: "`git am` takes the author date from the `Date` header, and `git send-email` replaces that header with the time of the send."
```

```quiz
id: send-validate-hook
question: "A `sendemail-validate` hook exits non-zero on the second of three patches. What happens?"
options:
  - text: "Nothing is sent; the run is refused as a whole"
    correct: true
  - "The first patch is sent, then the run stops"
  - "The second patch is skipped and the other two are sent"
  - "All three are sent and a warning is printed"
explain: "Validation runs over the patches before the connection is opened, and `warning: no patches were sent` says so."
```

```task
id: send-check-before-sending
title: Check a series without sending it
goal: |
  In the lab's `book`, format the three commits of `series` into `../ready` with a cover letter whose subject is the first line of the branch description, then ask `git send-email` what it would do with that directory — addressed to `maintainer@yard.example`, through `127.0.0.1` port `8025` — without sending anything and without being asked to confirm.

  Write the whole of that answer to `../dryrun.txt`.
hints:
  - 'The flag that fills the cover letter from the description takes a value; `auto` is the one that sets the subject.'
  - 'One flag does everything except open the connection.'
  - 'The dry run writes to standard output, so it can be redirected like anything else.'
setup: |
  SINK_DIR=/home/learner/lab/email-and-patches/send-check
  @include shared/sink-start.sh
checks:
  - name: Four patches, with a real cover subject
    run: "ls -1 /home/learner/lab/email-and-patches/send-check/ready && head -4 /home/learner/lab/email-and-patches/send-check/ready/0000-cover-letter.patch | tail -1"
    expect: |
      0000-cover-letter.patch
      0001-Add-the-stall-list.patch
      0002-Add-the-cheese-stall.patch
      0003-Open-the-yard-earlier.patch
      Subject: [PATCH 0/3] Lay out the market stalls
  - name: Four messages passed the dry run
    run: "grep -c '^Dry-OK' /home/learner/lab/email-and-patches/send-check/dryrun.txt && grep -c '^Result: OK' /home/learner/lab/email-and-patches/send-check/dryrun.txt"
    expect: |
      4
      4
  - name: Addressed and routed as asked, and nothing was sent
    run: "grep -c '^RCPT TO:<maintainer@yard.example>' /home/learner/lab/email-and-patches/send-check/dryrun.txt && grep -c '^Server: 127.0.0.1' /home/learner/lab/email-and-patches/send-check/dryrun.txt && ls /home/learner/lab/email-and-patches/send-check | grep -c inbox"
    expect: |
      4
      4
      0
solution: |
  cd ~/lab/email-and-patches/send-check/book
  git format-patch -q --cover-letter --cover-from-description=auto -o ../ready main..series
  git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../ready > ../dryrun.txt
  ls -1 ../ready
```

```task
id: send-catch-one-patch
title: Catch one patch in a sink of your own
goal: |
  In the lab, start `sink.py` on port `8030`, writing into `../caught`, with its own output going to `../caught.log`. Then send only the cheese stall patch to `maintainer@yard.example` through that port, with nobody copied in but the maintainer, and stop the sink again.

  Format the patches into `../out` first.
hints:
  - 'Run the sink in the background and wait for the line it prints before sending.'
  - 'One value of --suppress-cc drops every address git adds by itself.'
  - 'The sink writes the messages it accepts to NNNN.eml, numbered from one.'
setup: |
  SINK_DIR=/home/learner/lab/email-and-patches/send-one
  @include shared/sink-start.sh
checks:
  - name: One message arrived, and the sink said so
    run: "ls -1 /home/learner/lab/email-and-patches/send-one/caught && grep -c '^accepted 0001.eml' /home/learner/lab/email-and-patches/send-one/caught.log"
    expect: |
      0001.eml
      envelope.log
      1
  - name: It is the cheese stall, written by its author
    run: "grep '^Subject:' /home/learner/lab/email-and-patches/send-one/caught/0001.eml && grep -c '^From: Night Baker <night@yard.example>$' /home/learner/lab/email-and-patches/send-one/caught/0001.eml"
    expect: |
      Subject: [PATCH 2/3] Add the cheese stall
      1
  - name: Only the maintainer was written to
    run: "cat /home/learner/lab/email-and-patches/send-one/caught/envelope.log && grep -c '^Cc:' /home/learner/lab/email-and-patches/send-one/caught/0001.eml"
    expect: |
      0001.eml from <day@yard.example> to <maintainer@yard.example>
      0
  - name: The sink was the one on 8030
    run: "grep -c 'sink listening on 127.0.0.1:8030' /home/learner/lab/email-and-patches/send-one/caught.log"
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/send-one/book
  git format-patch -q -o ../out main..series
  python3 ../sink.py 8030 ../caught > ../caught.log 2>&1 &
  SINK=$!
  until grep -q "sink listening" ../caught.log 2>/dev/null; do sleep 0.1; done
  git send-email --quiet --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8030 --confirm=never --suppress-cc=all ../out/0002-Add-the-cheese-stall.patch
  cat ../caught/envelope.log
  kill $SINK
```

```task
id: send-configure-the-defaults
title: Put the flags in the configuration
goal: |
  In the lab's `book`, set the repository's own configuration so that `git send-email <file>` needs no flags at all: the server is `127.0.0.1`, the port is `8031`, every patch goes to `maintainer@yard.example`, and git never stops to ask for confirmation.

  Then prove it: start a sink on `8031` writing into `../caught` with its log in `../caught.log`, format the series into `../out`, send `0001-Add-the-stall-list.patch` with no flags but `--quiet`, and stop the sink.
hints:
  - 'Four keys, all under sendemail.'
  - 'The port key is not called port.'
  - 'The confirmation key takes never, auto, cc, compose or always.'
setup: |
  SINK_DIR=/home/learner/lab/email-and-patches/send-config
  @include shared/sink-start.sh
checks:
  - name: The four keys are in the repository's own config
    run: "git -C /home/learner/lab/email-and-patches/send-config/book config list --local | grep '^sendemail\\.' | sort"
    expect: |
      sendemail.confirm=never
      sendemail.smtpserver=127.0.0.1
      sendemail.smtpserverport=8031
      sendemail.to=maintainer@yard.example
  - name: A flagless send reached the sink on that port
    run: "grep '^Subject:' /home/learner/lab/email-and-patches/send-config/caught/0001.eml && grep -c 'to <maintainer@yard.example>' /home/learner/lab/email-and-patches/send-config/caught/envelope.log"
    expect: |
      Subject: [PATCH 1/3] Add the stall list
      1
solution: |
  cd ~/lab/email-and-patches/send-config/book
  git config set --local sendemail.smtpServer 127.0.0.1
  git config set --local sendemail.smtpServerPort 8031
  git config set --local sendemail.to maintainer@yard.example
  git config set --local sendemail.confirm never
  git format-patch -q -o ../out main..series
  python3 ../sink.py 8031 ../caught > ../caught.log 2>&1 &
  SINK=$!
  until grep -q "sink listening" ../caught.log 2>/dev/null; do sleep 0.1; done
  git send-email --quiet ../out/0001-Add-the-stall-list.patch
  cat ../caught/envelope.log
  kill $SINK
```

```task
id: send-refuse-the-patch
title: Refuse a patch before it leaves
goal: |
  The yard has decided that no patch touching `oven.md` may be mailed out. Write a `sendemail-validate` hook in the lab's `book` that refuses any patch whose diff touches that file, printing exactly `the oven file is not for mailing` when it does.

  Prove it both ways: format a commit that changes `oven.md` into `../oven` and a patch that does not into `../out`, then write the output of a refused send to `../refused.txt`, and leave `../out` sendable.
hints:
  - 'The hook is `.git/hooks/sendemail-validate`, and it has to be executable.'
  - 'Its first argument is the patch file, so grep that for the file name a diff header would use.'
  - 'A refused run prints to standard error as well as standard output; redirect both into the file.'
setup: |
  SINK_DIR=/home/learner/lab/email-and-patches/send-hook
  @include shared/sink-start.sh
checks:
  - name: The hook exists and is executable
    run: "test -x /home/learner/lab/email-and-patches/send-hook/book/.git/hooks/sendemail-validate && echo executable"
    expect: |
      executable
  - name: The oven patch was refused, and nothing was sent
    run: "grep -c 'the oven file is not for mailing' /home/learner/lab/email-and-patches/send-hook/refused.txt && grep -c 'rejected by sendemail-validate hook' /home/learner/lab/email-and-patches/send-hook/refused.txt && grep -c 'no patches were sent' /home/learner/lab/email-and-patches/send-hook/refused.txt"
    expect: |
      1
      1
      1
  - name: A patch that leaves the oven alone still passes
    run: "cd /home/learner/lab/email-and-patches/send-hook/book && git send-email --dry-run --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../out/0001-Add-the-stall-list.patch | grep -c '^Result: OK'"
    expect: |
      1
solution: |
  cd ~/lab/email-and-patches/send-hook/book
  cat > .git/hooks/sendemail-validate <<'EOF'
  #!/bin/sh
  if grep -q '^+++ b/oven.md$' "$1"; then
    echo "the oven file is not for mailing" >&2
    exit 1
  fi
  EOF
  chmod +x .git/hooks/sendemail-validate
  git format-patch -q -o ../out main..series
  printf 'Cold store: checked at ten\n' >> oven.md
  git commit -q -a -m 'Note the cold store check'
  git format-patch -q -o ../oven -1
  git send-email --to=maintainer@yard.example --smtp-server=127.0.0.1 --smtp-server-port=8025 --confirm=never ../oven > ../refused.txt 2>&1
  git reset -q --hard HEAD~1
  cat ../refused.txt
```
