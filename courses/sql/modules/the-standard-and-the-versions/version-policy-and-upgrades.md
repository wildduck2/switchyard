---
id: version-policy-and-upgrades
title: "Versions and upgrades"
objective: "Say what a major and a minor release change, how long one is supported, and what an upgrade needs from you."
objectives:
  - "Read server_version_num as major * 10000 + minor, and compare the integer rather than the display string."
  - "Say what a minor release changes (fixes only, same on-disk format) and what a major release changes (the on-disk format), and the upgrade each needs."
  - "State the five-year support window, and name the data directory's PG_VERSION stamp that ties it to a major."
---

## How a server reports its version

Before you can reason about an upgrade you have to read the version, and a running server reports it three ways: a full human string, a short display number, and an integer built for comparison. The lab is a single cluster in `/home/learner/vp` on port 6550 -- running the server you are querying -- with a database `app` and a driver `vp.py` that reads the port from `VPPORT` and asks the server about itself.

```console runnable
$ VPPORT=6550 python3 vp.py version
########## version
every running server reports its version three ways. version() is the full string for a
human; server_version is the number for display; server_version_num is the number to compare:
  version():            PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
  server_version:       18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
  server_version_num:   180006
compare server_version_num, an integer, never the display string, which has dots and words
```

The display version has dots and parenthetical build text, which makes it awkward to compare in code -- is `18.9` newer than `18.10`? `server_version_num` removes the doubt: it is a single integer, and a bigger integer is a newer server. Compare that, never the string.

## Splitting the number into major and minor

That integer is not arbitrary. It is `major * 10000 + minor`, so a little arithmetic pulls out the two numbers that decide everything about an upgrade: which release line you are on, and which patch level within it.

```console runnable
$ VPPORT=6550 python3 vp.py majorminor
########## majorminor
server_version_num packs the major and minor into one integer: major * 10000 + minor.
Split it and you have the two numbers that decide everything about an upgrade:
  server_version_num: 180006
  major = num / 10000 = 18
  minor = num % 10000 = 6
the major is the release line; the minor is the patch level within it
```

Integer-dividing by `10000` gives the major; the remainder is the minor. Those are the two numbers the rest of the lesson turns on -- the major decides how big an upgrade is and how long you are supported, and the minor is only the patch level inside that major.

## How the numbering works

The scheme changed at version 10, and it trips people who learned PostgreSQL earlier. From 10 on, the version is `major.minor` and the first number alone is the major. Before 10, the major was the first *two* numbers -- `9.6` was a major, and `9.5` was a different one.

```console runnable
$ VPPORT=6550 python3 vp.py numbering
########## numbering
the numbering scheme changed at version 10. From 10 on, the version is major.minor and the
first number alone is the major. Before 10 the major was the first TWO numbers, like 9.6:
  this server's display version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
  its server_version_num: 180006 -> major 18 minor 6
  modern (>= 10): 18.6  is major 18, minor 6     (num 180006)
  legacy (< 10):  9.6.25 is major 9.6, minor 25   (num 90625)
so 18.6 is not a decimal; it is major 18 then minor 6, and 18.10 is a LATER minor than 18.6
```

So `18.6` is not a decimal fraction: it is major `18`, then minor `6`, and `18.10` is a *later* minor than `18.6`, not an earlier one. The old `9.6.25` had three parts because the major itself had two. Read a modern version as two numbers separated by a dot, and compare the minor as an integer, not after the decimal point.

## What a minor release changes

Now the distinction the whole lesson is built on. A minor release -- the second number moving, `18.6` to `18.7` -- carries only bug fixes and security fixes. It never changes the on-disk format, and you can see that promise in the control file: the catalog version is identical across every minor of a major.

```console runnable
$ VPPORT=6550 python3 vp.py minorchange
########## minorchange
a minor release -- the second number moving, 18.6 to 18.7 -- carries only bug and security
fixes. It never changes the on-disk format, so the catalog version is identical across minors:
  this server's catalog_version_no: 202506291
  a minor release leaves this number unchanged -- same on-disk format
  so upgrading a minor is: install the new binaries, restart the server. No dump, no convert.
the data directory an 18.6 server wrote is read by an 18.7 server with no conversion at all
```

Because the on-disk format does not change, a minor upgrade is as small as an upgrade gets: install the new minor binaries, restart the server, and the existing data directory is used unchanged. No dump, no conversion. The data an `18.6` server wrote is read by an `18.7` server directly.

## What a major release changes

A major release -- the first number moving, `18` to `19` -- is the other kind. It can change the on-disk format, and the control file records a catalog version and a control version that a different major's binaries will not accept.

```console runnable
$ VPPORT=6550 python3 vp.py majorchange
########## majorchange
a major release -- the first number moving, 18 to 19 -- can change the on-disk format, and
the control file records a catalog version that a different major will not accept:
  pg_control_version:      1800
  catalog_version_no:      202506291
  a new major changes these, so its binaries will not open this data directory as-is
that is why a major upgrade needs a real conversion step, not just new binaries and a restart
```

Those numbers are why a new major cannot simply open an old data directory. The format may have changed, so the data has to be *converted*, not just read with new binaries. That single fact is the whole reason a major upgrade is a project and a minor upgrade is a restart.

## The data directory's version stamp

The incompatibility is enforced, not left to chance. Every data directory carries a file named `PG_VERSION` holding the major version, and a server checks that stamp at startup -- if the binary's major does not match the stamp, it refuses to start.

```console runnable
$ VPPORT=6550 python3 vp.py datadirstamp
########## datadirstamp
the data directory itself is stamped with the major version, in a file named PG_VERSION.
A server started on it checks that stamp, and refuses it if the binary's major does not match:
  PG_VERSION in the data directory: '18'
  it holds only the MAJOR version, the one thing that must match the binaries
the stamp is why you cannot point a version 19 server at a version 18 directory and start it
```

`PG_VERSION` holds only the major, because the major is the one thing that must match the binaries. This is why you cannot point a version 19 server at a version 18 directory and start it: the stamp says `18`, the binary is `19`, and the server stops rather than risk the format mismatch. The stamp is the guard rail behind the whole upgrade story.

## Doing a minor upgrade

With the distinction clear, the two upgrade procedures almost write themselves. The minor upgrade is the common, low-risk one you do several times a year.

```console runnable
$ VPPORT=6550 python3 vp.py minorupgrade
########## minorupgrade
the minor upgrade, start to finish -- the common, safe one you do several times a year:
  1. read the minor release notes (short: a list of fixes, rarely any action needed)
  2. install the new minor binaries (same major, so same on-disk format)
  3. restart the server
  there is no dump, no pg_upgrade, no conversion -- the data directory is used unchanged
a minor upgrade is quick and low-risk; the only real cost is the restart's brief downtime
```

There is no conversion anywhere in it -- the data directory is used exactly as it was -- so the only cost is the brief downtime of a restart. The minor release notes are worth a glance, but they are a list of fixes, and a minor upgrade rarely asks anything of you beyond installing and restarting.

## Doing a major upgrade

The major upgrade is the real project, because the data must be converted. There are two standard ways, and the choice is mostly about cluster size and downtime.

```console runnable
$ VPPORT=6550 python3 vp.py majorupgrade
########## majorupgrade
the major upgrade is the real project, and there are two ways to do it:
  dump and restore:  pg_dump the old cluster, restore into a new-major cluster -- simple, slow
  pg_upgrade:        convert the data directory in place -- fast, the standard for big clusters
  either way: read the major release notes first for incompatibilities, and test on a copy
a major upgrade converts the data; plan downtime or a replication cutover, and never skip the notes
```

Dump-and-restore is the simplest and slowest: `pg_dump` the old cluster and restore into a fresh new-major cluster. `pg_upgrade` converts the directory in place and is far faster, which is why it is the standard for large clusters. Either way the non-negotiable step is reading the major release notes for incompatibilities first, and testing the upgrade on a copy before you touch production.

## How long a version is supported

The last thing the version tells you is how long you have. Each major is supported for five years from its release, receiving minor releases the whole time; after that it is end-of-life and gets no more fixes at all -- security fixes included.

```console runnable
$ VPPORT=6550 python3 vp.py support
########## support
each major version is supported for five years from its release, with minor releases the whole
time; after that it is end-of-life and gets no more fixes, including security fixes:
  supported:     the current major and the four before it, each getting minor releases
  end-of-life:   older majors -- no fixes at all, so running one is a standing risk
  the rule of thumb: stay on a supported major, and plan the major upgrade before EOL, not after
the exact dates are on the versioning page of the manual; the shape is five years, then nothing
```

So the current major and the four before it are supported, and anything older is a standing risk: a bug or a vulnerability found after end-of-life is simply never fixed for you. The practical consequence is to plan the major upgrade *before* a version reaches end-of-life, not after, because after is when you have lost the fixes you might suddenly need.

## The rule

The version number is not decoration -- it tells you exactly what an upgrade will cost.

```console runnable
$ VPPORT=6550 python3 vp.py rule
########## rule
the version number tells you what an upgrade costs:
  server_version_num = major * 10000 + minor; compare the integer, not the display string
  a MINOR change is fixes only, same on-disk format -- new binaries and a restart
  a MAJOR change can change the on-disk format -- pg_upgrade or dump/restore, and read the notes
  the data directory is stamped with the major in PG_VERSION; the binary's major must match it
  every major is supported five years; stay on a supported one and upgrade before EOL
read the minor notes for information and the major notes for incompatibilities you must handle
```

Compare `server_version_num` as an integer; read a minor change as fixes-only on an unchanged on-disk format, upgraded with new binaries and a restart; read a major change as a possible format change, upgraded with `pg_upgrade` or dump-and-restore after reading the incompatibilities; remember the data directory is stamped with its major in `PG_VERSION`; and stay on a supported major, upgrading before its five years run out. The next lesson closes the module on a practical skill that cuts across all of this -- using the manual's glossary, acronym list and command reference to answer a question you have never met before.

```quiz
id: q-vp-compare
question: "You need to compare two server versions in code. Which value do you compare, and why?"
options:
  - text: "server_version_num, because it is a single integer where a bigger number is a newer server."
    correct: true
    explain: "The display string has dots and build text and is awkward to order; server_version_num is one integer built precisely for comparison."
  - text: "The version() string, with a substring match."
    why: "version() is a human string full of build details; comparing it as text is fragile. server_version_num is the integer meant for comparison."
  - text: "server_version, compared after the decimal point like a fraction."
    why: "18.6 is not a decimal fraction -- 18.10 is a later minor than 18.6 -- so comparing after the dot is wrong. Compare the integer server_version_num."
  - text: "The PG_VERSION file, which holds the full version."
    why: "PG_VERSION holds only the major; it cannot distinguish minors. server_version_num is the value to compare."
```

```quiz
id: q-vp-split
question: "A server reports server_version_num = 180006. What major and minor is that?"
options:
  - text: "Major 18, minor 6 -- because the number is major * 10000 + minor."
    correct: true
    explain: "180006 / 10000 = 18 (the major) and 180006 % 10000 = 6 (the minor); the integer packs both."
  - text: "Major 180, minor 6."
    why: "Integer-dividing by 10000 gives 18, not 180; the major is 18 and the minor is 6."
  - text: "Major 18, minor 0006 meaning a pre-release."
    why: "The minor is simply 6 (the remainder mod 10000); there is no pre-release meaning in the leading zeros."
  - text: "Version 18.0006 as a decimal."
    why: "It is not a decimal; the number encodes major 18 and minor 6 as major * 10000 + minor."
```

```quiz
id: q-vp-numbering
question: "Since version 10, how do you read a version like `18.6`, and is `18.10` newer or older than `18.6`?"
options:
  - text: "Major 18, minor 6; and 18.10 is NEWER, because the minor is an integer, not a decimal place."
    correct: true
    explain: "From version 10 on, the first number alone is the major and the second is the minor; minor 10 comes after minor 6."
  - text: "Major 18, minor 6; and 18.10 is older because .10 is less than .6 as a decimal."
    why: "The minor is an integer, so 10 is later than 6; 18.10 is newer than 18.6, not older."
  - text: "Major 1, minor 8; the digits are read separately."
    why: "The major is the whole first number, 18, not its first digit. The minor is the second number, 6."
  - text: "Major 18.6 -- both numbers together form the major, as in the old scheme."
    why: "The two-number major was the pre-10 scheme (9.6). From 10 on, the first number alone is the major."
```

```quiz
id: q-vp-minor
question: "What does a minor release (18.6 to 18.7) change, and what does upgrading to it require?"
options:
  - text: "Only bug and security fixes, with no on-disk format change -- so you install the new binaries and restart, using the data directory unchanged."
    correct: true
    explain: "A minor never changes the on-disk format (the catalog version is identical across minors), so there is no dump or conversion -- just new binaries and a restart."
  - text: "New features and a new on-disk format, requiring pg_upgrade."
    why: "That describes a major release; a minor carries only fixes and never changes the on-disk format."
  - text: "Nothing meaningful -- minor releases are optional and can be ignored."
    why: "Minor releases carry security fixes that matter; they are low-effort but not optional to skip indefinitely."
  - text: "A dump and restore, because every upgrade converts the data."
    why: "A minor upgrade needs no conversion; the data directory is used as-is. Only a major upgrade converts data."
```

```quiz
id: q-vp-major
question: "Why does a major upgrade (18 to 19) need a conversion step that a minor upgrade does not?"
options:
  - text: "A major release can change the on-disk format, so the data must be converted; a different major's binaries will not open the old directory as-is."
    correct: true
    explain: "The control file records a catalog version and control version that change with a major, which is exactly why the data needs pg_upgrade or dump-and-restore."
  - text: "A major upgrade changes the password format, so you must re-create all users."
    why: "The reason is the on-disk data format, recorded in the control file; user re-creation is not what makes a major upgrade a project."
  - text: "There is no real difference; a major upgrade is also just new binaries and a restart."
    why: "A major can change the on-disk format, so new binaries cannot open the old directory; it needs a conversion step a minor does not."
  - text: "Major upgrades require new hardware."
    why: "No new hardware is required; the conversion is needed because the on-disk format may have changed."
```

```quiz
id: q-vp-stamp
question: "What is in the data directory's `PG_VERSION` file, and what does the server do with it?"
options:
  - text: "The major version; the server checks it at startup and refuses to start if the binary's major does not match."
    correct: true
    explain: "PG_VERSION stamps the directory with its major -- the one thing that must match the binaries -- so a mismatched major is caught rather than risking a format mismatch."
  - text: "The full version including the minor, checked on every query."
    why: "It holds only the major, because the major is what must match; it is checked at startup, not per query."
  - text: "The server's uptime and last-modified time."
    why: "That information is elsewhere; PG_VERSION holds the major version used to guard against a binary mismatch."
  - text: "Nothing the server reads; it is only a hint for humans."
    why: "The server actively checks PG_VERSION at startup and refuses a mismatched major; it is a guard rail, not a hint."
```

```quiz
id: q-vp-support
question: "How long is a PostgreSQL major version supported, and what happens after?"
options:
  - text: "Five years from its release, with minor releases throughout; after that it is end-of-life and receives no more fixes, security fixes included."
    correct: true
    explain: "The current major and the four before it are supported; an older one gets nothing, so a bug or vulnerability found after EOL is never fixed for you."
  - text: "Indefinitely, as long as you keep applying minor releases."
    why: "Support ends five years after release; after end-of-life there are no more minor releases at all, even for security."
  - text: "One year, matching the yearly major release cadence."
    why: "Each major is supported for five years, not one; five majors are supported at any time."
  - text: "Until the next major is released, then it is immediately end-of-life."
    why: "A major is supported for five years, overlapping several later majors; it is not EOL as soon as the next one ships."
```

```quiz
id: q-vp-rule
question: "You are told a cluster must move from 18.6 to 18.7. What does that upgrade involve?"
options:
  - text: "A minor upgrade: install the new binaries and restart -- no data conversion, since only the minor moved."
    correct: true
    explain: "The first number (major 18) is unchanged and only the minor moved, so the on-disk format is the same and no conversion is needed."
  - text: "A major upgrade with pg_upgrade and a full test cycle."
    why: "Only the minor moved (18.6 to 18.7); a major upgrade is when the first number changes. This is a minor upgrade -- binaries and a restart."
  - text: "A dump and restore, to be safe."
    why: "A minor upgrade needs no conversion, so a dump and restore is unnecessary; new binaries and a restart suffice."
  - text: "Nothing -- minor versions are interchangeable and need no action."
    why: "You do need to install the new binaries and restart to pick up the fixes; it is low-effort, but not no action."
```

```quiz
id: q-vp-eol
question: "Why plan a major upgrade *before* a version reaches end-of-life rather than after?"
options:
  - text: "After end-of-life there are no more fixes, so a bug or vulnerability found then is never fixed for you -- exactly when you might most need one."
    correct: true
    explain: "Staying on a supported major means security and bug fixes keep coming; past EOL you are on your own, so upgrade while still supported."
  - text: "Upgrades are technically impossible once a version is end-of-life."
    why: "An EOL version can still be upgraded; the reason to go early is that you stop receiving fixes at EOL, not that upgrading becomes impossible."
  - text: "End-of-life deletes the data directory automatically."
    why: "Nothing deletes your data; end-of-life simply means no more fixes, which is the risk you avoid by upgrading in time."
  - text: "There is no reason; before or after makes no difference."
    why: "It matters: past EOL, newly discovered bugs and vulnerabilities go unfixed, so upgrading before EOL keeps you covered."
```

A running server reports its version three ways: `version()` is the full human string, `server_version` is the short display number, and `server_version_num` is the integer to compare -- a single number equal to `major * 10000 + minor`, so integer-dividing by `10000` gives the major and the remainder gives the minor. Compare that integer, never the display string: from version 10 on, the first number alone is the major and the second is the minor, so `18.6` is major 18 and minor 6, and `18.10` is a *later* minor than `18.6`, not an earlier one. (Before version 10 the major was the first two numbers, as in `9.6`.)

A minor release -- the second number moving, `18.6` to `18.7` -- carries only bug and security fixes and never changes the on-disk format; the control file's catalog version is identical across every minor, so the upgrade is just new binaries and a restart, with the data directory used unchanged. A major release -- the first number moving, `18` to `19` -- can change the on-disk format, recording a new catalog version and control version, so the data must be *converted* with `pg_upgrade` (in place, fast) or dump-and-restore (simple, slow), always after reading the major release notes for incompatibilities and testing on a copy. The data directory is stamped with its major in a `PG_VERSION` file, which the server checks at startup and refuses if the binary's major does not match.

Each major is supported for five years from release, receiving minor releases the whole time; after that it is end-of-life and gets no more fixes at all, security included. So the current major and the four before it are supported, and anything older is a standing risk. Read the number to know the cost: a minor is a restart, a major is a project -- and upgrade off a version before its five years run out, not after, because after is when you have lost the fixes you might need.

## Practical tasks

```task
id: vp-t1
title: "Reading the version"
folder: /home/learner/lab/vp-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/vp-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6551
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/vp-t1'
  fsync = off
  cluster_name = 'vpl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6551 -U learner app
  cp /var/tmp/vp.py $W/vp.py
  echo "setup done"
goal: |
  A cluster is running on port 6551 with a database `app`, and `vp.py` is already written and reads the port from `VPPORT`. Read the version the three ways the server reports it, split the integer into major and minor, explain the numbering, and read a batch of numbers.
  version.txt: version(), server_version and server_version_num side by side.
  majorminor.txt: server_version_num split into major and minor as major * 10000 + minor.
  numbering.txt: the scheme that changed at version 10, modern against legacy.
  readnum.txt: a batch of server_version_num values read into major and minor.
hints:
  - 'Set VPPORT to 6551 so vp.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are version for version.txt, majorminor for majorminor.txt, numbering for numbering.txt, readnum for readnum.txt.'
  - 'server_version_num = major * 10000 + minor; compare the integer, not the display string.'
  - 'From version 10 on the first number alone is the major; before 10 the major was the first two numbers (9.6).'
  - '18.10 is a LATER minor than 18.6, because the minor is an integer, not a decimal place.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/vp-t1
  W=/home/learner/lab/vp-t1
  export VPPORT=6551
  echo "=== how a server reports its version" > $W/version.txt
  python3 vp.py version >> $W/version.txt
  echo "=== splitting into major and minor" > $W/majorminor.txt
  python3 vp.py majorminor >> $W/majorminor.txt
  echo "=== how the numbering works" > $W/numbering.txt
  python3 vp.py numbering >> $W/numbering.txt
  echo "=== reading a version number" > $W/readnum.txt
  python3 vp.py readnum >> $W/readnum.txt
  cd $W
  for F in version.txt majorminor.txt numbering.txt readnum.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' version.txt majorminor.txt numbering.txt readnum.txt
  ls -1 version.txt majorminor.txt numbering.txt readnum.txt
checks:
  - name: "how a server reports its version"
    run: cd /home/learner/lab/vp-t1 && test -s version.txt && cat version.txt
    expect: |
      === how a server reports its version
      ########## version
      every running server reports its version three ways. version() is the full string for a
      human; server_version is the number for display; server_version_num is the number to compare:
        version():            PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
        server_version:       18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
        server_version_num:   180006
      compare server_version_num, an integer, never the display string, which has dots and words
  - name: "splitting into major and minor"
    run: cd /home/learner/lab/vp-t1 && test -s majorminor.txt && cat majorminor.txt
    expect: |
      === splitting into major and minor
      ########## majorminor
      server_version_num packs the major and minor into one integer: major * 10000 + minor.
      Split it and you have the two numbers that decide everything about an upgrade:
        server_version_num: 180006
        major = num / 10000 = 18
        minor = num % 10000 = 6
      the major is the release line; the minor is the patch level within it
  - name: "how the numbering works"
    run: cd /home/learner/lab/vp-t1 && test -s numbering.txt && cat numbering.txt
    expect: |
      === how the numbering works
      ########## numbering
      the numbering scheme changed at version 10. From 10 on, the version is major.minor and the
      first number alone is the major. Before 10 the major was the first TWO numbers, like 9.6:
        this server's display version: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
        its server_version_num: 180006 -> major 18 minor 6
        modern (>= 10): 18.6  is major 18, minor 6     (num 180006)
        legacy (< 10):  9.6.25 is major 9.6, minor 25   (num 90625)
      so 18.6 is not a decimal; it is major 18 then minor 6, and 18.10 is a LATER minor than 18.6
  - name: "reading a version number"
    run: cd /home/learner/lab/vp-t1 && test -s readnum.txt && cat readnum.txt
    expect: |
      === reading a version number
      ########## readnum
      read any server_version_num into a major and a minor, the two numbers an upgrade turns on:
        this server: 180006 -> major 18 minor 6
        180006  -> major 18  minor 6
        170010  -> major 17  minor 10
        160002  -> major 16  minor 2
        150099  -> major 15  minor 99
      the major picks the support line and the upgrade kind; the minor is only the patch level
```

```task
id: vp-t2
title: "Minor and major changes"
folder: /home/learner/lab/vp-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/vp-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6552
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/vp-t2'
  fsync = off
  cluster_name = 'vpl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6552 -U learner app
  cp /var/tmp/vp.py $W/vp.py
  echo "setup done"
goal: |
  A cluster is running on port 6552 with a database `app`, and `vp.py` reads the port from `VPPORT`. Show what a minor release changes, what a major release changes, the data directory's version stamp, and the two upgrades side by side.
  minorchange.txt: a minor release, fixes only, the catalog version unchanged.
  majorchange.txt: a major release, a possible on-disk format change, the control numbers.
  datadirstamp.txt: the PG_VERSION file holding the major, checked at startup.
  checklist.txt: the minor and major upgrades compared step by step.
hints:
  - 'Set VPPORT to 6552 so vp.py reaches this task cluster.'
  - 'The subcommands are minorchange for minorchange.txt, majorchange for majorchange.txt, datadirstamp for datadirstamp.txt, checklist for checklist.txt.'
  - 'A minor release changes only fixes and never the on-disk format; the catalog version is identical across minors.'
  - 'A major release can change the on-disk format, which the control file''s catalog and control versions record.'
  - 'PG_VERSION holds only the major; a server refuses to start if the binary''s major does not match it.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/vp-t2
  W=/home/learner/lab/vp-t2
  export VPPORT=6552
  echo "=== what a minor release changes" > $W/minorchange.txt
  python3 vp.py minorchange >> $W/minorchange.txt
  echo "=== what a major release changes" > $W/majorchange.txt
  python3 vp.py majorchange >> $W/majorchange.txt
  echo "=== the data directory's version stamp" > $W/datadirstamp.txt
  python3 vp.py datadirstamp >> $W/datadirstamp.txt
  echo "=== the two upgrades compared" > $W/checklist.txt
  python3 vp.py checklist >> $W/checklist.txt
  cd $W
  for F in minorchange.txt majorchange.txt datadirstamp.txt checklist.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' minorchange.txt majorchange.txt datadirstamp.txt checklist.txt
  ls -1 minorchange.txt majorchange.txt datadirstamp.txt checklist.txt
checks:
  - name: "what a minor release changes"
    run: cd /home/learner/lab/vp-t2 && test -s minorchange.txt && cat minorchange.txt
    expect: |
      === what a minor release changes
      ########## minorchange
      a minor release -- the second number moving, 18.6 to 18.7 -- carries only bug and security
      fixes. It never changes the on-disk format, so the catalog version is identical across minors:
        this server's catalog_version_no: 202506291
        a minor release leaves this number unchanged -- same on-disk format
        so upgrading a minor is: install the new binaries, restart the server. No dump, no convert.
      the data directory an 18.6 server wrote is read by an 18.7 server with no conversion at all
  - name: "what a major release changes"
    run: cd /home/learner/lab/vp-t2 && test -s majorchange.txt && cat majorchange.txt
    expect: |
      === what a major release changes
      ########## majorchange
      a major release -- the first number moving, 18 to 19 -- can change the on-disk format, and
      the control file records a catalog version that a different major will not accept:
        pg_control_version:      1800
        catalog_version_no:      202506291
        a new major changes these, so its binaries will not open this data directory as-is
      that is why a major upgrade needs a real conversion step, not just new binaries and a restart
  - name: "the data directory's version stamp"
    run: cd /home/learner/lab/vp-t2 && test -s datadirstamp.txt && cat datadirstamp.txt
    expect: |
      === the data directory's version stamp
      ########## datadirstamp
      the data directory itself is stamped with the major version, in a file named PG_VERSION.
      A server started on it checks that stamp, and refuses it if the binary's major does not match:
        PG_VERSION in the data directory: '18'
        it holds only the MAJOR version, the one thing that must match the binaries
      the stamp is why you cannot point a version 19 server at a version 18 directory and start it
  - name: "the two upgrades compared"
    run: cd /home/learner/lab/vp-t2 && test -s checklist.txt && cat checklist.txt
    expect: |
      === the two upgrades compared
      ########## checklist
      the two upgrades side by side, so you know which one a version change is asking for:
        step               minor (18.6 -> 18.7)        major (18 -> 19)
        on-disk format     unchanged                   may change
        read               the fixes list              the incompatibilities
        convert data       no                          yes: pg_upgrade or dump/restore
        action             new binaries, restart       convert, test, cut over
        risk / downtime    low, brief                  planned, real
      tell the two apart by which number moved: the second is a minor, the first is a major
```

```task
id: vp-t3
title: "Upgrading and support"
folder: /home/learner/lab/vp-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/vp-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6553
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/vp-t3'
  fsync = off
  cluster_name = 'vpl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6553 -U learner app
  cp /var/tmp/vp.py $W/vp.py
  echo "setup done"
goal: |
  A cluster is running on port 6553 with a database `app`, and `vp.py` reads the port from `VPPORT`. Show the minor upgrade, the major upgrade, the five-year support window, and the rule.
  minorupgrade.txt: the minor upgrade, start to finish, with no conversion.
  majorupgrade.txt: the major upgrade, pg_upgrade or dump-and-restore, and the notes.
  support.txt: the five-year support window and what end-of-life means.
  rule.txt: the rule, the version policy in practice.
hints:
  - 'Set VPPORT to 6553 so vp.py reaches this task cluster.'
  - 'The subcommands are minorupgrade for minorupgrade.txt, majorupgrade for majorupgrade.txt, support for support.txt, rule for rule.txt.'
  - 'A minor upgrade is new binaries and a restart, with the data directory used unchanged.'
  - 'A major upgrade converts the data with pg_upgrade or dump-and-restore, after reading the notes and testing on a copy.'
  - 'Each major is supported five years from release; plan the major upgrade before end-of-life, not after.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/vp-t3
  W=/home/learner/lab/vp-t3
  export VPPORT=6553
  echo "=== doing a minor upgrade" > $W/minorupgrade.txt
  python3 vp.py minorupgrade >> $W/minorupgrade.txt
  echo "=== doing a major upgrade" > $W/majorupgrade.txt
  python3 vp.py majorupgrade >> $W/majorupgrade.txt
  echo "=== how long a version is supported" > $W/support.txt
  python3 vp.py support >> $W/support.txt
  echo "=== the rule" > $W/rule.txt
  python3 vp.py rule >> $W/rule.txt
  cd $W
  for F in minorupgrade.txt majorupgrade.txt support.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' minorupgrade.txt majorupgrade.txt support.txt rule.txt
  ls -1 minorupgrade.txt majorupgrade.txt support.txt rule.txt
checks:
  - name: "doing a minor upgrade"
    run: cd /home/learner/lab/vp-t3 && test -s minorupgrade.txt && cat minorupgrade.txt
    expect: |
      === doing a minor upgrade
      ########## minorupgrade
      the minor upgrade, start to finish -- the common, safe one you do several times a year:
        1. read the minor release notes (short: a list of fixes, rarely any action needed)
        2. install the new minor binaries (same major, so same on-disk format)
        3. restart the server
        there is no dump, no pg_upgrade, no conversion -- the data directory is used unchanged
      a minor upgrade is quick and low-risk; the only real cost is the restart's brief downtime
  - name: "doing a major upgrade"
    run: cd /home/learner/lab/vp-t3 && test -s majorupgrade.txt && cat majorupgrade.txt
    expect: |
      === doing a major upgrade
      ########## majorupgrade
      the major upgrade is the real project, and there are two ways to do it:
        dump and restore:  pg_dump the old cluster, restore into a new-major cluster -- simple, slow
        pg_upgrade:        convert the data directory in place -- fast, the standard for big clusters
        either way: read the major release notes first for incompatibilities, and test on a copy
      a major upgrade converts the data; plan downtime or a replication cutover, and never skip the notes
  - name: "how long a version is supported"
    run: cd /home/learner/lab/vp-t3 && test -s support.txt && cat support.txt
    expect: |
      === how long a version is supported
      ########## support
      each major version is supported for five years from its release, with minor releases the whole
      time; after that it is end-of-life and gets no more fixes, including security fixes:
        supported:     the current major and the four before it, each getting minor releases
        end-of-life:   older majors -- no fixes at all, so running one is a standing risk
        the rule of thumb: stay on a supported major, and plan the major upgrade before EOL, not after
      the exact dates are on the versioning page of the manual; the shape is five years, then nothing
  - name: "the rule"
    run: cd /home/learner/lab/vp-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      the version number tells you what an upgrade costs:
        server_version_num = major * 10000 + minor; compare the integer, not the display string
        a MINOR change is fixes only, same on-disk format -- new binaries and a restart
        a MAJOR change can change the on-disk format -- pg_upgrade or dump/restore, and read the notes
        the data directory is stamped with the major in PG_VERSION; the binary's major must match it
        every major is supported five years; stay on a supported one and upgrade before EOL
      read the minor notes for information and the major notes for incompatibilities you must handle
```
